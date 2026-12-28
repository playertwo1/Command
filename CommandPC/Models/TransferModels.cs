using System;
using System.Collections.Generic;

namespace Command.Models
{
    public class TransferItemDto
    {
        public string Name { get; set; } = string.Empty;
        public long SizeBytes { get; set; }
        public string Sha256 { get; set; } = string.Empty;
        public DateTime ModifiedAtUtc { get; set; }
    }

    public class UploadTransferResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public TransferItemDto? Item { get; set; }
    }

    public class ChunkUploadResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public string UploadId { get; set; } = string.Empty;
        public string FileName { get; set; } = string.Empty;
        public long BytesReceived { get; set; }
        public bool IsComplete { get; set; }
        /// <summary>A sessão usa digest tardio (SHA-256 na finalização).</summary>
        public bool LateDigest { get; set; }
        /// <summary>Todos os bytes foram recebidos; falta a finalização com o digest.</summary>
        public bool AwaitingDigest { get; set; }
        public TransferItemDto? Item { get; set; }
    }

    public class ResumableUploadStatusResult
    {
        public bool Exists { get; set; }
        public string UploadId { get; set; } = string.Empty;
        public string FileName { get; set; } = string.Empty;
        public long BytesReceived { get; set; }
        public long TotalSize { get; set; }
        public bool IsComplete { get; set; }
    }

    public class FileDownloadResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public System.IO.Stream? Stream { get; set; }
        public string FileName { get; set; } = string.Empty;
        public string ContentType { get; set; } = "application/octet-stream";
        public long SizeBytes { get; set; }
        public string Sha256 { get; set; } = string.Empty;
        public long Offset { get; set; }
        public long ChunkLength { get; set; }
        public bool IsChunked { get; set; }
    }

    public class DirectoryItemDto
    {
        public string Name { get; set; } = string.Empty;
        public string RelativePath { get; set; } = string.Empty;
        public long SizeBytes { get; set; }
        public DateTime ModifiedAtUtc { get; set; }
        public string Extension { get; set; } = string.Empty;
        public bool IsDirectory { get; set; }
    }

    public class DirectoryBrowseResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public string RootId { get; set; } = string.Empty;
        public string CurrentPath { get; set; } = string.Empty;
        public List<DirectoryItemDto> Items { get; set; } = new();
    }

    public sealed record SharePushRequest(
        string? Kind = null,
        string? FilePath = null,
        string? Url = null,
        string? DeviceId = null,
        string? RootId = null,
        string? RelativePath = null);

    public sealed record SharePushBatchRequest(
        IReadOnlyList<string>? FilePaths = null,
        string? DeviceId = null);

    public sealed class SharePushFileItemDto
    {
        public string FileName { get; set; } = string.Empty;
        public long SizeBytes { get; set; }
        public string Sha256 { get; set; } = string.Empty;
        public string Token { get; set; } = string.Empty;
    }

    public sealed class SharePushPayloadDto
    {
        public string PushId { get; set; } = string.Empty;
        public string Kind { get; set; } = string.Empty;
        public string? FileName { get; set; }
        public long? SizeBytes { get; set; }
        public string? Sha256 { get; set; }
        public string? Token { get; set; }
        public string? Url { get; set; }
        public List<SharePushFileItemDto>? Files { get; set; }
        public string SenderHost { get; set; } = string.Empty;
        public DateTimeOffset ExpiresAtUtc { get; set; }
    }

    public sealed class PushTokenRegistrationResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public string Token { get; set; } = string.Empty;
        public string FileName { get; set; } = string.Empty;
        public long SizeBytes { get; set; }
        public string Sha256 { get; set; } = string.Empty;
        public DateTimeOffset ExpiresAtUtc { get; set; }
    }

    public sealed class SharePushCreateResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public SharePushPayloadDto? Payload { get; set; }
    }

    public sealed class SharePushBatchItemError
    {
        public string FilePath { get; set; } = string.Empty;
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
    }

    public sealed class SharePushBatchResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public SharePushPayloadDto? Payload { get; set; }
        public List<SharePushBatchItemError> Errors { get; set; } = new();
    }

    public sealed record CreateDirectoryRequest(string? SubPath, string Name);

    public sealed record RenameItemRequest(string RelativePath, string NewName);

    public sealed record DeleteItemRequest(string RelativePath);

    public sealed record OpenFileRequest(string RelativePath);

    public sealed class FileOpenResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public string? OpenedPath { get; set; }
        public string? FileName { get; set; }
    }

    public sealed class FileThumbnailResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public byte[]? Bytes { get; set; }
        public string ContentType { get; set; } = "image/png";
        public string? ETag { get; set; }
        public bool FromCache { get; set; }
    }

    public sealed class BatchCopyMoveRequest
    {
        public string? SourceRootId { get; set; }
        public List<string>? Paths { get; set; }
        public string? DestinationSubPath { get; set; }
        public string? ConflictPolicy { get; set; }
    }

    public sealed record BatchTransferItemResult(
        string SourcePath,
        string? DestinationPath,
        bool Success,
        string? ErrorCode = null,
        string? ErrorMessage = null);

    public sealed record BatchTransferResult(
        int Total,
        int Succeeded,
        int Failed,
        IReadOnlyList<BatchTransferItemResult> Results,
        string? ErrorCode = null,
        string? ErrorMessage = null);

    public sealed class FileManagementResult
    {
        public bool Success { get; set; }
        public string ErrorCode { get; set; } = string.Empty;
        public string ErrorMessage { get; set; } = string.Empty;
        public DirectoryItemDto? Item { get; set; }
        public string? DeletedPath { get; set; }
    }
}
