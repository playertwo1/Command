using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Tracks the active phone media session reported by connected Android devices via
    /// SignalR (<see cref="DeckHub"/>) and dispatches playback commands back to the phone.
    /// </summary>
    public sealed class PhoneMediaBridgeService : IPhoneMediaBridgeService
    {
        public const string ReceivePhoneMediaStateEvent = "ReceivePhoneMediaState";
        public const string PhoneMediaCommandEvent = "PhoneMediaCommand";

        private static readonly HashSet<string> AllowedCommands = new(StringComparer.OrdinalIgnoreCase)
        {
            "play_pause",
            "play",
            "pause",
            "next",
            "previous",
            "stop",
        };

        private readonly IHubContext<DeckHub>? _hubContext;
        private readonly ILogger<PhoneMediaBridgeService> _logger;
        private readonly object _gate = new();

        private string? _activeConnectionId;
        private PhoneMediaStateDto? _currentState;

        public event Action<PhoneMediaStateDto?>? StateChanged;

        public PhoneMediaBridgeService(
            ILogger<PhoneMediaBridgeService> logger,
            IHubContext<DeckHub>? hubContext = null)
        {
            _logger = logger;
            _hubContext = hubContext;
        }

        public PhoneMediaStateDto? GetCurrentState()
        {
            lock (_gate)
            {
                return _currentState;
            }
        }

        public async Task UpdateStateAsync(
            string connectionId,
            string? deviceId,
            PhoneMediaStateDto? state,
            CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(connectionId)) return;

            PhoneMediaStateDto? normalized = null;
            if (state != null && (!string.IsNullOrWhiteSpace(state.Title) || !string.IsNullOrWhiteSpace(state.Artist) || !string.IsNullOrWhiteSpace(state.AppName)))
            {
                normalized = state with
                {
                    DeviceId = string.IsNullOrWhiteSpace(state.DeviceId) ? deviceId : state.DeviceId.Trim(),
                    AppName = TrimOrNull(state.AppName, 120),
                    PackageName = TrimOrNull(state.PackageName, 160),
                    Title = TrimOrNull(state.Title, 240),
                    Artist = TrimOrNull(state.Artist, 240),
                    Album = TrimOrNull(state.Album, 240),
                    PositionMs = Math.Max(0, state.PositionMs),
                    DurationMs = Math.Max(0, state.DurationMs),
                    UpdatedAtUtc = DateTimeOffset.UtcNow,
                };
            }

            lock (_gate)
            {
                if (normalized == null)
                {
                    if (!string.Equals(_activeConnectionId, connectionId, StringComparison.Ordinal))
                    {
                        return;
                    }
                    _activeConnectionId = null;
                    _currentState = null;
                }
                else
                {
                    _activeConnectionId = connectionId;
                    _currentState = normalized;
                }
            }

            await BroadcastStateAsync(normalized, ct);
        }

        public async Task ClearConnectionAsync(string connectionId, CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(connectionId)) return;

            bool cleared;
            lock (_gate)
            {
                cleared = string.Equals(_activeConnectionId, connectionId, StringComparison.Ordinal);
                if (cleared)
                {
                    _activeConnectionId = null;
                    _currentState = null;
                }
            }

            if (cleared)
            {
                await BroadcastStateAsync(null, ct);
            }
        }

        public async Task<PhoneMediaCommandResult> SendCommandAsync(
            string command,
            string? deviceId = null,
            CancellationToken ct = default)
        {
            var normalizedCommand = NormalizeCommand(command);
            if (normalizedCommand == null)
            {
                return new PhoneMediaCommandResult(false, "UNKNOWN_COMMAND");
            }

            string? targetConnectionId;
            string? targetDeviceId;
            lock (_gate)
            {
                targetConnectionId = _activeConnectionId;
                targetDeviceId = _currentState?.DeviceId;
            }

            if (string.IsNullOrWhiteSpace(targetConnectionId))
            {
                return new PhoneMediaCommandResult(false, "PHONE_MEDIA_UNAVAILABLE");
            }

            if (!string.IsNullOrWhiteSpace(deviceId) &&
                !string.IsNullOrWhiteSpace(targetDeviceId) &&
                !string.Equals(deviceId.Trim(), targetDeviceId, StringComparison.OrdinalIgnoreCase))
            {
                return new PhoneMediaCommandResult(false, "PHONE_DEVICE_MISMATCH", targetDeviceId);
            }

            if (_hubContext == null)
            {
                return new PhoneMediaCommandResult(true, null, targetDeviceId);
            }

            try
            {
                await _hubContext.Clients.Client(targetConnectionId)
                    .SendAsync(PhoneMediaCommandEvent, new { command = normalizedCommand }, ct);
                return new PhoneMediaCommandResult(true, null, targetDeviceId);
            }
#pragma warning disable CA1031 // Best-effort SignalR dispatch to phone client
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao enviar comando de mídia ({Command}) para o celular {ConnectionId}", normalizedCommand, targetConnectionId);
                return new PhoneMediaCommandResult(false, "DISPATCH_FAILED", targetDeviceId);
            }
#pragma warning restore CA1031
        }

        public static string? NormalizeCommand(string? command)
        {
            if (string.IsNullOrWhiteSpace(command)) return null;
            var trimmed = command.Trim().ToLowerInvariant();
            if (trimmed == "playpause") trimmed = "play_pause";
            if (trimmed == "prev") trimmed = "previous";
            return AllowedCommands.Contains(trimmed) ? trimmed : null;
        }

        private async Task BroadcastStateAsync(PhoneMediaStateDto? state, CancellationToken ct)
        {
            try
            {
                StateChanged?.Invoke(state);
            }
#pragma warning disable CA1031 // Listener exception must not break SignalR broadcast
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "PhoneMediaBridgeService: falha em listener StateChanged");
            }
#pragma warning restore CA1031

            if (_hubContext == null) return;
            try
            {
                await _hubContext.Clients.All.SendAsync(ReceivePhoneMediaStateEvent, state, ct);
            }
#pragma warning disable CA1031 // Best-effort SignalR broadcast
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "PhoneMediaBridgeService: falha ao transmitir estado de mídia do celular");
            }
#pragma warning restore CA1031
        }

        private static string? TrimOrNull(string? value, int maxLength)
        {
            if (string.IsNullOrWhiteSpace(value)) return null;
            var trimmed = value.Trim();
            return trimmed.Length <= maxLength ? trimmed : trimmed[..maxLength];
        }
    }
}
