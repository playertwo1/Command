using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Command.Auth;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.DependencyInjection;

namespace Command.Services
{
    public class SecurityPolicyService : ISecurityPolicyService
    {
        public static string DefaultPolicyFilePath => Path.Combine(AppPaths.LocalDir, "security-policy.json");

        public static SecurityPolicyService Shared { get; } = new(
            PairedDeviceCredentialStore.Shared,
            DefaultPolicyFilePath);

        private static readonly JsonSerializerOptions PolicyJsonOptions = new()
        {
            WriteIndented = true,
            PropertyNameCaseInsensitive = true,
        };

        private sealed record PersistedSecurityPolicy(bool ScriptsEnabled);

        private readonly PairedDeviceCredentialStore? _credentialStore;
        private readonly string? _policyFilePath;
        private readonly object _policyFileLock = new();
        private readonly ConcurrentDictionary<string, DevicePermissionDto> _deviceRoles =
            new(StringComparer.OrdinalIgnoreCase);

        private readonly LinkedList<SecurityAuditEntryDto> _auditLog = new();
        private readonly object _auditLock = new();
        private const int MaxAuditLogEntries = 500;
        private volatile bool _scriptsEnabled;

        public event Action<bool>? ScriptsPolicyChanged;

        public bool ScriptsEnabled => _scriptsEnabled;

        public event Action<bool>? ScriptsEnabledChanged;

        public void SetScriptsEnabled(bool enabled, string? actor = null)
        {
            _scriptsEnabled = enabled;
            PersistScriptsPolicy(enabled);
            RecordAudit(actor ?? "host", "script_policy", allowed: true, enabled ? "SCRIPTS_ENABLED" : "SCRIPTS_DISABLED");
            ScriptsPolicyChanged?.Invoke(enabled);
            ScriptsEnabledChanged?.Invoke(enabled);
        }

        public SecurityPolicyService() : this(credentialStore: null, policyFilePath: null)
        {
        }

        [ActivatorUtilitiesConstructor]
        public SecurityPolicyService(PairedDeviceCredentialStore? credentialStore)
            : this(credentialStore, policyFilePath: null)
        {
        }

        public SecurityPolicyService(PairedDeviceCredentialStore? credentialStore, string? policyFilePath)
        {
            _credentialStore = credentialStore;
            _policyFilePath = string.IsNullOrWhiteSpace(policyFilePath) ? null : policyFilePath;
            LoadPersistedScriptsPolicy();
            if (_credentialStore is not null)
            {
                foreach (var record in _credentialStore.List())
                {
                    var updatedAt = (record.LastSeenAtUtc ?? record.CreatedAtUtc).UtcDateTime;
                    _deviceRoles[record.DeviceId] = new DevicePermissionDto(record.DeviceId, record.Role, updatedAt);
                }
            }
        }

        private void LoadPersistedScriptsPolicy()
        {
            if (_policyFilePath is null || !File.Exists(_policyFilePath)) return;
            try
            {
                lock (_policyFileLock)
                {
                    var json = File.ReadAllText(_policyFilePath);
                    if (string.IsNullOrWhiteSpace(json)) return;
                    var model = JsonSerializer.Deserialize<PersistedSecurityPolicy>(json, PolicyJsonOptions);
                    if (model is not null)
                    {
                        _scriptsEnabled = model.ScriptsEnabled;
                    }
                }
            }
#pragma warning disable CA1031 // Best-effort local policy persistence boundary
            catch (Exception ex)
            {
                Log.Warning($"Falha ao carregar política de segurança local: {ex.Message}");
            }
#pragma warning restore CA1031
        }

        private void PersistScriptsPolicy(bool enabled)
        {
            if (_policyFilePath is null) return;
            try
            {
                lock (_policyFileLock)
                {
                    var dir = Path.GetDirectoryName(_policyFilePath);
                    if (!string.IsNullOrWhiteSpace(dir))
                    {
                        Directory.CreateDirectory(dir);
                    }
                    var tempPath = $"{_policyFilePath}.{Guid.NewGuid():N}.tmp";
                    var json = JsonSerializer.Serialize(new PersistedSecurityPolicy(enabled), PolicyJsonOptions);
                    File.WriteAllText(tempPath, json);
                    File.Move(tempPath, _policyFilePath, overwrite: true);
                }
            }
#pragma warning disable CA1031 // Best-effort local policy persistence boundary
            catch (Exception ex)
            {
                Log.Warning($"Falha ao salvar política de segurança local: {ex.Message}");
            }
#pragma warning restore CA1031
        }
        public IReadOnlyList<DevicePermissionDto> GetDevicePermissions()
        {
            if (_credentialStore is null)
            {
                return _deviceRoles.Values.OrderBy(d => d.DeviceId).ToList();
            }

            var merged = new Dictionary<string, DevicePermissionDto>(_deviceRoles, StringComparer.OrdinalIgnoreCase);
            foreach (var record in _credentialStore.List())
            {
                var updatedAt = merged.TryGetValue(record.DeviceId, out var existing)
                    ? existing.UpdatedAtUtc
                    : (record.LastSeenAtUtc ?? record.CreatedAtUtc).UtcDateTime;
                merged[record.DeviceId] = new DevicePermissionDto(record.DeviceId, record.Role, updatedAt);
            }
            return merged.Values.OrderBy(d => d.DeviceId).ToList();
        }

        public DevicePermissionDto SetDeviceRole(string deviceId, string role)
        {
            if (string.IsNullOrWhiteSpace(deviceId))
            {
                throw new ArgumentException("DeviceId cannot be null or empty.", nameof(deviceId));
            }

            if (!string.Equals(role, "FullControl", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(role, "ViewerOnly", StringComparison.OrdinalIgnoreCase))
            {
                throw new ArgumentException($"Invalid role '{role}'. Allowed roles are 'FullControl' or 'ViewerOnly'.", nameof(role));
            }

            string normalizedRole = string.Equals(role, "FullControl", StringComparison.OrdinalIgnoreCase)
                ? "FullControl"
                : "ViewerOnly";

            var entry = new DevicePermissionDto(deviceId, normalizedRole, DateTime.UtcNow);
            _deviceRoles[deviceId] = entry;
            _credentialStore?.UpdateRole(deviceId, normalizedRole);
            return entry;
        }

        public bool RemoveDeviceRole(string deviceId)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return false;
            return _deviceRoles.TryRemove(deviceId, out _);
        }

        public bool CanExecuteMutation(string? deviceId, string actionType, out string? denialReason)
        {
            bool allowed = true;
            denialReason = null;

            if (!string.IsNullOrWhiteSpace(deviceId))
            {
                string? effectiveRole = null;
                if (_credentialStore?.TryGetById(deviceId, out var record) == true && record is not null)
                {
                    effectiveRole = record.Role;
                }
                else if (_deviceRoles.TryGetValue(deviceId, out var permission))
                {
                    effectiveRole = permission.Role;
                }

                if (string.Equals(effectiveRole, "ViewerOnly", StringComparison.OrdinalIgnoreCase))
                {
                    allowed = false;
                    denialReason = "INSUFFICIENT_DEVICE_ROLE";
                }
            }

            RecordAudit(deviceId ?? "unknown", actionType, allowed, denialReason ?? "OK");
            return allowed;
        }

        public void RecordAudit(string deviceId, string actionType, bool allowed, string reason)
        {
            var auditEntry = new SecurityAuditEntryDto(
                Guid.NewGuid().ToString("N"),
                string.IsNullOrWhiteSpace(deviceId) ? "unknown" : deviceId,
                actionType,
                allowed,
                reason,
                DateTime.UtcNow
            );

            lock (_auditLock)
            {
                _auditLog.AddFirst(auditEntry);
                while (_auditLog.Count > MaxAuditLogEntries)
                {
                    _auditLog.RemoveLast();
                }
            }
        }

        public IReadOnlyList<SecurityAuditEntryDto> GetAuditLog(int limit = 100)
        {
            if (limit <= 0) limit = 100;

            lock (_auditLock)
            {
                return _auditLog.Take(limit).ToList();
            }
        }
    }
}
