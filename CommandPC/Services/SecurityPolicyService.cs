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

        private readonly PairedDeviceCredentialStore? _credentialStore;
        private readonly string _policyFilePath;
        private readonly ConcurrentDictionary<string, DevicePermissionDto> _deviceRoles =
            new(StringComparer.OrdinalIgnoreCase);

        private readonly LinkedList<SecurityAuditEntryDto> _auditLog = new();
        private readonly object _auditLock = new();
        private readonly object _policyLock = new();
        private const int MaxAuditLogEntries = 500;
        private volatile bool _scriptsEnabled;

        public bool ScriptsEnabled => _scriptsEnabled;

        public event Action<bool>? ScriptsEnabledChanged;

        public void SetScriptsEnabled(bool enabled, string? actor = null)
        {
            lock (_policyLock)
            {
                _scriptsEnabled = enabled;
                SavePersistedPolicyLocked(enabled);
            }

            RecordAudit(actor ?? "host", "script_policy", allowed: true, enabled ? "SCRIPTS_ENABLED" : "SCRIPTS_DISABLED");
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

        public SecurityPolicyService(
            PairedDeviceCredentialStore? credentialStore,
            string? policyFilePath)
        {
            _credentialStore = credentialStore;
            _policyFilePath = string.IsNullOrWhiteSpace(policyFilePath)
                ? DefaultPolicyFilePath
                : policyFilePath;
            _scriptsEnabled = LoadPersistedPolicy();
            if (_credentialStore is not null)
            {
                foreach (var record in _credentialStore.List())
                {
                    var updatedAt = (record.LastSeenAtUtc ?? record.CreatedAtUtc).UtcDateTime;
                    _deviceRoles[record.DeviceId] = new DevicePermissionDto(record.DeviceId, record.Role, updatedAt);
                }
            }
        }

        private bool LoadPersistedPolicy()
        {
            try
            {
                if (!File.Exists(_policyFilePath))
                {
                    return false;
                }

                string json = File.ReadAllText(_policyFilePath);
                if (string.IsNullOrWhiteSpace(json))
                {
                    return false;
                }

                var state = JsonSerializer.Deserialize<SecurityPolicyPersistedState>(json);
                return state?.ScriptsEnabled == true;
            }
#pragma warning disable CA1031 // Best-effort local security policy read; fail closed to disabled
            catch (Exception ex)
            {
                Lib.Log.Warning(ex, "SecurityPolicy: falha ao ler política persistida em {Path}; mantendo scripts desativados.", _policyFilePath);
                return false;
            }
#pragma warning restore CA1031
        }

        private void SavePersistedPolicyLocked(bool scriptsEnabled)
        {
            try
            {
                string? dir = Path.GetDirectoryName(_policyFilePath);
                if (!string.IsNullOrWhiteSpace(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                string tempPath = _policyFilePath + ".tmp";
                string json = JsonSerializer.Serialize(new SecurityPolicyPersistedState
                {
                    ScriptsEnabled = scriptsEnabled,
                });
                File.WriteAllText(tempPath, json);
                File.Move(tempPath, _policyFilePath, overwrite: true);
            }
#pragma warning disable CA1031 // Best-effort local security policy persistence write
            catch (Exception ex)
            {
                Lib.Log.Warning(ex, "SecurityPolicy: falha ao salvar política de scripts em {Path}.", _policyFilePath);
            }
#pragma warning restore CA1031
        }

        private sealed class SecurityPolicyPersistedState
        {
            public bool ScriptsEnabled { get; set; }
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
