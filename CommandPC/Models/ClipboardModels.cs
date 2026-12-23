namespace Command.Models
{
    public static class ClipboardLimits
    {
        public const int MaxUtf8Bytes = 64 * 1024;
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

    public sealed record ClipboardUpdatePayload(
        string Text,
        int ByteLength,
        string ContentHash,
        DateTimeOffset TimestampUtc);
}
