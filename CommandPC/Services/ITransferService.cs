using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services
{
    public interface ITransferService
    {
        Task<ChunkUploadResult> StreamUploadAsync(System.Guid id, string owner, TransferService.UploadMetadata? metadata,
            long? offset, long? contentLength, Stream? body, bool cancel, System.Threading.CancellationToken cancellation);
        Task<ChunkUploadResult> FinalizeStreamUploadAsync(System.Guid id, string owner, string? sha256,
            System.Threading.CancellationToken cancellation);
        string InboundRootPath { get; }
        string OutboundRootPath { get; }

        Task<IEnumerable<TransferItemDto>> ListFilesAsync(
            string rootId,
            string requestingDeviceId,
            CancellationToken cancellationToken = default);

        Task<UploadTransferResult> UploadFileAsync(
            string rootId,
            string fileName,
            Stream contentStream,
            string? expectedSha256,
            string requestingDeviceId,
            string? requestId = null,
            string? conflictPolicy = null,
            string? subPath = null);

        Task<ChunkUploadResult> UploadChunkAsync(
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
            string? subPath = null);

        ResumableUploadStatusResult GetUploadStatus(string uploadId, string rootId, string fileName, string? subPath = null);

        int CleanOrphanedParts(TimeSpan? olderThan = null);

        Task<FileDownloadResult> GetFileForDownloadAsync(
            string rootId,
            string fileName,
            string requestingDeviceId,
            long? offset = null,
            long? length = null,
            CancellationToken cancellationToken = default);

        DirectoryBrowseResult BrowseDirectory(string rootId, string? subPath, string requestingDeviceId);

        FileManagementResult CreateDirectory(string rootId, string? parentSubPath, string folderName, string requestingDeviceId);

        FileManagementResult RenameItem(string rootId, string relativePath, string newName, string requestingDeviceId);

        FileManagementResult DeleteItem(string rootId, string relativePath, string requestingDeviceId);

        Task<PushTokenRegistrationResult> RegisterPushedFileAsync(
            string localFilePath,
            CancellationToken cancellationToken = default);

        Task<PushTokenRegistrationResult> RegisterPushedFileFromRootAsync(
            string rootId,
            string relativePath,
            CancellationToken cancellationToken = default);

        Task<FileDownloadResult> ConsumePushedFileAsync(
            string token,
            string requestingDeviceId,
            CancellationToken cancellationToken = default);

        int RevokePushedTokens(IEnumerable<string> tokens);

        ArchiveDownloadPlanResult PrepareArchiveDownload(
            string rootId,
            IReadOnlyList<string> relativePaths,
            string requestingDeviceId);

        Task WriteArchiveAsync(
            ArchiveDownloadPlanResult plan,
            Stream outputStream,
            CancellationToken cancellationToken = default);

        BatchDeleteResult DeleteBatch(
            string rootId,
            IReadOnlyList<string> relativePaths,
            string requestingDeviceId);

        FileOpenResult OpenFileOnPc(
            string rootId,
            string relativePath,
            string requestingDeviceId);

        Task<FileThumbnailResult> GetThumbnailAsync(
            string rootId,
            string relativePath,
            int maxDimension = 256,
            CancellationToken cancellationToken = default);

        BatchTransferResult CopyBatch(
            string destinationRootId,
            string? sourceRootId,
            IReadOnlyList<string> relativePaths,
            string? destinationSubPath,
            string? conflictPolicy,
            string requestingDeviceId);

        BatchTransferResult MoveBatch(
            string destinationRootId,
            string? sourceRootId,
            IReadOnlyList<string> relativePaths,
            string? destinationSubPath,
            string? conflictPolicy,
            string requestingDeviceId);
    }

    public sealed record ArchivePlanEntry(string FullPath, string EntryName, long SizeBytes);

    public sealed record ArchiveDownloadPlanResult(
        bool Success,
        string ArchiveFileName,
        IReadOnlyList<ArchivePlanEntry> Entries,
        int SkippedSymlinks = 0,
        int SkippedBlocked = 0,
        long TotalUncompressedBytes = 0,
        string? ErrorCode = null,
        string? ErrorMessage = null);

    public sealed record BatchDeleteItemResult(
        string Path,
        bool Success,
        string? ErrorCode = null,
        string? ErrorMessage = null);

    public sealed record BatchDeleteResult(
        int Total,
        int Deleted,
        int Failed,
        IReadOnlyList<BatchDeleteItemResult> Results);
}
