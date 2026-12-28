using System;
using System.Collections.Generic;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class RemoteKeyboardServiceTests
    {
        private sealed class FakeWebSocket : WebSocket
        {
            private readonly TaskCompletionSource<WebSocketReceiveResult> _receiveTcs = new(TaskCreationOptions.RunContinuationsAsynchronously);
            private WebSocketState _state = WebSocketState.Open;

            public List<string> SentMessages { get; } = new();

            public override WebSocketCloseStatus? CloseStatus => _state == WebSocketState.Closed ? WebSocketCloseStatus.NormalClosure : null;
            public override string? CloseStatusDescription => null;
            public override WebSocketState State => _state;
            public override string? SubProtocol => null;

            public void TriggerClose()
            {
                _state = WebSocketState.CloseReceived;
                _receiveTcs.TrySetResult(new WebSocketReceiveResult(0, WebSocketMessageType.Close, true, WebSocketCloseStatus.NormalClosure, "done"));
            }

            public override void Abort() => _state = WebSocketState.Aborted;

            public override Task CloseAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
            {
                _state = WebSocketState.Closed;
                return Task.CompletedTask;
            }

            public override Task CloseOutputAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
            {
                _state = WebSocketState.Closed;
                return Task.CompletedTask;
            }

            public override void Dispose() => _state = WebSocketState.Closed;

            public override Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken cancellationToken)
            {
                return _receiveTcs.Task.WaitAsync(cancellationToken);
            }

            public override Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType messageType, bool endOfMessage, CancellationToken cancellationToken)
            {
                SentMessages.Add(Encoding.UTF8.GetString(buffer.Array!, buffer.Offset, buffer.Count));
                return Task.CompletedTask;
            }
        }

        [Fact]
        public async Task SendEventAsync_DeliversTextAndSpecialKeysToConnectedImeSocket()
        {
            var service = new RemoteKeyboardService();
            using var ws = new FakeWebSocket();

            var wsTask = service.HandleWebSocketAsync(ws, "pixel-9", CancellationToken.None);

            var status = service.GetStatus();
            Assert.True(status.Connected);
            Assert.Equal(1, status.ActiveConnections);
            Assert.Equal("pixel-9", status.DeviceId);

            var textResult = await service.SendEventAsync(new RemoteKeyboardEvent("text", Text: "Hello Android!"));
            Assert.True(textResult.Delivered);
            Assert.Equal(1, textResult.Recipients);

            var keyResult = await service.SendEventAsync(new RemoteKeyboardEvent("key", Key: "paste", Ctrl: true));
            Assert.True(keyResult.Delivered);

            Assert.Equal(2, ws.SentMessages.Count);
            using var doc0 = JsonDocument.Parse(ws.SentMessages[0]);
            Assert.Equal("text", doc0.RootElement.GetProperty("type").GetString());
            Assert.Equal("Hello Android!", doc0.RootElement.GetProperty("text").GetString());

            using var doc1 = JsonDocument.Parse(ws.SentMessages[1]);
            Assert.Equal("key", doc1.RootElement.GetProperty("type").GetString());
            Assert.Equal("paste", doc1.RootElement.GetProperty("key").GetString());

            ws.TriggerClose();
            await wsTask;

            Assert.False(service.GetStatus().Connected);
        }

        [Fact]
        public async Task SendEventAsync_RejectsInvalidTypeOversizedTextAndUnsupportedKey()
        {
            var service = new RemoteKeyboardService();

            var badType = await service.SendEventAsync(new RemoteKeyboardEvent("shell", Text: "ls"));
            Assert.False(badType.Delivered);
            Assert.Equal("invalid_event_type", badType.Error);

            var tooLong = await service.SendEventAsync(new RemoteKeyboardEvent("text", Text: new string('a', RemoteKeyboardService.MaxTextLength + 1)));
            Assert.False(tooLong.Delivered);
            Assert.Equal("text_too_long", tooLong.Error);

            var badKey = await service.SendEventAsync(new RemoteKeyboardEvent("key", Key: "win_r"));
            Assert.False(badKey.Delivered);
            Assert.Equal("unsupported_key", badKey.Error);
        }
    }
}
