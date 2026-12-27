using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Sliders
{
    /// <summary>
    /// Per-(target, entityId) write throttler with latest-wins coalescing.
    /// Ensures rapid slider drags respect per-adapter rate limits without dropping the final resting value.
    /// </summary>
    public sealed class SliderWriteThrottler : IDisposable
    {
        private sealed class KeyState
        {
            public readonly SemaphoreSlim Gate = new(1, 1);
            public DateTimeOffset LastWriteUtc = DateTimeOffset.MinValue;
            public TimeSpan LastMinInterval = TimeSpan.Zero;
            public long LatestSequence;
            public int ActiveCount;
            public bool Evicted;
            public CancellationTokenSource? PendingWaitCts;
        }

        private readonly ConcurrentDictionary<string, KeyState> _states = new(StringComparer.OrdinalIgnoreCase);
        private readonly Func<DateTimeOffset> _utcNow;
        private int _disposed;

        public SliderWriteThrottler(Func<DateTimeOffset>? utcNow = null)
        {
            _utcNow = utcNow ?? (() => DateTimeOffset.UtcNow);
        }

        internal int TrackedKeyCount => _states.Count;

        public async Task<(bool Executed, T? Result)> ExecuteAsync<T>(
            string key,
            TimeSpan minInterval,
            Func<CancellationToken, Task<T>> action,
            CancellationToken ct = default)
        {
            ArgumentNullException.ThrowIfNull(key);
            ArgumentNullException.ThrowIfNull(action);
            ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed) != 0, this);
            ct.ThrowIfCancellationRequested();

            EvictIdleKeys(excludeKey: key);

            KeyState state;
            long mySequence;
            CancellationTokenSource myWaitCts;
            CancellationTokenSource? previousWaitCts;
            while (true)
            {
                ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed) != 0, this);
                state = _states.GetOrAdd(key, static _ => new KeyState());
                lock (state)
                {
                    if (state.Evicted)
                    {
                        continue;
                    }

                    ObjectDisposedException.ThrowIf(Volatile.Read(ref _disposed) != 0, this);

                    state.ActiveCount++;
                    mySequence = ++state.LatestSequence;
                    previousWaitCts = state.PendingWaitCts;
                    myWaitCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                    state.PendingWaitCts = myWaitCts;
                    break;
                }
            }

            // Supersede any earlier waiting write for this same slider entity (whether waiting on Gate or cooldown delay).
            CancelQuietly(previousWaitCts);

            var gateAcquired = false;
            try
            {
                try
                {
                    await state.Gate.WaitAsync(myWaitCts.Token).ConfigureAwait(false);
                    gateAcquired = true;
                }
                catch (OperationCanceledException) when (!ct.IsCancellationRequested)
                {
                    // Superseded by a newer slider write or throttler disposal; skip external call gracefully.
                    return (false, default);
                }

                TimeSpan remaining;
                lock (state)
                {
                    if (state.LatestSequence != mySequence || Volatile.Read(ref _disposed) != 0)
                    {
                        return (false, default);
                    }

                    if (minInterval > TimeSpan.Zero && state.LastWriteUtc != DateTimeOffset.MinValue)
                    {
                        var elapsed = _utcNow() - state.LastWriteUtc;
                        remaining = minInterval - elapsed;
                    }
                    else
                    {
                        remaining = TimeSpan.Zero;
                    }
                }

                if (remaining > TimeSpan.Zero)
                {
                    try
                    {
                        await Task.Delay(remaining, myWaitCts.Token).ConfigureAwait(false);
                    }
                    catch (OperationCanceledException) when (!ct.IsCancellationRequested)
                    {
                        // Superseded by a newer slider write or throttler disposal; release Gate and skip gracefully.
                        return (false, default);
                    }

                    lock (state)
                    {
                        if (state.LatestSequence != mySequence || Volatile.Read(ref _disposed) != 0)
                        {
                            return (false, default);
                        }
                    }
                }

                // Detach pending wait CTS before executing the hardware/cloud write so newer arrivals
                // do not cancel an in-flight action.
                lock (state)
                {
                    if (ReferenceEquals(state.PendingWaitCts, myWaitCts))
                    {
                        state.PendingWaitCts = null;
                    }
                }

                var result = await action(ct).ConfigureAwait(false);

                lock (state)
                {
                    state.LastWriteUtc = _utcNow();
                    state.LastMinInterval = minInterval > TimeSpan.Zero ? minInterval : TimeSpan.Zero;
                }

                return (true, result);
            }
            finally
            {
                if (gateAcquired)
                {
                    state.Gate.Release();
                }

                var shouldDisposeGate = false;
                lock (state)
                {
                    if (ReferenceEquals(state.PendingWaitCts, myWaitCts))
                    {
                        state.PendingWaitCts = null;
                    }

                    state.ActiveCount--;

                    if (state.ActiveCount == 0)
                    {
                        if (state.Evicted)
                        {
                            shouldDisposeGate = true;
                        }
                        else if (state.LastMinInterval <= TimeSpan.Zero &&
                                 minInterval <= TimeSpan.Zero &&
                                 _states.TryRemove(new KeyValuePair<string, KeyState>(key, state)))
                        {
                            state.Evicted = true;
                            shouldDisposeGate = true;
                        }
                    }
                }

                myWaitCts.Dispose();
                if (shouldDisposeGate)
                {
                    state.Gate.Dispose();
                }
            }
        }

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _disposed, 1) != 0)
            {
                return;
            }

            foreach (var pair in _states.ToArray())
            {
                var state = pair.Value;
                CancellationTokenSource? pendingToCancel;
                var shouldDisposeGate = false;

                lock (state)
                {
                    pendingToCancel = state.PendingWaitCts;
                    state.PendingWaitCts = null;
                    state.Evicted = true;
                    _states.TryRemove(pair);
                    if (state.ActiveCount == 0)
                    {
                        shouldDisposeGate = true;
                    }
                }

                CancelQuietly(pendingToCancel);
                if (shouldDisposeGate)
                {
                    state.Gate.Dispose();
                }
            }
        }

        private void EvictIdleKeys(string? excludeKey)
        {
            if (_states.IsEmpty)
            {
                return;
            }

            var now = _utcNow();
            foreach (var pair in _states)
            {
                if (excludeKey != null && StringComparer.OrdinalIgnoreCase.Equals(pair.Key, excludeKey))
                {
                    continue;
                }

                var state = pair.Value;
                var shouldDisposeGate = false;
                lock (state)
                {
                    if (state.Evicted || state.ActiveCount != 0)
                    {
                        continue;
                    }

                    var cooldownExpired = state.LastWriteUtc == DateTimeOffset.MinValue ||
                                          state.LastMinInterval <= TimeSpan.Zero ||
                                          (now - state.LastWriteUtc) >= state.LastMinInterval;
                    if (cooldownExpired && _states.TryRemove(pair))
                    {
                        state.Evicted = true;
                        shouldDisposeGate = true;
                    }
                }

                if (shouldDisposeGate)
                {
                    state.Gate.Dispose();
                }
            }
        }

        private static void CancelQuietly(CancellationTokenSource? cts)
        {
            if (cts == null)
            {
                return;
            }

            try
            {
                cts.Cancel();
            }
            catch (ObjectDisposedException)
            {
                // Already disposed by the waiting caller's finally block.
            }
        }
    }
}
