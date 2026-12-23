using System;
using System.IO;
using System.Security.Cryptography;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services.Transfers
{
    internal sealed class SingleShotUploadHandler
    {
        private readonly Func<string, string?> _resolveUploadRoot;
        private readonly IJobHistoryService _jobHistoryService;
        private readonly ILogger _logger;

        public SingleShotUploadHandler(
            Func<string, string?> resolveUploadRoot,
            IJobHistoryService jobHistoryService,
            ILogger logger)
        {
            _resolveUploadRoot = resolveUploadRoot;
            _jobHistoryService = jobHistoryService;
            _logger = logger;
        }

        public async Task<UploadTransferResult> UploadFileAsync(
            string rootId,
            string fileName,
            Stream contentStream,
            string? expectedSha256,
            string requestingDeviceId,
            string? requestId = null,
            string? conflictPolicy = null,
            string? subPath = null)
        {
            var root = _resolveUploadRoot(rootId);
            if (root == null)
            {
                return new UploadTransferResult
                {
                    Success = false,
                    ErrorCode = "INVALID_ROOT",
                    ErrorMessage = "Destino de upload inválido ou inexistente."
                };
            }

            if (!TransferPathPolicy.TryResolveSubDirectory(
                    root,
                    subPath,
                    out var targetDir,
                    out _,
                    out var subErrorCode,
                    out var subErrorMessage))
            {
                return new UploadTransferResult
                {
                    Success = false,
                    ErrorCode = subErrorCode,
                    ErrorMessage = subErrorMessage
                };
            }

            var validation = TransferPathPolicy.ValidateFileName(fileName);
            if (!validation.IsValid)
            {
                return new UploadTransferResult
                {
                    Success = false,
                    ErrorCode = validation.ErrorCode,
                    ErrorMessage = validation.ErrorMessage
                };
            }

            string cleanName = validation.CleanFileName;
            string targetPath = Path.Combine(targetDir, cleanName);

            // Revalida confinamento do caminho canônico
            if (!TransferPathPolicy.IsPathWithinDirectory(targetPath, root))
            {
                return new UploadTransferResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "Caminho fora dos limites autorizados da raiz de entrada."
                };
            }

            // Colisão de nome: rejeita e não sobrescreve
            if (File.Exists(targetPath) && !TransferPathPolicy.IsConflictPolicy(conflictPolicy))
            {
                return new UploadTransferResult
                {
                    Success = false,
                    ErrorCode = "FILE_ALREADY_EXISTS",
                    ErrorMessage = $"O arquivo '{cleanName}' já existe na pasta de entrada. Sobrescrita não autorizada."
                };
            }

            string tmpPath = Path.Combine(targetDir, $"{cleanName}.{Guid.NewGuid():N}.tmp");
            long totalBytes = 0;
            string computedSha256 = string.Empty;

            try
            {
                using (var fileStream = new FileStream(tmpPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                using (var sha = IncrementalHash.CreateHash(HashAlgorithmName.SHA256))
                {
                    byte[] buffer = new byte[81920];
                    int bytesRead;

                    while ((bytesRead = await contentStream.ReadAsync(buffer.AsMemory())) > 0)
                    {
                        totalBytes += bytesRead;
                        if (totalBytes > TransferService.MaxFileSizeBytes)
                        {
                            fileStream.Close();
                            TransferPathPolicy.TryDeleteFile(tmpPath);
                            return new UploadTransferResult
                            {
                                Success = false,
                                ErrorCode = "FILE_TOO_LARGE",
                                ErrorMessage = $"O arquivo excede o limite máximo permitido de {TransferService.MaxFileSizeBytes / (1024 * 1024)} MiB."
                            };
                        }

                        await fileStream.WriteAsync(buffer.AsMemory(0, bytesRead));
                        sha.AppendData(buffer, 0, bytesRead);
                    }

                    computedSha256 = Convert.ToHexString(sha.GetHashAndReset()).ToLowerInvariant();
                }

                // Verifica integridade com hash esperado
                if (!string.IsNullOrWhiteSpace(expectedSha256))
                {
                    string normalizedExpected = expectedSha256.Trim().ToLowerInvariant();
                    if (!string.Equals(computedSha256, normalizedExpected, StringComparison.OrdinalIgnoreCase))
                    {
                        TransferPathPolicy.TryDeleteFile(tmpPath);
                        return new UploadTransferResult
                        {
                            Success = false,
                            ErrorCode = "CHECKSUM_MISMATCH",
                            ErrorMessage = $"Falha de integridade: SHA-256 computado ({computedSha256}) difere do esperado ({normalizedExpected})."
                        };
                    }
                }

                // Promoção atômica
                targetPath = TransferPathPolicy.ResolveConflict(targetPath, conflictPolicy);
                File.Move(tmpPath, targetPath, conflictPolicy == "replace");
                cleanName = Path.GetFileName(targetPath);

                var dto = new TransferItemDto
                {
                    Name = cleanName,
                    SizeBytes = totalBytes,
                    Sha256 = computedSha256,
                    ModifiedAtUtc = DateTime.UtcNow
                };

                // Auditoria sanitizada no histórico de jobs
                var job = _jobHistoryService.GetOrCreateJob(requestId ?? Guid.NewGuid().ToString("N"), "transfer.upload", cleanName, requestingDeviceId, out _);
                _jobHistoryService.UpdateJob(job.Id, "succeeded");

                _logger.LogInformation("Upload concluído com sucesso: {FileName} ({SizeBytes} bytes, SHA256 {Sha256}) por {Device}",
                    cleanName, totalBytes, computedSha256, requestingDeviceId);

                return new UploadTransferResult
                {
                    Success = true,
                    Item = dto
                };
            }
#pragma warning disable CA1031 // Fronteira de gravacao de upload limpa temporario, registra erro e retorna resultado estruturado
            catch (Exception ex)
            {
                TransferPathPolicy.TryDeleteFile(tmpPath);
                _logger.LogError(ex, "Falha durante gravação de upload do arquivo {FileName}", cleanName);
                return new UploadTransferResult
                {
                    Success = false,
                    ErrorCode = "WRITE_FAILED",
                    ErrorMessage = $"Falha ao gravar arquivo: {ex.Message}"
                };
            }
#pragma warning restore CA1031
        }
    }
}
