using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Microsoft.AspNetCore.SignalR;

namespace Command.Services
{
    public sealed record PhoneBatterySnapshot(
        int Percent,
        bool IsCharging,
        DateTimeOffset UpdatedAtUtc);

    public sealed record ConnectedDeviceState(
        string DeviceId,
        int ActiveConnections,
        PhoneBatterySnapshot? Battery);

    /// <summary>
    /// Rastreia conexões SignalR ativas por <c>device_id</c>, guarda o último snapshot de bateria
    /// reportado pelo celular e envia o evento <c>RingDevice</c> para localizar o aparelho.
    /// </summary>
    public sealed class ConnectedDeviceRegistry
    {
        public const string RingDeviceEvent = "RingDevice";

        public static ConnectedDeviceRegistry Shared { get; } = new();

        private readonly object _lock = new();
        private readonly TimeProvider _timeProvider;
        private readonly Dictionary<string, string> _connectionToDevice = new(StringComparer.Ordinal);
        private readonly Dictionary<string, HashSet<string>> _deviceConnections = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, PhoneBatterySnapshot> _batteries = new(StringComparer.OrdinalIgnoreCase);
        private IHubContext<DeckHub>? _hubContext;

        public event Action? StateChanged;

        public ConnectedDeviceRegistry(
            IHubContext<DeckHub>? hubContext = null,
            TimeProvider? timeProvider = null)
        {
            _hubContext = hubContext;
            _timeProvider = timeProvider ?? TimeProvider.System;
        }

        public void AttachHubContext(IHubContext<DeckHub> hubContext)
        {
            ArgumentNullException.ThrowIfNull(hubContext);
            lock (_lock)
            {
                _hubContext = hubContext;
            }
        }

        public void RegisterConnection(string? connectionId, string? deviceId)
        {
            if (string.IsNullOrWhiteSpace(connectionId) || string.IsNullOrWhiteSpace(deviceId))
            {
                return;
            }

            var normalizedConnectionId = connectionId.Trim();
            var normalizedDeviceId = deviceId.Trim();

            lock (_lock)
            {
                if (_connectionToDevice.TryGetValue(normalizedConnectionId, out var existingDeviceId))
                {
                    if (string.Equals(existingDeviceId, normalizedDeviceId, StringComparison.OrdinalIgnoreCase))
                    {
                        return;
                    }

                    RemoveConnectionLocked(normalizedConnectionId);
                }

                _connectionToDevice[normalizedConnectionId] = normalizedDeviceId;
                if (!_deviceConnections.TryGetValue(normalizedDeviceId, out var connections))
                {
                    connections = new HashSet<string>(StringComparer.Ordinal);
                    _deviceConnections[normalizedDeviceId] = connections;
                }

                connections.Add(normalizedConnectionId);
            }

            NotifyStateChanged();
        }

        public void UnregisterConnection(string? connectionId)
        {
            if (string.IsNullOrWhiteSpace(connectionId))
            {
                return;
            }

            bool removed;
            lock (_lock)
            {
                removed = RemoveConnectionLocked(connectionId.Trim());
            }

            if (removed)
            {
                NotifyStateChanged();
            }
        }

        public bool UpdateBattery(string? connectionId, int percent, bool isCharging)
        {
            if (string.IsNullOrWhiteSpace(connectionId))
            {
                return false;
            }

            var clampedPercent = Math.Clamp(percent, 0, 100);
            lock (_lock)
            {
                if (!_connectionToDevice.TryGetValue(connectionId.Trim(), out var deviceId))
                {
                    return false;
                }

                _batteries[deviceId] = new PhoneBatterySnapshot(
                    clampedPercent,
                    isCharging,
                    _timeProvider.GetUtcNow());
            }

            NotifyStateChanged();
            return true;
        }

        public bool IsConnected(string? deviceId)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return false;

            lock (_lock)
            {
                return _deviceConnections.TryGetValue(deviceId.Trim(), out var connections) && connections.Count > 0;
            }
        }

        public PhoneBatterySnapshot? GetBattery(string? deviceId)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return null;

            lock (_lock)
            {
                return _batteries.TryGetValue(deviceId.Trim(), out var snapshot) ? snapshot : null;
            }
        }

        public ConnectedDeviceState? GetDeviceState(string? deviceId)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return null;

            var normalizedDeviceId = deviceId.Trim();
            lock (_lock)
            {
                if (!_deviceConnections.TryGetValue(normalizedDeviceId, out var connections) || connections.Count == 0)
                {
                    return null;
                }

                _batteries.TryGetValue(normalizedDeviceId, out var battery);
                return new ConnectedDeviceState(normalizedDeviceId, connections.Count, battery);
            }
        }

        public IReadOnlyList<ConnectedDeviceState> GetConnectedDevices()
        {
            lock (_lock)
            {
                return _deviceConnections
                    .Where(kvp => kvp.Value.Count > 0)
                    .Select(kvp =>
                    {
                        _batteries.TryGetValue(kvp.Key, out var battery);
                        return new ConnectedDeviceState(kvp.Key, kvp.Value.Count, battery);
                    })
                    .ToList();
            }
        }

        public IReadOnlyList<string> GetConnectionIds(string? deviceId)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return Array.Empty<string>();

            lock (_lock)
            {
                if (!_deviceConnections.TryGetValue(deviceId.Trim(), out var connections) || connections.Count == 0)
                {
                    return Array.Empty<string>();
                }

                return connections.ToList();
            }
        }

        public async Task<bool> RingDeviceAsync(string? deviceId, CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return false;

            IHubContext<DeckHub>? hubContext;
            IReadOnlyList<string> connectionIds;
            lock (_lock)
            {
                hubContext = _hubContext;
                if (hubContext is null ||
                    !_deviceConnections.TryGetValue(deviceId.Trim(), out var connections) ||
                    connections.Count == 0)
                {
                    return false;
                }

                connectionIds = connections.ToList();
            }

            await hubContext.Clients.Clients(connectionIds)
                .SendAsync(RingDeviceEvent, cancellationToken)
                .ConfigureAwait(false);
            return true;
        }

        private bool RemoveConnectionLocked(string connectionId)
        {
            if (!_connectionToDevice.Remove(connectionId, out var deviceId))
            {
                return false;
            }

            if (_deviceConnections.TryGetValue(deviceId, out var connections))
            {
                connections.Remove(connectionId);
                if (connections.Count == 0)
                {
                    _deviceConnections.Remove(deviceId);
                    _batteries.Remove(deviceId);
                }
            }

            return true;
        }

        private void NotifyStateChanged()
        {
            try
            {
                StateChanged?.Invoke();
            }
#pragma warning disable CA1031 // Isolate event subscriber exceptions during device state updates
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "ConnectedDeviceRegistry: falha no subscriber de StateChanged");
            }
#pragma warning restore CA1031
        }
    }
}
