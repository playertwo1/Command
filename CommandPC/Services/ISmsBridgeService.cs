using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services
{
    public sealed record SmsThreadDto(
        string ThreadId,
        string Address,
        string? ContactName,
        string Snippet,
        long TimestampMs,
        int UnreadCount);

    public sealed record SmsMessageDto(
        string Id,
        string ThreadId,
        string Address,
        string Body,
        long TimestampMs,
        bool IsIncoming);

    public sealed record SmsSendResultDto(
        bool Sent,
        string Address,
        long TimestampMs);

    public sealed record SmsBridgeStatusDto(bool Connected, string? DeviceId);

    public interface ISmsBridgeTransport
    {
        Task SendCommandAsync(string connectionId, string method, object payload, CancellationToken ct);
    }

    /// <summary>
    /// Ponte SMS sob demanda puramente em memória entre o Command no PC e o app Android pareado.
    /// Nunca persiste mensagens/números em disco e limpa pendências ao desconectar.
    /// </summary>
    public interface ISmsBridgeService
    {
        bool IsPhoneConnected { get; }
        SmsBridgeStatusDto GetStatus();
        void RegisterPhoneBridge(string connectionId, string? deviceId);
        void UnregisterPhoneBridge(string connectionId);
        bool CompletePendingRequest(string requestId, string payloadJson, string? error = null);
        Task<IReadOnlyList<SmsThreadDto>> ListThreadsAsync(int limit = 30, CancellationToken ct = default);
        Task<IReadOnlyList<SmsMessageDto>> GetMessagesAsync(string threadId, int limit = 50, CancellationToken ct = default);
        Task<SmsSendResultDto> SendSmsAsync(string address, string body, CancellationToken ct = default);
    }
}
