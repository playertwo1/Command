using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class SmsBridgeTests
    {
        [Fact]
        public async Task SmsBridgeService_CorrelatesThreadsMessagesAndSend()
        {
            var now = new DateTimeOffset(2026, 6, 1, 15, 0, 0, TimeSpan.Zero);
            SmsBridgeService? service = null;
            var transport = new FakeSmsTransport((connId, method, payload) =>
            {
                var json = JsonSerializer.Serialize(payload);
                using var doc = JsonDocument.Parse(json);
                var reqId = doc.RootElement.GetProperty("requestId").GetString()!;

                if (method == "SmsBridgeListThreads")
                {
                    var resp = JsonSerializer.Serialize(new[]
                    {
                        new SmsThreadDto("t1", "+5511999990000", "Alice", "Oi!", 1700000000000, 1),
                    });
                    service!.CompletePendingRequest(reqId, resp);
                }
                else if (method == "SmsBridgeGetMessages")
                {
                    var resp = JsonSerializer.Serialize(new[]
                    {
                        new SmsMessageDto("m1", "t1", "+5511999990000", "Oi!", 1700000000000, true),
                    });
                    service!.CompletePendingRequest(reqId, resp);
                }
                else if (method == "SmsBridgeSend")
                {
                    var resp = JsonSerializer.Serialize(new SmsSendResultDto(true, "+5511999990000", 1700000005000));
                    service!.CompletePendingRequest(reqId, resp);
                }
            });

            service = new SmsBridgeService(transport, utcNow: () => now);
            Assert.False(service.IsPhoneConnected);
            await Assert.ThrowsAsync<SmsBridgeOfflineException>(() => service.ListThreadsAsync());

            service.RegisterPhoneBridge("conn-1", "dev-pixel");
            Assert.True(service.IsPhoneConnected);

            var threads = await service.ListThreadsAsync(10);
            Assert.Single(threads);
            Assert.Equal("Alice", threads[0].ContactName);

            var messages = await service.GetMessagesAsync("t1", 20);
            Assert.Single(messages);
            Assert.Equal("Oi!", messages[0].Body);

            var sent = await service.SendSmsAsync("+5511999990000", "Tudo certo!");
            Assert.True(sent.Sent);

            // Disconnect clears active bridge
            service.UnregisterPhoneBridge("conn-1");
            Assert.False(service.IsPhoneConnected);
        }

        [Fact]
        public async Task SmsBridgeService_EnforcesSendRateLimit()
        {
            var now = new DateTimeOffset(2026, 6, 1, 15, 0, 0, TimeSpan.Zero);
            SmsBridgeService? service = null;
            var transport = new FakeSmsTransport((_, _, payload) =>
            {
                var json = JsonSerializer.Serialize(payload);
                using var doc = JsonDocument.Parse(json);
                var reqId = doc.RootElement.GetProperty("requestId").GetString()!;
                service!.CompletePendingRequest(reqId, JsonSerializer.Serialize(new SmsSendResultDto(true, "+5511999990000", 1)));
            });

            service = new SmsBridgeService(transport, utcNow: () => now);
            service.RegisterPhoneBridge("conn-1", "dev-pixel");

            for (int i = 0; i < 10; i++)
            {
                await service.SendSmsAsync("+5511999990000", $"Msg {i}");
            }

            await Assert.ThrowsAsync<SmsBridgeRateLimitException>(() =>
                service.SendSmsAsync("+5511999990000", "Msg 11"));
        }

        private sealed class FakeSmsTransport : ISmsBridgeTransport
        {
            private readonly Action<string, string, object> _onSend;
            public FakeSmsTransport(Action<string, string, object> onSend) => _onSend = onSend;

            public Task SendCommandAsync(string connectionId, string method, object payload, CancellationToken ct)
            {
                _onSend(connectionId, method, payload);
                return Task.CompletedTask;
            }
        }
    }
}
