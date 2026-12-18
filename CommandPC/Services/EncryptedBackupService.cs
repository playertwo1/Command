using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using Command.Lib;
using Command.Models;

namespace Command.Services
{
    public class EncryptedBackupService : IEncryptedBackupService
    {
        public const int CurrentFormatVersion = 2;

        private readonly IRoutineService _routineService;
        private readonly ISecurityPolicyService _securityPolicyService;
        private readonly StreamDeckConfigService? _deckConfigService;

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            PropertyNameCaseInsensitive = true
        };

        public EncryptedBackupService(
            IRoutineService routineService,
            ISecurityPolicyService securityPolicyService,
            StreamDeckConfigService? deckConfigService = null)
        {
            _routineService = routineService ?? throw new ArgumentNullException(nameof(routineService));
            _securityPolicyService = securityPolicyService ?? throw new ArgumentNullException(nameof(securityPolicyService));
            _deckConfigService = deckConfigService;
        }

        public EncryptedBackupEnvelopeDto ExportEncrypted(string passphrase)
        {
            if (string.IsNullOrEmpty(passphrase) || passphrase.Length < 6)
            {
                throw new ArgumentException("Passphrase must have at least 6 characters.", nameof(passphrase));
            }

            var routines = _routineService.GetCustomRoutines();
            var permissions = _securityPolicyService.GetDevicePermissions();
            var profiles = _deckConfigService?.GetProfilesSnapshot() ?? Array.Empty<DeckProfile>();

            var payload = new BackupPayload
            {
                Profiles = new List<DeckProfile>(profiles),
                Routines = new List<RoutineDefinitionDto>(routines),
                Permissions = new List<DevicePermissionDto>(permissions),
                ExportedAt = DateTime.UtcNow
            };

            byte[] plaintextBytes = JsonSerializer.SerializeToUtf8Bytes(payload, JsonOptions);
            string plaintextSha256 = Convert.ToHexString(SHA256.HashData(plaintextBytes)).ToLowerInvariant();

            byte[] salt = RandomNumberGenerator.GetBytes(16);
            byte[] nonce = RandomNumberGenerator.GetBytes(12);
            byte[] key = Rfc2898DeriveBytes.Pbkdf2(passphrase, salt, 100_000, HashAlgorithmName.SHA256, 32);

            byte[] ciphertext = new byte[plaintextBytes.Length];
            byte[] tag = new byte[16];

            using (var aesGcm = new AesGcm(key, 16))
            {
                aesGcm.Encrypt(nonce, plaintextBytes, ciphertext, tag);
            }

            return new EncryptedBackupEnvelopeDto(
                FormatVersion: CurrentFormatVersion,
                App: "Command",
                Version: "1.0.0",
                CreatedAtUtc: DateTime.UtcNow,
                SaltBase64: Convert.ToBase64String(salt),
                NonceBase64: Convert.ToBase64String(nonce),
                TagBase64: Convert.ToBase64String(tag),
                CiphertextBase64: Convert.ToBase64String(ciphertext),
                PlaintextSha256: plaintextSha256
            );
        }

        public EncryptedBackupRestoreResponse RestoreEncrypted(
            EncryptedBackupEnvelopeDto envelope,
            string passphrase,
            bool isLocalRequest = true,
            bool stripPrivileged = false)
        {
            if (envelope == null ||
                string.IsNullOrEmpty(passphrase) ||
                passphrase.Length < 6 ||
                string.IsNullOrWhiteSpace(envelope.SaltBase64) ||
                string.IsNullOrWhiteSpace(envelope.NonceBase64) ||
                string.IsNullOrWhiteSpace(envelope.TagBase64) ||
                string.IsNullOrWhiteSpace(envelope.CiphertextBase64) ||
                string.IsNullOrWhiteSpace(envelope.PlaintextSha256))
            {
                return new EncryptedBackupRestoreResponse(false, 0, 0, "INVALID_PAYLOAD", "Invalid or missing backup envelope or passphrase.");
            }

            if (envelope.FormatVersion > CurrentFormatVersion)
            {
                return new EncryptedBackupRestoreResponse(false, 0, 0, "UNSUPPORTED_VERSION", "Backup format version is newer than this Command version.");
            }

            byte[] salt;
            byte[] nonce;
            byte[] tag;
            byte[] ciphertext;

            try
            {
                salt = Convert.FromBase64String(envelope.SaltBase64);
                nonce = Convert.FromBase64String(envelope.NonceBase64);
                tag = Convert.FromBase64String(envelope.TagBase64);
                ciphertext = Convert.FromBase64String(envelope.CiphertextBase64);
            }
            catch (FormatException)
            {
                return new EncryptedBackupRestoreResponse(false, 0, 0, "INVALID_PAYLOAD", "Envelope contains malformed base64 fields.");
            }

            byte[] key = Rfc2898DeriveBytes.Pbkdf2(passphrase, salt, 100_000, HashAlgorithmName.SHA256, 32);
            byte[] plaintext = new byte[ciphertext.Length];

            try
            {
                using var aesGcm = new AesGcm(key, tag.Length);
                aesGcm.Decrypt(nonce, ciphertext, tag, plaintext);
            }
            catch (CryptographicException)
            {
                return new EncryptedBackupRestoreResponse(false, 0, 0, "DECRYPTION_FAILED", "Invalid passphrase or corrupted payload.");
            }
#pragma warning disable CA1031 // Decryption boundary returns structured error response
            catch (Exception ex)
            {
                return new EncryptedBackupRestoreResponse(false, 0, 0, "DECRYPTION_FAILED", ex.Message);
            }
#pragma warning restore CA1031

            string computedSha256 = Convert.ToHexString(SHA256.HashData(plaintext)).ToLowerInvariant();
            if (!string.Equals(computedSha256, envelope.PlaintextSha256, StringComparison.OrdinalIgnoreCase))
            {
                return new EncryptedBackupRestoreResponse(false, 0, 0, "INTEGRITY_CHECK_FAILED", "Checksum mismatch.");
            }

            BackupPayload? payload;
            try
            {
                payload = JsonSerializer.Deserialize<BackupPayload>(plaintext, JsonOptions);
            }
#pragma warning disable CA1031 // Deserialization boundary returns structured error response
            catch (Exception ex)
            {
                return new EncryptedBackupRestoreResponse(false, 0, 0, "DESERIALIZATION_FAILED", ex.Message);
            }
#pragma warning restore CA1031

            var profiles = payload?.Profiles?
                .Where(p => p != null && StreamDeckConfigService.IsValidProfileId(p.Id))
                .ToList() ?? new List<DeckProfile>();

            int strippedPrivileged = 0;
            var skippedActions = new List<SkippedImportItem>();

            if (!isLocalRequest && profiles.Count > 0)
            {
                DeckProfile? FindExistingProfile(string id) =>
                    _deckConfigService != null && _deckConfigService.TryGetProfile(id, out var existing)
                        ? existing
                        : null;

                var hasViolation = profiles.Any(p =>
                    ActionPolicy.FindRemoteViolation(p, FindExistingProfile(p.Id)) != null);

                if (hasViolation && !stripPrivileged)
                {
                    var (privilegedCount, safeButtonCount, privilegedLabels) =
                        BackupService.InspectRemoteViolations(profiles, FindExistingProfile);

                    return new EncryptedBackupRestoreResponse(
                        Success: false,
                        RestoredRoutinesCount: 0,
                        RestoredPermissionsCount: 0,
                        ErrorCode: "PRIVILEGED_ACTIONS_BLOCKED",
                        ErrorMessage: L.T("O backup tem botões que abrem programas, enviam atalhos ou fazem requisições. " +
                                          "Importe pelo configurador no PC (http://localhost:4787)."),
                        RestoredProfilesCount: 0,
                        StrippedPrivilegedCount: 0,
                        CanStripPrivileged: true,
                        PrivilegedCount: privilegedCount,
                        SafeButtonCount: safeButtonCount,
                        PrivilegedButtons: privilegedLabels.Take(20).ToList(),
                        SkippedActions: null);
                }

                if (hasViolation && stripPrivileged)
                {
                    strippedPrivileged = BackupService.StripPrivilegedForRemote(
                        profiles, FindExistingProfile, skippedActions);

                    // Garantia defensiva: nenhuma acao privilegiada pode passar apos o filtro.
                    foreach (var p in profiles)
                    {
                        if (ActionPolicy.FindRemoteViolation(p, FindExistingProfile(p.Id)) != null)
                        {
                            return new EncryptedBackupRestoreResponse(
                                Success: false,
                                RestoredRoutinesCount: 0,
                                RestoredPermissionsCount: 0,
                                ErrorCode: "PRIVILEGED_ACTIONS_BLOCKED",
                                ErrorMessage: L.T("O backup tem botões que abrem programas, enviam atalhos ou fazem requisições. " +
                                                  "Importe pelo configurador no PC (http://localhost:4787)."));
                        }
                    }
                }
            }

            int restoredProfiles = 0;
            if (_deckConfigService != null && profiles.Count > 0)
            {
                foreach (var profile in profiles)
                {
                    _deckConfigService.SaveProfile(profile);
                    restoredProfiles++;
                }
            }

            int restoredRoutines = 0;
            if (payload?.Routines != null)
            {
                foreach (var routine in payload.Routines)
                {
                    if (routine != null)
                    {
                        try
                        {
                            _routineService.SaveCustomRoutine(routine);
                            restoredRoutines++;
                        }
#pragma warning disable CA1031 // Skip invalid or preset routines while logging the failure
                        catch (Exception ex)
                        {
                            Lib.Log.Warning(ex, "Backup: falha ao restaurar rotina {RoutineId}", routine.Id);
                        }
#pragma warning restore CA1031
                    }
                }
            }

            int restoredPermissions = 0;
            if (payload?.Permissions != null)
            {
                foreach (var perm in payload.Permissions)
                {
                    if (perm != null && !string.IsNullOrWhiteSpace(perm.DeviceId) && !string.IsNullOrWhiteSpace(perm.Role))
                    {
                        try
                        {
                            _securityPolicyService.SetDeviceRole(perm.DeviceId, perm.Role);
                            restoredPermissions++;
                        }
#pragma warning disable CA1031 // Skip invalid roles while logging the failure
                        catch (Exception ex)
                        {
                            Lib.Log.Warning(ex, "Backup: falha ao restaurar permissao do dispositivo {DeviceId}", perm.DeviceId);
                        }
#pragma warning restore CA1031
                    }
                }
            }

            return new EncryptedBackupRestoreResponse(
                Success: true,
                RestoredRoutinesCount: restoredRoutines,
                RestoredPermissionsCount: restoredPermissions,
                ErrorCode: null,
                ErrorMessage: null,
                RestoredProfilesCount: restoredProfiles,
                StrippedPrivilegedCount: strippedPrivileged,
                CanStripPrivileged: false,
                PrivilegedCount: 0,
                SafeButtonCount: 0,
                PrivilegedButtons: null,
                SkippedActions: skippedActions.Count > 0 ? skippedActions : null);
        }

        private class BackupPayload
        {
            public List<DeckProfile>? Profiles { get; set; }
            public List<RoutineDefinitionDto>? Routines { get; set; }
            public List<DevicePermissionDto>? Permissions { get; set; }
            public DateTime ExportedAt { get; set; }
        }
    }
}
