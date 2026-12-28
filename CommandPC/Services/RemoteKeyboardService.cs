using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;

namespace Command.Services
{
    /// <summary>
    /// Gerencia sessões WebSocket do teclado remoto Android (IME) e encaminha
    /// texto/teclas digitados no PC (janela de bandeja ou REST autenticado) para o celular.
    /// </summary>
    public sealed class RemoteKeyboardService : IRemoteKeyboardService
    {
        public const int MaxTextLength = 2048;

        private static readonly HashSet<string> AllowedEventTypes = new(StringComparer.OrdinalIgnoreCase)
        {
            "text",
            "key",
            "backspace",
            "enter",
        };

        private static readonly HashSet<string> AllowedSpecialKeys = new(StringComparer.OrdinalIgnoreCase)
        {
            "backspace",
            "enter",
            "tab",
            "escape",
            "left",
            "right",
            "up",
            "down",
            "home",
            "end",
            "delete",
            "select_all",
            "copy",
            "paste",
            "cut",
        };

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        };

        private readonly ConcurrentDictionary<string, ImeSession> _sessions = new(StringComparer.Ordinal);
        private readonly ILogger<RemoteKeyboardService> _logger;
        private DateTimeOffset? _lastActivityUtc;

        public event Action<RemoteKeyboardStatusDto>? StatusChanged;

        public RemoteKeyboardService(ILogger<RemoteKeyboardService>? logger = null)
        {
            _logger = logger ?? NullLogger<RemoteKeyboardService>.Instance;
        }

        public RemoteKeyboardStatusDto GetStatus()
        {
            var active = _sessions.Values.Where(s => s.Socket.State == WebSocketState.Open).ToList();
            return new RemoteKeyboardStatusDto(
                Connected: active.Count > 0,
                ActiveConnections: active.Count,
                DeviceId: active.FirstOrDefault()?.DeviceId,
                LastActivityUtc: _lastActivityUtc);
        }

        public async Task HandleWebSocketAsync(WebSocket socket, string? deviceId, CancellationToken cancellationToken)
        {
            ArgumentNullException.ThrowIfNull(socket);

            var sessionId = Guid.NewGuid().ToString("N");
            var session = new ImeSession(sessionId, socket, string.IsNullOrWhiteSpace(deviceId) ? null : deviceId.Trim());
            _sessions[sessionId] = session;
            _lastActivityUtc = DateTimeOffset.UtcNow;
            NotifyStatusChanged();

            var buffer = new byte[1024];
            try
            {
                while (socket.State == WebSocketState.Open && !cancellationToken.IsCancellationRequested)
                {
                    var result = await socket.ReceiveAsync(buffer, cancellationToken).ConfigureAwait(false);
                    if (result.MessageType == WebSocketMessageType.Close)
                        break;
                    _lastActivityUtc = DateTimeOffset.UtcNow;
                }
            }
            catch (OperationCanceledException)
            {
            }
            catch (WebSocketException ex)
            {
                _logger.LogDebug(ex, "Sessão WebSocket de teclado remoto encerrada ({SessionId})", sessionId);
            }
            finally
            {
                _sessions.TryRemove(sessionId, out _);
                session.SendLock.Dispose();
                if (socket.State == WebSocketState.Open || socket.State == WebSocketState.CloseReceived)
                {
                    try
                    {
                        await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "closed", CancellationToken.None)
                            .ConfigureAwait(false);
                    }
                    catch (WebSocketException)
                    {
                    }
                    catch (ObjectDisposedException)
                    {
                    }
                }
                NotifyStatusChanged();
            }
        }

        public async Task<RemoteKeyboardSendResultDto> SendEventAsync(
            RemoteKeyboardEvent evt,
            CancellationToken cancellationToken = default)
        {
            if (evt == null || string.IsNullOrWhiteSpace(evt.Type) || !AllowedEventTypes.Contains(evt.Type))
            {
                return new RemoteKeyboardSendResultDto(false, 0, GetStatus().Connected, "invalid_event_type");
            }

            var normalizedType = evt.Type.Trim().ToLowerInvariant();
            if (normalizedType == "text")
            {
                if (string.IsNullOrEmpty(evt.Text))
                    return new RemoteKeyboardSendResultDto(false, 0, GetStatus().Connected, "empty_text");
                if (evt.Text.Length > MaxTextLength)
                    return new RemoteKeyboardSendResultDto(false, 0, GetStatus().Connected, "text_too_long");
            }
            else if (normalizedType == "key")
            {
                if (string.IsNullOrWhiteSpace(evt.Key) || !AllowedSpecialKeys.Contains(evt.Key.Trim()))
                    return new RemoteKeyboardSendResultDto(false, 0, GetStatus().Connected, "unsupported_key");
            }

            var payload = new RemoteKeyboardEvent(
                Type: normalizedType,
                Text: normalizedType == "text" ? evt.Text : null,
                Key: normalizedType == "key" ? evt.Key!.Trim().ToLowerInvariant() : null,
                Shift: evt.Shift,
                Ctrl: evt.Ctrl,
                Alt: evt.Alt,
                TimestampUtc: evt.TimestampUtc ?? DateTimeOffset.UtcNow);

            var bytes = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(payload, JsonOptions));
            var segment = new ArraySegment<byte>(bytes);

            int recipients = 0;
            foreach (var kv in _sessions.ToArray())
            {
                var session = kv.Value;
                if (session.Socket.State != WebSocketState.Open)
                {
                    _sessions.TryRemove(kv.Key, out _);
                    continue;
                }

                try
                {
                    await session.SendLock.WaitAsync(cancellationToken).ConfigureAwait(false);
                    try
                    {
                        if (session.Socket.State == WebSocketState.Open)
                        {
                            await session.Socket.SendAsync(segment, WebSocketMessageType.Text, true, cancellationToken)
                                .ConfigureAwait(false);
                            recipients++;
                        }
                    }
                    finally
                    {
                        session.SendLock.Release();
                    }
                }
                catch (WebSocketException)
                {
                    _sessions.TryRemove(kv.Key, out _);
                }
                catch (ObjectDisposedException)
                {
                    _sessions.TryRemove(kv.Key, out _);
                }
            }

            if (recipients > 0)
                _lastActivityUtc = DateTimeOffset.UtcNow;

            var connected = _sessions.Values.Any(s => s.Socket.State == WebSocketState.Open);
            return new RemoteKeyboardSendResultDto(recipients > 0, recipients, connected, recipients > 0 ? null : "no_ime_connected");
        }

        private void NotifyStatusChanged()
        {
            var handler = StatusChanged;
            if (handler != null)
            {
                try
                {
                    handler(GetStatus());
                }
#pragma warning disable CA1031 // Best-effort status notification to tray UI
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Erro ao notificar alteração de status do teclado remoto");
                }
#pragma warning restore CA1031
            }
        }

        private sealed class ImeSession
        {
            public string Id { get; }
            public WebSocket Socket { get; }
            public string? DeviceId { get; }
            public SemaphoreSlim SendLock { get; } = new(1, 1);

            public ImeSession(string id, WebSocket socket, string? deviceId)
            {
                Id = id;
                Socket = socket;
                DeviceId = deviceId;
            }
        }
    }
}
