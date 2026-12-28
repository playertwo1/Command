using System;

namespace Command.Models
{
    public sealed record RemoteKeyboardEvent(
        string Type,
        string? Text = null,
        string? Key = null,
        bool Shift = false,
        bool Ctrl = false,
        bool Alt = false,
        DateTimeOffset? TimestampUtc = null);

    public sealed class RemoteKeyboardSendRequest
    {
        public string Type { get; set; } = "text";
        public string? Text { get; set; }
        public string? Key { get; set; }
        public bool Shift { get; set; }
        public bool Ctrl { get; set; }
        public bool Alt { get; set; }
    }

    public sealed record RemoteKeyboardStatusDto(
        bool Connected,
        int ActiveConnections,
        string? DeviceId,
        DateTimeOffset? LastActivityUtc);

    public sealed record RemoteKeyboardSendResultDto(
        bool Delivered,
        int Recipients,
        bool Connected,
        string? Error = null);
}
