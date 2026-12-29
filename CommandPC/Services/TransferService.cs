using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Command.Services.Transfers;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public partial class TransferService : ITransferService
    {
        public const long MaxFileSizeBytes = 100 * 1024 * 1024; // 100 MiB
        public const int StreamingBlockSize = StreamingUploadSessionManager.StreamingBlockSize;
        internal const int DefaultMaxHashCacheEntries = FileHashCache.DefaultMaxEntries;

        /// <summary>
        /// Metadados da sessão. Com <c>LateDigest</c> o SHA-256 não é enviado na preparação: o cliente o entrega
        /// em <c>POST upload/session/finalize</c> depois do último bloco e o PC só publica após conferir o
        /// digest do temporário. Sem <c>LateDigest</c> vale o contrato anterior (SHA-256 obrigatório na preparação).
        /// </summary>
        public sealed record UploadMetadata(string RootId, string FileName, long TotalSize, string? Sha256,
            string? ConflictPolicy = null, long ConfirmedOffset = 0, bool LateDigest = false, string? SubPath = null);

        private readonly string _inboundRoot;
        private readonly string _outboundRoot;
        private readonly IDestinationFolderStore? _destinations;
        private readonly IJobHistoryService _jobHistoryService;
        private readonly ILogger<TransferService> _logger;

        private readonly FileHashCache _hashCache;
        private readonly StreamingUploadSessionManager _streamingSessions;
        private readonly DirectoryBrowser _directoryBrowser;
        private readonly LegacyChunkUploadHandler _legacyChunkUploads;
        private readonly OutboundFileHandler _outboundFiles;
        private readonly SingleShotUploadHandler _singleShotUploads;
        private readonly FileManagementHandler _fileManagement;

        public TransferService(
            IJobHistoryService jobHistoryService,
            ILogger<TransferService> logger,
            string? customInboundRoot = null,
            string? customOutboundRoot = null,
            IDestinationFolderStore? destinations = null)
        {
            _destinations = destinations;
            _jobHistoryService = jobHistoryService;
            _logger = logger;

            string baseDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Command",
                "transfers");

            _inboundRoot = Path.GetFullPath(customInboundRoot ?? Path.Combine(baseDir, "inbound"));
            _outboundRoot = Path.GetFullPath(customOutboundRoot ?? Path.Combine(baseDir, "outbound"));

            string sessionDirectory = Path.Combine(_outboundRoot, "..", "upload-sessions");

            _hashCache = new FileHashCache();
            _streamingSessions = new StreamingUploadSessionManager(sessionDirectory, _jobHistoryService, ResolveUploadRoot);
            _directoryBrowser = new DirectoryBrowser(rootId => ResolveAuthorizedRoot(rootId));
            _legacyChunkUploads = new LegacyChunkUploadHandler(ResolveUploadRoot, _jobHistoryService, _logger);
            _outboundFiles = new OutboundFileHandler(_outboundRoot, rootId => ResolveAuthorizedRoot(rootId), _hashCache, _jobHistoryService);
            _singleShotUploads = new SingleShotUploadHandler(ResolveUploadRoot, _jobHistoryService, _logger);
            _fileManagement = new FileManagementHandler(
                ResolveUploadRoot,
                _jobHistoryService,
                _logger,
                resolveAuthorizedRoot: rootId => ResolveAuthorizedRoot(rootId));

            TransferPathPolicy.EnsureDirectoryExists(_inboundRoot);
            TransferPathPolicy.EnsureDirectoryExists(_outboundRoot);
            _streamingSessions.HydrateSessionIndex();
            CleanOrphanedParts();
        }

        public string InboundRootPath => _inboundRoot;
        public string OutboundRootPath => _outboundRoot;

        internal int MaxHashCacheEntries
        {
            get => _hashCache.MaxEntries;
            set => _hashCache.MaxEntries = value;
        }

        internal Func<string, CancellationToken, Task<string>>? HashComputerOverride
        {
            get => _hashCache.HashComputerOverride;
            set => _hashCache.HashComputerOverride = value;
        }

        internal long HashComputeCount => _hashCache.ComputeCount;
        internal int HashCacheCount => _hashCache.Count;

        internal TimeSpan ExpirationCheckInterval
        {
            get => _streamingSessions.ExpirationCheckInterval;
            set => _streamingSessions.ExpirationCheckInterval = value;
        }

        internal int ActiveSessionLockCount => _streamingSessions.ActiveSessionLockCount;
        internal int SessionReadCount => _streamingSessions.SessionReadCount;

        internal Func<string, bool>? OpenFileLauncherOverride
        {
            get => _outboundFiles.OpenFileLauncherOverride;
            set => _outboundFiles.OpenFileLauncherOverride = value;
        }

        internal Action<string, string>? MoveDirectoryOverride
        {
            get => _fileManagement.MoveDirectoryOverride;
            set => _fileManagement.MoveDirectoryOverride = value;
        }

        internal static Task<string> ComputeFileSha256Async(string filePath, CancellationToken cancellationToken = default) =>
            FileHashCache.ComputeFileSha256Async(filePath, cancellationToken);

        internal Task<string> GetOrComputeFileSha256Async(FileInfo fileInfo, CancellationToken cancellationToken) =>
            _hashCache.GetOrComputeAsync(fileInfo, cancellationToken);

        internal static string GetMimeType(string fileName) =>
            TransferPathPolicy.GetMimeType(fileName);

        public Task<IEnumerable<TransferItemDto>> ListFilesAsync(
            string rootId,
            string requestingDeviceId,
            CancellationToken cancellationToken = default) =>
            _outboundFiles.ListFilesAsync(rootId, cancellationToken);

        public Task<UploadTransferResult> UploadFileAsync(
            string rootId,
            string fileName,
            Stream contentStream,
            string? expectedSha256,
            string requestingDeviceId,
            string? requestId = null,
            string? conflictPolicy = null,
            string? subPath = null) =>
            _singleShotUploads.UploadFileAsync(
                rootId,
                fileName,
                contentStream,
                expectedSha256,
                requestingDeviceId,
                requestId,
                conflictPolicy,
                subPath);

        public Task<FileDownloadResult> GetFileForDownloadAsync(
            string rootId,
            string fileName,
            string requestingDeviceId,
            long? offset = null,
            long? length = null,
            CancellationToken cancellationToken = default) =>
            _outboundFiles.GetFileForDownloadAsync(
                rootId,
                fileName,
                requestingDeviceId,
                offset,
                length,
                cancellationToken);

        public DirectoryBrowseResult BrowseDirectory(string rootId, string? subPath, string requestingDeviceId) =>
            _directoryBrowser.Browse(rootId, subPath);

        public FileManagementResult CreateDirectory(string rootId, string? parentSubPath, string folderName, string requestingDeviceId) =>
            _fileManagement.CreateDirectory(rootId, parentSubPath, folderName, requestingDeviceId);

        public FileManagementResult RenameItem(string rootId, string relativePath, string newName, string requestingDeviceId) =>
            _fileManagement.RenameItem(rootId, relativePath, newName, requestingDeviceId);

        public FileManagementResult DeleteItem(string rootId, string relativePath, string requestingDeviceId) =>
            _fileManagement.DeleteItem(rootId, relativePath, requestingDeviceId);

        public FileOpenResult OpenFileOnPc(string rootId, string relativePath, string requestingDeviceId) =>
            _outboundFiles.OpenFileOnPc(rootId, relativePath, requestingDeviceId);

        public Task<FileThumbnailResult> GetThumbnailAsync(
            string rootId,
            string relativePath,
            int maxDimension = 256,
            CancellationToken cancellationToken = default) =>
            _outboundFiles.GetThumbnailAsync(rootId, relativePath, maxDimension, cancellationToken);

        public BatchTransferResult CopyBatch(
            string destinationRootId,
            string? sourceRootId,
            IReadOnlyList<string> relativePaths,
            string? destinationSubPath,
            string? conflictPolicy,
            string requestingDeviceId) =>
            _fileManagement.CopyBatch(
                destinationRootId,
                sourceRootId,
                relativePaths,
                destinationSubPath,
                conflictPolicy,
                requestingDeviceId);

        public BatchTransferResult MoveBatch(
            string destinationRootId,
            string? sourceRootId,
            IReadOnlyList<string> relativePaths,
            string? destinationSubPath,
            string? conflictPolicy,
            string requestingDeviceId) =>
            _fileManagement.MoveBatch(
                destinationRootId,
                sourceRootId,
                relativePaths,
                destinationSubPath,
                conflictPolicy,
                requestingDeviceId);

        public ArchiveDownloadPlanResult PrepareArchiveDownload(
            string rootId,
            IReadOnlyList<string> relativePaths,
            string requestingDeviceId) =>
            _outboundFiles.PrepareArchiveDownload(rootId, relativePaths, requestingDeviceId);

        public Task WriteArchiveAsync(
            ArchiveDownloadPlanResult plan,
            Stream outputStream,
            CancellationToken cancellationToken = default) =>
            _outboundFiles.WriteArchiveAsync(plan, outputStream, cancellationToken);

        public BatchDeleteResult DeleteBatch(
            string rootId,
            IReadOnlyList<string> relativePaths,
            string requestingDeviceId)
        {
            if (relativePaths == null || relativePaths.Count == 0)
            {
                return new BatchDeleteResult(0, 0, 0, Array.Empty<BatchDeleteItemResult>());
            }

            var results = new List<BatchDeleteItemResult>();
            var seen = new HashSet<string>(TransferPathPolicy.PathComparer);
            int deleted = 0;
            int failed = 0;

            foreach (var rawPath in relativePaths)
            {
                if (results.Count >= 200)
                {
                    break;
                }
                if (string.IsNullOrWhiteSpace(rawPath))
                {
                    continue;
                }
                var trimmed = rawPath.Trim();
                if (!seen.Add(trimmed))
                {
                    continue;
                }

                var outcome = _fileManagement.DeleteItem(rootId, trimmed, requestingDeviceId);
                if (outcome.Success)
                {
                    deleted++;
                    results.Add(new BatchDeleteItemResult(trimmed, true));
                }
                else
                {
                    failed++;
                    results.Add(new BatchDeleteItemResult(trimmed, false, outcome.ErrorCode, outcome.ErrorMessage));
                }
            }

            return new BatchDeleteResult(results.Count, deleted, failed, results);
        }

        public Task<ChunkUploadResult> UploadChunkAsync(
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
            string? subPath = null) =>
            _legacyChunkUploads.UploadChunkAsync(
                uploadId,
                rootId,
                fileName,
                offset,
                totalSize,
                isLastChunk,
                chunkStream,
                expectedSha256,
                requestingDeviceId,
                requestId,
                conflictPolicy,
                subPath);

        public ResumableUploadStatusResult GetUploadStatus(string uploadId, string rootId, string fileName, string? subPath = null) =>
            _legacyChunkUploads.GetUploadStatus(uploadId, rootId, fileName, subPath);

        public int CleanOrphanedParts(TimeSpan? olderThan = null) =>
            _streamingSessions.CleanOrphanedParts(olderThan);

        public Task<ChunkUploadResult> StreamUploadAsync(
            Guid id,
            string owner,
            UploadMetadata? metadata,
            long? offset,
            long? contentLength,
            Stream? body,
            bool cancel,
            CancellationToken cancellation) =>
            _streamingSessions.StreamUploadAsync(id, owner, metadata, offset, contentLength, body, cancel, cancellation);

        public Task<ChunkUploadResult> FinalizeStreamUploadAsync(
            Guid id,
            string owner,
            string? sha256,
            CancellationToken cancellation) =>
            _streamingSessions.FinalizeStreamUploadAsync(id, owner, sha256, cancellation);

        private string? ResolveAuthorizedRoot(string rootId, bool allowOutbound = true)
        {
            if (string.IsNullOrWhiteSpace(rootId)) return null;
            if (allowOutbound && string.Equals(rootId, "outbound", StringComparison.OrdinalIgnoreCase)) return _outboundRoot;
            if (string.Equals(rootId, "inbound", StringComparison.OrdinalIgnoreCase)) return _inboundRoot;
            var path = _destinations?.TryGetPath(rootId);
            return path != null && Directory.Exists(path) ? Path.GetFullPath(path) : null;
        }

        private string? ResolveUploadRoot(string rootId) => ResolveAuthorizedRoot(rootId, allowOutbound: false);
    }
}
