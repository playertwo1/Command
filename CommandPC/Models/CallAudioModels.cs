using System;
using System.Collections.Generic;

namespace Command.Models
{
    public static class CallAudioStates
    {
        public const string Idle = "idle";
        public const string Ringing = "ringing";
        public const string Offhook = "offhook";

        public static string? Normalize(string? value)
        {
            if (string.IsNullOrWhiteSpace(value)) return null;
            return value.Trim().ToLowerInvariant() switch
            {
                Idle => Idle,
                Ringing => Ringing,
                Offhook or "talking" or "answered" => Offhook,
                _ => null,
            };
        }
    }

    public static class CallAudioTriggers
    {
        public const string Ringing = "ringing";
        public const string Answered = "answered";

        public static string Normalize(string? value)
        {
            if (string.IsNullOrWhiteSpace(value)) return Ringing;
            return value.Trim().ToLowerInvariant() switch
            {
                Answered or "offhook" or "talking" => Answered,
                _ => Ringing,
            };
        }
    }

    /// <summary>
    /// Evento sanitizado de estado de ligação enviado pelo Android.
    /// Nunca aceita nem transporta números de telefone, nomes de contatos ou áudio.
    /// </summary>
    public sealed class CallStateEventRequest
    {
        public string State { get; set; } = string.Empty;
        public string Trigger { get; set; } = CallAudioTriggers.Ringing;
        public bool PauseMedia { get; set; } = true;
        public bool MuteSystemAudio { get; set; }
        public bool AutoResume { get; set; } = true;
        public DateTimeOffset? Timestamp { get; set; }
    }

    /// <summary>
    /// Snapshot público do estado atual da política de áudio durante ligações.
    /// Transmitido via SignalR (`ReceiveCallAudioState`) e GET `/api/v1/call-state`.
    /// </summary>
    public sealed record CallAudioPolicyStateDto(
        bool Active,
        string CallState,
        string? SourceDeviceId,
        IReadOnlyList<string> PausedMediaSessionIds,
        IReadOnlyList<string> MutedOutputDeviceIds,
        int PausedMediaCount,
        int MutedOutputCount,
        DateTimeOffset? StartedAtUtc,
        DateTimeOffset? UpdatedAtUtc,
        DateTimeOffset? ExpiresAtUtc)
    {
        public static CallAudioPolicyStateDto Inactive { get; } = new(
            Active: false,
            CallState: CallAudioStates.Idle,
            SourceDeviceId: null,
            PausedMediaSessionIds: Array.Empty<string>(),
            MutedOutputDeviceIds: Array.Empty<string>(),
            PausedMediaCount: 0,
            MutedOutputCount: 0,
            StartedAtUtc: null,
            UpdatedAtUtc: null,
            ExpiresAtUtc: null);
    }

    public sealed record CallStateEventResult(
        bool Accepted,
        string Action,
        CallAudioPolicyStateDto State,
        string? Message = null);
}
