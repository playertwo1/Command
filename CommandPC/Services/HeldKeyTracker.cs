using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib.Input;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Gerencia teclas mantidas pressionadas ("hold-to-press") por dispositivo/dono,
    /// aplicando a repetição nativa do Windows, renovação de lease (heartbeat) e
    /// liberação automática na desconexão, expiração de lease ou encerramento do servidor.
    /// </summary>
    public sealed class HeldKeyTracker : IHostedService, IDisposable
    {
        public static readonly TimeSpan DefaultLeaseTimeout = TimeSpan.FromSeconds(4);

        private readonly Action<KeyStroke> _keyDown;
        private readonly Action<KeyStroke> _keyUp;
        private readonly Func<(int DelayMs, int IntervalMs)> _repeatSettingsProvider;
        private readonly TimeSpan _leaseTimeout;
        private readonly ILogger<HeldKeyTracker>? _logger;
        private readonly object _lock = new();
        private readonly Dictionary<(string Owner, string KeyId), HeldEntry> _held = new();
        private bool _disposed;

        public HeldKeyTracker(ILogger<HeldKeyTracker>? logger = null)
            : this(KeyboardInput.KeyDown, KeyboardInput.KeyUp, KeyboardInput.GetSystemRepeatSettings, DefaultLeaseTimeout, logger)
        {
        }

        internal HeldKeyTracker(
            Action<KeyStroke> keyDown,
            Action<KeyStroke> keyUp,
            Func<(int DelayMs, int IntervalMs)>? repeatSettingsProvider = null,
            TimeSpan? leaseTimeout = null,
            ILogger<HeldKeyTracker>? logger = null)
        {
            _keyDown = keyDown;
            _keyUp = keyUp;
            _repeatSettingsProvider = repeatSettingsProvider ?? (() => (500, 33));
            _leaseTimeout = leaseTimeout.HasValue && leaseTimeout.Value > TimeSpan.Zero
                ? leaseTimeout.Value
                : DefaultLeaseTimeout;
            _logger = logger;
        }

        public int ActiveCount
        {
            get
            {
                lock (_lock)
                {
                    return _held.Count;
                }
            }
        }

        public bool Hold(string owner, string keyId, KeyStroke stroke, bool repeat)
        {
            if (string.IsNullOrWhiteSpace(owner) || string.IsNullOrWhiteSpace(keyId))
                return false;

            var tuple = (owner.Trim(), keyId.Trim());
            HeldEntry? previous = null;
            HeldEntry entry;

            lock (_lock)
            {
                if (_disposed) return false;
                if (_held.TryGetValue(tuple, out var existing))
                {
                    // Se a mesma tecla já está segurada pelo mesmo dono, apenas renova o lease
                    // sem disparar um novo KeyDown duplicado.
                    if (existing.Stroke.Equals(stroke))
                    {
                        ResetLeaseTimerLocked(existing);
                        return true;
                    }

                    previous = existing;
                    _held.Remove(tuple);
                }

                entry = new HeldEntry(stroke);
                _held[tuple] = entry;
            }

            if (previous != null)
            {
                ReleaseEntry(previous);
            }

            SafeInvoke(_keyDown, stroke);

            var leaseTimer = new System.Threading.Timer(_ => ExpireEntry(tuple, entry),
                null, _leaseTimeout, Timeout.InfiniteTimeSpan);

            lock (_lock)
            {
                if (!_disposed && _held.TryGetValue(tuple, out var current) && ReferenceEquals(current, entry))
                {
                    entry.LeaseTimer = leaseTimer;
                }
                else
                {
                    leaseTimer.Dispose();
                    return true;
                }
            }

            if (repeat)
            {
                var (delayMs, intervalMs) = _repeatSettingsProvider();
                var timer = new System.Threading.Timer(_ =>
                {
                    bool stillHeld;
                    lock (_lock)
                    {
                        stillHeld = !_disposed && _held.TryGetValue(tuple, out var current) && ReferenceEquals(current, entry);
                    }
                    if (stillHeld)
                    {
                        SafeInvoke(_keyDown, stroke);
                    }
                }, null, Math.Max(50, delayMs), Math.Max(20, intervalMs));

                lock (_lock)
                {
                    if (!_disposed && _held.TryGetValue(tuple, out var current) && ReferenceEquals(current, entry))
                    {
                        entry.RepeatTimer = timer;
                    }
                    else
                    {
                        timer.Dispose();
                    }
                }
            }

            return true;
        }

        /// <summary>
        /// Renova o lease de uma tecla já segurada por <paramref name="owner"/> sem emitir KeyDown adicional.
        /// </summary>
        public bool Renew(string owner, string keyId)
        {
            if (string.IsNullOrWhiteSpace(owner) || string.IsNullOrWhiteSpace(keyId))
                return false;

            var tuple = (owner.Trim(), keyId.Trim());
            lock (_lock)
            {
                if (_disposed || !_held.TryGetValue(tuple, out var entry))
                    return false;

                ResetLeaseTimerLocked(entry);
                return true;
            }
        }

        public bool Release(string owner, string keyId)
        {
            if (string.IsNullOrWhiteSpace(owner) || string.IsNullOrWhiteSpace(keyId))
                return false;

            var tuple = (owner.Trim(), keyId.Trim());
            HeldEntry? entry;
            lock (_lock)
            {
                if (!_held.Remove(tuple, out entry))
                    return false;
            }

            ReleaseEntry(entry);
            return true;
        }

        public int ReleaseOwner(string owner)
        {
            if (string.IsNullOrWhiteSpace(owner)) return 0;
            var normalized = owner.Trim();
            var toRelease = new List<HeldEntry>();

            lock (_lock)
            {
                var keys = new List<(string Owner, string KeyId)>();
                foreach (var kvp in _held)
                {
                    if (string.Equals(kvp.Key.Owner, normalized, StringComparison.Ordinal))
                    {
                        keys.Add(kvp.Key);
                        toRelease.Add(kvp.Value);
                    }
                }
                foreach (var k in keys) _held.Remove(k);
            }

            foreach (var entry in toRelease)
            {
                ReleaseEntry(entry);
            }

            return toRelease.Count;
        }

        public int ReleaseAll()
        {
            List<HeldEntry> toRelease;
            lock (_lock)
            {
                toRelease = new List<HeldEntry>(_held.Values);
                _held.Clear();
            }

            foreach (var entry in toRelease)
            {
                ReleaseEntry(entry);
            }

            return toRelease.Count;
        }

        private void ResetLeaseTimerLocked(HeldEntry entry)
        {
            try
            {
                entry.LeaseTimer?.Change(_leaseTimeout, Timeout.InfiniteTimeSpan);
            }
            catch (ObjectDisposedException)
            {
                // Timer já descartado em concorrência com liberação.
            }
        }

        private void ExpireEntry((string Owner, string KeyId) tuple, HeldEntry entry)
        {
            bool shouldRelease = false;
            lock (_lock)
            {
                if (!_disposed && _held.TryGetValue(tuple, out var current) && ReferenceEquals(current, entry))
                {
                    _held.Remove(tuple);
                    shouldRelease = true;
                }
            }

            if (shouldRelease)
            {
                _logger?.LogWarning(
                    "HeldKeyTracker: lease expirado ({TimeoutMs}ms) para dono '{Owner}' tecla '{KeyId}'; liberando tecla automaticamente.",
                    (int)_leaseTimeout.TotalMilliseconds,
                    tuple.Owner,
                    tuple.KeyId);
                ReleaseEntry(entry);
            }
        }

        private void ReleaseEntry(HeldEntry entry)
        {
            try { entry.LeaseTimer?.Dispose(); }
            catch (ObjectDisposedException) { }
            entry.LeaseTimer = null;

            try { entry.RepeatTimer?.Dispose(); }
            catch (ObjectDisposedException) { }
            entry.RepeatTimer = null;

            SafeInvoke(_keyUp, entry.Stroke);
        }

        private static void SafeInvoke(Action<KeyStroke> action, KeyStroke stroke)
        {
            try { action(stroke); }
#pragma warning disable CA1031 // Best-effort SendInput invocation so cleanup always completes
            catch (Exception) { }
#pragma warning restore CA1031
        }

        public Task StartAsync(CancellationToken cancellationToken) => Task.CompletedTask;

        public Task StopAsync(CancellationToken cancellationToken)
        {
            ReleaseAll();
            return Task.CompletedTask;
        }

        public void Dispose()
        {
            lock (_lock)
            {
                _disposed = true;
            }
            ReleaseAll();
        }

        private sealed class HeldEntry
        {
            public HeldEntry(KeyStroke stroke) => Stroke = stroke;
            public KeyStroke Stroke { get; }
            public System.Threading.Timer? RepeatTimer { get; set; }
            public System.Threading.Timer? LeaseTimer { get; set; }
        }
    }
}
