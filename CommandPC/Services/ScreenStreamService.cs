using System;
using System.Buffers.Text;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Net.WebSockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Services.Video;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public class ScreenStreamBusyException : InvalidOperationException
    {
        public ScreenStreamBusyException(string message) : base(message) { }
    }

    public class ScreenStreamService : IScreenStreamService
    {
        private readonly IDesktopCaptureProvider _captureProvider;
        private readonly ILogger<ScreenStreamService> _logger;
        private readonly IH264VideoStreamPipeline? _h264Pipeline;
        private readonly SemaphoreSlim _streamLock = new(1, 1);
        private static readonly byte[] BoundaryBytes = Encoding.ASCII.GetBytes("\r\n--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ");
        private static readonly byte[] HeaderEndBytes = Encoding.ASCII.GetBytes("\r\n\r\n");

        public ScreenStreamService(
            IDesktopCaptureProvider captureProvider,
            ILogger<ScreenStreamService> logger,
            IH264VideoStreamPipeline? h264Pipeline = null)
        {
            _captureProvider = captureProvider;
            _logger = logger;
            _h264Pipeline = h264Pipeline;
        }

        public bool IsStreamingActive => _streamLock.CurrentCount == 0;
        public bool IsH264Available => _h264Pipeline?.IsEncoderAvailable == true;

        public async Task StreamH264ToWebSocketAsync(WebSocket webSocket, H264StreamOptions options, CancellationToken cancellationToken)
        {
            if (webSocket == null) throw new ArgumentNullException(nameof(webSocket));
            if (_h264Pipeline == null || !_h264Pipeline.IsEncoderAvailable)
            {
                throw new InvalidOperationException("H264_ENCODER_UNAVAILABLE: Codificador H.264 indisponível neste host.");
            }

            if (!_streamLock.Wait(0))
            {
                throw new ScreenStreamBusyException("STREAM_BUSY: Outro cliente já está conectado ao streaming de tela.");
            }

            var clamped = options.Clamp();
            _logger.LogInformation(
                "Iniciando stream de desktop H.264 via WebSocket: {Fps} FPS, {Bitrate} kbps, maxShortSide={MaxShortSide}, display={DisplayId}, showCursor={ShowCursor}",
                clamped.Fps,
                clamped.BitrateKbps,
                clamped.MaxShortSide,
                string.IsNullOrWhiteSpace(clamped.DisplayId) ? "primary" : clamped.DisplayId,
                clamped.ShowCursor);

            try
            {
                await _h264Pipeline.StreamAsync(webSocket, clamped, cancellationToken).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                // Desconexão esperada do cliente.
            }
            finally
            {
                _streamLock.Release();
                _logger.LogInformation("Streaming de desktop H.264 encerrado.");
            }
        }

        public Task WriteStreamAsync(Stream outputStream, int fps, int quality, double scale, CancellationToken cancellationToken, int maxShortSide = 0)
            => WriteStreamAsync(outputStream, fps, quality, scale, cancellationToken, maxShortSide, null, showCursor: true);

        public Task WriteStreamAsync(Stream outputStream, int fps, int quality, double scale, CancellationToken cancellationToken, int maxShortSide, string? displayId)
            => WriteStreamAsync(outputStream, fps, quality, scale, cancellationToken, maxShortSide, displayId, showCursor: true);

        public async Task WriteStreamAsync(Stream outputStream, int fps, int quality, double scale, CancellationToken cancellationToken, int maxShortSide, string? displayId, bool showCursor)
        {
            if (!_streamLock.Wait(0))
            {
                throw new ScreenStreamBusyException("STREAM_BUSY: Outro cliente já está conectado ao streaming de tela.");
            }

            fps = Math.Clamp(fps, 1, 20);
            quality = Math.Clamp(quality, 20, 95);
            scale = double.IsFinite(scale) ? Math.Clamp(scale, 0.25, 1.0) : 0.67;
            maxShortSide = maxShortSide <= 0 ? 0 : Math.Clamp(maxShortSide, 180, 2160);
            var frameInterval = TimeSpan.FromMilliseconds(Math.Ceiling(1000d / fps));

            _logger.LogInformation("Iniciando stream de desktop MJPEG: {Fps} FPS, {Quality}% qualidade, {Scale:F2}x escala, display={DisplayId}, showCursor={ShowCursor}",
                fps, quality, scale, string.IsNullOrWhiteSpace(displayId) ? "primary" : displayId, showCursor);

            try
            {
                var sw = new Stopwatch();
                var lengthHeaderBuffer = new byte[16];
                var streamingProvider = _captureProvider as IStreamingDesktopCaptureProvider;

                while (!cancellationToken.IsCancellationRequested)
                {
                    if (streamingProvider != null)
                    {
                        sw.Restart();
                        StreamCaptureResult captureResult = default;
                        byte[]? fallbackInfoFrame = null;
                        bool hasCaptureResult = false;
                        try
                        {
                            captureResult = showCursor
                                ? await streamingProvider.CaptureStreamFrameAsync(
                                    scale, quality, maxShortSide, displayId, cancellationToken)
                                : await streamingProvider.CaptureStreamFrameAsync(
                                    scale, quality, maxShortSide, displayId, showCursor, cancellationToken);
                            hasCaptureResult = true;
                        }
                        catch (Exception ex) when (ex is not OperationCanceledException)
                        {
                            _logger.LogWarning(ex, "Erro pontual durante captura de frame de tela: {Message}", ex.Message);
                            fallbackInfoFrame = CreateInfoFrame(DesktopSessionState.NotInteractive, (int)(1280 * scale), (int)(720 * scale));
                        }

                        using (captureResult)
                        {
                            if (hasCaptureResult && captureResult.SessionState != DesktopSessionState.Ready)
                            {
                                var infoFrame = CreateInfoFrame(captureResult.SessionState, (int)(1280 * scale), (int)(720 * scale));
                                await WriteFrameAsync(outputStream, infoFrame, lengthHeaderBuffer, cancellationToken);
                                await Task.Delay(1000, cancellationToken);
                                continue;
                            }

                            var frameMemory = fallbackInfoFrame != null
                                ? new ReadOnlyMemory<byte>(fallbackInfoFrame)
                                : captureResult.FrameBytes;

                            var captureTime = sw.Elapsed;
                            if (!frameMemory.IsEmpty)
                            {
                                // Backpressure: capture again only after the current frame is flushed.
                                cancellationToken.ThrowIfCancellationRequested();
                                await WriteFrameAsync(outputStream, frameMemory, lengthHeaderBuffer, cancellationToken);
                                _logger.LogTrace("MJPEG: captura e JPEG {CaptureMs:F1} ms, envio {SendMs:F1} ms, {Bytes} bytes",
                                    captureTime.TotalMilliseconds, (sw.Elapsed - captureTime).TotalMilliseconds, frameMemory.Length);
                            }
                        }
                    }
                    else
                    {
                        byte[]? frameBytes = null;

                        var sessionState = await _captureProvider.CheckSessionStateAsync(cancellationToken);

                        if (sessionState != DesktopSessionState.Ready)
                        {
                            frameBytes = CreateInfoFrame(sessionState, (int)(1280 * scale), (int)(720 * scale));
                            await WriteFrameAsync(outputStream, frameBytes, lengthHeaderBuffer, cancellationToken);
                            await Task.Delay(1000, cancellationToken);
                            continue;
                        }

                        sw.Restart();
                        try
                        {
                            frameBytes = showCursor
                                ? (string.IsNullOrWhiteSpace(displayId)
                                    ? await _captureProvider.CapturePreviewAsync(scale, quality, maxShortSide, cancellationToken)
                                    : await _captureProvider.CapturePreviewAsync(scale, quality, maxShortSide, displayId, cancellationToken))
                                : await _captureProvider.CapturePreviewAsync(scale, quality, maxShortSide, displayId, showCursor, cancellationToken);
                        }
                        catch (Exception ex) when (ex is not OperationCanceledException)
                        {
                            _logger.LogWarning(ex, "Erro pontual durante captura de frame de tela: {Message}", ex.Message);
                            frameBytes = CreateInfoFrame(DesktopSessionState.NotInteractive, (int)(1280 * scale), (int)(720 * scale));
                        }

                        var captureTime = sw.Elapsed;
                        if (frameBytes.Length > 0)
                        {
                            // Backpressure: capture again only after the current frame is flushed.
                            cancellationToken.ThrowIfCancellationRequested();
                            await WriteFrameAsync(outputStream, frameBytes, lengthHeaderBuffer, cancellationToken);
                            _logger.LogTrace("MJPEG: captura e JPEG {CaptureMs:F1} ms, envio {SendMs:F1} ms, {Bytes} bytes",
                                captureTime.TotalMilliseconds, (sw.Elapsed - captureTime).TotalMilliseconds, frameBytes.Length);
                        }
                    }

                    var remaining = frameInterval - sw.Elapsed;
                    if (remaining > TimeSpan.Zero)
                        await Task.Delay(TimeSpan.FromMilliseconds(Math.Ceiling(remaining.TotalMilliseconds)), cancellationToken);
                }
            }
            catch (OperationCanceledException)
            {
                // Desconexão esperada do cliente
            }
            finally
            {
                _streamLock.Release();
                _logger.LogInformation("Streaming de desktop encerrado.");
            }
        }

        private static async Task WriteFrameAsync(Stream outputStream, ReadOnlyMemory<byte> frameBytes, byte[] lengthHeaderBuffer, CancellationToken cancellationToken)
        {
            await outputStream.WriteAsync(BoundaryBytes, cancellationToken);
            if (!Utf8Formatter.TryFormat(frameBytes.Length, lengthHeaderBuffer, out int lengthHeaderLen))
            {
                byte[] fallbackLength = Encoding.ASCII.GetBytes(frameBytes.Length.ToString());
                await outputStream.WriteAsync(fallbackLength, cancellationToken);
            }
            else
            {
                await outputStream.WriteAsync(lengthHeaderBuffer.AsMemory(0, lengthHeaderLen), cancellationToken);
            }
            await outputStream.WriteAsync(HeaderEndBytes, cancellationToken);
            await outputStream.WriteAsync(frameBytes, cancellationToken);
            await outputStream.FlushAsync(cancellationToken);
        }

        private static byte[] CreateInfoFrame(DesktopSessionState state, int width, int height)
        {
            width = Math.Max(320, width);
            height = Math.Max(180, height);

            using var bmp = new Bitmap(width, height);
            using var g = Graphics.FromImage(bmp);
            g.Clear(Color.FromArgb(18, 17, 26)); // Fundo dark

            string title = state switch
            {
                DesktopSessionState.SessionLocked => "ÁREA DE TRABALHO BLOQUEADA",
                DesktopSessionState.SecureDesktop => "TELA SEGURA DO WINDOWS (UAC)",
                _ => "SESSÃO NÃO INTERATIVA"
            };

            string subtitle = state switch
            {
                DesktopSessionState.SessionLocked => "Aguardando desbloqueio no PC...",
                DesktopSessionState.SecureDesktop => "Confirme ou feche o prompt UAC no computador...",
                _ => "Aguardando inicialização da área de trabalho..."
            };

            using var pen = new Pen(Color.FromArgb(124, 58, 237), 3);
            g.DrawRectangle(pen, 10, 10, width - 20, height - 20);

            using var titleFont = new Font("Segoe UI", Math.Max(12, height / 25), FontStyle.Bold);
            using var subFont = new Font("Segoe UI", Math.Max(10, height / 35), FontStyle.Regular);
            using var purpleBrush = new SolidBrush(Color.FromArgb(167, 139, 250));
            using var textBrush = new SolidBrush(Color.FromArgb(220, 220, 230));

            var format = new StringFormat
            {
                Alignment = StringAlignment.Center,
                LineAlignment = StringAlignment.Center
            };

            var titleRect = new RectangleF(0, (height / 2f) - 30, width, 30);
            var subRect = new RectangleF(0, (height / 2f) + 5, width, 30);

            g.DrawString(title, titleFont, purpleBrush, titleRect, format);
            g.DrawString(subtitle, subFont, textBrush, subRect, format);

            using var ms = new MemoryStream();
            bmp.Save(ms, ImageFormat.Jpeg);
            return ms.ToArray();
        }

    }
}
