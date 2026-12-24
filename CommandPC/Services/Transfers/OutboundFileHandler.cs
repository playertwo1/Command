using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services.Transfers
{
    internal sealed class OutboundFileHandler
    {
        private readonly string _outboundRoot;
        private readonly Func<string, string?> _resolveAuthorizedRoot;
        private readonly FileHashCache _hashCache;
        private readonly IJobHistoryService _jobHistoryService;

        public OutboundFileHandler(
            string outboundRoot,
            Func<string, string?> resolveAuthorizedRoot,
            FileHashCache hashCache,
            IJobHistoryService jobHistoryService)
        {
            _outboundRoot = outboundRoot;
            _resolveAuthorizedRoot = resolveAuthorizedRoot;
            _hashCache = hashCache;
            _jobHistoryService = jobHistoryService;
        }

        public async Task<IEnumerable<TransferItemDto>> ListFilesAsync(
            string rootId,
            CancellationToken cancellationToken = default)
        {
            if (!string.Equals(rootId, "outbound", StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("Apenas a raiz de saída ('outbound') pode ser listada.");
            }

            var dir = new DirectoryInfo(_outboundRoot);
            if (!dir.Exists)
            {
                _hashCache.PruneDeletedTopLevelEntries(_outboundRoot, new HashSet<string>(TransferPathPolicy.PathComparer));
                return Enumerable.Empty<TransferItemDto>();
            }

            var eligibleFiles = new List<FileInfo>();
            var seenPaths = new HashSet<string>(TransferPathPolicy.PathComparer);
            foreach (var fi in dir.EnumerateFiles())
            {
                cancellationToken.ThrowIfCancellationRequested();
                if ((fi.Attributes & FileAttributes.ReparsePoint) != 0) continue; // Ignora symlinks
                if (fi.Name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase)) continue;

                seenPaths.Add(Path.GetFullPath(fi.FullName));
                eligibleFiles.Add(fi);
            }

            var items = new TransferItemDto[eligibleFiles.Count];
            var parallelOptions = new ParallelOptions
            {
                MaxDegreeOfParallelism = Math.Clamp(Environment.ProcessorCount, 2, 4),
                CancellationToken = cancellationToken
            };

            await Parallel.ForEachAsync(
                Enumerable.Range(0, eligibleFiles.Count),
                parallelOptions,
                async (index, ct) =>
                {
                    var fi = eligibleFiles[index];
                    string sha = await _hashCache.GetOrComputeAsync(fi, ct).ConfigureAwait(false);
                    items[index] = new TransferItemDto
                    {
                        Name = fi.Name,
                        SizeBytes = fi.Length,
                        Sha256 = sha,
                        ModifiedAtUtc = fi.LastWriteTimeUtc
                    };
                }).ConfigureAwait(false);

            _hashCache.PruneDeletedTopLevelEntries(_outboundRoot, seenPaths);
            return items.OrderBy(i => i.Name);
        }

        public async Task<FileDownloadResult> GetFileForDownloadAsync(
            string rootId,
            string fileName,
            string requestingDeviceId,
            long? offset = null,
            long? length = null,
            CancellationToken cancellationToken = default)
        {
            var baseRoot = _resolveAuthorizedRoot(rootId);
            if (baseRoot == null)
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "INVALID_ROOT",
                    ErrorMessage = "Raiz de download inválida ou não autorizada."
                };
            }

            string cleanName;
            string targetPath;

            if (fileName.Contains('/') || fileName.Contains('\\'))
            {
                var subValidation = TransferPathPolicy.ValidateSubPath(fileName);
                if (!subValidation.IsValid)
                {
                    return new FileDownloadResult
                    {
                        Success = false,
                        ErrorCode = subValidation.ErrorCode,
                        ErrorMessage = subValidation.ErrorMessage
                    };
                }

                string ext = Path.GetExtension(subValidation.NormalizedSubPath);
                if (string.IsNullOrWhiteSpace(ext) || TransferPathPolicy.BlockedExtensions.Contains(ext))
                {
                    return new FileDownloadResult
                    {
                        Success = false,
                        ErrorCode = "BLOCKED_EXTENSION",
                        ErrorMessage = $"A extensão '{ext}' não é permitida por motivos de segurança."
                    };
                }

                cleanName = Path.GetFileName(subValidation.NormalizedSubPath);
                targetPath = Path.Combine(baseRoot, subValidation.NormalizedSubPath.Replace('/', Path.DirectorySeparatorChar));
            }
            else
            {
                var validation = TransferPathPolicy.ValidateFileName(fileName);
                if (!validation.IsValid)
                {
                    return new FileDownloadResult
                    {
                        Success = false,
                        ErrorCode = validation.ErrorCode,
                        ErrorMessage = validation.ErrorMessage
                    };
                }

                cleanName = validation.CleanFileName;
                targetPath = Path.Combine(baseRoot, cleanName);
            }

            if (!TransferPathPolicy.IsPathWithinDirectory(targetPath, baseRoot))
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "Tentativa de acesso fora da raiz autorizada."
                };
            }

            if (TransferPathPolicy.HasReparsePointInPath(baseRoot, Path.GetDirectoryName(targetPath) ?? baseRoot))
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Links simbólicos e reparse points não são autorizados para leitura."
                };
            }

            var fi = new FileInfo(targetPath);
            if (!fi.Exists)
            {
                _hashCache.PrunePath(targetPath);
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "FILE_NOT_FOUND",
                    ErrorMessage = $"O arquivo '{cleanName}' não foi encontrado na pasta autorizada."
                };
            }

            // Proteção contra symlinks e reparse points
            if ((fi.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Links simbólicos e reparse points não são autorizados para leitura."
                };
            }

            long fileLength = fi.Length;
            long actualOffset = offset ?? 0;
            if (actualOffset < 0 || (actualOffset >= fileLength && fileLength > 0))
            {
                return new FileDownloadResult
                {
                    Success = false,
                    ErrorCode = "INVALID_RANGE",
                    ErrorMessage = "Offset de download fora dos limites do arquivo."
                };
            }

            long remaining = fileLength - actualOffset;
            long actualChunkLength = length.HasValue ? Math.Min(length.Value, remaining) : remaining;

            string sha256 = await _hashCache.GetOrComputeAsync(fi, cancellationToken).ConfigureAwait(false);

            var fs = new FileStream(targetPath, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (actualOffset > 0)
            {
                fs.Seek(actualOffset, SeekOrigin.Begin);
            }

            Stream resultStream = (offset.HasValue || length.HasValue)
                ? new BoundedReadStream(fs, actualChunkLength)
                : fs;

            var job = _jobHistoryService.GetOrCreateJob(Guid.NewGuid().ToString("N"), "transfer.download", cleanName, requestingDeviceId, out _);
            _jobHistoryService.UpdateJob(job.Id, "succeeded");

            return new FileDownloadResult
            {
                Success = true,
                Stream = resultStream,
                FileName = cleanName,
                SizeBytes = fi.Length,
                Sha256 = sha256,
                ContentType = TransferPathPolicy.GetMimeType(cleanName),
                Offset = actualOffset,
                ChunkLength = actualChunkLength,
                IsChunked = offset.HasValue || length.HasValue
            };
        }
    }
}
