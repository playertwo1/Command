using System;
using System.Collections.Generic;
using System.IO;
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

        IEnumerable<TransferItemDto> ListFiles(string rootId, string requestingDeviceId);

        Task<UploadTransferResult> UploadFileAsync(
            string rootId,
            string fileName,
            Stream contentStream,
            string? expectedSha256,
            string requestingDeviceId,
            string? requestId = null,
            string? conflictPolicy = null);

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
            string? conflictPolicy = null);

        ResumableUploadStatusResult GetUploadStatus(string uploadId, string rootId, string fileName);

        int CleanOrphanedParts(TimeSpan? olderThan = null);

        FileDownloadResult GetFileForDownload(
            string rootId,
            string fileName,
            string requestingDeviceId,
            long? offset = null,
            long? length = null);

        DirectoryBrowseResult BrowseDirectory(string rootId, string? subPath, string requestingDeviceId);
    }
}
