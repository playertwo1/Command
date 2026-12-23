using System;
using System.Collections.Generic;
using Command.Services;

namespace Command.Models
{
    public record EncryptedBackupExportRequest(string Passphrase);

    public record EncryptedBackupEnvelopeDto(
        int FormatVersion,
        string App,
        string Version,
        DateTime CreatedAtUtc,
        string SaltBase64,
        string NonceBase64,
        string TagBase64,
        string CiphertextBase64,
        string PlaintextSha256
    );

    public record EncryptedBackupRestoreRequest(
        string Passphrase,
        EncryptedBackupEnvelopeDto Envelope,
        bool StripPrivileged = false
    );

    public record EncryptedBackupRestoreResponse(
        bool Success,
        int RestoredRoutinesCount,
        int RestoredPermissionsCount,
        string? ErrorCode,
        string? ErrorMessage,
        int RestoredProfilesCount = 0,
        int StrippedPrivilegedCount = 0,
        bool CanStripPrivileged = false,
        int PrivilegedCount = 0,
        int SafeButtonCount = 0,
        List<string>? PrivilegedButtons = null,
        List<SkippedImportItem>? SkippedActions = null,
        string? SafetySnapshotId = null,
        bool RolledBack = false
    );
}
