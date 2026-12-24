using System;
using System.Buffers.Binary;
using System.Diagnostics;
using System.IO;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public record H264Capabilities(
        bool Supported,
        string Encoder,
        int MaxFps,
        int MinBitrateKbps,
        int MaxBitrateKbps);

    public interface IH264StreamService
    {
        bool IsBusy { get; }
        H264Capabilities GetCapabilities();
        Task StreamToWebSocketAsync(
            WebSocket webSocket,
            int fps,
            int bitrateKbps,
            int maxShortSide,
            string? displayId,
            CancellationToken cancellationToken);
    }

    /// <summary>
    /// Serviço de streaming H.264 sobre WebSocket com seleção de encoder por hardware
    /// (NVENC / QuickSync / AMF via FFmpeg/Media Foundation quando presente) e fallback
    /// transparente (HTTP 503 H264_UNAVAILABLE) para MJPEG quando indisponível no host.
    /// Cada mensagem binária WebSocket carrega cabeçalho de 12 bytes
    /// (uint32 width, uint32 height, uint32 flags [bit 0 = keyframe]) + unidade(s) Annex-B H.264.
    /// </summary>
    public sealed class H264StreamService : IH264StreamService
    {
        private readonly ILogger<H264StreamService> _logger;
        private readonly SemaphoreSlim _streamLock = new(1, 1);
        private readonly Lazy<H264Capabilities> _capabilities;

        public H264StreamService(ILogger<H264StreamService> logger)
        {
            _logger = logger;
            _capabilities = new Lazy<H264Capabilities>(DetectCapabilities);
        }

        public bool IsBusy => _streamLock.CurrentCount == 0;

        public H264Capabilities GetCapabilities() => _capabilities.Value;

        private H264Capabilities DetectCapabilities()
        {
            if (!OperatingSystem.IsWindows())
            {
                return new H264Capabilities(false, "none", 0, 1000, 12000);
            }

            var ffmpeg = FindFfmpegPath();
            if (string.IsNullOrEmpty(ffmpeg))
            {
                return new H264Capabilities(false, "none", 0, 1000, 12000);
            }

            foreach (var encoder in new[] { "h264_nvenc", "h264_qsv", "h264_amf", "h264_mf", "libx264" })
            {
                if (ProbeEncoder(ffmpeg, encoder))
                {
                    var maxFps = encoder == "libx264" ? 30 : 60;
                    _logger.LogInformation("H.264 stream encoder detected: {Encoder} (max {MaxFps} FPS)", encoder, maxFps);
                    return new H264Capabilities(true, encoder, maxFps, 1000, 12000);
                }
            }

            return new H264Capabilities(false, "none", 0, 1000, 12000);
        }

        private static string? FindFfmpegPath()
        {
            var localBundled = Path.Combine(AppContext.BaseDirectory, "ffmpeg.exe");
            if (File.Exists(localBundled))
            {
                return localBundled;
            }

            var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? string.Empty;
            foreach (var dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
            {
                try
                {
                    var candidate = Path.Combine(dir.Trim(), "ffmpeg.exe");
                    if (File.Exists(candidate))
                    {
                        return candidate;
                    }
                }
                catch (ArgumentException)
                {
                    // Ignore malformed PATH entry.
                }
            }

            return null;
        }

        private bool ProbeEncoder(string ffmpegPath, string encoder)
        {
            try
            {
                using var proc = new Process();
                proc.StartInfo = new ProcessStartInfo
                {
                    FileName = ffmpegPath,
                    Arguments = "-hide_banner -encoders",
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                };
                if (!proc.Start())
                {
                    return false;
                }

                var output = proc.StandardOutput.ReadToEnd();
                proc.WaitForExit(3000);
                return output.Contains(encoder, StringComparison.OrdinalIgnoreCase);
            }
#pragma warning disable CA1031 // Probing optional external encoder must never crash host startup.
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "Falha ao consultar encoder H.264 {Encoder}", encoder);
                return false;
            }
#pragma warning restore CA1031
        }

        public async Task StreamToWebSocketAsync(
            WebSocket webSocket,
            int fps,
            int bitrateKbps,
            int maxShortSide,
            string? displayId,
            CancellationToken cancellationToken)
        {
            var caps = GetCapabilities();
            if (!caps.Supported)
            {
                throw new InvalidOperationException("H264_UNAVAILABLE");
            }

            if (!await _streamLock.WaitAsync(0, cancellationToken).ConfigureAwait(false))
            {
                throw new ScreenStreamBusyException("STREAM_BUSY: Outro cliente já está conectado ao streaming H.264.");
            }

            var clampedFps = Math.Clamp(fps, 10, Math.Max(10, caps.MaxFps));
            var clampedBitrate = Math.Clamp(bitrateKbps, caps.MinBitrateKbps, caps.MaxBitrateKbps);
            var clampedShortSide = maxShortSide <= 0 ? 720 : Math.Clamp(maxShortSide, 360, 1440);

            var (width, height, offsetX, offsetY) = ResolveDisplayBounds(displayId, clampedShortSide);
            var ffmpegPath = FindFfmpegPath()!;

            using var linkedCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            using var proc = new Process();
            proc.StartInfo = BuildFfmpegStartInfo(
                ffmpegPath, caps.Encoder, clampedFps, clampedBitrate, width, height, offsetX, offsetY);

            _logger.LogInformation(
                "Iniciando stream H.264 ({Encoder}): {Width}x{Height}@{Fps}fps, {Bitrate}kbps",
                caps.Encoder, width, height, clampedFps, clampedBitrate);

            try
            {
                if (!proc.Start())
                {
                    throw new InvalidOperationException("Não foi possível iniciar o encoder H.264.");
                }

                // Monitor control messages from client (e.g. close / ping)
                var controlTask = ReadControlMessagesAsync(webSocket, linkedCts);

                var stdout = proc.StandardOutput.BaseStream;
                var readBuffer = new byte[65536];
                using var frameAccumulator = new MemoryStream(131072);

                while (!linkedCts.IsCancellationRequested && webSocket.State == WebSocketState.Open)
                {
                    var bytesRead = await stdout.ReadAsync(readBuffer, linkedCts.Token).ConfigureAwait(false);
                    if (bytesRead <= 0)
                    {
                        break;
                    }

                    frameAccumulator.Write(readBuffer, 0, bytesRead);
                    await FlushCompleteAccessUnitsAsync(
                        frameAccumulator, webSocket, width, height, linkedCts.Token).ConfigureAwait(false);
                }

                linkedCts.Cancel();
                try { await controlTask.ConfigureAwait(false); } catch (OperationCanceledException) { }
            }
            finally
            {
                try
                {
                    if (!proc.HasExited)
                    {
                        proc.Kill(entireProcessTree: true);
                    }
                }
#pragma warning disable CA1031 // Best-effort cleanup of ffmpeg child process on stream end.
                catch (Exception)
                {
                }
#pragma warning restore CA1031
                _streamLock.Release();
            }
        }

        private static (int width, int height, int offsetX, int offsetY) ResolveDisplayBounds(
            string? displayId,
            int maxShortSide)
        {
            var screens = System.Windows.Forms.Screen.AllScreens;
            var screen = System.Windows.Forms.Screen.PrimaryScreen ?? (screens.Length > 0 ? screens[0] : null);
            if (!string.IsNullOrWhiteSpace(displayId))
            {
                for (var i = 0; i < screens.Length; i++)
                {
                    if (string.Equals(screens[i].DeviceName, displayId, StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(i.ToString(System.Globalization.CultureInfo.InvariantCulture), displayId, StringComparison.Ordinal))
                    {
                        screen = screens[i];
                        break;
                    }
                }
            }

            var bounds = screen?.Bounds ?? new System.Drawing.Rectangle(0, 0, 1920, 1080);
            var w = bounds.Width;
            var h = bounds.Height;
            var shortSide = Math.Min(w, h);
            if (shortSide > maxShortSide && maxShortSide > 0)
            {
                var ratio = (double)maxShortSide / shortSide;
                w = (int)Math.Round(w * ratio);
                h = (int)Math.Round(h * ratio);
            }

            // H.264 requires even dimensions.
            w = Math.Max(320, w & ~1);
            h = Math.Max(240, h & ~1);
            return (w, h, bounds.X, bounds.Y);
        }

        private static ProcessStartInfo BuildFfmpegStartInfo(
            string ffmpegPath,
            string encoder,
            int fps,
            int bitrateKbps,
            int width,
            int height,
            int offsetX,
            int offsetY)
        {
            var encoderArgs = encoder switch
            {
                "h264_nvenc" => $"-c:v h264_nvenc -preset p1 -tune ull -rc cbr -b:v {bitrateKbps}k -maxrate {bitrateKbps}k -bufsize {bitrateKbps / 2}k",
                "h264_qsv" => $"-c:v h264_qsv -preset veryfast -b:v {bitrateKbps}k -maxrate {bitrateKbps}k",
                "h264_amf" => $"-c:v h264_amf -usage ultralowlatency -b:v {bitrateKbps}k",
                "h264_mf" => $"-c:v h264_mf -rate_control cbr -b:v {bitrateKbps}k",
                _ => $"-c:v libx264 -preset ultrafast -tune zerolatency -b:v {bitrateKbps}k -maxrate {bitrateKbps}k -bufsize {bitrateKbps / 2}k",
            };

            var args =
                $"-hide_banner -loglevel error " +
                $"-f gdigrab -framerate {fps} -offset_x {offsetX} -offset_y {offsetY} -i desktop " +
                $"-vf scale={width}:{height}:flags=fast_bilinear,format=yuv420p " +
                $"{encoderArgs} -g {fps * 2} -keyint_min {fps} -bf 0 -f h264 pipe:1";

            return new ProcessStartInfo
            {
                FileName = ffmpegPath,
                Arguments = args,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
            };
        }

        internal static async Task FlushCompleteAccessUnitsAsync(
            MemoryStream accumulator,
            WebSocket webSocket,
            int width,
            int height,
            CancellationToken cancellationToken)
        {
            if (accumulator.Length < 8)
            {
                return;
            }

            var data = accumulator.ToArray();
            var start = FindStartCode(data, 0);
            if (start < 0)
            {
                accumulator.SetLength(0);
                return;
            }

            var cursor = start;
            while (true)
            {
                var next = FindStartCode(data, cursor + 4);
                if (next < 0)
                {
                    break;
                }

                var nalLength = next - cursor;
                if (nalLength > 4)
                {
                    var nalType = GetNalUnitType(data, cursor);
                    var flags = (nalType == 5 || nalType == 7 || nalType == 8) ? 1u : 0u;
                    var packet = new byte[12 + nalLength];
                    BinaryPrimitives.WriteUInt32LittleEndian(packet.AsSpan(0, 4), (uint)width);
                    BinaryPrimitives.WriteUInt32LittleEndian(packet.AsSpan(4, 4), (uint)height);
                    BinaryPrimitives.WriteUInt32LittleEndian(packet.AsSpan(8, 4), flags);
                    Buffer.BlockCopy(data, cursor, packet, 12, nalLength);

                    await webSocket.SendAsync(
                        new ArraySegment<byte>(packet),
                        WebSocketMessageType.Binary,
                        endOfMessage: true,
                        cancellationToken).ConfigureAwait(false);
                }

                cursor = next;
            }

            var remaining = data.Length - cursor;
            accumulator.SetLength(0);
            if (remaining > 0)
            {
                accumulator.Write(data, cursor, remaining);
            }
        }

        private static int FindStartCode(byte[] data, int offset)
        {
            for (var i = offset; i <= data.Length - 4; i++)
            {
                if (data[i] == 0x00 && data[i + 1] == 0x00 && data[i + 2] == 0x00 && data[i + 3] == 0x01)
                {
                    return i;
                }
            }
            return -1;
        }

        private static int GetNalUnitType(byte[] data, int startCodeOffset)
        {
            var idx = startCodeOffset + 4;
            if (idx >= data.Length)
            {
                return 0;
            }
            return data[idx] & 0x1F;
        }

        private static async Task ReadControlMessagesAsync(WebSocket webSocket, CancellationTokenSource cts)
        {
            var buf = new byte[1024];
            try
            {
                while (!cts.IsCancellationRequested && webSocket.State == WebSocketState.Open)
                {
                    var result = await webSocket.ReceiveAsync(new ArraySegment<byte>(buf), cts.Token).ConfigureAwait(false);
                    if (result.MessageType == WebSocketMessageType.Close)
                    {
                        cts.Cancel();
                        break;
                    }
                    if (result.MessageType == WebSocketMessageType.Text && result.Count > 0)
                    {
                        // Reserved for adaptive bitrate / keyframe control messages.
                        _ = Encoding.UTF8.GetString(buf, 0, result.Count);
                    }
                }
            }
            catch (OperationCanceledException)
            {
            }
            catch (WebSocketException)
            {
                cts.Cancel();
            }
        }
    }
}
