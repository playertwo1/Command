using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Microsoft.AspNetCore.SignalR;

namespace Command.Services
{
    public sealed class SmsBridgeRateLimitException : InvalidOperationException
    {
        public SmsBridgeRateLimitException(string message) : base(message) { }
    }

    public sealed class SmsBridgeOfflineException : InvalidOperationException
    {
        public SmsBridgeOfflineException(string message) : base(message) { }
    }

    /// <summary>
    /// Implementação puramente em memória da ponte SMS sob demanda.
    /// Não persiste nem registra em log conteúdo de SMS ou números de telefone.
    /// </summary>
    public sealed class SmsBridgeService : ISmsBridgeService
    {
        private const int MaxBodyLength = 1600;
        private const int MaxAddressLength = 64;
        private const int MaxSendsPerWindow = 10;
        private static readonly TimeSpan SendRateWindow = TimeSpan.FromMinutes(1);
        private static readonly TimeSpan DefaultRpcTimeout = TimeSpan.FromSeconds(15);

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
        };

        private readonly ISmsBridgeTransport _transport;
        private readonly Func<DateTimeOffset> _utcNow;
        private readonly TimeSpan _rpcTimeout;
        private readonly object _stateLock = new();
        private readonly Queue<DateTimeOffset> _recentSends = new();
        private readonly ConcurrentDictionary<string, PendingRpc> _pending = new(StringComparer.Ordinal);
        private string? _activeConnectionId;
        private string? _activeDeviceId;

        public SmsBridgeService(
            IHubContext<DeckHub> hubContext,
            Func<DateTimeOffset>? utcNow = null,
            TimeSpan? rpcTimeout = null)
            : this(new SignalRSmsBridgeTransport(hubContext), utcNow, rpcTimeout)
        {
        }

        public SmsBridgeService(
            ISmsBridgeTransport transport,
            Func<DateTimeOffset>? utcNow = null,
            TimeSpan? rpcTimeout = null)
        {
            _transport = transport ?? throw new ArgumentNullException(nameof(transport));
            _utcNow = utcNow ?? (() => DateTimeOffset.UtcNow);
            _rpcTimeout = rpcTimeout ?? DefaultRpcTimeout;
        }

        public bool IsPhoneConnected
        {
            get
            {
                lock (_stateLock)
                {
                    return !string.IsNullOrEmpty(_activeConnectionId);
                }
            }
        }

        public SmsBridgeStatusDto GetStatus()
        {
            lock (_stateLock)
            {
                return new SmsBridgeStatusDto(!string.IsNullOrEmpty(_activeConnectionId), _activeDeviceId);
            }
        }

        public void RegisterPhoneBridge(string connectionId, string? deviceId)
        {
            if (string.IsNullOrWhiteSpace(connectionId)) return;
            lock (_stateLock)
            {
                _activeConnectionId = connectionId;
                _activeDeviceId = string.IsNullOrWhiteSpace(deviceId) ? null : deviceId.Trim();
            }
        }

        public void UnregisterPhoneBridge(string connectionId)
        {
            if (string.IsNullOrWhiteSpace(connectionId)) return;
            bool cleared = false;
            lock (_stateLock)
            {
                if (string.Equals(_activeConnectionId, connectionId, StringComparison.Ordinal))
                {
                    _activeConnectionId = null;
                    _activeDeviceId = null;
                    cleared = true;
                }
            }

            if (cleared)
            {
                foreach (var kv in _pending)
                {
                    if (_pending.TryRemove(kv.Key, out var pending))
                    {
                        pending.Tcs.TrySetException(new SmsBridgeOfflineException("Celular desconectado da ponte SMS."));
                    }
                }
            }
        }

        public bool CompletePendingRequest(string requestId, string payloadJson, string? error = null)
        {
            if (string.IsNullOrWhiteSpace(requestId)) return false;
            if (!_pending.TryRemove(requestId, out var pending)) return false;

            if (!string.IsNullOrWhiteSpace(error))
            {
                pending.Tcs.TrySetException(new InvalidOperationException(error));
            }
            else
            {
                pending.Tcs.TrySetResult(payloadJson ?? "null");
            }
            return true;
        }

        public async Task<IReadOnlyList<SmsThreadDto>> ListThreadsAsync(int limit = 30, CancellationToken ct = default)
        {
            var clamped = Math.Clamp(limit, 1, 100);
            var json = await InvokePhoneRpcAsync(
                "SmsBridgeListThreads",
                requestId => new { requestId, limit = clamped },
                ct);
            return JsonSerializer.Deserialize<List<SmsThreadDto>>(json, JsonOptions) ?? new List<SmsThreadDto>();
        }

        public async Task<IReadOnlyList<SmsMessageDto>> GetMessagesAsync(string threadId, int limit = 50, CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(threadId))
                throw new ArgumentException("threadId é obrigatório.", nameof(threadId));
            var clamped = Math.Clamp(limit, 1, 200);
            var trimmedThread = threadId.Trim();
            var json = await InvokePhoneRpcAsync(
                "SmsBridgeGetMessages",
                requestId => new { requestId, threadId = trimmedThread, limit = clamped },
                ct);
            return JsonSerializer.Deserialize<List<SmsMessageDto>>(json, JsonOptions) ?? new List<SmsMessageDto>();
        }

        public async Task<SmsSendResultDto> SendSmsAsync(string address, string body, CancellationToken ct = default)
        {
            var trimmedAddress = (address ?? string.Empty).Trim();
            var trimmedBody = (body ?? string.Empty).Trim();
            if (string.IsNullOrEmpty(trimmedAddress) || trimmedAddress.Length > MaxAddressLength)
                throw new ArgumentException("Destinatário inválido.", nameof(address));
            if (string.IsNullOrEmpty(trimmedBody) || trimmedBody.Length > MaxBodyLength)
                throw new ArgumentException("Mensagem vazia ou acima do limite permitido.", nameof(body));

            EnforceSendRateLimit();

            var json = await InvokePhoneRpcAsync(
                "SmsBridgeSend",
                requestId => new { requestId, address = trimmedAddress, body = trimmedBody },
                ct);
            return JsonSerializer.Deserialize<SmsSendResultDto>(json, JsonOptions)
                ?? new SmsSendResultDto(true, trimmedAddress, _utcNow().ToUnixTimeMilliseconds());
        }

        private void EnforceSendRateLimit()
        {
            var now = _utcNow();
            lock (_stateLock)
            {
                while (_recentSends.Count > 0 && (now - _recentSends.Peek()) > SendRateWindow)
                {
                    _recentSends.Dequeue();
                }

                if (_recentSends.Count >= MaxSendsPerWindow)
                {
                    throw new SmsBridgeRateLimitException("Limite de envio de SMS por minuto atingido. Aguarde antes de enviar novamente.");
                }

                _recentSends.Enqueue(now);
            }
        }

        private async Task<string> InvokePhoneRpcAsync(
            string method,
            Func<string, object> payloadFactory,
            CancellationToken ct)
        {
            string? connectionId;
            lock (_stateLock)
            {
                connectionId = _activeConnectionId;
            }
            if (string.IsNullOrEmpty(connectionId))
            {
                throw new SmsBridgeOfflineException("Nenhum celular com a ponte SMS ativa está conectado.");
            }

            var requestId = Guid.NewGuid().ToString("N");
            var tcs = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
            var pending = new PendingRpc(tcs);
            _pending[requestId] = pending;

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(_rpcTimeout);
            using var reg = timeoutCts.Token.Register(() =>
            {
                if (_pending.TryRemove(requestId, out var expired))
                {
                    expired.Tcs.TrySetCanceled(timeoutCts.Token);
                }
            });

            try
            {
                await _transport.SendCommandAsync(connectionId, method, payloadFactory(requestId), timeoutCts.Token);
                return await tcs.Task;
            }
            catch
            {
                _pending.TryRemove(requestId, out _);
                throw;
            }
        }

        private sealed record PendingRpc(TaskCompletionSource<string> Tcs);

        private sealed class SignalRSmsBridgeTransport : ISmsBridgeTransport
        {
            private readonly IHubContext<DeckHub> _hub;
            public SignalRSmsBridgeTransport(IHubContext<DeckHub> hub) => _hub = hub;

            public Task SendCommandAsync(string connectionId, string method, object payload, CancellationToken ct) =>
                _hub.Clients.Client(connectionId).SendAsync(method, payload, ct);
        }
    }
}
