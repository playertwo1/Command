using System;

namespace Command.Models
{
    /// <summary>
    /// Snapshot of the phone's currently active media session reported over SignalR.
    /// </summary>
    public sealed record PhoneMediaStateDto(
        string? DeviceId,
        string? AppName,
        string? PackageName,
        string? Title,
        string? Artist,
        string? Album,
        bool Playing,
        long PositionMs = 0,
        long DurationMs = 0,
        DateTimeOffset? UpdatedAtUtc = null);

    public sealed record PhoneMediaCommandRequest(string Command, string? DeviceId = null);

    public sealed record PhoneMediaCommandResult(bool Dispatched, string? Error = null, string? DeviceId = null);
}
