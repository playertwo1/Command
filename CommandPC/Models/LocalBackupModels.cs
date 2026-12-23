using System;
using System.Collections.Generic;
using Command.Services;

namespace Command.Models
{
    public static class LocalBackupCadence
    {
        public const string Disabled = "disabled";
        public const string Daily = "daily";
        public const string Weekly = "weekly";

        public static string Normalize(string? value)
        {
            if (string.Equals(value, Daily, StringComparison.OrdinalIgnoreCase)) return Daily;
            if (string.Equals(value, Weekly, StringComparison.OrdinalIgnoreCase)) return Weekly;
            return Disabled;
        }
    }

    public static class LocalBackupKind
    {
        public const string Manual = "manual";
        public const string Scheduled = "scheduled";
        public const string Startup = "startup";
        public const string PreRestore = "pre_restore";
    }

    public sealed class LocalBackupScheduleSettings
    {
        public const int DefaultKeepLatest = 10;
        public const int MinKeepLatest = 1;
        public const int MaxKeepLatest = 100;

        public string Cadence { get; set; } = LocalBackupCadence.Disabled;
        public int KeepLatest { get; set; } = DefaultKeepLatest;
        public bool RunOnStartup { get; set; }
        public DateTime? LastRunAtUtc { get; set; }
        public DateTime? NextRunAtUtc { get; set; }
        public string? LastError { get; set; }

        public LocalBackupScheduleSettings Clone() => new()
        {
            Cadence = Cadence,
            KeepLatest = KeepLatest,
            RunOnStartup = RunOnStartup,
            LastRunAtUtc = LastRunAtUtc,
            NextRunAtUtc = NextRunAtUtc,
            LastError = LastError,
        };
    }

    public sealed class LocalBackupScheduleUpdateRequest
    {
        public string? Cadence { get; set; }
        public int? KeepLatest { get; set; }
        public bool? RunOnStartup { get; set; }
    }

    public sealed class LocalBackupSnapshotMetadata
    {
        public string Id { get; set; } = "";
        public DateTime CreatedAtUtc { get; set; }
        public string Kind { get; set; } = LocalBackupKind.Manual;
        public long SizeBytes { get; set; }
        public int ProfileCount { get; set; }
        public int RoutineCount { get; set; }
        public int PermissionCount { get; set; }
        public bool IsPinned { get; set; }
        public string? Note { get; set; }
        public string FileName { get; set; } = "";

        public LocalBackupSnapshotMetadata Clone() => new()
        {
            Id = Id,
            CreatedAtUtc = CreatedAtUtc,
            Kind = Kind,
            SizeBytes = SizeBytes,
            ProfileCount = ProfileCount,
            RoutineCount = RoutineCount,
            PermissionCount = PermissionCount,
            IsPinned = IsPinned,
            Note = Note,
            FileName = FileName,
        };
    }

    public sealed class LocalBackupCatalogResponse
    {
        public LocalBackupScheduleSettings Settings { get; set; } = new();
        public List<LocalBackupSnapshotMetadata> Snapshots { get; set; } = new();
        public string? LatestSafetySnapshotId { get; set; }
    }

    public sealed class LocalBackupPayload
    {
        public int Format { get; set; } = 1;
        public string App { get; set; } = "Command";
        public string? Version { get; set; }
        public DateTime ExportedAtUtc { get; set; }
        public List<DeckProfile> Profiles { get; set; } = new();
        public List<RoutineDefinitionDto> Routines { get; set; } = new();
        public List<DevicePermissionDto> Permissions { get; set; } = new();
    }

    public sealed record BackupRestorePreviewDto(
        bool Success,
        int ProfilesAdded = 0,
        int ProfilesReplaced = 0,
        int RoutinesAdded = 0,
        int RoutinesReplaced = 0,
        int PermissionsAdded = 0,
        int PermissionsReplaced = 0,
        List<string>? AddedProfileNames = null,
        List<string>? ReplacedProfileNames = null,
        string Format = "command",
        int ConvertedButtons = 0,
        bool CanStripPrivileged = false,
        int PrivilegedCount = 0,
        int SafeButtonCount = 0,
        List<string>? PrivilegedButtons = null,
        string? ErrorCode = null,
        string? ErrorMessage = null,
        int PermissionsSkippedRemote = 0,
        string? PermissionsNotice = null
    );

    public sealed record StagedRestoreResult(
        bool Success,
        int RestoredProfilesCount,
        int RestoredRoutinesCount,
        int RestoredPermissionsCount,
        string? SafetySnapshotId = null,
        bool RolledBack = false,
        int StrippedPrivilegedCount = 0,
        bool CanStripPrivileged = false,
        int PrivilegedCount = 0,
        int SafeButtonCount = 0,
        List<string>? PrivilegedButtons = null,
        List<SkippedImportItem>? SkippedActions = null,
        string? ErrorCode = null,
        string? ErrorMessage = null
    );

    public sealed class LocalBackupRunRequest
    {
        public string? Note { get; set; }
    }

    public sealed class LocalBackupPinRequest
    {
        public bool IsPinned { get; set; }
    }

    public sealed class LocalBackupRollbackRequest
    {
        public string? SnapshotId { get; set; }
        public bool StripPrivileged { get; set; }
    }
}
