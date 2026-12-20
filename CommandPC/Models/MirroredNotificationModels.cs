using System;

namespace Command.Models
{
    /// <summary>
    /// Payload enviado pelo app Android para espelhar uma notificação no Windows.
    /// Nunca deve ter o corpo (Title/Text) persistido em disco ou gravado em logs.
    /// </summary>
    public sealed class MirroredNotificationRequest
    {
        public string NotificationKey { get; set; } = string.Empty;
        public string PackageName { get; set; } = string.Empty;
        public string AppLabel { get; set; } = string.Empty;
        public string Title { get; set; } = string.Empty;
        public string Text { get; set; } = string.Empty;
        public DateTimeOffset Timestamp { get; set; }
    }

    public enum MirroredNotificationStatus
    {
        Displayed,
        Paused,
        Duplicate,
        Stale,
        RateLimited,
        Invalid,
    }

    public sealed record MirroredNotificationResult(
        bool Accepted,
        bool Displayed,
        MirroredNotificationStatus Status,
        string? Reason = null);

    public sealed record MirroredNotificationDisplay(
        string AppLabel,
        string Title,
        string Text);

    public sealed record NotificationMirrorStateDto(bool IsPaused);
}
