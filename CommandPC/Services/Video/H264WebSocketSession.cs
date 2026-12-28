using System;
using System.Diagnostics;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Command.Services.Video
{
    /// <summary>
    /// Pipeline de streaming H.264 sobre WebSocket com captura DXGI/fallback, codificação Media Foundation,
    /// fila limitada (DropOldest), controle adaptativo de backpressure com recuperação IDR,
    /// reconfiguração ao vivo (monitor/FPS/bitrate) e notificação de sessão bloqueada/UAC.
    /// </summary>
    public sealed class H264VideoStreamPipeline : IH264VideoStreamPipeline
    {
        private const int MaxQueuedFrames = 2;

        private readonly Func<IH264FrameCaptureSource> _captureSourceFactory;
        private readonly Func<IH264VideoEncoder> _encoderFactory;
        private readonly ILogger<H264VideoStreamPipeline> _logger;
        private readonly Lazy<(bool Available, bool Hardware)> _encoderProbe;

        public H264VideoStreamPipeline(
            IDesktopCaptureProvider captureProvider,
            ILogger<H264VideoStreamPipeline> logger)
            : this(
                () => new DxgiDesktopDuplicationSource(captureProvider, logger),
                () => new MediaFoundationH264Encoder(logger),
                () =>
                {
                    bool available = MediaFoundationH264Encoder.ProbeAvailability(out bool hardware);
                    return (available, hardware);
                },
                logger)
        {
        }

        internal H264VideoStreamPipeline(
            Func<IH264FrameCaptureSource> captureSourceFactory,
            Func<IH264VideoEncoder> encoderFactory,
            Func<(bool Available, bool Hardware)> encoderProbe,
            ILogger<H264VideoStreamPipeline> logger)
        {
            _captureSourceFactory = captureSourceFactory ?? throw new ArgumentNullException(nameof(captureSourceFactory));
            _encoderFactory = encoderFactory ?? throw new ArgumentNullException(nameof(encoderFactory));
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
            _encoderProbe = new Lazy<(bool Available, bool Hardware)>(encoderProbe ?? throw new ArgumentNullException(nameof(encoderProbe)));
        }

        public bool IsEncoderAvailable => _encoderProbe.Value.Available;
        public bool IsHardwareEncoderAvailable => _encoderProbe.Value.Hardware;

        public async Task StreamAsync(WebSocket webSocket, H264StreamOptions options, CancellationToken cancellationToken)
        {
            if (webSocket == null) throw new ArgumentNullException(nameof(webSocket));
            var clamped = options.Clamp();

            using var captureSource = _captureSourceFactory();
            using var encoder = _encoderFactory();
            using var linkedCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            var ct = linkedCts.Token;

            var adaptive = new AdaptiveBitrateController(clamped.Fps, clamped.BitrateKbps);
            var stateLock = new object();
            string? activeDisplayId = clamped.DisplayId;
            int activeMaxShortSide = clamped.MaxShortSide;
            bool activeShowCursor = clamped.ShowCursor;
            bool forceIdrPending = true;

            var sendGate = new SemaphoreSlim(1, 1);
            var channel = Channel.CreateBounded<H264EncodedFrame>(new BoundedChannelOptions(MaxQueuedFrames)
            {
                SingleReader = true,
                SingleWriter = true,
                FullMode = BoundedChannelFullMode.DropOldest
            });

            var receiveTask = ReceiveClientCommandsAsync(
                webSocket,
                linkedCts,
                onReconfigure: (fps, bitrateKbps, maxShortSide, displayId, showCursor) =>
                {
                    lock (stateLock)
                    {
                        int nextFps = fps ?? adaptive.TargetFps;
                        int nextBitrate = bitrateKbps ?? adaptive.TargetBitrateKbps;
                        adaptive.UpdateTargets(nextFps, nextBitrate);
                        if (maxShortSide.HasValue)
                        {
                            activeMaxShortSide = maxShortSide.Value <= 0 ? 0 : Math.Clamp(maxShortSide.Value, 180, 2160);
                        }
                        if (displayId != null)
                        {
                            activeDisplayId = string.IsNullOrWhiteSpace(displayId) ? null : displayId.Trim();
                        }
                        if (showCursor.HasValue)
                        {
                            activeShowCursor = showCursor.Value;
                        }
                        encoder.UpdateRateControl(adaptive.CurrentFps, adaptive.CurrentBitrateKbps);
                        forceIdrPending = true;
                        encoder.RequestKeyFrame();
                    }
                },
                onRequestIdr: () =>
                {
                    lock (stateLock)
                    {
                        forceIdrPending = true;
                        encoder.RequestKeyFrame();
                    }
                });

            var producerTask = Task.Run(async () =>
            {
                var sw = new Stopwatch();
                int configuredWidth = 0;
                int configuredHeight = 0;
                DesktopSessionState lastSessionState = DesktopSessionState.Ready;
                string? lastNotifiedDisplay = activeDisplayId;

                try
                {
                    while (!ct.IsCancellationRequested && webSocket.State == WebSocketState.Open)
                    {
                        sw.Restart();

                        var sessionState = await captureSource.CheckSessionStateAsync(ct).ConfigureAwait(false);
                        if (sessionState != DesktopSessionState.Ready)
                        {
                            if (lastSessionState != sessionState)
                            {
                                lastSessionState = sessionState;
                                await SendControlJsonAsync(
                                    webSocket,
                                    sendGate,
                                    new
                                    {
                                        type = "state",
                                        state = sessionState.ToString(),
                                        message = GetSessionStateMessage(sessionState)
                                    },
                                    ct).ConfigureAwait(false);
                            }

                            await Task.Delay(500, ct).ConfigureAwait(false);
                            continue;
                        }

                        if (lastSessionState != DesktopSessionState.Ready)
                        {
                            lastSessionState = DesktopSessionState.Ready;
                            lock (stateLock)
                            {
                                forceIdrPending = true;
                                encoder.RequestKeyFrame();
                            }
                            await SendControlJsonAsync(
                                webSocket,
                                sendGate,
                                new
                                {
                                    type = "state",
                                    state = nameof(DesktopSessionState.Ready),
                                    message = string.Empty
                                },
                                ct).ConfigureAwait(false);
                        }

                        int currentFps;
                        int currentBitrate;
                        int currentShortSide;
                        string? currentDisplay;
                        bool currentShowCursor;
                        bool shouldForceIdr;
                        lock (stateLock)
                        {
                            currentFps = adaptive.CurrentFps;
                            currentBitrate = adaptive.CurrentBitrateKbps;
                            currentShortSide = activeMaxShortSide;
                            currentDisplay = activeDisplayId;
                            currentShowCursor = activeShowCursor;
                            shouldForceIdr = forceIdrPending;
                            forceIdrPending = false;
                        }

                        int frameIntervalMs = Math.Max(1, (int)Math.Ceiling(1000.0 / Math.Max(1, currentFps)));
                        var rawFrame = currentShowCursor
                            ? await captureSource.CaptureFrameAsync(
                                currentDisplay,
                                currentShortSide,
                                Math.Min(frameIntervalMs, 50),
                                ct).ConfigureAwait(false)
                            : await captureSource.CaptureFrameAsync(
                                currentDisplay,
                                currentShortSide,
                                Math.Min(frameIntervalMs, 50),
                                currentShowCursor,
                                ct).ConfigureAwait(false);

                        if (rawFrame != null)
                        {
                            bool geometryChanged = rawFrame.Width != configuredWidth ||
                                                   rawFrame.Height != configuredHeight ||
                                                   !string.Equals(lastNotifiedDisplay, currentDisplay, StringComparison.OrdinalIgnoreCase);

                            if (geometryChanged)
                            {
                                encoder.Configure(rawFrame.Width, rawFrame.Height, currentFps, currentBitrate);
                                configuredWidth = rawFrame.Width;
                                configuredHeight = rawFrame.Height;
                                lastNotifiedDisplay = currentDisplay;
                                shouldForceIdr = true;

                                await SendControlJsonAsync(
                                    webSocket,
                                    sendGate,
                                    new
                                    {
                                        type = "config",
                                        width = configuredWidth,
                                        height = configuredHeight,
                                        fps = currentFps,
                                        bitrateKbps = currentBitrate,
                                        encoder = encoder.IsHardwareAccelerated ? "hardware" : "software",
                                        displayId = currentDisplay
                                    },
                                    ct).ConfigureAwait(false);
                            }

                            if (shouldForceIdr)
                            {
                                encoder.RequestKeyFrame();
                            }

                            var encoded = encoder.Encode(rawFrame);
                            if (encoded != null && encoded.AnnexBData.Length > 0)
                            {
                                bool queueFullBeforeWrite = channel.Reader.Count >= MaxQueuedFrames;
                                channel.Writer.TryWrite(encoded);
                                if (queueFullBeforeWrite)
                                {
                                    AdaptiveStepResult step;
                                    lock (stateLock)
                                    {
                                        step = adaptive.RecordFrameDrop();
                                        if (step.Changed)
                                        {
                                            encoder.UpdateRateControl(step.CurrentFps, step.CurrentBitrateKbps);
                                        }
                                        if (step.RequestIdr)
                                        {
                                            forceIdrPending = true;
                                            encoder.RequestKeyFrame();
                                        }
                                    }

                                    if (step.Changed)
                                    {
                                        await SendControlJsonAsync(
                                            webSocket,
                                            sendGate,
                                            new
                                            {
                                                type = "adapt",
                                                fps = step.CurrentFps,
                                                bitrateKbps = step.CurrentBitrateKbps,
                                                reason = step.Reason
                                            },
                                            ct).ConfigureAwait(false);
                                    }
                                }
                            }
                        }

                        var elapsed = sw.Elapsed;
                        var remaining = TimeSpan.FromMilliseconds(frameIntervalMs) - elapsed;
                        if (remaining > TimeSpan.Zero)
                        {
                            await Task.Delay(remaining, ct).ConfigureAwait(false);
                        }
                    }
                }
                catch (OperationCanceledException)
                {
                    // Encerramento esperado.
                }
                catch (WebSocketException)
                {
                    linkedCts.Cancel();
                }
#pragma warning disable CA1031 // Encerra produtor de vídeo graciosamente e notifica encerramento ao consumidor
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Erro no pipeline de captura/codificação H.264: {Message}", ex.Message);
                    linkedCts.Cancel();
                }
#pragma warning restore CA1031
                finally
                {
                    channel.Writer.TryComplete();
                }
            }, ct);

            try
            {
                var sendSw = new Stopwatch();
                await foreach (var encoded in channel.Reader.ReadAllAsync(ct).ConfigureAwait(false))
                {
                    if (webSocket.State != WebSocketState.Open) break;

                    var flags = H264PacketFlags.None;
                    if (encoded.IsKeyFrame) flags |= H264PacketFlags.KeyFrame;
                    if (encoded.IsConfig) flags |= H264PacketFlags.Config;
                    if (flags == H264PacketFlags.None)
                    {
                        flags = H264PacketFraming.DetectFlags(encoded.AnnexBData);
                    }

                    byte[] packet = H264PacketFraming.Pack(encoded.AnnexBData, flags, encoded.TimestampUs);

                    sendSw.Restart();
                    await sendGate.WaitAsync(ct).ConfigureAwait(false);
                    try
                    {
                        if (webSocket.State != WebSocketState.Open) break;
                        await webSocket.SendAsync(
                            new ArraySegment<byte>(packet),
                            WebSocketMessageType.Binary,
                            endOfMessage: true,
                            ct).ConfigureAwait(false);
                    }
                    finally
                    {
                        sendGate.Release();
                    }
                    sendSw.Stop();

                    AdaptiveStepResult step;
                    lock (stateLock)
                    {
                        step = adaptive.RecordSendDuration(sendSw.Elapsed);
                        if (step.Changed)
                        {
                            encoder.UpdateRateControl(step.CurrentFps, step.CurrentBitrateKbps);
                        }
                        if (step.RequestIdr)
                        {
                            forceIdrPending = true;
                            encoder.RequestKeyFrame();
                        }
                    }

                    if (step.Changed)
                    {
                        await SendControlJsonAsync(
                            webSocket,
                            sendGate,
                            new
                            {
                                type = "adapt",
                                fps = step.CurrentFps,
                                bitrateKbps = step.CurrentBitrateKbps,
                                reason = step.Reason
                            },
                            ct).ConfigureAwait(false);
                    }
                }
            }
            catch (OperationCanceledException)
            {
                // Desconexão esperada.
            }
            catch (WebSocketException)
            {
                // Cliente desconectou abruptamente.
            }
            finally
            {
                linkedCts.Cancel();
                channel.Writer.TryComplete();
                try { await producerTask.ConfigureAwait(false); } catch (OperationCanceledException) { }
                try { await receiveTask.ConfigureAwait(false); } catch (OperationCanceledException) { }

                if (webSocket.State == WebSocketState.Open || webSocket.State == WebSocketState.CloseReceived)
                {
                    try
                    {
                        using var closeCts = new CancellationTokenSource(TimeSpan.FromSeconds(1));
                        await webSocket.CloseAsync(WebSocketCloseStatus.NormalClosure, "H.264 stream ended", closeCts.Token).ConfigureAwait(false);
                    }
                    catch (OperationCanceledException) { }
                    catch (WebSocketException) { }
                }

                sendGate.Dispose();
            }
        }

        private static async Task SendControlJsonAsync(
            WebSocket webSocket,
            SemaphoreSlim sendGate,
            object payload,
            CancellationToken ct)
        {
            if (webSocket.State != WebSocketState.Open) return;
            byte[] jsonBytes = JsonSerializer.SerializeToUtf8Bytes(payload);
            await sendGate.WaitAsync(ct).ConfigureAwait(false);
            try
            {
                if (webSocket.State != WebSocketState.Open) return;
                await webSocket.SendAsync(
                    new ArraySegment<byte>(jsonBytes),
                    WebSocketMessageType.Text,
                    endOfMessage: true,
                    ct).ConfigureAwait(false);
            }
            finally
            {
                sendGate.Release();
            }
        }

        private static async Task ReceiveClientCommandsAsync(
            WebSocket webSocket,
            CancellationTokenSource linkedCts,
            Action<int?, int?, int?, string?, bool?> onReconfigure,
            Action onRequestIdr)
        {
            var buffer = new byte[2048];
            try
            {
                while (!linkedCts.IsCancellationRequested && webSocket.State == WebSocketState.Open)
                {
                    var result = await webSocket.ReceiveAsync(new ArraySegment<byte>(buffer), linkedCts.Token).ConfigureAwait(false);
                    if (result.MessageType == WebSocketMessageType.Close)
                    {
                        linkedCts.Cancel();
                        break;
                    }

                    if (result.MessageType == WebSocketMessageType.Text && result.Count > 0)
                    {
                        TryHandleClientCommand(buffer.AsSpan(0, result.Count), onReconfigure, onRequestIdr);
                    }
                }
            }
            catch (OperationCanceledException) { }
            catch (WebSocketException)
            {
                linkedCts.Cancel();
            }
        }

        private static void TryHandleClientCommand(
            ReadOnlySpan<byte> utf8Json,
            Action<int?, int?, int?, string?, bool?> onReconfigure,
            Action onRequestIdr)
        {
            try
            {
                using var doc = JsonDocument.Parse(Encoding.UTF8.GetString(utf8Json));
                if (!doc.RootElement.TryGetProperty("type", out var typeProp))
                {
                    return;
                }

                string? type = typeProp.GetString();
                if (string.Equals(type, "request_idr", StringComparison.OrdinalIgnoreCase))
                {
                    onRequestIdr();
                    return;
                }

                if (string.Equals(type, "reconfigure", StringComparison.OrdinalIgnoreCase))
                {
                    int? fps = doc.RootElement.TryGetProperty("fps", out var fpsEl) && fpsEl.TryGetInt32(out int f) ? f : null;
                    int? bitrate = doc.RootElement.TryGetProperty("bitrateKbps", out var brEl) && brEl.TryGetInt32(out int b) ? b : null;
                    int? shortSide = doc.RootElement.TryGetProperty("maxShortSide", out var ssEl) && ssEl.TryGetInt32(out int s) ? s : null;
                    string? displayId = doc.RootElement.TryGetProperty("displayId", out var dEl) && dEl.ValueKind == JsonValueKind.String
                        ? dEl.GetString()
                        : null;
                    bool? showCursor = doc.RootElement.TryGetProperty("showCursor", out var scEl) &&
                        (scEl.ValueKind == JsonValueKind.True || scEl.ValueKind == JsonValueKind.False)
                        ? scEl.GetBoolean()
                        : null;
                    onReconfigure(fps, bitrate, shortSide, displayId, showCursor);
                }
            }
            catch (JsonException)
            {
                // Ignora mensagens de controle malformadas sem derrubar o stream.
            }
        }

        private static string GetSessionStateMessage(DesktopSessionState state) => state switch
        {
            DesktopSessionState.SessionLocked => "Área de trabalho bloqueada. Aguardando desbloqueio no PC...",
            DesktopSessionState.SecureDesktop => "Tela segura do Windows (UAC). Confirme ou feche o prompt no PC...",
            _ => "Sessão não interativa. Aguardando área de trabalho..."
        };
    }
}
