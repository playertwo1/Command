using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Command.Services.Video;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public sealed class H264ScreenStreamTests
    {
        [Fact]
        public void Profiles_Negotiate_ReturnsWsH264_WhenHostEncoderIsAvailable()
        {
            var result = StreamProfileCatalog.Negotiate(
                StreamQualityProfile.Fluid60,
                clientRequestsWebRtc: false,
                hostWebRtcBenchmarked: false,
                clientSupportsH264: true,
                hostH264Available: true);

            Assert.Equal("ws-h264", result.SelectedTransport);
            Assert.True(result.H264Enabled);
            Assert.Equal("/api/v1/stream/h264", result.H264Endpoint);
            Assert.Null(result.FallbackReason);
            Assert.NotNull(result.SupportedTransports);
            Assert.Contains("ws-h264", result.SupportedTransports);
            Assert.Contains("mjpeg", result.SupportedTransports);
            Assert.Equal(StreamQualityProfile.Fluid60, result.ActiveProfile.Id);
            Assert.Equal(60, result.ActiveProfile.Fps);
            Assert.True(result.ActiveProfile.BitrateKbps >= 6000);
            Assert.Contains(result.AvailableProfiles, p => p.Id == StreamQualityProfile.Smooth30 && p.Fps == 30 && p.BitrateKbps > 0);
            Assert.Contains(result.AvailableProfiles, p => p.Id == StreamQualityProfile.Fluid60 && p.Fps == 60 && p.BitrateKbps > 0);
        }

        [Fact]
        public void Profiles_Negotiate_FallsBackToMjpeg_WhenHostEncoderIsUnavailable()
        {
            var result = StreamProfileCatalog.Negotiate(
                StreamQualityProfile.Smooth30,
                clientRequestsWebRtc: false,
                hostWebRtcBenchmarked: false,
                clientSupportsH264: true,
                hostH264Available: false);

            Assert.Equal("mjpeg", result.SelectedTransport);
            Assert.False(result.H264Enabled);
            Assert.Equal("H264_ENCODER_UNAVAILABLE", result.FallbackReason);
            Assert.Equal(StreamQualityProfile.Crisp, result.ActiveProfile.Id);
            Assert.DoesNotContain(result.AvailableProfiles, p => p.Codec == "h264");
        }

        [Fact]
        public void Controller_GetProfiles_ReflectsHostH264Availability()
        {
            var mockService = new Mock<IScreenStreamService>();
            mockService.SetupGet(s => s.IsH264Available).Returns(true);
            var controller = new ScreenStreamController(mockService.Object);

            var ok = Assert.IsType<OkObjectResult>(controller.GetProfiles(StreamQualityProfile.Smooth30, preferWebRtc: false, preferH264: true).Result);
            var payload = Assert.IsType<TransportNegotiationResult>(ok.Value);
            Assert.Equal("ws-h264", payload.SelectedTransport);
            Assert.True(payload.H264Enabled);

            var fallbackOk = Assert.IsType<OkObjectResult>(controller.GetProfiles(StreamQualityProfile.Smooth30, preferWebRtc: false, preferH264: false).Result);
            var fallbackPayload = Assert.IsType<TransportNegotiationResult>(fallbackOk.Value);
            Assert.Equal("mjpeg", fallbackPayload.SelectedTransport);
        }

        [Fact]
        public void PacketFraming_PacksAndUnpacksLengthPrefixedAnnexBAndDetectsNalFlags()
        {
            // Annex-B SPS (0x67 -> type 7) + IDR (0x65 -> type 5)
            byte[] annexB = { 0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00, 0x1E, 0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84 };
            var detected = H264PacketFraming.DetectFlags(annexB);
            Assert.True((detected & H264PacketFlags.Config) != 0);
            Assert.True((detected & H264PacketFlags.KeyFrame) != 0);

            byte[] packet = H264PacketFraming.Pack(annexB, detected, timestampUs: 123456789L);
            Assert.Equal(H264PacketFraming.HeaderBytes + annexB.Length, packet.Length);

            bool ok = H264PacketFraming.TryUnpack(packet, out uint length, out var flags, out long pts, out var payload);
            Assert.True(ok);
            Assert.Equal((uint)annexB.Length, length);
            Assert.Equal(detected, flags);
            Assert.Equal(123456789L, pts);
            Assert.True(payload.SequenceEqual(annexB));
        }

        [Fact]
        public void AdaptiveBitrateController_StepsDownOnBackpressureAndRequestsIdrThenRecovers()
        {
            var adaptive = new AdaptiveBitrateController(targetFps: 60, targetBitrateKbps: 8000);

            var dropResult = adaptive.RecordFrameDrop();
            Assert.True(dropResult.Changed);
            Assert.True(dropResult.RequestIdr);
            Assert.True(dropResult.CurrentBitrateKbps < 8000);

            int afterDrop = dropResult.CurrentBitrateKbps;

            // 3 consecutive slow sends trigger websocket backpressure step-down
            AdaptiveStepResult slowResult = default;
            for (int i = 0; i < 3; i++)
            {
                slowResult = adaptive.RecordSendDuration(TimeSpan.FromMilliseconds(95));
            }
            Assert.True(slowResult.Changed);
            Assert.True(slowResult.RequestIdr);
            Assert.True(slowResult.CurrentBitrateKbps < afterDrop);
            Assert.True(slowResult.CurrentFps < 60);

            // Sustained healthy sends gradually recover bitrate and FPS
            int reducedBitrate = adaptive.CurrentBitrateKbps;
            bool recovered = false;
            for (int i = 0; i < 200; i++)
            {
                var step = adaptive.RecordSendDuration(TimeSpan.FromMilliseconds(4));
                if (step.Changed && step.Reason == "network_recovery")
                {
                    recovered = true;
                    break;
                }
            }
            Assert.True(recovered);
            Assert.True(adaptive.CurrentBitrateKbps > reducedBitrate);
        }

        [Fact]
        public async Task SingleClientLock_RejectsConcurrentMjpegAndH264Clients()
        {
            var mockCapture = new Mock<IDesktopCaptureProvider>();
            mockCapture.Setup(c => c.CheckSessionStateAsync(It.IsAny<CancellationToken>())).ReturnsAsync(DesktopSessionState.Ready);
            mockCapture.Setup(c => c.CapturePreviewAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new byte[] { 0xFF, 0xD8, 0xFF, 0xD9 });

            var h264Started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var mockPipeline = new Mock<IH264VideoStreamPipeline>();
            mockPipeline.SetupGet(p => p.IsEncoderAvailable).Returns(true);
            mockPipeline.Setup(p => p.StreamAsync(It.IsAny<WebSocket>(), It.IsAny<H264StreamOptions>(), It.IsAny<CancellationToken>()))
                .Returns(async (WebSocket _, H264StreamOptions _, CancellationToken ct) =>
                {
                    h264Started.TrySetResult();
                    await Task.Delay(Timeout.Infinite, ct);
                });

            var service = new ScreenStreamService(mockCapture.Object, NullLogger<ScreenStreamService>.Instance, mockPipeline.Object);
            using var ws = new FakeWebSocket();
            using var cts = new CancellationTokenSource();

            var h264Task = Task.Run(() => service.StreamH264ToWebSocketAsync(ws, new H264StreamOptions(), cts.Token));
            await h264Started.Task.WaitAsync(TimeSpan.FromSeconds(2));
            Assert.True(service.IsStreamingActive);

            // Second client over MJPEG gets ScreenStreamBusyException
            using var ms = new MemoryStream();
            await Assert.ThrowsAsync<ScreenStreamBusyException>(() =>
                service.WriteStreamAsync(ms, 10, 70, 0.67, CancellationToken.None));

            // Controller StreamH264 also returns HTTP 409 STREAM_BUSY
            var controller = new ScreenStreamController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() }
            };
            var conflict = Assert.IsType<ConflictObjectResult>(await controller.StreamH264());
            Assert.Equal(409, conflict.StatusCode);

            cts.Cancel();
            await h264Task;
            Assert.False(service.IsStreamingActive);
        }

        [Fact]
        public async Task Pipeline_StreamsAnnexBFrames_HandlesLockResumeAndLiveReconfigure()
        {
            var captureSource = new FakeCaptureSource();
            var encoder = new FakeH264Encoder();
            var pipeline = new H264VideoStreamPipeline(
                () => captureSource,
                () => encoder,
                () => (true, true),
                NullLogger<H264VideoStreamPipeline>.Instance);

            using var ws = new FakeWebSocket();
            ws.EnqueueIncomingText(JsonSerializer.Serialize(new
            {
                type = "reconfigure",
                fps = 60,
                bitrateKbps = 8000,
                maxShortSide = 1080,
                displayId = "DISPLAY2"
            }));

            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var streamTask = pipeline.StreamAsync(ws, new H264StreamOptions(Fps: 30, BitrateKbps: 4500, MaxShortSide: 720, DisplayId: "DISPLAY1"), cts.Token);

            // Wait for initial config + binary frame
            await WaitUntilAsync(() => ws.SentBinaryMessages.Count >= 1 && ws.SentTextMessages.Any(m => m.Contains("\"type\":\"config\"")), TimeSpan.FromSeconds(3));

            // Simulate Windows lock / UAC
            captureSource.SessionState = DesktopSessionState.SessionLocked;
            await WaitUntilAsync(() => ws.SentTextMessages.Any(m => m.Contains("\"SessionLocked\"")), TimeSpan.FromSeconds(3));

            int idrCountBeforeUnlock = encoder.KeyFrameRequests;
            captureSource.SessionState = DesktopSessionState.Ready;
            await WaitUntilAsync(() => ws.SentTextMessages.Any(m => m.Contains("\"state\":\"Ready\"")), TimeSpan.FromSeconds(3));
            Assert.True(encoder.KeyFrameRequests > idrCountBeforeUnlock);

            // Verify reconfigure updated rate control
            await WaitUntilAsync(() => encoder.RateUpdates.Any(u => u.Fps == 60 && u.BitrateKbps == 8000), TimeSpan.FromSeconds(2));

            cts.Cancel();
            await streamTask;

            // Verify binary packet framing
            Assert.True(ws.SentBinaryMessages.TryPeek(out var firstPacket));
            AssertValidKeyFramePacket(firstPacket);
        }

        [Fact]
        public void MfNative_VTableSlots_MatchWindowsSdkHeaders()
        {
            Assert.Equal(33, MediaFoundationH264Encoder.MfNative.SlotActivateObject);
            Assert.Equal(7, MediaFoundationH264Encoder.MfNative.SlotAttributesGetUINT32);
            Assert.Equal(21, MediaFoundationH264Encoder.MfNative.SlotAttributesSetUINT32);
            Assert.Equal(22, MediaFoundationH264Encoder.MfNative.SlotAttributesSetUINT64);
            Assert.Equal(24, MediaFoundationH264Encoder.MfNative.SlotAttributesSetGUID);
            Assert.Equal(7, MediaFoundationH264Encoder.MfNative.SlotTransformGetOutputStreamInfo);
            Assert.Equal(8, MediaFoundationH264Encoder.MfNative.SlotTransformGetAttributes);
            Assert.Equal(15, MediaFoundationH264Encoder.MfNative.SlotTransformSetInputType);
            Assert.Equal(16, MediaFoundationH264Encoder.MfNative.SlotTransformSetOutputType);
            Assert.Equal(23, MediaFoundationH264Encoder.MfNative.SlotTransformProcessMessage);
            Assert.Equal(24, MediaFoundationH264Encoder.MfNative.SlotTransformProcessInput);
            Assert.Equal(25, MediaFoundationH264Encoder.MfNative.SlotTransformProcessOutput);
            Assert.Equal(9, MediaFoundationH264Encoder.MfNative.SlotCodecApiSetValue);
            Assert.Equal(3, MediaFoundationH264Encoder.MfNative.SlotBufferLock);
            Assert.Equal(4, MediaFoundationH264Encoder.MfNative.SlotBufferUnlock);
            Assert.Equal(6, MediaFoundationH264Encoder.MfNative.SlotBufferSetCurrentLength);
            Assert.Equal(36, MediaFoundationH264Encoder.MfNative.SlotSampleSetSampleTime);
            Assert.Equal(38, MediaFoundationH264Encoder.MfNative.SlotSampleSetSampleDuration);
            Assert.Equal(41, MediaFoundationH264Encoder.MfNative.SlotSampleConvertToContiguousBuffer);
            Assert.Equal(42, MediaFoundationH264Encoder.MfNative.SlotSampleAddBuffer);
        }

        [Theory]
        [InlineData(2, 2, 8)]
        [InlineData(6, 4, 28)]
        [InlineData(14, 6, 64)]
        [InlineData(32, 16, 132)]
        [InlineData(66, 18, 272)]
        public void ConvertBgraToNv12_SimdMatchesReferenceScalarByteForByte(int width, int height, int stride)
        {
            var bgra = new byte[stride * height];
            var rng = new Random(42 + width * 31 + height);
            rng.NextBytes(bgra);
            // Force boundary pixel values (0, 255) on first two pixels
            bgra[0] = 0; bgra[1] = 0; bgra[2] = 0; bgra[3] = 255;
            bgra[4] = 255; bgra[5] = 255; bgra[6] = 255; bgra[7] = 255;

            var actual = new byte[width * height * 3 / 2];
            var expected = new byte[width * height * 3 / 2];

            MediaFoundationH264Encoder.ConvertBgraToNv12(bgra, stride, width, height, actual);
            ReferenceConvertBgraToNv12Scalar(bgra, stride, width, height, expected);

            Assert.Equal(expected, actual);
        }

        [Fact]
        public void ConvertBgraToNv12_AndCopyAndScaleBgra_AllocateZeroBytesInSteadyState()
        {
            const int width = 128;
            const int height = 72;
            const int stride = width * 4;
            var bgra = new byte[stride * height];
            var nv12 = new byte[width * height * 3 / 2];

            // Warmup JIT and buffers
            MediaFoundationH264Encoder.ConvertBgraToNv12(bgra, stride, width, height, nv12);

            long beforeConvert = GC.GetAllocatedBytesForCurrentThread();
            for (int i = 0; i < 10; i++)
            {
                MediaFoundationH264Encoder.ConvertBgraToNv12(bgra, stride, width, height, nv12);
            }
            long afterConvert = GC.GetAllocatedBytesForCurrentThread();
            Assert.Equal(0, afterConvert - beforeConvert);

            var mockCapture = new Mock<IDesktopCaptureProvider>();
            using var source = new DxgiDesktopDuplicationSource(mockCapture.Object, NullLogger.Instance);
            var handle = System.Runtime.InteropServices.GCHandle.Alloc(bgra, System.Runtime.InteropServices.GCHandleType.Pinned);
            try
            {
                IntPtr ptr = handle.AddrOfPinnedObject();
                var first = source.CopyAndScaleBgra(ptr, stride, width, height, maxShortSide: 36);
                var second = source.CopyAndScaleBgra(ptr, stride, width, height, maxShortSide: 36);
                Assert.Same(first.BgraPixels, second.BgraPixels);
                Assert.Equal(first.Width, second.Width);
                Assert.Equal(first.Height, second.Height);
            }
            finally
            {
                handle.Free();
            }
        }

        [Fact]
        public void MediaFoundationH264Encoder_WindowsSmokeTest_EncodesSyntheticFrameWhenAvailable()
        {
            if (!OperatingSystem.IsWindows())
            {
                return;
            }

            if (!MediaFoundationH264Encoder.ProbeAvailability(out _))
            {
                return;
            }

            using var encoder = new MediaFoundationH264Encoder(NullLogger.Instance);
            encoder.Configure(320, 180, 30, 1500);
            var bgra = new byte[320 * 180 * 4];
            H264EncodedFrame? encoded = null;
            for (int i = 0; i < 10 && encoded == null; i++)
            {
                encoded = encoder.Encode(new RawVideoFrame(bgra, 320, 180, 320 * 4, i * 33_333L));
            }
            // No crash / AccessViolationException during COM vtable dispatch
            Assert.True(encoded == null || encoded.AnnexBData.Length > 0);
        }

        private static void ReferenceConvertBgraToNv12Scalar(byte[] bgra, int stride, int width, int height, byte[] nv12)
        {
            int yPlaneSize = width * height;
            for (int y = 0; y < height; y++)
            {
                int rowOffset = y * stride;
                int yRowOffset = y * width;
                int uvRowOffset = yPlaneSize + ((y >> 1) * width);
                bool writeUvRow = (y & 1) == 0;

                for (int x = 0; x < width; x++)
                {
                    int px = rowOffset + (x * 4);
                    int b = bgra[px];
                    int g = bgra[px + 1];
                    int r = bgra[px + 2];

                    int yVal = ((66 * r + 129 * g + 25 * b + 128) >> 8) + 16;
                    nv12[yRowOffset + x] = (byte)Math.Clamp(yVal, 0, 255);

                    if (writeUvRow && (x & 1) == 0)
                    {
                        int uVal = ((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128;
                        int vVal = ((112 * r - 94 * g - 18 * b + 128) >> 8) + 128;
                        nv12[uvRowOffset + x] = (byte)Math.Clamp(uVal, 0, 255);
                        nv12[uvRowOffset + x + 1] = (byte)Math.Clamp(vVal, 0, 255);
                    }
                }
            }
        }

        private static void AssertValidKeyFramePacket(byte[] packet)
        {
            Assert.True(H264PacketFraming.TryUnpack(packet, out uint len, out var flags, out _, out var payload));
            Assert.True(len > 0);
            Assert.Equal((int)len, payload.Length);
            Assert.True((flags & H264PacketFlags.KeyFrame) != 0);
        }

        private static async Task WaitUntilAsync(Func<bool> predicate, TimeSpan timeout)
        {
            var deadline = DateTime.UtcNow + timeout;
            while (!predicate())
            {
                if (DateTime.UtcNow >= deadline)
                {
                    throw new TimeoutException("Timed out waiting for condition.");
                }
                await Task.Delay(20);
            }
        }

        private sealed class FakeCaptureSource : IH264FrameCaptureSource
        {
            private long _pts;
            private volatile int _sessionState = (int)DesktopSessionState.Ready;

            public DesktopSessionState SessionState
            {
                get => (DesktopSessionState)_sessionState;
                set => _sessionState = (int)value;
            }

            public Task<DesktopSessionState> CheckSessionStateAsync(CancellationToken cancellationToken)
                => Task.FromResult(SessionState);

            public Task<RawVideoFrame?> CaptureFrameAsync(string? displayId, int maxShortSide, int timeoutMs, CancellationToken cancellationToken)
            {
                long pts = Interlocked.Add(ref _pts, 16666);
                var frame = new RawVideoFrame(new byte[16 * 16 * 4], 16, 16, 16 * 4, pts);
                return Task.FromResult<RawVideoFrame?>(frame);
            }

            public void Dispose() { }
        }

        private sealed class FakeH264Encoder : IH264VideoEncoder
        {
            private int _keyFrameRequests;

            public bool IsHardwareAccelerated => true;
            public int KeyFrameRequests => Volatile.Read(ref _keyFrameRequests);
            public ConcurrentQueue<(int Fps, int BitrateKbps)> RateUpdates { get; } = new();

            public void Configure(int width, int height, int fps, int bitrateKbps)
            {
                RateUpdates.Enqueue((fps, bitrateKbps));
            }

            public void UpdateRateControl(int fps, int bitrateKbps)
            {
                RateUpdates.Enqueue((fps, bitrateKbps));
            }

            public void RequestKeyFrame() => Interlocked.Increment(ref _keyFrameRequests);

            public H264EncodedFrame? Encode(RawVideoFrame frame)
            {
                byte[] idr = { 0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00, 0x1E, 0x00, 0x00, 0x00, 0x01, 0x65, 0x88 };
                return new H264EncodedFrame(idr, IsKeyFrame: true, IsConfig: true, frame.TimestampUs, frame.Width, frame.Height);
            }

            public void Dispose() { }
        }

        private sealed class FakeWebSocket : WebSocket
        {
            private readonly ConcurrentQueue<byte[]> _incoming = new();
            private readonly SemaphoreSlim _incomingSignal = new(0);
            private volatile int _state = (int)WebSocketState.Open;

            public ConcurrentQueue<byte[]> SentBinaryMessages { get; } = new();
            public ConcurrentQueue<string> SentTextMessages { get; } = new();

            public void EnqueueIncomingText(string json)
            {
                _incoming.Enqueue(Encoding.UTF8.GetBytes(json));
                _incomingSignal.Release();
            }

            public override WebSocketCloseStatus? CloseStatus => State == WebSocketState.Closed ? WebSocketCloseStatus.NormalClosure : null;
            public override string? CloseStatusDescription => null;
            public override WebSocketState State => (WebSocketState)_state;
            public override string? SubProtocol => null;

            public override void Abort() => _state = (int)WebSocketState.Aborted;

            public override Task CloseAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
            {
                _state = (int)WebSocketState.Closed;
                return Task.CompletedTask;
            }

            public override Task CloseOutputAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
            {
                _state = (int)WebSocketState.Closed;
                return Task.CompletedTask;
            }

            public override void Dispose() => _incomingSignal.Dispose();

            public override async Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken cancellationToken)
            {
                await _incomingSignal.WaitAsync(cancellationToken);
                _incoming.TryDequeue(out var data);
                data ??= Array.Empty<byte>();
                data.CopyTo(buffer.Array!, buffer.Offset);
                return new WebSocketReceiveResult(data.Length, WebSocketMessageType.Text, endOfMessage: true);
            }

            public override Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType messageType, bool endOfMessage, CancellationToken cancellationToken)
            {
                var copy = new byte[buffer.Count];
                Buffer.BlockCopy(buffer.Array!, buffer.Offset, copy, 0, buffer.Count);
                if (messageType == WebSocketMessageType.Binary)
                {
                    SentBinaryMessages.Enqueue(copy);
                }
                else if (messageType == WebSocketMessageType.Text)
                {
                    SentTextMessages.Enqueue(Encoding.UTF8.GetString(copy));
                }
                return Task.CompletedTask;
            }
        }
    }
}
