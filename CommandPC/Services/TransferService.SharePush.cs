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
        public const int MaxPushTokenAttempts = 3;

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
            public string? BoundDeviceId { get; set; }
            public int AttemptCount { get; set; }
            public bool Revoked { get; set; }
        }

        public Task<PushTokenRegistrationResult> RegisterPushedFileFromRootAsync(
            string rootId,
            string relativePath,
            CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(rootId))
            {
                return Task.FromResult(new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_ROOT",
                    ErrorMessage = "Pasta raiz autorizada ausente ou inválida."
                });
            }

            string trimmedRoot = rootId.Trim();
            string? baseRoot;
            if (string.Equals(trimmedRoot, "outbound", StringComparison.OrdinalIgnoreCase))
            {
                baseRoot = _outboundRoot;
            }
            else if (string.Equals(trimmedRoot, "inbound", StringComparison.OrdinalIgnoreCase))
            {
                baseRoot = _inboundRoot;
            }
            else
            {
                var customPath = _destinations?.TryGetPath(trimmedRoot);
                baseRoot = customPath is not null && Directory.Exists(customPath)
                    ? Path.GetFullPath(customPath)
                    : null;
            }

            if (string.IsNullOrEmpty(baseRoot))
            {
                return Task.FromResult(new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_ROOT",
                    ErrorMessage = "Pasta raiz não autorizada."
                });
            }

            if (string.IsNullOrWhiteSpace(relativePath))
            {
                return Task.FromResult(new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH",
                    ErrorMessage = "Caminho relativo do arquivo ausente ou vazio."
                });
            }

            string cleanRel = relativePath.Trim().Replace('\\', '/');
            if (cleanRel.Contains("..", StringComparison.Ordinal) ||
                cleanRel.Contains(':', StringComparison.Ordinal) ||
                cleanRel.StartsWith('/'))
            {
                return Task.FromResult(new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "Caminho relativo contém sequências proibidas."
                });
            }

            var segments = cleanRel.Split('/', StringSplitOptions.RemoveEmptyEntries);
            if (segments.Length == 0)
            {
                return Task.FromResult(new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH",
                    ErrorMessage = "Caminho relativo do arquivo inválido."
                });
            }

            string currentPath = baseRoot;
            for (int i = 0; i < segments.Length; i++)
            {
                string segment = segments[i];
                if (string.IsNullOrWhiteSpace(segment) || segment is "." or "..")
                {
                    return Task.FromResult(new PushTokenRegistrationResult
                    {
                        Success = false,
                        ErrorCode = "PATH_TRAVERSAL",
                        ErrorMessage = "Segmento de caminho inválido."
                    });
                }

                string segWithoutExt = Path.GetFileNameWithoutExtension(segment).Trim();
                if (TransferPathPolicy.ReservedWindowsNames.Contains(segWithoutExt) ||
                    TransferPathPolicy.ReservedWindowsNames.Contains(segment))
                {
                    return Task.FromResult(new PushTokenRegistrationResult
                    {
                        Success = false,
                        ErrorCode = "RESERVED_FILENAME",
                        ErrorMessage = $"O segmento '{segment}' é um nome reservado do Windows."
                    });
                }

                currentPath = Path.Combine(currentPath, segment);
                // Rejeita links simbólicos em pastas intermediárias antes de chegar ao arquivo.
                if (i < segments.Length - 1)
                {
                    var dirInfo = new DirectoryInfo(currentPath);
                    if (dirInfo.Exists && ((dirInfo.Attributes & FileAttributes.ReparsePoint) != 0 || dirInfo.LinkTarget is not null))
                    {
                        return Task.FromResult(new PushTokenRegistrationResult
                        {
                            Success = false,
                            ErrorCode = "ACCESS_DENIED",
                            ErrorMessage = "Links simbólicos e reparse points não são autorizados para envio."
                        });
                    }
                }
            }

            string canonicalPath;
            try
            {
                canonicalPath = Path.GetFullPath(currentPath);
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
            {
                return Task.FromResult(new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH",
                    ErrorMessage = "Caminho de arquivo inválido."
                });
            }

            if (!TransferPathPolicy.IsPathWithinDirectory(canonicalPath, baseRoot))
            {
                return Task.FromResult(new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "O arquivo selecionado está fora da pasta autorizada."
                });
            }

            return RegisterPushedFileAsync(canonicalPath, cancellationToken);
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

            if (Directory.Exists(canonicalPath))
            {
                return new PushTokenRegistrationResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH",
                    ErrorMessage = "Pastas não podem ser enviadas diretamente; selecione um arquivo."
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
            string normalizedRequester = string.IsNullOrWhiteSpace(requestingDeviceId)
                ? "unknown"
                : requestingDeviceId.Trim();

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

                if (entry.Revoked || entry.ExpiresAtUtc <= now)
                {
                    _pushTokens.Remove(tokenId);
                    return new FileDownloadResult
                    {
                        Success = false,
                        ErrorCode = "TOKEN_EXPIRED",
                        ErrorMessage = "Token de transferência expirado ou já utilizado."
                    };
                }

                if (entry.BoundDeviceId is null)
                {
                    entry.BoundDeviceId = normalizedRequester;
                }
                else if (!string.Equals(entry.BoundDeviceId, normalizedRequester, StringComparison.OrdinalIgnoreCase))
                {
                    return new FileDownloadResult
                    {
                        Success = false,
                        ErrorCode = "ACCESS_DENIED",
                        ErrorMessage = "Token de transferência vinculado a outro dispositivo."
                    };
                }

                if (entry.AttemptCount >= MaxPushTokenAttempts)
                {
                    entry.Revoked = true;
                    _pushTokens.Remove(tokenId);
                    return new FileDownloadResult
                    {
                        Success = false,
                        ErrorCode = "TOKEN_EXPIRED",
                        ErrorMessage = "Limite de tentativas de download para este token atingido."
                    };
                }

                entry.AttemptCount++;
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

        public int RevokePushedTokens(IEnumerable<string> tokens)
        {
            if (tokens is null) return 0;
            int revoked = 0;
            lock (_pushTokensLock)
            {
                foreach (var rawToken in tokens)
                {
                    if (!TryVerifySignedPushToken(rawToken, out var tokenId))
                    {
                        continue;
                    }

                    if (_pushTokens.TryGetValue(tokenId, out var entry))
                    {
                        entry.Revoked = true;
                        _pushTokens.Remove(tokenId);
                        revoked++;
                    }
                }
            }

            return revoked;
        }

        private void PruneExpiredPushTokensLocked(DateTimeOffset now)
        {
            List<string>? expired = null;
            foreach (var kvp in _pushTokens)
            {
                if (kvp.Value.Revoked || kvp.Value.ExpiresAtUtc <= now)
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
