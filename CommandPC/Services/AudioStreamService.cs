using System;
using System.Collections.Generic;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

namespace Command.Services
{
    public interface IAudioStreamService
    {
        bool IsBusy { get; }
        Task StreamToWebSocketAsync(WebSocket webSocket, CancellationToken cancellationToken);
    }

    /// <summary>
    /// Captura o áudio do sistema Windows via WASAPI Loopback e transmite frames PCM 16-bit
    /// estéreo 48 kHz de 20 ms sobre um WebSocket autenticado, limitando a 1 cliente ativo
    /// e descartando frames antigos em caso de backpressure.
    /// </summary>
    public sealed class AudioStreamService : IAudioStreamService, IDisposable
    {
        public const int TargetSampleRate = 48000;
        public const int TargetChannels = 2;
        public const int TargetBitsPerSample = 16;
        public const int ChunkDurationMs = 20;
        public const int ChunkBytes = TargetSampleRate * TargetChannels * (TargetBitsPerSample / 8) * ChunkDurationMs / 1000; // 3840 bytes
        private const int MaxQueuedFrames = 2; // 40ms cap

        private readonly SemaphoreSlim _activeStreamLock = new(1, 1);

        public bool IsBusy => _activeStreamLock.CurrentCount == 0;

        public async Task StreamToWebSocketAsync(WebSocket webSocket, CancellationToken cancellationToken)
        {
            if (webSocket == null) throw new ArgumentNullException(nameof(webSocket));

            if (!await _activeStreamLock.WaitAsync(0, cancellationToken))
            {
                throw new ScreenStreamBusyException("Já existe um cliente recebendo o áudio do PC.");
            }

            using var linkedCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            var ct = linkedCts.Token;

            var channel = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(MaxQueuedFrames)
            {
                SingleReader = true,
                SingleWriter = false,
                FullMode = BoundedChannelFullMode.DropOldest,
            });

            WasapiLoopbackCapture? capture = null;
            try
            {
                capture = new WasapiLoopbackCapture();
                var sourceFormat = capture.WaveFormat;
                var chunker = new PcmFrameChunker(ChunkBytes);

                capture.DataAvailable += (_, args) =>
                {
                    if (args.BytesRecorded <= 0 || ct.IsCancellationRequested) return;
                    var pcm16 = PcmAudioConverter.ConvertToTargetPcm16(args.Buffer, args.BytesRecorded, sourceFormat);
                    if (pcm16.Length == 0) return;

                    foreach (var frame in chunker.Push(pcm16))
                    {
                        channel.Writer.TryWrite(frame);
                    }
                };

                capture.RecordingStopped += (_, _) =>
                {
                    channel.Writer.TryComplete();
                };

                capture.StartRecording();

                // Monitora fechamento iniciado pelo cliente sem bloquear o envio.
                var receiveTask = DrainClientUntilCloseAsync(webSocket, linkedCts);

                try
                {
                    await foreach (var frame in channel.Reader.ReadAllAsync(ct))
                    {
                        if (webSocket.State != WebSocketState.Open) break;
                        await webSocket.SendAsync(
                            new ArraySegment<byte>(frame),
                            WebSocketMessageType.Binary,
                            endOfMessage: true,
                            ct);
                    }
                }
                catch (OperationCanceledException)
                {
                    // Encerramento esperado pelo cliente ou servidor.
                }
                catch (WebSocketException)
                {
                    // Cliente desconectou abruptamente.
                }
                finally
                {
                    linkedCts.Cancel();
                    try
                    {
                        await receiveTask;
                    }
                    catch (OperationCanceledException) { }
                    catch (WebSocketException) { }
                }
            }
            finally
            {
                if (capture != null)
                {
                    try { capture.StopRecording(); }
                    catch (InvalidOperationException) { }
                    catch (COMException) { }
                    capture.Dispose();
                }

                channel.Writer.TryComplete();

                if (webSocket.State == WebSocketState.Open || webSocket.State == WebSocketState.CloseReceived)
                {
                    try
                    {
                        using var closeCts = new CancellationTokenSource(TimeSpan.FromSeconds(1));
                        await webSocket.CloseAsync(WebSocketCloseStatus.NormalClosure, "Audio stream ended", closeCts.Token);
                    }
                    catch (OperationCanceledException) { }
                    catch (WebSocketException) { }
                }

                _activeStreamLock.Release();
            }
        }

        private static async Task DrainClientUntilCloseAsync(WebSocket webSocket, CancellationTokenSource linkedCts)
        {
            var buffer = new byte[256];
            try
            {
                while (!linkedCts.IsCancellationRequested && webSocket.State == WebSocketState.Open)
                {
                    var result = await webSocket.ReceiveAsync(new ArraySegment<byte>(buffer), linkedCts.Token);
                    if (result.MessageType == WebSocketMessageType.Close)
                    {
                        linkedCts.Cancel();
                        break;
                    }
                }
            }
            catch (OperationCanceledException) { }
            catch (WebSocketException)
            {
                linkedCts.Cancel();
            }
        }

        public void Dispose()
        {
            _activeStreamLock.Dispose();
        }
    }

    /// <summary>
    /// Converte buffers de captura WASAPI (tipicamente IEEE float 32-bit, qualquer taxa/canais)
    /// em PCM 16-bit estéreo 48 kHz para transmissão ao cliente Android.
    /// </summary>
    public static class PcmAudioConverter
    {
        public static byte[] ConvertToTargetPcm16(byte[] buffer, int bytesRecorded, WaveFormat sourceFormat)
        {
            if (buffer == null || bytesRecorded <= 0 || sourceFormat == null)
            {
                return Array.Empty<byte>();
            }

            if (sourceFormat.Encoding == WaveFormatEncoding.Pcm
                && sourceFormat.BitsPerSample == AudioStreamService.TargetBitsPerSample
                && sourceFormat.SampleRate == AudioStreamService.TargetSampleRate
                && sourceFormat.Channels == AudioStreamService.TargetChannels)
            {
                var copy = new byte[bytesRecorded];
                Buffer.BlockCopy(buffer, 0, copy, 0, bytesRecorded);
                return copy;
            }

            var buffered = new BufferedWaveProvider(sourceFormat)
            {
                BufferLength = Math.Max(bytesRecorded * 2, 4096),
                ReadFully = false,
            };
            buffered.AddSamples(buffer, 0, bytesRecorded);

            ISampleProvider sampleProvider = buffered.ToSampleProvider();

            if (sourceFormat.Channels == 1)
            {
                sampleProvider = new MonoToStereoSampleProvider(sampleProvider);
            }
            else if (sourceFormat.Channels > 2)
            {
                sampleProvider = new MultiChannelToStereoSampleProvider(sampleProvider);
            }

            if (sourceFormat.SampleRate != AudioStreamService.TargetSampleRate)
            {
                sampleProvider = new WdlResamplingSampleProvider(sampleProvider, AudioStreamService.TargetSampleRate);
            }

            var output = new List<byte>(bytesRecorded);
            var floatBuf = new float[2048];
            int read;
            while ((read = sampleProvider.Read(floatBuf, 0, floatBuf.Length)) > 0)
            {
                for (int i = 0; i < read; i++)
                {
                    float clamped = Math.Clamp(floatBuf[i], -1.0f, 1.0f);
                    short sample = (short)Math.Round(clamped * short.MaxValue);
                    output.Add((byte)(sample & 0xFF));
                    output.Add((byte)((sample >> 8) & 0xFF));
                }
            }

            return output.ToArray();
        }

        private sealed class MultiChannelToStereoSampleProvider : ISampleProvider
        {
            private readonly ISampleProvider _source;
            private readonly int _sourceChannels;
            private float[] _sourceBuffer = Array.Empty<float>();

            public MultiChannelToStereoSampleProvider(ISampleProvider source)
            {
                _source = source;
                _sourceChannels = source.WaveFormat.Channels;
                WaveFormat = WaveFormat.CreateIeeeFloatWaveFormat(source.WaveFormat.SampleRate, 2);
            }

            public WaveFormat WaveFormat { get; }

            public int Read(float[] buffer, int offset, int count)
            {
                int framesRequested = count / 2;
                int sourceSamplesNeeded = framesRequested * _sourceChannels;
                if (_sourceBuffer.Length < sourceSamplesNeeded)
                {
                    _sourceBuffer = new float[sourceSamplesNeeded];
                }

                int sourceRead = _source.Read(_sourceBuffer, 0, sourceSamplesNeeded);
                int framesRead = sourceRead / _sourceChannels;
                for (int f = 0; f < framesRead; f++)
                {
                    int srcBase = f * _sourceChannels;
                    buffer[offset + f * 2] = _sourceBuffer[srcBase];
                    buffer[offset + f * 2 + 1] = _sourceBuffer[srcBase + 1];
                }

                return framesRead * 2;
            }
        }
    }

    /// <summary>
    /// Agrupa bytes PCM em pacotes fixos (ex.: 3840 bytes = 20 ms a 48 kHz estéreo 16-bit).
    /// </summary>
    public sealed class PcmFrameChunker
    {
        private readonly int _chunkSize;
        private readonly byte[] _accumulator;
        private int _buffered;

        public PcmFrameChunker(int chunkSize)
        {
            if (chunkSize <= 0) throw new ArgumentOutOfRangeException(nameof(chunkSize));
            _chunkSize = chunkSize;
            _accumulator = new byte[chunkSize];
        }

        public IReadOnlyList<byte[]> Push(ReadOnlySpan<byte> data)
        {
            if (data.IsEmpty) return Array.Empty<byte[]>();

            var frames = new List<byte[]>();
            int offset = 0;

            while (offset < data.Length)
            {
                int needed = _chunkSize - _buffered;
                int toCopy = Math.Min(needed, data.Length - offset);
                data.Slice(offset, toCopy).CopyTo(_accumulator.AsSpan(_buffered, toCopy));
                _buffered += toCopy;
                offset += toCopy;

                if (_buffered == _chunkSize)
                {
                    var frame = new byte[_chunkSize];
                    Buffer.BlockCopy(_accumulator, 0, frame, 0, _chunkSize);
                    frames.Add(frame);
                    _buffered = 0;
                }
            }

            return frames;
        }
    }
}
