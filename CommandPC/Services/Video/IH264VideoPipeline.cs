using System;
using System.Net.WebSockets;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Video
{
    public interface IH264FrameCaptureSource : IDisposable
    {
        Task<DesktopSessionState> CheckSessionStateAsync(CancellationToken cancellationToken);
        Task<RawVideoFrame?> CaptureFrameAsync(string? displayId, int maxShortSide, int timeoutMs, CancellationToken cancellationToken);
        Task<RawVideoFrame?> CaptureFrameAsync(string? displayId, int maxShortSide, int timeoutMs, bool showCursor, CancellationToken cancellationToken)
            => CaptureFrameAsync(displayId, maxShortSide, timeoutMs, cancellationToken);
    }

    public interface IH264VideoEncoder : IDisposable
    {
        bool IsHardwareAccelerated { get; }
        void Configure(int width, int height, int fps, int bitrateKbps);
        void UpdateRateControl(int fps, int bitrateKbps);
        void RequestKeyFrame();
        H264EncodedFrame? Encode(RawVideoFrame frame);
    }

    public interface IH264VideoStreamPipeline
    {
        bool IsEncoderAvailable { get; }
        bool IsHardwareEncoderAvailable { get; }
        Task StreamAsync(WebSocket webSocket, H264StreamOptions options, CancellationToken cancellationToken);
    }
}
