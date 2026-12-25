using System;
using System.Collections.Concurrent;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Sliders
{
    /// <summary>
    /// Per-(target, entityId) write throttler with latest-wins coalescing.
    /// Ensures rapid slider drags respect per-adapter rate limits without dropping the final resting value.
    /// </summary>
    public sealed class SliderWriteThrottler
    {
        private sealed class KeyState
        {
            public readonly SemaphoreSlim Gate = new(1, 1);
            public DateTimeOffset LastWriteUtc = DateTimeOffset.MinValue;
            public CancellationTokenSource? PendingDelayCts;
        }

        private readonly ConcurrentDictionary<string, KeyState> _states = new(StringComparer.OrdinalIgnoreCase);
        private readonly Func<DateTimeOffset> _utcNow;

        public SliderWriteThrottler(Func<DateTimeOffset>? utcNow = null)
        {
            _utcNow = utcNow ?? (() => DateTimeOffset.UtcNow);
        }

        public async Task<(bool Executed, T? Result)> ExecuteAsync<T>(
            string key,
            TimeSpan minInterval,
            Func<CancellationToken, Task<T>> action,
            CancellationToken ct = default)
        {
            var state = _states.GetOrAdd(key, _ => new KeyState());

            if (minInterval > TimeSpan.Zero)
            {
                CancellationTokenSource myDelayCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                CancellationTokenSource? previous;
                lock (state)
                {
                    previous = state.PendingDelayCts;
                    state.PendingDelayCts = myDelayCts;
                }

                // Supersede any earlier waiting write for this same slider entity.
                if (previous != null)
                {
                    try { previous.Cancel(); }
                    catch (ObjectDisposedException) { }
                }

                try
                {
                    var elapsed = _utcNow() - state.LastWriteUtc;
                    var remaining = minInterval - elapsed;
                    if (remaining > TimeSpan.Zero)
                    {
                        try
                        {
                            await Task.Delay(remaining, myDelayCts.Token).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
                        {
                            // Superseded by a newer slider write; skip external call gracefully.
                            return (false, default);
                        }
                    }
                }
                finally
                {
                    lock (state)
                    {
                        if (ReferenceEquals(state.PendingDelayCts, myDelayCts))
                        {
                            state.PendingDelayCts = null;
                        }
                    }
                    myDelayCts.Dispose();
                }
            }

            await state.Gate.WaitAsync(ct).ConfigureAwait(false);
            try
            {
                var result = await action(ct).ConfigureAwait(false);
                state.LastWriteUtc = _utcNow();
                return (true, result);
            }
            finally
            {
                state.Gate.Release();
            }
        }
    }
}
