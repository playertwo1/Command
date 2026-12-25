using System;
using System.Collections.Generic;

namespace Command.Models
{
    public static class ClipboardLimits
    {
        public const int MaxUtf8Bytes = 64 * 1024;
        public const int MaxImageBytes = 10 * 1024 * 1024;
        public const int MaxHistoryEntries = 20;
        public const long MaxHistoryImageBytes = 50L * 1024 * 1024;
        public const int MinThumbnailMaxDimension = 64;
        public const int MaxThumbnailMaxDimension = 512;

        public static readonly IReadOnlyList<string> AllowedImageMimeTypes = new[]
        {
            "image/png",
            "image/jpeg",
            "image/webp",
        };
    }

    public static class ClipboardKinds
    {
        public const string Text = "text";
        public const string Image = "image";
    }

    public sealed record ClipboardReadResponse(
        bool HasText,
        string? Text,
        int ByteLength);

    public sealed record ClipboardWriteRequest(
        string? Text,
        bool OpenUrl = false);

    public sealed record ClipboardWriteResponse(
        bool Success,
        int ByteLength,
        bool OpenedUrl);

    public sealed record ClipboardImageWriteResponse(
        bool Success,
        string EntryId,
        string MimeType,
        int Width,
        int Height,
        int ByteLength,
        string ContentHash);

    public sealed record ClipboardHistoryEntryDto(
        string Id,
        string Kind,
        string? TextPreview,
        string? Text,
        string? MimeType,
        int? Width,
        int? Height,
        int ByteLength,
        string ContentHash,
        DateTimeOffset TimestampUtc);

    public sealed record ClipboardHistoryResponse(
        IReadOnlyList<ClipboardHistoryEntryDto> Entries,
        int MaxEntries,
        long TotalImageBytes,
        long MaxImageBytes);

    public sealed record ClipboardHistoryRestoreResponse(
        bool Success,
        string Id,
        string Kind,
        int ByteLength);

    public sealed record ClipboardUpdatePayload(
        string Text,
        int ByteLength,
        string ContentHash,
        DateTimeOffset TimestampUtc,
        string Kind = ClipboardKinds.Text,
        string? EntryId = null,
        string? MimeType = null,
        int? Width = null,
        int? Height = null);
}
