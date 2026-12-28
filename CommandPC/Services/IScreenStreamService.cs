using System;
using System.IO;
using System.Net.WebSockets;
using System.Threading;
using System.Threading.Tasks;
using Command.Services.Video;

namespace Command.Services
{
    public interface IScreenStreamService
    {
        bool IsStreamingActive { get; }
        bool IsH264Available => false;
        Task WriteStreamAsync(Stream outputStream, int fps, int quality, double scale, CancellationToken cancellationToken, int maxShortSide = 0);
        Task WriteStreamAsync(Stream outputStream, int fps, int quality, double scale, CancellationToken cancellationToken, int maxShortSide, string? displayId)
            => WriteStreamAsync(outputStream, fps, quality, scale, cancellationToken, maxShortSide);
        Task WriteStreamAsync(Stream outputStream, int fps, int quality, double scale, CancellationToken cancellationToken, int maxShortSide, string? displayId, bool showCursor)
            => WriteStreamAsync(outputStream, fps, quality, scale, cancellationToken, maxShortSide, displayId);
        Task StreamH264ToWebSocketAsync(WebSocket webSocket, H264StreamOptions options, CancellationToken cancellationToken)
            => throw new NotSupportedException("Streaming H.264 sobre WebSocket indisponível neste provedor.");
    }
}
