using System;
using System.Net.WebSockets;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services
{
    public sealed record MicUplinkStatus(
        bool Ready,
        bool Active,
        string? DeviceId,
        string? DeviceName,
        string? MissingDriverMessage = null);

    public interface IMicUplinkService
    {
        bool IsBusy { get; }
        MicUplinkStatus GetStatus();
        Task ReceiveFromWebSocketAsync(WebSocket webSocket, CancellationToken cancellationToken, string? preferredDeviceId = null);
    }

    public interface IMicUplinkSink : IDisposable
    {
        void WritePcmFrame(ReadOnlySpan<byte> pcmBytes);
    }

    public interface IMicUplinkSinkFactory
    {
        (string Id, string Name)? FindVirtualCable(string? preferredDeviceId = null);
        IMicUplinkSink CreateSink(string deviceId);
    }
}
