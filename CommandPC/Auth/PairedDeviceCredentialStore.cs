using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Command.Lib;

namespace Command.Auth
{
    public sealed class PairedDeviceCredentialStore
    {
        public static readonly TimeSpan DefaultLastSeenWriteInterval = TimeSpan.FromMinutes(5);

        private readonly object _sync = new();
        private readonly string _path;
        private readonly Func<string, string> _readAllText;
        private readonly Action<string, string> _writeAllText;
        private readonly TimeProvider _timeProvider;
        private readonly TimeSpan _lastSeenWriteInterval;
        private readonly Dictionary<string, DateTimeOffset> _lastPersistedSeenUtc = new(StringComparer.OrdinalIgnoreCase);
        private List<DeviceCredentialRecord>? _records;

        public static PairedDeviceCredentialStore Shared { get; } = new();

        public PairedDeviceCredentialStore() : this(Path.Combine(AppPaths.LocalDir, "paired-devices")) { }

        internal PairedDeviceCredentialStore(
            string path,
            TimeProvider? timeProvider = null,
            TimeSpan? lastSeenWriteInterval = null)
            : this(path, SecretFile.ReadAllText, SecretFile.WriteAllText, timeProvider, lastSeenWriteInterval) { }

        internal PairedDeviceCredentialStore(
            string path,
            Func<string, string> readAllText,
            Action<string, string> writeAllText,
            TimeProvider? timeProvider = null,
            TimeSpan? lastSeenWriteInterval = null)
        {
            _path = path;
            _readAllText = readAllText;
            _writeAllText = writeAllText;
            _timeProvider = timeProvider ?? TimeProvider.System;
            _lastSeenWriteInterval = lastSeenWriteInterval ?? DefaultLastSeenWriteInterval;
        }

        public bool HasPairedDevices()
        {
            lock (_sync)
            {
                return Load().Count > 0;
            }
        }

        public IReadOnlyList<DeviceCredentialRecord> List()
        {
            lock (_sync)
            {
                return Load().ToList();
            }
        }

        public bool TryGetById(string? deviceId, out DeviceCredentialRecord? record)
        {
            record = null;
            if (string.IsNullOrWhiteSpace(deviceId)) return false;

            lock (_sync)
            {
                record = Load().FirstOrDefault(d =>
                    string.Equals(d.DeviceId, deviceId, StringComparison.OrdinalIgnoreCase));
                return record is not null;
            }
        }

        public (string DeviceId, string Credential) Create(string? deviceName = null, string? platform = null)
        {
            lock (_sync)
            {
                var records = Load();
                var deviceId = Guid.NewGuid().ToString("D");
                var credential = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
                    .TrimEnd('=').Replace('+', '-').Replace('/', '_');
                var sanitizedName = SanitizeMetadata(deviceName, maxLength: 64);
                var sanitizedPlatform = SanitizeMetadata(platform, maxLength: 32);
                records.Add(new DeviceCredentialRecord(
                    deviceId,
                    Hash(credential),
                    "FullControl",
                    _timeProvider.GetUtcNow(),
                    sanitizedName,
                    sanitizedPlatform,
                    LastSeenAtUtc: null));
                Save(records);
                return (deviceId, credential);
            }
        }

        public bool TryAuthenticate(string? credential, out DeviceCredentialRecord? device)
        {
            device = null;
            if (string.IsNullOrEmpty(credential) || credential.Length > 128) return false;
            var candidate = SHA256.HashData(Encoding.UTF8.GetBytes(credential));
            lock (_sync)
            {
                foreach (var record in Load())
                {
                    byte[] stored;
                    try { stored = Convert.FromHexString(record.CredentialHash); }
                    catch (FormatException) { continue; }
                    if (stored.Length == candidate.Length && CryptographicOperations.FixedTimeEquals(stored, candidate))
                    {
                        device = record;
                        return true;
                    }
                }
            }
            return false;
        }

        public bool UpdateRole(string deviceId, string role)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return false;
            var normalizedRole = NormalizeRole(role);

            lock (_sync)
            {
                var records = Load();
                var index = records.FindIndex(d =>
                    string.Equals(d.DeviceId, deviceId, StringComparison.OrdinalIgnoreCase));
                if (index < 0) return false;

                records[index] = records[index] with { Role = normalizedRole };
                Save(records);
                return true;
            }
        }

        public bool TouchLastSeen(string deviceId)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return false;

            lock (_sync)
            {
                var records = Load();
                var index = records.FindIndex(d =>
                    string.Equals(d.DeviceId, deviceId, StringComparison.OrdinalIgnoreCase));
                if (index < 0) return false;

                var now = _timeProvider.GetUtcNow();
                var existing = records[index];
                records[index] = existing with { LastSeenAtUtc = now };

                var shouldPersist = !_lastPersistedSeenUtc.TryGetValue(existing.DeviceId, out var lastPersisted)
                    || (now - lastPersisted) >= _lastSeenWriteInterval;

                if (shouldPersist)
                {
                    try
                    {
                        Save(records);
                        _lastPersistedSeenUtc[existing.DeviceId] = now;
                    }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }

                return true;
            }
        }

        public bool Revoke(string deviceId)
        {
            lock (_sync)
            {
                var records = Load();
                var removed = records.RemoveAll(d => string.Equals(d.DeviceId, deviceId, StringComparison.OrdinalIgnoreCase)) > 0;
                if (removed)
                {
                    _lastPersistedSeenUtc.Remove(deviceId);
                    Save(records);
                }
                return removed;
            }
        }

        public IReadOnlyList<string> RevokeAll()
        {
            lock (_sync)
            {
                var records = Load();
                if (records.Count == 0) return Array.Empty<string>();
                var revokedIds = records.Select(r => r.DeviceId).ToList();
                records.Clear();
                _lastPersistedSeenUtc.Clear();
                Save(records);
                return revokedIds;
            }
        }

        public static string FormatDisplayName(DeviceCredentialRecord record)
        {
            ArgumentNullException.ThrowIfNull(record);
            if (!string.IsNullOrWhiteSpace(record.DeviceName))
                return record.DeviceName.Trim();

            var shortId = record.DeviceId.Length > 8 ? record.DeviceId[..8] : record.DeviceId;
            var created = record.CreatedAtUtc.ToLocalTime().ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            return L.Ui("Dispositivo {id} ({date})", ("id", shortId), ("date", created));
        }

        private List<DeviceCredentialRecord> Load()
        {
            if (_records is not null) return _records;
            if (!File.Exists(_path)) return _records = new List<DeviceCredentialRecord>();
            try
            {
                _records = JsonSerializer.Deserialize<List<DeviceCredentialRecord>>(_readAllText(_path)) ?? new();
            }
#pragma warning disable CA1031 // Fail closed with empty store if credential file is corrupt or unreadable
            catch (Exception ex)
            {
                // Corrupt/unreadable credential storage must not authenticate devices.
                Log.Warning(ex, "PairedDeviceCredentialStore: falha ao carregar credenciais pareadas em {Path}", _path);
                _records = new List<DeviceCredentialRecord>();
            }
#pragma warning restore CA1031
            return _records;
        }

        private void Save(List<DeviceCredentialRecord> records)
        {
            _writeAllText(_path, JsonSerializer.Serialize(records));
            _records = records;
        }

        private static string? SanitizeMetadata(string? value, int maxLength)
        {
            if (string.IsNullOrWhiteSpace(value)) return null;
            var trimmed = value.Trim();
            return trimmed.Length <= maxLength ? trimmed : trimmed[..maxLength];
        }

        private static string NormalizeRole(string role)
        {
            if (string.Equals(role, "FullControl", StringComparison.OrdinalIgnoreCase))
                return "FullControl";
            if (string.Equals(role, "ViewerOnly", StringComparison.OrdinalIgnoreCase))
                return "ViewerOnly";
            throw new ArgumentException($"Invalid role '{role}'. Allowed roles are 'FullControl' or 'ViewerOnly'.", nameof(role));
        }

        private static string Hash(string credential) => Convert.ToHexString(
            SHA256.HashData(Encoding.UTF8.GetBytes(credential))).ToLowerInvariant();
    }

    public sealed record DeviceCredentialRecord(
        string DeviceId,
        string CredentialHash,
        string Role,
        DateTimeOffset CreatedAtUtc,
        string? DeviceName = null,
        string? Platform = null,
        DateTimeOffset? LastSeenAtUtc = null);
}
