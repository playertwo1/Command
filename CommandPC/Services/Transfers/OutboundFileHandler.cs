using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services.Transfers
{
    internal sealed class OutboundFileHandler
    {
        public const long MaxThumbnailSourceBytes = 50L * 1024 * 1024; // 50 MiB
        public const int MinThumbnailDimension = 64;
        public const int MaxThumbnailDimension = 512;
        private const int MaxThumbnailCacheEntries = 256;
        private const long MaxThumbnailCacheBytes = 32L * 1024 * 1024; // 32 MiB

        private sealed record ThumbnailCacheEntry(byte[] Bytes, string ContentType, string ETag);

        private readonly string _outboundRoot;
        private readonly Func<string, string?> _resolveAuthorizedRoot;
        private readonly FileHashCache _hashCache;
        private readonly IJobHistoryService _jobHistoryService;
        private readonly Func<string, bool> _openFileLauncher;
        private readonly object _thumbnailCacheLock = new();
        private readonly Dictionary<string, LinkedListNode<(string Key, ThumbnailCacheEntry Value)>> _thumbnailCache = new(StringComparer.Ordinal);
        private readonly LinkedList<(string Key, ThumbnailCacheEntry Value)> _thumbnailCacheLru = new();
        private long _thumbnailCacheTotalBytes;

        public OutboundFileHandler(
            string outboundRoot,
            Func<string, string?> resolveAuthorizedRoot,
            FileHashCache hashCache,
            IJobHistoryService jobHistoryService,
            Func<string, bool>? openFileLauncher = null)
        {
            _outboundRoot = outboundRoot;
            _resolveAuthorizedRoot = resolveAuthorizedRoot;
            _hashCache = hashCache;
            _jobHistoryService = jobHistoryService;
            _openFileLauncher = openFileLauncher ?? DefaultLaunchFileOnPc;
        }

        internal Func<string, bool>? OpenFileLauncherOverride { get; set; }

        private static bool DefaultLaunchFileOnPc(string fullPath)
        {
            var psi = new ProcessStartInfo(fullPath)
            {
                UseShellExecute = true,
                Verb = "open"
            };
            using var _ = Process.Start(psi);
            return true;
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

        public FileOpenResult OpenFileOnPc(
            string rootId,
            string relativePath,
            string requestingDeviceId)
        {
            var baseRoot = _resolveAuthorizedRoot(rootId);
            if (baseRoot == null)
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "INVALID_ROOT",
                    ErrorMessage = "Raiz inválida ou não autorizada."
                };
            }

            if (string.IsNullOrWhiteSpace(relativePath))
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH_PATTERN",
                    ErrorMessage = "Caminho do arquivo é obrigatório."
                };
            }

            var subValidation = TransferPathPolicy.ValidateSubPath(relativePath);
            if (!subValidation.IsValid || string.IsNullOrEmpty(subValidation.NormalizedSubPath))
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = string.IsNullOrEmpty(subValidation.ErrorCode) ? "INVALID_PATH_PATTERN" : subValidation.ErrorCode,
                    ErrorMessage = string.IsNullOrEmpty(subValidation.ErrorMessage) ? "Caminho inválido." : subValidation.ErrorMessage
                };
            }

            string cleanName = Path.GetFileName(subValidation.NormalizedSubPath);
            if (TransferPathPolicy.IsProtectedUploadTempName(cleanName))
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Não é permitido abrir arquivos temporários de upload."
                };
            }

            string targetPath = Path.GetFullPath(
                Path.Combine(baseRoot, subValidation.NormalizedSubPath.Replace('/', Path.DirectorySeparatorChar)));

            if (!TransferPathPolicy.IsPathWithinDirectory(targetPath, baseRoot))
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "Tentativa de acesso fora da raiz autorizada."
                };
            }

            if (TransferPathPolicy.HasReparsePointInPath(baseRoot, Path.GetDirectoryName(targetPath) ?? baseRoot))
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Links simbólicos e reparse points não são autorizados."
                };
            }

            if (Directory.Exists(targetPath))
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "IS_DIRECTORY",
                    ErrorMessage = "Não é possível abrir uma pasta como arquivo."
                };
            }

            var fi = new FileInfo(targetPath);
            if (!fi.Exists)
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "FILE_NOT_FOUND",
                    ErrorMessage = $"O arquivo '{cleanName}' não foi encontrado na pasta autorizada."
                };
            }

            if ((fi.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Links simbólicos e reparse points não são autorizados."
                };
            }

            string ext = Path.GetExtension(cleanName);
            if (TransferPathPolicy.BlockedExtensions.Contains(ext))
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "BLOCKED_EXTENSION",
                    ErrorMessage = $"A extensão '{ext}' é bloqueada por motivos de segurança."
                };
            }

            if (!TransferPathPolicy.IsAllowedOpenExtension(ext))
            {
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "EXTENSION_NOT_ALLOWED",
                    ErrorMessage = $"A extensão '{ext}' não está na lista de formatos seguros para abertura no PC."
                };
            }

            var job = _jobHistoryService.GetOrCreateJob(
                Guid.NewGuid().ToString("N"),
                "transfer.open_on_pc",
                $"{rootId}/{subValidation.NormalizedSubPath}",
                requestingDeviceId,
                out _);

            try
            {
                var launcher = OpenFileLauncherOverride ?? _openFileLauncher;
                bool started = launcher(targetPath);
                if (!started)
                {
                    _jobHistoryService.UpdateJob(job.Id, "failed", "Falha ao iniciar aplicativo associado.");
                    return new FileOpenResult
                    {
                        Success = false,
                        ErrorCode = "OPEN_FAILED",
                        ErrorMessage = "Não foi possível abrir o arquivo no PC."
                    };
                }

                _jobHistoryService.UpdateJob(job.Id, "succeeded");
                return new FileOpenResult
                {
                    Success = true,
                    OpenedPath = subValidation.NormalizedSubPath,
                    FileName = cleanName
                };
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception or InvalidOperationException)
            {
                _jobHistoryService.UpdateJob(job.Id, "failed", ex.Message);
                return new FileOpenResult
                {
                    Success = false,
                    ErrorCode = "OPEN_FAILED",
                    ErrorMessage = $"Falha ao abrir o arquivo no PC: {ex.Message}"
                };
            }
        }

        public async Task<FileThumbnailResult> GetThumbnailAsync(
            string rootId,
            string relativePath,
            int maxDimension = 256,
            CancellationToken cancellationToken = default)
        {
            var baseRoot = _resolveAuthorizedRoot(rootId);
            if (baseRoot == null)
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "INVALID_ROOT",
                    ErrorMessage = "Raiz inválida ou não autorizada."
                };
            }

            if (string.IsNullOrWhiteSpace(relativePath))
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "INVALID_PATH_PATTERN",
                    ErrorMessage = "Caminho da imagem é obrigatório."
                };
            }

            var subValidation = TransferPathPolicy.ValidateSubPath(relativePath);
            if (!subValidation.IsValid || string.IsNullOrEmpty(subValidation.NormalizedSubPath))
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = string.IsNullOrEmpty(subValidation.ErrorCode) ? "INVALID_PATH_PATTERN" : subValidation.ErrorCode,
                    ErrorMessage = string.IsNullOrEmpty(subValidation.ErrorMessage) ? "Caminho inválido." : subValidation.ErrorMessage
                };
            }

            string cleanName = Path.GetFileName(subValidation.NormalizedSubPath);
            string ext = Path.GetExtension(cleanName);
            if (TransferPathPolicy.BlockedExtensions.Contains(ext))
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "BLOCKED_EXTENSION",
                    ErrorMessage = $"A extensão '{ext}' não é permitida."
                };
            }

            if (!TransferPathPolicy.IsThumbnailSupportedExtension(ext))
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "UNSUPPORTED_IMAGE_FORMAT",
                    ErrorMessage = $"Formato '{ext}' não suporta geração de miniatura."
                };
            }

            string targetPath = Path.GetFullPath(
                Path.Combine(baseRoot, subValidation.NormalizedSubPath.Replace('/', Path.DirectorySeparatorChar)));

            if (!TransferPathPolicy.IsPathWithinDirectory(targetPath, baseRoot))
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "Tentativa de acesso fora da raiz autorizada."
                };
            }

            if (TransferPathPolicy.HasReparsePointInPath(baseRoot, Path.GetDirectoryName(targetPath) ?? baseRoot))
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Links simbólicos e reparse points não são autorizados."
                };
            }

            var fi = new FileInfo(targetPath);
            if (!fi.Exists)
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "FILE_NOT_FOUND",
                    ErrorMessage = $"O arquivo '{cleanName}' não foi encontrado."
                };
            }

            if ((fi.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Links simbólicos e reparse points não são autorizados."
                };
            }

            if (fi.Length == 0 || fi.Length > MaxThumbnailSourceBytes)
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = fi.Length == 0 ? "INVALID_IMAGE" : "FILE_TOO_LARGE",
                    ErrorMessage = fi.Length == 0
                        ? "Arquivo de imagem vazio."
                        : "Arquivo excede o limite de 50 MiB para geração de miniatura."
                };
            }

            int clampedDimension = Math.Clamp(maxDimension, MinThumbnailDimension, MaxThumbnailDimension);
            string cacheKey = $"{targetPath}|{fi.LastWriteTimeUtc.Ticks}|{fi.Length}|{clampedDimension}";

            if (TryGetCachedThumbnail(cacheKey, out var cached) && cached != null)
            {
                return new FileThumbnailResult
                {
                    Success = true,
                    Bytes = cached.Bytes,
                    ContentType = cached.ContentType,
                    ETag = cached.ETag,
                    FromCache = true
                };
            }

            byte[] sourceBytes;
            try
            {
                sourceBytes = await File.ReadAllBytesAsync(targetPath, cancellationToken).ConfigureAwait(false);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "READ_FAILED",
                    ErrorMessage = $"Não foi possível ler a imagem: {ex.Message}"
                };
            }

            if (!HasSupportedImageSignature(sourceBytes))
            {
                return new FileThumbnailResult
                {
                    Success = false,
                    ErrorCode = "INVALID_IMAGE",
                    ErrorMessage = "Arquivo não contém cabeçalho de imagem válido."
                };
            }

            string sourceMime = TransferPathPolicy.GetMimeType(cleanName);
            byte[] thumbBytes;
            string thumbMime;
            if (OperatingSystem.IsWindows())
            {
                (_, thumbBytes, thumbMime) = await Task.Run(
                    () => GenerateThumbnailWindows(sourceBytes, sourceMime, clampedDimension),
                    cancellationToken).ConfigureAwait(false);
            }
            else
            {
                thumbBytes = sourceBytes;
                thumbMime = sourceMime;
            }

            string etag = $"\"{Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(cacheKey)))[..16]}\"";
            StoreCachedThumbnail(cacheKey, new ThumbnailCacheEntry(thumbBytes, thumbMime, etag));

            return new FileThumbnailResult
            {
                Success = true,
                Bytes = thumbBytes,
                ContentType = thumbMime,
                ETag = etag,
                FromCache = false
            };
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        private static (bool Resized, byte[] Bytes, string MimeType) GenerateThumbnailWindows(
            byte[] sourceBytes,
            string sourceMime,
            int maxDimension) =>
            ClipboardImageCodec.TryGenerateThumbnail(sourceBytes, sourceMime, maxDimension);

        private bool TryGetCachedThumbnail(string key, out ThumbnailCacheEntry? entry)
        {
            lock (_thumbnailCacheLock)
            {
                if (_thumbnailCache.TryGetValue(key, out var node))
                {
                    _thumbnailCacheLru.Remove(node);
                    _thumbnailCacheLru.AddFirst(node);
                    entry = node.Value.Value;
                    return true;
                }
            }

            entry = null;
            return false;
        }

        private void StoreCachedThumbnail(string key, ThumbnailCacheEntry entry)
        {
            if (entry.Bytes.Length > MaxThumbnailCacheBytes / 4)
            {
                return;
            }

            lock (_thumbnailCacheLock)
            {
                if (_thumbnailCache.TryGetValue(key, out var existing))
                {
                    _thumbnailCacheTotalBytes -= existing.Value.Value.Bytes.Length;
                    _thumbnailCacheLru.Remove(existing);
                    _thumbnailCache.Remove(key);
                }

                var node = new LinkedListNode<(string Key, ThumbnailCacheEntry Value)>((key, entry));
                _thumbnailCacheLru.AddFirst(node);
                _thumbnailCache[key] = node;
                _thumbnailCacheTotalBytes += entry.Bytes.Length;

                while ((_thumbnailCache.Count > MaxThumbnailCacheEntries || _thumbnailCacheTotalBytes > MaxThumbnailCacheBytes) &&
                       _thumbnailCacheLru.Last != null)
                {
                    var oldest = _thumbnailCacheLru.Last;
                    _thumbnailCacheLru.RemoveLast();
                    _thumbnailCache.Remove(oldest.Value.Key);
                    _thumbnailCacheTotalBytes -= oldest.Value.Value.Bytes.Length;
                }
            }
        }

        private static bool HasSupportedImageSignature(ReadOnlySpan<byte> data)
        {
            // PNG: 89 50 4E 47 0D 0A 1A 0A
            if (data.Length >= 8 &&
                data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47 &&
                data[4] == 0x0D && data[5] == 0x0A && data[6] == 0x1A && data[7] == 0x0A)
            {
                return true;
            }

            // JPEG: FF D8 FF
            if (data.Length >= 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF)
            {
                return true;
            }

            // GIF: GIF87a / GIF89a
            if (data.Length >= 6 &&
                data[0] == (byte)'G' && data[1] == (byte)'I' && data[2] == (byte)'F' &&
                data[3] == (byte)'8' && (data[4] == (byte)'7' || data[4] == (byte)'9') &&
                data[5] == (byte)'a')
            {
                return true;
            }

            // WebP: RIFF....WEBP
            if (data.Length >= 12 &&
                data[0] == (byte)'R' && data[1] == (byte)'I' && data[2] == (byte)'F' && data[3] == (byte)'F' &&
                data[8] == (byte)'W' && data[9] == (byte)'E' && data[10] == (byte)'B' && data[11] == (byte)'P')
            {
                return true;
            }

            return false;
        }

        public const int MaxArchiveFiles = 1000;
        public const long MaxArchiveUncompressedBytes = 2L * 1024 * 1024 * 1024; // 2 GiB
        public const int MaxArchiveDepth = 16;

        public ArchiveDownloadPlanResult PrepareArchiveDownload(
            string rootId,
            IReadOnlyList<string> relativePaths,
            string requestingDeviceId)
        {
            var baseRoot = _resolveAuthorizedRoot(rootId);
            if (baseRoot == null)
            {
                return new ArchiveDownloadPlanResult(
                    false,
                    string.Empty,
                    Array.Empty<ArchivePlanEntry>(),
                    ErrorCode: "INVALID_ROOT",
                    ErrorMessage: "Raiz de download inválida ou não autorizada.");
            }

            if (relativePaths == null || relativePaths.Count == 0)
            {
                return new ArchiveDownloadPlanResult(
                    false,
                    string.Empty,
                    Array.Empty<ArchivePlanEntry>(),
                    ErrorCode: "EMPTY_SELECTION",
                    ErrorMessage: "Nenhum caminho selecionado para compactar.");
            }

            var entries = new List<ArchivePlanEntry>();
            var seenEntryNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            int skippedSymlinks = 0;
            int skippedBlocked = 0;
            long totalBytes = 0;

            foreach (var raw in relativePaths)
            {
                if (string.IsNullOrWhiteSpace(raw)) continue;
                var validation = TransferPathPolicy.ValidateSubPath(raw);
                if (!validation.IsValid || string.IsNullOrEmpty(validation.NormalizedSubPath))
                {
                    return new ArchiveDownloadPlanResult(
                        false,
                        string.Empty,
                        Array.Empty<ArchivePlanEntry>(),
                        ErrorCode: validation.ErrorCode,
                        ErrorMessage: validation.ErrorMessage);
                }

                string fullTarget = Path.GetFullPath(
                    Path.Combine(baseRoot, validation.NormalizedSubPath.Replace('/', Path.DirectorySeparatorChar)));

                if (!TransferPathPolicy.IsPathWithinDirectory(fullTarget, baseRoot))
                {
                    return new ArchiveDownloadPlanResult(
                        false,
                        string.Empty,
                        Array.Empty<ArchivePlanEntry>(),
                        ErrorCode: "PATH_TRAVERSAL",
                        ErrorMessage: "Caminho fora da raiz autorizada.");
                }

                if (Directory.Exists(fullTarget))
                {
                    if (TransferPathPolicy.HasReparsePointInPath(baseRoot, fullTarget))
                    {
                        skippedSymlinks++;
                        continue;
                    }

                    string? limitError = CollectDirectoryEntries(
                        baseRoot,
                        fullTarget,
                        validation.NormalizedSubPath,
                        depth: 0,
                        entries,
                        seenEntryNames,
                        ref skippedSymlinks,
                        ref skippedBlocked,
                        ref totalBytes);
                    if (limitError != null)
                    {
                        return new ArchiveDownloadPlanResult(
                            false,
                            string.Empty,
                            Array.Empty<ArchivePlanEntry>(),
                            SkippedSymlinks: skippedSymlinks,
                            SkippedBlocked: skippedBlocked,
                            TotalUncompressedBytes: totalBytes,
                            ErrorCode: "ARCHIVE_LIMIT_EXCEEDED",
                            ErrorMessage: limitError);
                    }
                }
                else if (File.Exists(fullTarget))
                {
                    var fi = new FileInfo(fullTarget);
                    if ((fi.Attributes & FileAttributes.ReparsePoint) != 0 ||
                        TransferPathPolicy.HasReparsePointInPath(baseRoot, fi.DirectoryName ?? baseRoot))
                    {
                        skippedSymlinks++;
                        continue;
                    }

                    if (fi.Name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase) ||
                        TransferPathPolicy.BlockedExtensions.Contains(fi.Extension))
                    {
                        skippedBlocked++;
                        continue;
                    }

                    if (entries.Count >= MaxArchiveFiles)
                    {
                        return new ArchiveDownloadPlanResult(
                            false,
                            string.Empty,
                            Array.Empty<ArchivePlanEntry>(),
                            ErrorCode: "ARCHIVE_LIMIT_EXCEEDED",
                            ErrorMessage: $"Limite máximo de {MaxArchiveFiles} arquivos no ZIP excedido.");
                    }

                    if (totalBytes + fi.Length > MaxArchiveUncompressedBytes)
                    {
                        return new ArchiveDownloadPlanResult(
                            false,
                            string.Empty,
                            Array.Empty<ArchivePlanEntry>(),
                            ErrorCode: "ARCHIVE_LIMIT_EXCEEDED",
                            ErrorMessage: "Tamanho máximo total de 2 GiB para download em ZIP excedido.");
                    }

                    string entryName = validation.NormalizedSubPath;
                    if (seenEntryNames.Add(entryName))
                    {
                        entries.Add(new ArchivePlanEntry(fi.FullName, entryName, fi.Length));
                        totalBytes += fi.Length;
                    }
                }
                else
                {
                    return new ArchiveDownloadPlanResult(
                        false,
                        string.Empty,
                        Array.Empty<ArchivePlanEntry>(),
                        ErrorCode: "ITEM_NOT_FOUND",
                        ErrorMessage: $"Item não encontrado: {validation.NormalizedSubPath}");
                }
            }

            if (entries.Count == 0)
            {
                return new ArchiveDownloadPlanResult(
                    false,
                    string.Empty,
                    Array.Empty<ArchivePlanEntry>(),
                    SkippedSymlinks: skippedSymlinks,
                    SkippedBlocked: skippedBlocked,
                    ErrorCode: "EMPTY_ARCHIVE",
                    ErrorMessage: "Nenhum arquivo elegível encontrado para compactar.");
            }

            string archiveName = relativePaths.Count == 1
                ? $"{SanitizeArchiveName(Path.GetFileName(relativePaths[0].Trim().TrimEnd('/', '\\')))}.zip"
                : $"command-archive-{DateTime.UtcNow:yyyyMMdd-HHmmss}.zip";

            var job = _jobHistoryService.GetOrCreateJob(Guid.NewGuid().ToString("N"), "transfer.download_archive", archiveName, requestingDeviceId, out _);
            _jobHistoryService.UpdateJob(job.Id, "succeeded");

            return new ArchiveDownloadPlanResult(
                true,
                archiveName,
                entries,
                SkippedSymlinks: skippedSymlinks,
                SkippedBlocked: skippedBlocked,
                TotalUncompressedBytes: totalBytes);
        }

        public async Task WriteArchiveAsync(
            ArchiveDownloadPlanResult plan,
            Stream outputStream,
            CancellationToken cancellationToken = default)
        {
            using var archive = new ZipArchive(outputStream, ZipArchiveMode.Create, leaveOpen: true);
            foreach (var entry in plan.Entries)
            {
                cancellationToken.ThrowIfCancellationRequested();
                var zipEntry = archive.CreateEntry(entry.EntryName, CompressionLevel.Fastest);
                await using var entryStream = zipEntry.Open();
                await using var fs = new FileStream(
                    entry.FullPath,
                    FileMode.Open,
                    FileAccess.Read,
                    FileShare.Read,
                    bufferSize: 64 * 1024,
                    useAsync: true);
                await fs.CopyToAsync(entryStream, 64 * 1024, cancellationToken).ConfigureAwait(false);
            }
        }

        private static string? CollectDirectoryEntries(
            string baseRoot,
            string currentDir,
            string relativePrefix,
            int depth,
            List<ArchivePlanEntry> entries,
            HashSet<string> seenEntryNames,
            ref int skippedSymlinks,
            ref int skippedBlocked,
            ref long totalBytes)
        {
            if (depth > MaxArchiveDepth)
            {
                return null;
            }

            var dirInfo = new DirectoryInfo(currentDir);
            foreach (var fi in dirInfo.EnumerateFiles())
            {
                if ((fi.Attributes & FileAttributes.ReparsePoint) != 0)
                {
                    skippedSymlinks++;
                    continue;
                }
                if (fi.Name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase) ||
                    TransferPathPolicy.BlockedExtensions.Contains(fi.Extension))
                {
                    skippedBlocked++;
                    continue;
                }

                if (entries.Count >= MaxArchiveFiles)
                {
                    return $"Limite máximo de {MaxArchiveFiles} arquivos no ZIP excedido.";
                }
                if (totalBytes + fi.Length > MaxArchiveUncompressedBytes)
                {
                    return "Tamanho máximo total de 2 GiB para download em ZIP excedido.";
                }

                string entryName = $"{relativePrefix}/{fi.Name}";
                if (seenEntryNames.Add(entryName))
                {
                    entries.Add(new ArchivePlanEntry(fi.FullName, entryName, fi.Length));
                    totalBytes += fi.Length;
                }
            }

            foreach (var subDir in dirInfo.EnumerateDirectories())
            {
                if ((subDir.Attributes & FileAttributes.ReparsePoint) != 0)
                {
                    skippedSymlinks++;
                    continue;
                }
                if (!TransferPathPolicy.IsPathWithinDirectory(subDir.FullName, baseRoot))
                {
                    skippedSymlinks++;
                    continue;
                }

                string? error = CollectDirectoryEntries(
                    baseRoot,
                    subDir.FullName,
                    $"{relativePrefix}/{subDir.Name}",
                    depth + 1,
                    entries,
                    seenEntryNames,
                    ref skippedSymlinks,
                    ref skippedBlocked,
                    ref totalBytes);
                if (error != null)
                {
                    return error;
                }
            }

            return null;
        }

        private static string SanitizeArchiveName(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "archive";
            var clean = new string(raw.Where(c => char.IsLetterOrDigit(c) || c == '-' || c == '_' || c == '.').ToArray());
            return string.IsNullOrWhiteSpace(clean) ? "archive" : clean;
        }
    }
}
