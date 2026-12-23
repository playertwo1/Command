using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text.Json;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Persists local backup snapshots and catalog metadata under AppPaths.LocalDir,
    /// enforces Keep latest retention limits while protecting pinned and latest safety
    /// snapshots, and stores backup schedule settings.
    /// </summary>
    public class LocalBackupCatalogService
    {
        public const long MinScheduledFreeDiskBytes = 100L * 1024 * 1024;
        public const long MaxSnapshotSizeBytes = BackupService.MaxSize;

        private static readonly JsonSerializerOptions Json = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
            WriteIndented = true,
        };

        private readonly StreamDeckConfigService _deckConfig;
        private readonly IRoutineService _routineService;
        private readonly ISecurityPolicyService _securityPolicyService;
        private readonly ILogger<LocalBackupCatalogService> _logger;
        private readonly string _backupsRootDir;
        private readonly string _snapshotsDir;
        private readonly string _catalogPath;
        private readonly string _settingsPath;
        private readonly Func<DateTime> _utcNow;
        private readonly Func<string, long?> _freeSpaceProvider;
        private readonly object _lock = new();

        private List<LocalBackupSnapshotMetadata> _snapshots = new();
        private LocalBackupScheduleSettings _settings = new();

        [ActivatorUtilitiesConstructor]
        public LocalBackupCatalogService(
            StreamDeckConfigService deckConfig,
            IRoutineService routineService,
            ISecurityPolicyService securityPolicyService,
            ILogger<LocalBackupCatalogService> logger)
            : this(
                deckConfig,
                routineService,
                securityPolicyService,
                logger,
                Path.Combine(AppPaths.LocalDir, "backups"))
        {
        }

        internal LocalBackupCatalogService(
            StreamDeckConfigService deckConfig,
            IRoutineService routineService,
            ISecurityPolicyService securityPolicyService,
            ILogger<LocalBackupCatalogService> logger,
            string backupsRootDir,
            Func<DateTime>? utcNow = null,
            Func<string, long?>? freeSpaceProvider = null)
        {
            _deckConfig = deckConfig ?? throw new ArgumentNullException(nameof(deckConfig));
            _routineService = routineService ?? throw new ArgumentNullException(nameof(routineService));
            _securityPolicyService = securityPolicyService ?? throw new ArgumentNullException(nameof(securityPolicyService));
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
            _backupsRootDir = backupsRootDir ?? throw new ArgumentNullException(nameof(backupsRootDir));
            _snapshotsDir = Path.Combine(_backupsRootDir, "snapshots");
            _catalogPath = Path.Combine(_backupsRootDir, "catalog.json");
            _settingsPath = Path.Combine(_backupsRootDir, "schedule.json");
            _utcNow = utcNow ?? (() => DateTime.UtcNow);
            _freeSpaceProvider = freeSpaceProvider ?? DefaultFreeSpaceProvider;

            Directory.CreateDirectory(_backupsRootDir);
            Directory.CreateDirectory(_snapshotsDir);
            LoadStateLocked();
        }

        public static bool IsValidSnapshotId(string? id)
        {
            if (string.IsNullOrEmpty(id) || id.Length > 128) return false;
            foreach (var c in id)
            {
                if (!(char.IsAsciiLetterOrDigit(c) || c == '-' || c == '_')) return false;
            }
            return true;
        }

        public LocalBackupCatalogResponse GetCatalog()
        {
            lock (_lock)
            {
                var settings = _settings.Clone();
                settings.NextRunAtUtc = ComputeNextRunUtc(settings, _utcNow());

                var ordered = _snapshots
                    .OrderByDescending(s => s.CreatedAtUtc)
                    .Select(s => s.Clone())
                    .ToList();

                var latestSafety = ordered.FirstOrDefault(s =>
                    string.Equals(s.Kind, LocalBackupKind.PreRestore, StringComparison.OrdinalIgnoreCase))?.Id;

                return new LocalBackupCatalogResponse
                {
                    Settings = settings,
                    Snapshots = ordered,
                    LatestSafetySnapshotId = latestSafety,
                };
            }
        }

        public LocalBackupScheduleSettings GetSettings()
        {
            lock (_lock)
            {
                var settings = _settings.Clone();
                settings.NextRunAtUtc = ComputeNextRunUtc(settings, _utcNow());
                return settings;
            }
        }

        public LocalBackupScheduleSettings UpdateSettings(LocalBackupScheduleUpdateRequest request)
        {
            if (request == null) throw new ArgumentNullException(nameof(request));

            lock (_lock)
            {
                if (request.Cadence != null)
                {
                    _settings.Cadence = LocalBackupCadence.Normalize(request.Cadence);
                }

                if (request.KeepLatest.HasValue)
                {
                    _settings.KeepLatest = Math.Clamp(
                        request.KeepLatest.Value,
                        LocalBackupScheduleSettings.MinKeepLatest,
                        LocalBackupScheduleSettings.MaxKeepLatest);
                }

                if (request.RunOnStartup.HasValue)
                {
                    _settings.RunOnStartup = request.RunOnStartup.Value;
                }

                _settings.NextRunAtUtc = ComputeNextRunUtc(_settings, _utcNow());
                PruneAutomaticSnapshotsLocked();
                PersistSettingsLocked();
                PersistCatalogLocked();
                return _settings.Clone();
            }
        }

        public void RecordScheduleError(string? error)
        {
            lock (_lock)
            {
                _settings.LastError = error;
                PersistSettingsLocked();
            }
        }

        public LocalBackupSnapshotMetadata? CreateSnapshot(
            string kind,
            string? note = null,
            bool checkDiskSpace = false)
        {
            var normalizedKind = string.IsNullOrWhiteSpace(kind) ? LocalBackupKind.Manual : kind.Trim().ToLowerInvariant();

            if (checkDiskSpace)
            {
                var freeBytes = _freeSpaceProvider(_backupsRootDir);
                if (freeBytes.HasValue && freeBytes.Value < MinScheduledFreeDiskBytes)
                {
                    var message = $"Insufficient free disk space for scheduled backup ({freeBytes.Value / (1024 * 1024)} MB available).";
                    _logger.LogWarning(
                        "Scheduled local backup skipped: {AvailableMb} MB available (minimum required: {RequiredMb} MB)",
                        freeBytes.Value / (1024 * 1024),
                        MinScheduledFreeDiskBytes / (1024 * 1024));
                    RecordScheduleError(message);
                    return null;
                }
            }

            var nowUtc = _utcNow();
            var profiles = _deckConfig.GetProfilesSnapshot().ToList();
            var routines = _routineService.GetCustomRoutines().ToList();
            var permissions = _securityPolicyService.GetDevicePermissions().ToList();

            var payload = new LocalBackupPayload
            {
                Format = BackupService.FormatVersion,
                App = "Command",
                Version = typeof(LocalBackupCatalogService).Assembly.GetName().Version?.ToString(3) ?? "1.0.0",
                ExportedAtUtc = nowUtc,
                Profiles = profiles,
                Routines = routines,
                Permissions = permissions,
            };

            var archiveBytes = SerializeArchive(payload);
            if (archiveBytes.LongLength > MaxSnapshotSizeBytes)
            {
                throw new InvalidOperationException(
                    $"Local backup archive exceeds maximum allowed size ({MaxSnapshotSizeBytes / (1024 * 1024)} MB).");
            }

            var id = $"{nowUtc:yyyyMMddHHmmssfff}_{normalizedKind}_{Guid.NewGuid().ToString("N")[..8]}";
            var fileName = $"{id}.zip";
            var finalPath = Path.Combine(_snapshotsDir, fileName);
            var tempPath = finalPath + ".tmp";

            lock (_lock)
            {
                Directory.CreateDirectory(_snapshotsDir);
                using (var fs = new FileStream(tempPath, FileMode.Create, FileAccess.Write, FileShare.None))
                {
                    fs.Write(archiveBytes, 0, archiveBytes.Length);
                    fs.Flush(flushToDisk: true);
                }
                File.Move(tempPath, finalPath, overwrite: true);

                var metadata = new LocalBackupSnapshotMetadata
                {
                    Id = id,
                    CreatedAtUtc = nowUtc,
                    Kind = normalizedKind,
                    SizeBytes = archiveBytes.LongLength,
                    ProfileCount = profiles.Count,
                    RoutineCount = routines.Count,
                    PermissionCount = permissions.Count,
                    IsPinned = false,
                    Note = string.IsNullOrWhiteSpace(note) ? null : note.Trim(),
                    FileName = fileName,
                };

                _snapshots.Add(metadata);

                if (normalizedKind is LocalBackupKind.Scheduled or LocalBackupKind.Startup)
                {
                    _settings.LastRunAtUtc = nowUtc;
                    _settings.LastError = null;
                    _settings.NextRunAtUtc = ComputeNextRunUtc(_settings, nowUtc);
                    PersistSettingsLocked();
                }

                PruneAutomaticSnapshotsLocked();
                PersistCatalogLocked();

                _logger.LogInformation(
                    "Local backup snapshot created: {SnapshotId} ({Kind}, {SizeBytes} bytes, {Profiles} profiles, {Routines} routines, {Permissions} permissions)",
                    metadata.Id,
                    metadata.Kind,
                    metadata.SizeBytes,
                    metadata.ProfileCount,
                    metadata.RoutineCount,
                    metadata.PermissionCount);

                return metadata.Clone();
            }
        }

        public LocalBackupSnapshotMetadata? GetSnapshotMetadata(string snapshotId)
        {
            if (!IsValidSnapshotId(snapshotId)) return null;
            lock (_lock)
            {
                return _snapshots.FirstOrDefault(s =>
                    string.Equals(s.Id, snapshotId, StringComparison.Ordinal))?.Clone();
            }
        }

        public LocalBackupPayload? ReadSnapshotPayload(string snapshotId)
        {
            if (!IsValidSnapshotId(snapshotId)) return null;

            string? path;
            lock (_lock)
            {
                var meta = _snapshots.FirstOrDefault(s =>
                    string.Equals(s.Id, snapshotId, StringComparison.Ordinal));
                if (meta == null) return null;
                path = Path.Combine(_snapshotsDir, meta.FileName);
            }

            if (!File.Exists(path)) return null;

            using var stream = File.OpenRead(path);
            using var zip = new ZipArchive(stream, ZipArchiveMode.Read);

            var payload = new LocalBackupPayload();

            var manifestEntry = zip.GetEntry("manifest.json");
            if (manifestEntry != null)
            {
                using var ms = manifestEntry.Open();
                var manifest = JsonSerializer.Deserialize<SnapshotManifest>(ms, Json);
                if (manifest != null)
                {
                    payload.Format = manifest.Format;
                    payload.App = manifest.App ?? "Command";
                    payload.Version = manifest.Version;
                    payload.ExportedAtUtc = manifest.ExportedAtUtc;
                }
            }

            foreach (var entry in zip.Entries.Where(e =>
                         e.FullName.StartsWith("profiles/", StringComparison.Ordinal) &&
                         e.FullName.EndsWith(".json", StringComparison.Ordinal)))
            {
                using var s = entry.Open();
                var profile = JsonSerializer.Deserialize<DeckProfile>(s, Json);
                if (profile != null && StreamDeckConfigService.IsValidProfileId(profile.Id))
                {
                    payload.Profiles.Add(profile);
                }
            }

            var routinesEntry = zip.GetEntry("routines.json");
            if (routinesEntry != null)
            {
                using var s = routinesEntry.Open();
                var routines = JsonSerializer.Deserialize<List<RoutineDefinitionDto>>(s, Json);
                if (routines != null)
                {
                    payload.Routines = routines.Where(r => r != null).ToList();
                }
            }

            var permissionsEntry = zip.GetEntry("permissions.json");
            if (permissionsEntry != null)
            {
                using var s = permissionsEntry.Open();
                var permissions = JsonSerializer.Deserialize<List<DevicePermissionDto>>(s, Json);
                if (permissions != null)
                {
                    payload.Permissions = permissions.Where(p => p != null).ToList();
                }
            }

            return payload;
        }

        public bool TrySetPinned(string snapshotId, bool isPinned, out LocalBackupSnapshotMetadata? updated)
        {
            updated = null;
            if (!IsValidSnapshotId(snapshotId)) return false;

            lock (_lock)
            {
                var meta = _snapshots.FirstOrDefault(s =>
                    string.Equals(s.Id, snapshotId, StringComparison.Ordinal));
                if (meta == null) return false;

                meta.IsPinned = isPinned;
                PruneAutomaticSnapshotsLocked();
                PersistCatalogLocked();
                updated = meta.Clone();
                return true;
            }
        }

        public bool DeleteSnapshot(string snapshotId)
        {
            if (!IsValidSnapshotId(snapshotId)) return false;

            lock (_lock)
            {
                var index = _snapshots.FindIndex(s =>
                    string.Equals(s.Id, snapshotId, StringComparison.Ordinal));
                if (index < 0) return false;

                var meta = _snapshots[index];
                _snapshots.RemoveAt(index);
                TryDeleteSnapshotFile(meta.FileName);
                PersistCatalogLocked();
                return true;
            }
        }

        public static DateTime? ComputeNextRunUtc(LocalBackupScheduleSettings settings, DateTime nowUtc)
        {
            var cadence = LocalBackupCadence.Normalize(settings.Cadence);
            if (cadence == LocalBackupCadence.Disabled) return null;

            var interval = cadence == LocalBackupCadence.Weekly
                ? TimeSpan.FromDays(7)
                : TimeSpan.FromDays(1);

            if (!settings.LastRunAtUtc.HasValue) return nowUtc;
            return settings.LastRunAtUtc.Value + interval;
        }

        private void PruneAutomaticSnapshotsLocked()
        {
            var keepLatest = Math.Clamp(
                _settings.KeepLatest,
                LocalBackupScheduleSettings.MinKeepLatest,
                LocalBackupScheduleSettings.MaxKeepLatest);

            // Identify the latest safety snapshot so it is always protected.
            var latestSafetyId = _snapshots
                .Where(s => string.Equals(s.Kind, LocalBackupKind.PreRestore, StringComparison.OrdinalIgnoreCase))
                .OrderByDescending(s => s.CreatedAtUtc)
                .FirstOrDefault()?.Id;

            // Prune oldest unpinned automatic (scheduled/startup) snapshots beyond KeepLatest.
            var automaticUnpinned = _snapshots
                .Where(s =>
                    !s.IsPinned &&
                    !string.Equals(s.Id, latestSafetyId, StringComparison.Ordinal) &&
                    (string.Equals(s.Kind, LocalBackupKind.Scheduled, StringComparison.OrdinalIgnoreCase) ||
                     string.Equals(s.Kind, LocalBackupKind.Startup, StringComparison.OrdinalIgnoreCase)))
                .OrderByDescending(s => s.CreatedAtUtc)
                .ToList();

            if (automaticUnpinned.Count <= keepLatest) return;

            var toRemove = automaticUnpinned.Skip(keepLatest).ToList();
            foreach (var stale in toRemove)
            {
                _snapshots.Remove(stale);
                TryDeleteSnapshotFile(stale.FileName);
                _logger.LogInformation("Pruned stale automatic local backup snapshot: {SnapshotId}", stale.Id);
            }
        }

        private void TryDeleteSnapshotFile(string fileName)
        {
            if (string.IsNullOrWhiteSpace(fileName)) return;
            var path = Path.Combine(_snapshotsDir, fileName);
            try
            {
                if (File.Exists(path)) File.Delete(path);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Could not delete local backup archive {Path}", path);
            }
        }

        private static byte[] SerializeArchive(LocalBackupPayload payload)
        {
            using var ms = new MemoryStream();
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                WriteZipEntry(zip, "manifest.json", new SnapshotManifest
                {
                    Format = payload.Format,
                    App = payload.App,
                    Version = payload.Version,
                    ExportedAtUtc = payload.ExportedAtUtc,
                    Profiles = payload.Profiles.Count,
                    Routines = payload.Routines.Count,
                    Permissions = payload.Permissions.Count,
                });

                foreach (var profile in payload.Profiles)
                {
                    if (StreamDeckConfigService.IsValidProfileId(profile.Id))
                    {
                        WriteZipEntry(zip, $"profiles/{profile.Id}.json", profile);
                    }
                }

                WriteZipEntry(zip, "routines.json", payload.Routines);
                WriteZipEntry(zip, "permissions.json", payload.Permissions);
            }
            return ms.ToArray();
        }

        private static void WriteZipEntry(ZipArchive zip, string name, object value)
        {
            var entry = zip.CreateEntry(name, CompressionLevel.Optimal);
            using var s = entry.Open();
            JsonSerializer.Serialize(s, value, Json);
        }

        private void LoadStateLocked()
        {
            try
            {
                if (File.Exists(_settingsPath))
                {
                    var loaded = JsonSerializer.Deserialize<LocalBackupScheduleSettings>(
                        File.ReadAllText(_settingsPath), Json);
                    if (loaded != null)
                    {
                        loaded.Cadence = LocalBackupCadence.Normalize(loaded.Cadence);
                        loaded.KeepLatest = Math.Clamp(
                            loaded.KeepLatest,
                            LocalBackupScheduleSettings.MinKeepLatest,
                            LocalBackupScheduleSettings.MaxKeepLatest);
                        _settings = loaded;
                    }
                }
            }
            catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Failed to load local backup schedule settings; using defaults");
                _settings = new LocalBackupScheduleSettings();
            }

            try
            {
                if (File.Exists(_catalogPath))
                {
                    var loaded = JsonSerializer.Deserialize<List<LocalBackupSnapshotMetadata>>(
                        File.ReadAllText(_catalogPath), Json);
                    if (loaded != null)
                    {
                        _snapshots = loaded
                            .Where(s => s != null && IsValidSnapshotId(s.Id) && !string.IsNullOrWhiteSpace(s.FileName))
                            .Where(s => File.Exists(Path.Combine(_snapshotsDir, s.FileName)))
                            .ToList();
                    }
                }
            }
            catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Failed to load local backup catalog; starting with empty catalog");
                _snapshots = new List<LocalBackupSnapshotMetadata>();
            }
        }

        private void PersistCatalogLocked()
        {
            WriteAtomicJson(_catalogPath, _snapshots);
        }

        private void PersistSettingsLocked()
        {
            WriteAtomicJson(_settingsPath, _settings);
        }

        private static void WriteAtomicJson(string path, object value)
        {
            var temp = path + ".tmp";
            using (var fs = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                JsonSerializer.Serialize(fs, value, Json);
                fs.Flush(flushToDisk: true);
            }
            File.Move(temp, path, overwrite: true);
        }

        private static long? DefaultFreeSpaceProvider(string directory)
        {
            try
            {
                var root = Path.GetPathRoot(Path.GetFullPath(directory));
                if (string.IsNullOrWhiteSpace(root)) return null;
                var drive = new DriveInfo(root);
                return drive.IsReady ? drive.AvailableFreeSpace : null;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
            {
                return null;
            }
        }

        private sealed class SnapshotManifest
        {
            public int Format { get; set; }
            public string? App { get; set; }
            public string? Version { get; set; }
            public DateTime ExportedAtUtc { get; set; }
            public int Profiles { get; set; }
            public int Routines { get; set; }
            public int Permissions { get; set; }
        }
    }
}
