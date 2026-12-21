using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Command.Services.Transfers;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public partial class TransferService
    {
        public static readonly TimeSpan PushTokenLifetime = TimeSpan.FromMinutes(10);

        private readonly object _pushTokensLock = new();
        private readonly Dictionary<string, PushTokenEntry> _pushTokens = new(StringComparer.Ordinal);
        private readonly byte[] _pushTokenSigningKey = RandomNumberGenerator.GetBytes(32);

        internal Func<DateTimeOffset> PushClock { get; set; } = () => DateTimeOffset.UtcNow;

        private sealed class PushTokenEntry
        {
            public required string TokenId { get; init; }
            public required string CanonicalPath { get; init; }
            public required string FileName { get; init; }
            public required long SizeBytes { get; init; }
            public required string Sha256 { get; init; }
            public required DateTimeOffset ExpiresAtUtc { get; init; }
            public bool Consumed { get; set; }
        }

        public async Task<PushTokenRegistrationResult> RegisterPushedFileAsync(
            string localFilePath,
            CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(localFilePath))
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH",
                    ErrorMessage = "Caminho de arquivo ausente ou vazio."
                };
            }

            string canonicalPath;
            try
            {
                canonicalPath = Path.GetFullPath(localFilePath.Trim());
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH",
                    ErrorMessage = "Caminho de arquivo inválido."
                };
            }

            var fi = new FileInfo(canonicalPath);
            if (!fi.Exists)
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "FILE_NOT_FOUND",
                    ErrorMessage = "Arquivo não encontrado."
                };
            }

            if ((fi.Attributes & FileAttributes.Directory) != 0)
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH",
                    ErrorMessage = "Pastas não podem ser enviadas diretamente; selecione um arquivo."
                };
            }

            if ((fi.Attributes & FileAttributes.ReparsePoint) != 0 || fi.LinkTarget is not null)
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Links simbólicos e reparse points não são autorizados para envio."
                };
            }

            string fileName = fi.Name;
            string ext = Path.GetExtension(fileName);
            if (string.IsNullOrWhiteSpace(ext) || TransferPathPolicy.BlockedExtensions.Contains(ext))
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "BLOCKED_EXTENSION",
                    ErrorMessage = $"A extensão '{ext}' não é permitida por motivos de segurança."
                };
            }

            string nameWithoutExt = Path.GetFileNameWithoutExtension(fileName).Trim();
            if (TransferPathPolicy.ReservedWindowsNames.Contains(nameWithoutExt))
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "RESERVED_FILENAME",
                    ErrorMessage = $"O nome '{nameWithoutExt}' é um dispositivo reservado do Windows."
                };
            }

            if (fi.Length > MaxFileSizeBytes)
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "FILE_TOO_LARGE",
                    ErrorMessage = $"O arquivo excede o limite máximo permitido de {MaxFileSizeBytes / (1024 * 1024)} MiB."
                };
            }

            string sha256 = await GetOrComputeFileSha256Async(fi, cancellationToken).ConfigureAwait(false);
            var now = PushClock();
            var expiresAt = now.Add(PushTokenLifetime);
            string tokenId = Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant();
            string signedToken = BuildSignedPushToken(tokenId);

            lock (_pushTokensLock)
            {
                PruneExpiredPushTokensLocked(now);
                _pushTokens[tokenId] = new PushTokenEntry
                {
                    TokenId = tokenId,
                    CanonicalPath = canonicalPath,
                    FileName = fileName,
                    SizeBytes = fi.Length,
                    Sha256 = sha256,
                    ExpiresAtUtc = expiresAt,
                };
            }

            _logger.LogInformation("Token de envio registrado para {FileName} ({SizeBytes} bytes, expira em {ExpiresAtUtc:O})",
                fileName, fi.Length, expiresAt);

            return new PushTokenRegistrationResult
            {
                Success = true,
                Token = signedToken,
                FileName = fileName,
                SizeBytes = fi.Length,
                Sha256 = sha256,
                ExpiresAtUtc = expiresAt,
            };
        }

        public async Task<FileDownloadResult> ConsumePushedFileAsync(
            string token,
            string requestingDeviceId,
            CancellationToken cancellationToken = default)
        {
            if (!TryVerifySignedPushToken(token, out var tokenId))
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "TOKEN_NOT_FOUND",
                    ErrorMessage = "Token de transferência inválido ou inexistente."
                };
            }

            PushTokenEntry? entry;
            var now = PushClock();

            lock (_pushTokensLock)
            {
                if (!_pushTokens.TryGetValue(tokenId, out entry))
                {
                    return new FileDownloadResult
                    {
                        Success = false,
                        ErrorCode = "TOKEN_NOT_FOUND",
                        ErrorMessage = "Token de transferência não encontrado."
                    };
                }

                if (entry.Consumed || entry.ExpiresAtUtc <= now)
                {
                    _pushTokens.Remove(tokenId);
                    return new FileDownloadResult
                    {
                        Success = false,
                        ErrorCode = "TOKEN_EXPIRED",
                        ErrorMessage = "Token de transferência expirado ou já utilizado."
                    };
                }

                // Revoga imediatamente no consumo (uso único).
                entry.Consumed = true;
                _pushTokens.Remove(tokenId);
            }

            var fi = new FileInfo(entry.CanonicalPath);
            if (!fi.Exists)
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "FILE_NOT_FOUND",
                    ErrorMessage = "O arquivo original não está mais disponível no PC."
                };
            }

            if ((fi.Attributes & FileAttributes.ReparsePoint) != 0 || fi.LinkTarget is not null)
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Links simbólicos e reparse points não são autorizados para leitura."
                };
            }

            if (fi.Length > MaxFileSizeBytes)
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "FILE_TOO_LARGE",
                    ErrorMessage = $"O arquivo excede o limite máximo permitido de {MaxFileSizeBytes / (1024 * 1024)} MiB."
                };
            }

            string sha256 = await GetOrComputeFileSha256Async(fi, cancellationToken).ConfigureAwait(false);
            var fs = new FileStream(entry.CanonicalPath, FileMode.Open, FileAccess.Read, FileShare.Read);

            var job = _jobHistoryService.GetOrCreateJob(
                Guid.NewGuid().ToString("N"),
                "transfer.push.download",
                entry.FileName,
                requestingDeviceId,
                out _);
            _jobHistoryService.UpdateJob(job.Id, "succeeded");

            return new FileDownloadResult
            {
                Success = true,
                Stream = fs,
                FileName = entry.FileName,
                SizeBytes = fi.Length,
                Sha256 = sha256,
                ContentType = GetMimeType(entry.FileName),
                Offset = 0,
                ChunkLength = fi.Length,
                IsChunked = false,
            };
        }

        private string BuildSignedPushToken(string tokenId)
        {
            byte[] payloadBytes = Encoding.UTF8.GetBytes(tokenId);
            byte[] mac = HMACSHA256.HashData(_pushTokenSigningKey, payloadBytes);
            string sig = Convert.ToHexString(mac).ToLowerInvariant();
            return $"{tokenId}.{sig}";
        }

        private bool TryVerifySignedPushToken(string? rawToken, out string tokenId)
        {
            tokenId = string.Empty;
            if (string.IsNullOrWhiteSpace(rawToken)) return false;

            int dotIndex = rawToken.IndexOf('.');
            if (dotIndex <= 0 || dotIndex >= rawToken.Length - 1) return false;

            string candidateId = rawToken[..dotIndex];
            string providedSig = rawToken[(dotIndex + 1)..];
            if (candidateId.Length != 32 || providedSig.Length != 64) return false;

            byte[] expectedMac = HMACSHA256.HashData(_pushTokenSigningKey, Encoding.UTF8.GetBytes(candidateId));
            byte[] providedMac;
            try
            {
                providedMac = Convert.FromHexString(providedSig);
            }
            catch (FormatException)
            {
                return false;
            }

            if (providedMac.Length != expectedMac.Length ||
                !CryptographicOperations.FixedTimeEquals(expectedMac, providedMac))
            {
                return false;
            }

            tokenId = candidateId;
            return true;
        }

        private void PruneExpiredPushTokensLocked(DateTimeOffset now)
        {
            List<string>? expired = null;
            foreach (var kvp in _pushTokens)
            {
                if (kvp.Value.Consumed || kvp.Value.ExpiresAtUtc <= now)
                {
                    expired ??= new List<string>();
                    expired.Add(kvp.Key);
                }
            }

            if (expired is null) return;
            foreach (var key in expired)
            {
                _pushTokens.Remove(key);
            }
        }
    }
}
