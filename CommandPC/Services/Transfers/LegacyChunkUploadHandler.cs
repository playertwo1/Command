using System;
using System.IO;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services.Transfers
{
    internal sealed class LegacyChunkUploadHandler
    {
        private readonly Func<string, string?> _resolveUploadRoot;
        private readonly IJobHistoryService _jobHistoryService;
        private readonly ILogger _logger;

        public LegacyChunkUploadHandler(
            Func<string, string?> resolveUploadRoot,
            IJobHistoryService jobHistoryService,
            ILogger logger)
        {
            _resolveUploadRoot = resolveUploadRoot;
            _jobHistoryService = jobHistoryService;
            _logger = logger;
        }

        public async Task<ChunkUploadResult> UploadChunkAsync(
            string uploadId,
            string rootId,
            string fileName,
            long offset,
            long totalSize,
            bool isLastChunk,
            Stream chunkStream,
            string? expectedSha256,
            string requestingDeviceId,
            string? requestId = null,
            string? conflictPolicy = null,
            string? subPath = null)
        {
            var root = _resolveUploadRoot(rootId);
            if (root == null)
            {
                return new ChunkUploadResult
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
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = subErrorCode,
                    ErrorMessage = subErrorMessage
                };
            }

            if (string.IsNullOrWhiteSpace(uploadId) || !Regex.IsMatch(uploadId, @"^[a-zA-Z0-9_\-]{1,64}$"))
            {
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = "INVALID_UPLOAD_ID",
                    ErrorMessage = "Identificador de upload inválido."
                };
            }

            var validation = TransferPathPolicy.ValidateFileName(fileName);
            if (!validation.IsValid)
            {
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = validation.ErrorCode,
                    ErrorMessage = validation.ErrorMessage
                };
            }

            string cleanName = validation.CleanFileName;
            string targetPath = Path.Combine(targetDir, cleanName);

            if (!TransferPathPolicy.IsPathWithinDirectory(targetPath, root))
            {
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "Caminho fora dos limites autorizados da raiz de entrada."
                };
            }

            // Se o arquivo final completo já existe, rejeita sobrescrita
            if (File.Exists(targetPath) && !TransferPathPolicy.IsConflictPolicy(conflictPolicy))
            {
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = "FILE_ALREADY_EXISTS",
                    ErrorMessage = $"O arquivo '{cleanName}' já existe na pasta de entrada."
                };
            }

            if (totalSize <= 0 || totalSize > TransferService.MaxFileSizeBytes)
            {
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = "FILE_TOO_LARGE",
                    ErrorMessage = $"O tamanho total excede o limite máximo permitido de {TransferService.MaxFileSizeBytes / (1024 * 1024)} MiB."
                };
            }

            if (offset < 0 || offset >= totalSize)
            {
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = "INVALID_CHUNK_OFFSET",
                    ErrorMessage = "Offset do bloco fora dos limites válidos."
                };
            }

            string partPath = Path.Combine(targetDir, $"{cleanName}.{uploadId}.part");
            if (!TransferPathPolicy.IsPathWithinDirectory(partPath, root))
            {
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "Caminho de bloco temporário inválido."
                };
            }

            try
            {
                FileStream fs;
                if (offset == 0)
                {
                    fs = new FileStream(partPath, FileMode.Create, FileAccess.Write, FileShare.ReadWrite);
                }
                else
                {
                    if (!File.Exists(partPath))
                    {
                        return new ChunkUploadResult
                        {
                            Success = false,
                            ErrorCode = "PART_NOT_FOUND",
                            ErrorMessage = "Arquivo de bloco temporário não encontrado para retomada."
                        };
                    }

                    fs = new FileStream(partPath, FileMode.OpenOrCreate, FileAccess.Write, FileShare.ReadWrite);
                    long existingPartLength = fs.Length;
                    if (existingPartLength < offset)
                    {
                        fs.Dispose();
                        return new ChunkUploadResult
                        {
                            Success = false,
                            ErrorCode = "CHUNK_OFFSET_GAP",
                            ErrorMessage = $"Offset recebido ({offset}) excede os bytes recebidos até o momento ({existingPartLength})."
                        };
                    }
                    fs.Seek(offset, SeekOrigin.Begin);
                }

                using (fs)
                {
                    byte[] buffer = new byte[81920];
                    int read;
                    while ((read = await chunkStream.ReadAsync(buffer.AsMemory())) > 0)
                    {
                        await fs.WriteAsync(buffer.AsMemory(0, read));
                        if (fs.Position > TransferService.MaxFileSizeBytes)
                        {
                            fs.Close();
                            TransferPathPolicy.TryDeleteFile(partPath);
                            return new ChunkUploadResult
                            {
                                Success = false,
                                ErrorCode = "FILE_TOO_LARGE",
                                ErrorMessage = "Tamanho acumulado excede o limite permitido."
                            };
                        }
                    }

                    await fs.FlushAsync();
                }

                long currentLength = new FileInfo(partPath).Length;

                if (isLastChunk)
                {
                    if (currentLength != totalSize)
                    {
                        return new ChunkUploadResult
                        {
                            Success = false,
                            ErrorCode = "INCOMPLETE_FILE",
                            ErrorMessage = $"Tamanho final ({currentLength}) não confere com o total esperado ({totalSize})."
                        };
                    }

                    string computedSha = await FileHashCache.ComputeFileSha256Async(partPath, CancellationToken.None).ConfigureAwait(false);
                    if (!string.IsNullOrWhiteSpace(expectedSha256))
                    {
                        string normalized = expectedSha256.Trim().ToLowerInvariant();
                        if (!string.Equals(computedSha, normalized, StringComparison.OrdinalIgnoreCase))
                        {
                            TransferPathPolicy.TryDeleteFile(partPath);
                            return new ChunkUploadResult
                            {
                                Success = false,
                                ErrorCode = "CHECKSUM_MISMATCH",
                                ErrorMessage = $"Falha de integridade: SHA-256 computado ({computedSha}) difere do esperado ({normalized})."
                            };
                        }
                    }

                    // Promove atômico
                    targetPath = TransferPathPolicy.ResolveConflict(targetPath, conflictPolicy);
                    File.Move(partPath, targetPath, conflictPolicy == "replace");
                    cleanName = Path.GetFileName(targetPath);

                    var dto = new TransferItemDto
                    {
                        Name = cleanName,
                        SizeBytes = currentLength,
                        Sha256 = computedSha,
                        ModifiedAtUtc = DateTime.UtcNow
                    };

                    var job = _jobHistoryService.GetOrCreateJob(requestId ?? Guid.NewGuid().ToString("N"), "transfer.upload", cleanName, requestingDeviceId, out _);
                    _jobHistoryService.UpdateJob(job.Id, "succeeded");

                    _logger.LogInformation("Upload em blocos concluído: {FileName} ({SizeBytes} bytes, SHA256 {Sha}) por {Device}",
                        cleanName, currentLength, computedSha, requestingDeviceId);

                    return new ChunkUploadResult
                    {
                        Success = true,
                        IsComplete = true,
                        UploadId = uploadId,
                        FileName = cleanName,
                        BytesReceived = currentLength,
                        Item = dto
                    };
                }

                return new ChunkUploadResult
                {
                    Success = true,
                    IsComplete = false,
                    UploadId = uploadId,
                    FileName = cleanName,
                    BytesReceived = currentLength
                };
            }
#pragma warning disable CA1031 // Fronteira de gravacao de bloco registra erro e retorna ChunkUploadResult estruturado
            catch (Exception ex)
            {
                _logger.LogError(ex, "Falha durante gravação de bloco para {FileName}", cleanName);
                return new ChunkUploadResult
                {
                    Success = false,
                    ErrorCode = "WRITE_FAILED",
                    ErrorMessage = $"Falha ao gravar bloco: {ex.Message}"
                };
            }
#pragma warning restore CA1031
        }

        public ResumableUploadStatusResult GetUploadStatus(string uploadId, string rootId, string fileName, string? subPath = null)
        {
            if (string.IsNullOrWhiteSpace(uploadId) || !Regex.IsMatch(uploadId, @"^[a-zA-Z0-9_\-]{1,64}$"))
                return new ResumableUploadStatusResult { Exists = false, UploadId = uploadId, FileName = fileName };

            var root = _resolveUploadRoot(rootId);
            if (root == null)
            {
                return new ResumableUploadStatusResult { Exists = false, UploadId = uploadId, FileName = fileName };
            }

            if (!TransferPathPolicy.TryResolveSubDirectory(root, subPath, out var targetDir, out _, out _, out _))
            {
                return new ResumableUploadStatusResult { Exists = false, UploadId = uploadId, FileName = fileName };
            }

            var validation = TransferPathPolicy.ValidateFileName(fileName);
            if (!validation.IsValid)
            {
                return new ResumableUploadStatusResult { Exists = false, UploadId = uploadId, FileName = fileName };
            }

            string cleanName = validation.CleanFileName;
            string targetPath = Path.Combine(targetDir, cleanName);
            if (File.Exists(targetPath))
            {
                var fi = new FileInfo(targetPath);
                return new ResumableUploadStatusResult
                {
                    Exists = true,
                    IsComplete = true,
                    UploadId = uploadId,
                    FileName = cleanName,
                    BytesReceived = fi.Length,
                    TotalSize = fi.Length
                };
            }

            string partPath = Path.Combine(targetDir, $"{cleanName}.{uploadId}.part");
            if (File.Exists(partPath))
            {
                var fi = new FileInfo(partPath);
                return new ResumableUploadStatusResult
                {
                    Exists = true,
                    IsComplete = false,
                    UploadId = uploadId,
                    FileName = cleanName,
                    BytesReceived = fi.Length,
                    TotalSize = 0
                };
            }

            return new ResumableUploadStatusResult
            {
                Exists = false,
                UploadId = uploadId,
                FileName = cleanName
            };
        }
    }
}
