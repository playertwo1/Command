using System;
using System.Buffers;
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

            var channel = Channel.CreateBounded<byte[]>(
                new BoundedChannelOptions(MaxQueuedFrames)
                {
                    SingleReader = true,
                    SingleWriter = false,
                    FullMode = BoundedChannelFullMode.DropOldest,
                },
                itemDropped: static dropped => ArrayPool<byte>.Shared.Return(dropped));

            WasapiLoopbackCapture? capture = null;
            try
            {
                capture = new WasapiLoopbackCapture();
                var converter = new PcmStreamConverter(capture.WaveFormat);
                var chunker = new PcmFrameChunker(ChunkBytes);

                capture.DataAvailable += (_, args) =>
                {
                    if (args.BytesRecorded <= 0 || ct.IsCancellationRequested) return;
                    var pcm16 = converter.Convert(args.Buffer, args.BytesRecorded);
                    if (pcm16.IsEmpty) return;

                    chunker.Push(pcm16, ArrayPool<byte>.Shared, frame =>
                    {
                        if (!channel.Writer.TryWrite(frame))
                        {
                            ArrayPool<byte>.Shared.Return(frame);
                        }
                    });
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
                        try
                        {
                            if (webSocket.State != WebSocketState.Open) break;
                            await webSocket.SendAsync(
                                new ArraySegment<byte>(frame, 0, ChunkBytes),
                                WebSocketMessageType.Binary,
                                endOfMessage: true,
                                ct);
                        }
                        finally
                        {
                            ArrayPool<byte>.Shared.Return(frame);
                        }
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
                while (channel.Reader.TryRead(out var leftover))
                {
                    ArrayPool<byte>.Shared.Return(leftover);
                }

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
    /// Conversor com estado reutilizado durante toda uma sessão de streaming de áudio.
    /// Evita realocar o pipeline NAudio a cada callback WASAPI (10 ms) e preserva o estado
    /// do filtro de resampling (WdlResamplingSampleProvider) entre chunks.
    /// </summary>
    public sealed class PcmStreamConverter
    {
        private readonly bool _isDirectPcm16Stereo48k;
        private readonly bool _isDirectFloat32Stereo48k;
        private readonly bool _isResampling;
        private readonly int _sourceSampleRate;
        private readonly int _sourceBlockAlign;
        private readonly BufferedWaveProvider? _buffered;
        private readonly ISampleProvider? _sampleProvider;
        private readonly float[] _floatScratch;
        private byte[] _outputBuffer;

        public PcmStreamConverter(WaveFormat sourceFormat)
        {
            if (sourceFormat == null) throw new ArgumentNullException(nameof(sourceFormat));

            _sourceSampleRate = sourceFormat.SampleRate;
            _sourceBlockAlign = Math.Max(1, sourceFormat.BlockAlign);

            _isDirectPcm16Stereo48k =
                sourceFormat.Encoding == WaveFormatEncoding.Pcm
                && sourceFormat.BitsPerSample == AudioStreamService.TargetBitsPerSample
                && sourceFormat.SampleRate == AudioStreamService.TargetSampleRate
                && sourceFormat.Channels == AudioStreamService.TargetChannels;

            _isDirectFloat32Stereo48k =
                sourceFormat.Encoding == WaveFormatEncoding.IeeeFloat
                && sourceFormat.BitsPerSample == 32
                && sourceFormat.SampleRate == AudioStreamService.TargetSampleRate
                && sourceFormat.Channels == AudioStreamService.TargetChannels;

            if (_isDirectPcm16Stereo48k || _isDirectFloat32Stereo48k)
            {
                _floatScratch = Array.Empty<float>();
                _outputBuffer = _isDirectFloat32Stereo48k ? new byte[AudioStreamService.ChunkBytes * 2] : Array.Empty<byte>();
                return;
            }

            int bufferLength = Math.Max(sourceFormat.AverageBytesPerSecond, 65536);
            int align = Math.Max(1, sourceFormat.BlockAlign);
            bufferLength -= bufferLength % align;
            if (bufferLength < align) bufferLength = align * 1024;

            _buffered = new BufferedWaveProvider(sourceFormat)
            {
                BufferLength = bufferLength,
                ReadFully = false,
            };

            ISampleProvider provider = _buffered.ToSampleProvider();
            if (sourceFormat.Channels == 1)
            {
                provider = new MonoToStereoSampleProvider(provider);
            }
            else if (sourceFormat.Channels > 2)
            {
                provider = new MultiChannelToStereoSampleProvider(provider);
            }

            if (sourceFormat.SampleRate != AudioStreamService.TargetSampleRate)
            {
                _isResampling = true;
                provider = new WdlResamplingSampleProvider(provider, AudioStreamService.TargetSampleRate);
            }

            _sampleProvider = provider;
            _floatScratch = new float[2048];
            _outputBuffer = new byte[AudioStreamService.ChunkBytes * 2];
        }

        public ReadOnlySpan<byte> Convert(byte[] buffer, int bytesRecorded)
        {
            if (buffer == null || bytesRecorded <= 0)
            {
                return ReadOnlySpan<byte>.Empty;
            }

            if (_isDirectPcm16Stereo48k)
            {
                return buffer.AsSpan(0, bytesRecorded);
            }

            if (_isDirectFloat32Stereo48k)
            {
                int sampleCount = bytesRecorded / sizeof(float);
                if (sampleCount <= 0) return ReadOnlySpan<byte>.Empty;

                int outBytes = sampleCount * sizeof(short);
                EnsureOutputCapacity(outBytes);

                var floats = MemoryMarshal.Cast<byte, float>(buffer.AsSpan(0, sampleCount * sizeof(float)));
                var shorts = MemoryMarshal.Cast<byte, short>(_outputBuffer.AsSpan(0, outBytes));
                for (int i = 0; i < sampleCount; i++)
                {
                    float clamped = Math.Clamp(floats[i], -1.0f, 1.0f);
                    shorts[i] = (short)Math.Round(clamped * short.MaxValue);
                }

                return _outputBuffer.AsSpan(0, outBytes);
            }

            int totalOutBytes = 0;
            int offset = 0;
            int maxSegment = _buffered!.BufferLength;
            while (offset < bytesRecorded)
            {
                int space = _buffered.BufferLength - _buffered.BufferedBytes;
                int toAdd = Math.Min(bytesRecorded - offset, Math.Max(space, maxSegment));
                if (space <= 0)
                {
                    DrainPipeline(ref totalOutBytes);
                    space = _buffered.BufferLength - _buffered.BufferedBytes;
                    if (space <= 0)
                    {
                        _buffered.ClearBuffer();
                        space = _buffered.BufferLength;
                    }
                    toAdd = Math.Min(bytesRecorded - offset, space);
                }

                _buffered.AddSamples(buffer, offset, toAdd);
                offset += toAdd;
                DrainPipeline(ref totalOutBytes);
            }

            return _outputBuffer.AsSpan(0, totalOutBytes);
        }

        private void DrainPipeline(ref int totalOutBytes)
        {
            while (true)
            {
                int samplesToRead = _floatScratch.Length;
                if (_isResampling)
                {
                    int availableInputFrames = _buffered!.BufferedBytes / _sourceBlockAlign;
                    // Leave a small margin so WdlResampler.ResamplePrepare never underflows
                    // BufferedWaveProvider mid-chunk and injects boundary clicks.
                    int safeInputFrames = availableInputFrames - 2;
                    if (safeInputFrames <= 0) break;

                    int maxOutFrames = (int)((long)safeInputFrames * AudioStreamService.TargetSampleRate / _sourceSampleRate);
                    if (maxOutFrames <= 0) break;

                    samplesToRead = Math.Min(_floatScratch.Length, maxOutFrames * AudioStreamService.TargetChannels);
                    samplesToRead -= samplesToRead % AudioStreamService.TargetChannels;
                    if (samplesToRead <= 0) break;
                }

                int read = _sampleProvider!.Read(_floatScratch, 0, samplesToRead);
                if (read <= 0) break;

                int needed = totalOutBytes + (read * sizeof(short));
                EnsureOutputCapacity(needed);
                var shorts = MemoryMarshal.Cast<byte, short>(_outputBuffer.AsSpan(totalOutBytes, read * sizeof(short)));
                for (int i = 0; i < read; i++)
                {
                    float clamped = Math.Clamp(_floatScratch[i], -1.0f, 1.0f);
                    shorts[i] = (short)Math.Round(clamped * short.MaxValue);
                }
                totalOutBytes = needed;
            }
        }

        private void EnsureOutputCapacity(int requiredBytes)
        {
            if (_outputBuffer.Length < requiredBytes)
            {
                int newSize = Math.Max(requiredBytes, _outputBuffer.Length * 2);
                _outputBuffer = new byte[newSize];
            }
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

            var converter = new PcmStreamConverter(sourceFormat);
            var span = converter.Convert(buffer, bytesRecorded);
            return span.IsEmpty ? Array.Empty<byte>() : span.ToArray();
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

        /// <summary>
        /// Emite frames completos em buffers alugados de <paramref name="pool"/> sem alocar
        /// arrays ou listas intermediárias. O chamador assume a propriedade de devolver cada
        /// buffer recebido em <paramref name="onFrame"/> ao pool.
        /// </summary>
        public void Push(ReadOnlySpan<byte> data, ArrayPool<byte> pool, Action<byte[]> onFrame)
        {
            if (pool == null) throw new ArgumentNullException(nameof(pool));
            if (onFrame == null) throw new ArgumentNullException(nameof(onFrame));
            if (data.IsEmpty) return;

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
                    var frame = pool.Rent(_chunkSize);
                    Buffer.BlockCopy(_accumulator, 0, frame, 0, _chunkSize);
                    _buffered = 0;
                    try
                    {
                        onFrame(frame);
                    }
                    catch
                    {
                        pool.Return(frame);
                        throw;
                    }
                }
            }
        }
    }
}
