using System;
using System.Collections.Concurrent;
using System.IO;
using System.Net.WebSockets;
using System.Threading;
using System.Threading.Tasks;
using Command.Audio;
using Microsoft.Extensions.Logging;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace Command.Services
{
    /// <summary>
    /// Bounded drop-oldest jitter buffer for 20 ms PCM microphone frames.
    /// Keeps latency bounded under network jitter without unbounded memory growth.
    /// </summary>
    public sealed class MicJitterBuffer
    {
        private readonly ConcurrentQueue<byte[]> _frames = new();
        private readonly int _maxFrames;
        private int _count;
        private long _droppedFrames;

        public MicJitterBuffer(int maxFrames = 4)
        {
            _maxFrames = Math.Clamp(maxFrames, 1, 16);
        }

        public int Count => Volatile.Read(ref _count);
        public long DroppedFrames => Interlocked.Read(ref _droppedFrames);

        public void Enqueue(byte[] frame)
        {
            ArgumentNullException.ThrowIfNull(frame);
            while (Volatile.Read(ref _count) >= _maxFrames && _frames.TryDequeue(out _))
            {
                Interlocked.Decrement(ref _count);
                Interlocked.Increment(ref _droppedFrames);
            }
            _frames.Enqueue(frame);
            Interlocked.Increment(ref _count);
        }

        public bool TryDequeue(out byte[]? frame)
        {
            if (_frames.TryDequeue(out frame))
            {
                Interlocked.Decrement(ref _count);
                return true;
            }
            frame = null;
            return false;
        }
    }

    /// <summary>
    /// Receives 48 kHz 16-bit PCM mono audio frames (20 ms = 1920 bytes) over an authenticated
    /// WebSocket and plays them to a Windows virtual audio cable render endpoint (e.g. VB-Cable Input).
    /// Enforces a single active client and never persists or logs raw audio.
    /// </summary>
    public sealed class MicUplinkService : IMicUplinkService, IDisposable
    {
        public const int SampleRate = 48000;
        public const int BitsPerSample = 16;
        public const int Channels = 1;
        public const int FrameBytes = 1920; // 20 ms @ 48 kHz mono 16-bit
        public const int MaxFramePayloadBytes = 16384;
        private const string MissingCableMsg =
            "Nenhum cabo virtual de áudio (ex.: VB-Cable ou VoiceMeeter) foi encontrado no PC. " +
            "Instale o VB-Cable para usar o celular como microfone no Windows.";

        private readonly IMicUplinkSinkFactory _sinkFactory;
        private readonly ILogger<MicUplinkService>? _logger;
        private readonly SemaphoreSlim _sessionLock = new(1, 1);

        public MicUplinkService(
            IMicUplinkSinkFactory? sinkFactory = null,
            ILogger<MicUplinkService>? logger = null)
        {
            _sinkFactory = sinkFactory ?? new WasapiVirtualCableSinkFactory();
            _logger = logger;
        }

        public bool IsBusy => _sessionLock.CurrentCount == 0;

        public MicUplinkStatus GetStatus()
        {
            var cable = _sinkFactory.FindVirtualCable();
            if (cable is null)
            {
                return new MicUplinkStatus(
                    Ready: false,
                    Active: IsBusy,
                    DeviceId: null,
                    DeviceName: null,
                    MissingDriverMessage: MissingCableMsg);
            }

            return new MicUplinkStatus(
                Ready: true,
                Active: IsBusy,
                DeviceId: cable.Value.Id,
                DeviceName: cable.Value.Name);
        }

        public async Task ReceiveFromWebSocketAsync(
            WebSocket webSocket,
            CancellationToken cancellationToken,
            string? preferredDeviceId = null)
        {
            ArgumentNullException.ThrowIfNull(webSocket);

            if (!await _sessionLock.WaitAsync(0, cancellationToken))
            {
                throw new ScreenStreamBusyException("Já existe um celular transmitindo microfone para o PC.");
            }

            try
            {
                var cable = _sinkFactory.FindVirtualCable(preferredDeviceId);
                if (cable is null)
                {
                    if (webSocket.State == WebSocketState.Open)
                    {
                        await webSocket.CloseAsync(
                            WebSocketCloseStatus.PolicyViolation,
                            "VIRTUAL_AUDIO_CABLE_MISSING",
                            CancellationToken.None);
                    }
                    throw new InvalidOperationException(MissingCableMsg);
                }

                using var sink = _sinkFactory.CreateSink(cable.Value.Id);
                var jitter = new MicJitterBuffer(maxFrames: 4);
                using var frameAvailable = new SemaphoreSlim(0);
                using var sessionCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);

                var playbackTask = Task.Run(async () =>
                {
                    while (!sessionCts.IsCancellationRequested)
                    {
                        try
                        {
                            await frameAvailable.WaitAsync(sessionCts.Token);
                        }
                        catch (OperationCanceledException)
                        {
                            break;
                        }

                        while (jitter.TryDequeue(out var pcm) && pcm is not null)
                        {
                            sink.WritePcmFrame(pcm);
                        }
                    }

                    while (jitter.TryDequeue(out var remaining) && remaining is not null)
                    {
                        sink.WritePcmFrame(remaining);
                    }
                }, CancellationToken.None);

                var receiveBuffer = new byte[MaxFramePayloadBytes];
                using var frameStream = new MemoryStream();

                try
                {
                    while (webSocket.State == WebSocketState.Open && !cancellationToken.IsCancellationRequested)
                    {
                        frameStream.SetLength(0);
                        WebSocketReceiveResult result;
                        do
                        {
                            result = await webSocket.ReceiveAsync(
                                new ArraySegment<byte>(receiveBuffer),
                                cancellationToken);

                            if (result.MessageType == WebSocketMessageType.Close)
                            {
                                return;
                            }

                            if (result.MessageType == WebSocketMessageType.Binary && result.Count > 0)
                            {
                                if (frameStream.Length + result.Count <= MaxFramePayloadBytes)
                                {
                                    frameStream.Write(receiveBuffer, 0, result.Count);
                                }
                            }
                        }
                        while (!result.EndOfMessage);

                        if (result.MessageType == WebSocketMessageType.Binary && frameStream.Length > 0)
                        {
                            jitter.Enqueue(frameStream.ToArray());
                            frameAvailable.Release();
                        }
                    }
                }
                catch (WebSocketException ex)
                {
                    _logger?.LogDebug(ex, "MicUplinkService: WebSocket encerrado");
                }
                finally
                {
                    sessionCts.Cancel();
                    try { await playbackTask; }
                    catch (OperationCanceledException) { }
                }
            }
            finally
            {
                _sessionLock.Release();
            }
        }

        public void Dispose()
        {
            _sessionLock.Dispose();
        }

        private sealed class WasapiVirtualCableSinkFactory : IMicUplinkSinkFactory
        {
            public (string Id, string Name)? FindVirtualCable(string? preferredDeviceId = null)
            {
                if (!OperatingSystem.IsWindows())
                    return null;
                if (!string.IsNullOrWhiteSpace(preferredDeviceId))
                {
                    var outputs = DefaultAudioEndpoint.List(input: false);
                    var match = outputs.Find(d => string.Equals(d.Id, preferredDeviceId.Trim(), StringComparison.OrdinalIgnoreCase));
                    if (!string.IsNullOrEmpty(match.Id))
                        return match;
                }
                return DefaultAudioEndpoint.FindVirtualCableRenderEndpoint();
            }

            public IMicUplinkSink CreateSink(string deviceId)
            {
                return new WasapiVirtualCableSink(deviceId);
            }
        }

        private sealed class WasapiVirtualCableSink : IMicUplinkSink
        {
            private readonly MMDeviceEnumerator _enumerator;
            private readonly MMDevice _device;
            private readonly BufferedWaveProvider _provider;
            private readonly WasapiOut _output;

            public WasapiVirtualCableSink(string deviceId)
            {
                _enumerator = new MMDeviceEnumerator();
                _device = _enumerator.GetDevice(deviceId);
                var format = new WaveFormat(SampleRate, BitsPerSample, Channels);
                _provider = new BufferedWaveProvider(format)
                {
                    BufferDuration = TimeSpan.FromMilliseconds(200),
                    DiscardOnBufferOverflow = true,
                    ReadFully = true,
                };
                _output = new WasapiOut(_device, AudioClientShareMode.Shared, useEventSync: true, latency: 40);
                _output.Init(_provider);
                _output.Play();
            }

            public void WritePcmFrame(ReadOnlySpan<byte> pcmBytes)
            {
                if (pcmBytes.IsEmpty) return;
                _provider.AddSamples(pcmBytes.ToArray(), 0, pcmBytes.Length);
            }

            public void Dispose()
            {
#pragma warning disable CA1031 // Best-effort WASAPI stop during dispose
                try { _output.Stop(); } catch (Exception) { }
#pragma warning restore CA1031
                _output.Dispose();
                _device.Dispose();
                _enumerator.Dispose();
            }
        }
    }
}
