using System;
using System.Net.WebSockets;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Video
{
    public interface IH264FrameCaptureSource : IDisposable
    {
        Task<DesktopSessionState> CheckSessionStateAsync(CancellationToken cancellationToken);

        /// <summary>
        /// Captura o próximo frame BGRA32. O array <see cref="RawVideoFrame.BgraPixels"/> pode ser
        /// reutilizado entre chamadas consecutivas e permanece válido até a próxima invocação de
        /// <see cref="CaptureFrameAsync"/>.
        /// </summary>
        Task<RawVideoFrame?> CaptureFrameAsync(string? displayId, int maxShortSide, int timeoutMs, CancellationToken cancellationToken);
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
