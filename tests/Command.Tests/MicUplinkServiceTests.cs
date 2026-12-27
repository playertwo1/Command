using System;
using System.Collections.Generic;
using System.Net.WebSockets;
using System.Threading;
using System.Threading.Tasks;
using Command.Audio;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class MicUplinkServiceTests
    {
        [Fact]
        public void MicJitterBuffer_DropsOldestFramesWhenFull()
        {
            var buffer = new MicJitterBuffer(maxFrames: 3);
            buffer.Enqueue(new byte[] { 1 });
            buffer.Enqueue(new byte[] { 2 });
            buffer.Enqueue(new byte[] { 3 });
            buffer.Enqueue(new byte[] { 4 });
            buffer.Enqueue(new byte[] { 5 });

            Assert.Equal(3, buffer.Count);
            Assert.Equal(2, buffer.DroppedFrames);

            Assert.True(buffer.TryDequeue(out var f1));
            Assert.Equal(3, f1![0]);
            Assert.True(buffer.TryDequeue(out var f2));
            Assert.Equal(4, f2![0]);
            Assert.True(buffer.TryDequeue(out var f3));
            Assert.Equal(5, f3![0]);
            Assert.False(buffer.TryDequeue(out _));
        }

        [Fact]
        public void DefaultAudioEndpoint_MatchesVirtualCablePatterns()
        {
            var found = DefaultAudioEndpoint.MatchVirtualCableEndpoint(new[]
            {
                ("dev-1", "Speakers (Realtek High Definition Audio)"),
                ("dev-2", "CABLE Input (VB-Audio Virtual Cable)"),
            });

            Assert.NotNull(found);
            Assert.Equal("dev-2", found.Value.Id);
        }

        [Fact]
        public async Task MicUplinkService_ReportsMissingDriverAndForwardsFrames()
        {
            var missingFactory = new FakeSinkFactory(cable: null);
            using var missingSvc = new MicUplinkService(missingFactory);
            var missingStatus = missingSvc.GetStatus();
            Assert.False(missingStatus.Ready);
            Assert.NotNull(missingStatus.MissingDriverMessage);

            var readyFactory = new FakeSinkFactory(cable: ("vb-cable-1", "CABLE Input (VB-Audio Virtual Cable)"));
            using var readySvc = new MicUplinkService(readyFactory);
            var readyStatus = readySvc.GetStatus();
            Assert.True(readyStatus.Ready);
            Assert.Equal("vb-cable-1", readyStatus.DeviceId);

            var ws = new FakeReceiveWebSocket(new[]
            {
                new byte[] { 10, 20, 30, 40 },
                new byte[] { 50, 60, 70, 80 },
            });
            await readySvc.ReceiveFromWebSocketAsync(ws, CancellationToken.None);

            Assert.Equal(2, readyFactory.LastSink!.Frames.Count);
            Assert.Equal(10, readyFactory.LastSink.Frames[0][0]);
            Assert.Equal(50, readyFactory.LastSink.Frames[1][0]);
            Assert.False(readySvc.IsBusy);
        }

        private sealed class FakeSinkFactory : IMicUplinkSinkFactory
        {
            private readonly (string Id, string Name)? _cable;
            public FakeSink? LastSink { get; private set; }
            public FakeSinkFactory((string Id, string Name)? cable) => _cable = cable;
            public (string Id, string Name)? FindVirtualCable(string? preferredDeviceId = null) => _cable;
            public IMicUplinkSink CreateSink(string deviceId)
            {
                LastSink = new FakeSink();
                return LastSink;
            }
        }

        private sealed class FakeSink : IMicUplinkSink
        {
            public List<byte[]> Frames { get; } = new();
            public void WritePcmFrame(ReadOnlySpan<byte> pcmBytes) => Frames.Add(pcmBytes.ToArray());
            public void Dispose() { }
        }

        private sealed class FakeReceiveWebSocket : WebSocket
        {
            private readonly Queue<byte[]> _frames;
            private WebSocketState _state = WebSocketState.Open;

            public FakeReceiveWebSocket(IEnumerable<byte[]> frames) => _frames = new Queue<byte[]>(frames);

            public override WebSocketCloseStatus? CloseStatus => null;
            public override string? CloseStatusDescription => null;
            public override WebSocketState State => _state;
            public override string? SubProtocol => null;
            public override void Abort() => _state = WebSocketState.Aborted;

            public override Task CloseAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
            {
                _state = WebSocketState.Closed;
                return Task.CompletedTask;
            }

            public override Task CloseOutputAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
            {
                _state = WebSocketState.CloseSent;
                return Task.CompletedTask;
            }

            public override void Dispose() { }

            public override Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken cancellationToken)
            {
                if (_frames.Count == 0)
                {
                    _state = WebSocketState.CloseReceived;
                    return Task.FromResult(new WebSocketReceiveResult(0, WebSocketMessageType.Close, true));
                }
                var frame = _frames.Dequeue();
                frame.CopyTo(buffer.Array!, buffer.Offset);
                return Task.FromResult(new WebSocketReceiveResult(frame.Length, WebSocketMessageType.Binary, true));
            }

            public override Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType messageType, bool endOfMessage, CancellationToken cancellationToken) =>
                Task.CompletedTask;
        }
    }
}
