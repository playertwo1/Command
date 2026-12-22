using Command.Models;

namespace Command.Services
{
    public interface IEncryptedBackupService
    {
        EncryptedBackupEnvelopeDto ExportEncrypted(string passphrase);
        EncryptedBackupRestoreResponse RestoreEncrypted(
            EncryptedBackupEnvelopeDto envelope,
            string passphrase,
            bool isLocalRequest = true,
            bool stripPrivileged = false);
        BackupRestorePreviewDto PreviewRestoreEncrypted(
            EncryptedBackupEnvelopeDto envelope,
            string passphrase,
            bool isLocalRequest = true) =>
            new(false, ErrorCode: "PREVIEW_UNAVAILABLE", ErrorMessage: "Preview not implemented.");
    }
}
