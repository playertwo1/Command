using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib.Input;
using Microsoft.Extensions.Hosting;

namespace Command.Services
{
    /// <summary>
    /// Gerencia teclas mantidas pressionadas ("hold-to-press") por conexão/dono,
    /// aplicando a repetição nativa do Windows e garantindo liberação automática
    /// na desconexão do cliente ou no encerramento do servidor (sem teclas presas).
    /// </summary>
    public sealed class HeldKeyTracker : IHostedService, IDisposable
    {
        private readonly Action<KeyStroke> _keyDown;
        private readonly Action<KeyStroke> _keyUp;
        private readonly Func<(int DelayMs, int IntervalMs)> _repeatSettingsProvider;
        private readonly object _lock = new();
        private readonly Dictionary<(string Owner, string KeyId), HeldEntry> _held = new();
        private bool _disposed;

        public HeldKeyTracker()
            : this(KeyboardInput.KeyDown, KeyboardInput.KeyUp, KeyboardInput.GetSystemRepeatSettings)
        {
        }

        internal HeldKeyTracker(
            Action<KeyStroke> keyDown,
            Action<KeyStroke> keyUp,
            Func<(int DelayMs, int IntervalMs)>? repeatSettingsProvider = null)
        {
            _keyDown = keyDown;
            _keyUp = keyUp;
            _repeatSettingsProvider = repeatSettingsProvider ?? (() => (500, 33));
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
                if (_held.TryGetValue(tuple, out previous))
                {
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

        private void ReleaseEntry(HeldEntry entry)
        {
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
        }
    }
}
