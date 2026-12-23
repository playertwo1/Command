using System;
using System.Collections.Generic;

namespace Command.Models
{
    public sealed class MirroredNotificationActionDto
    {
        public int Index { get; set; }
        public string Title { get; set; } = string.Empty;
        public bool HasRemoteInput { get; set; }
        public string? ReplyPlaceholder { get; set; }
    }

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
        public List<MirroredNotificationActionDto>? Actions { get; set; }
        public bool CanReply { get; set; }
        public string? ReplyPlaceholder { get; set; }
    }

    public sealed class MirroredNotificationDismissRequest
    {
        public string NotificationKey { get; set; } = string.Empty;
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
        string Text,
        string NotificationKey = "",
        string SourceDeviceId = "",
        IReadOnlyList<MirroredNotificationActionDto>? Actions = null,
        bool CanReply = false,
        string? ReplyPlaceholder = null);

    /// <summary>
    /// Evento enviado do PC de volta ao Android via SignalR quando o usuário interage
    /// com a notificação no Windows (resposta rápida, botão de ação ou dispensa manual).
    /// Nunca deve ter ReplyText persistido em disco ou gravado em logs.
    /// </summary>
    public sealed record NotificationActionFeedbackDto(
        string NotificationKey,
        string ActionType,
        int? ActionIndex = null,
        string? ReplyText = null);

    public sealed record NotificationMirrorStateDto(bool IsPaused);
}
