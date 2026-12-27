using System;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services
{
    public sealed record ClipboardReadResult(
        bool HasText,
        string? Text,
        int ByteLength,
        bool TooLarge);

    public sealed record ClipboardImageReadResult(
        bool HasImage,
        byte[]? ImageBytes,
        string? MimeType,
        int Width,
        int Height,
        int ByteLength,
        bool TooLarge,
        string? ContentHash = null)
    {
        public static ClipboardImageReadResult Empty { get; } =
            new(false, null, null, 0, 0, 0, false, null);
    }

    public sealed record ClipboardImageWriteResult(
        string EntryId,
        string MimeType,
        int Width,
        int Height,
        int ByteLength,
        string ContentHash);

    public sealed record ClipboardHistoryImageResult(
        bool Found,
        byte[]? ImageBytes,
        string? MimeType,
        string? ContentHash);

    public sealed record ClipboardHistoryRestoreResult(
        bool Found,
        string? Id,
        string? Kind,
        int ByteLength);

    public sealed class ClipboardPayloadTooLargeException : InvalidOperationException
    {
        public int MaxBytes { get; }
        public int ByteLength { get; }

        public ClipboardPayloadTooLargeException(string message, int maxBytes, int byteLength)
            : base(message)
        {
            MaxBytes = maxBytes;
            ByteLength = byteLength;
        }
    }

    public interface IClipboardService
    {
        event Action<ClipboardUpdatePayload>? ClipboardChanged;
        Func<bool>? ShouldProcessLiveUpdates { get; set; }
        bool StartListening();
        void StopListening();
        ClipboardReadResult ReadText();
        Task<ClipboardReadResult> ReadTextAsync(CancellationToken cancellationToken = default);
        int WriteText(string text);
        Task<int> WriteTextAsync(string text, CancellationToken cancellationToken = default);
        Task<ClipboardImageReadResult> ReadImageAsync(CancellationToken cancellationToken = default);
        Task<ClipboardImageWriteResult> WriteImageAsync(
            byte[] imageBytes,
            string mimeType,
            CancellationToken cancellationToken = default);
        ClipboardHistoryResponse GetHistory();
        ClipboardHistoryImageResult GetHistoryImage(string entryId, int? maxDimension = null);
        Task<ClipboardHistoryRestoreResult> RestoreHistoryEntryAsync(
            string entryId,
            CancellationToken cancellationToken = default);
        int ClearHistory();
        bool TryValidateWebUrl(string? text, out Uri? uri);
        void OpenUrl(Uri uri);
    }
}
