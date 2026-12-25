using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;

namespace Command.Services
{
    internal sealed class ClipboardStaDispatcher : IDisposable
    {
        private const int MaxClipboardAttempts = 4;
        private const int RetryDelayMs = 25;
        private const int StaQueueCapacity = 64;
        internal static readonly TimeSpan StaTimeout = TimeSpan.FromSeconds(5);

        private readonly object _staWorkerLock = new();
        private readonly Channel<StaWorkItem> _staChannel = Channel.CreateBounded<StaWorkItem>(
            new BoundedChannelOptions(StaQueueCapacity)
            {
                SingleReader = true,
                SingleWriter = false,
                FullMode = BoundedChannelFullMode.Wait,
            });

        private Thread? _staWorkerThread;
        private int _staWorkerCreationCount;
        private bool _disposed;

        internal int WorkerCreationCount => Volatile.Read(ref _staWorkerCreationCount);

        internal static T ExecuteWithRetry<T>(Func<T> action)
        {
            Exception? lastError = null;
            for (var attempt = 0; attempt < MaxClipboardAttempts; attempt++)
            {
                try
                {
                    return action();
                }
                catch (ExternalException ex)
                {
                    lastError = ex;
                    if (attempt + 1 < MaxClipboardAttempts)
                    {
                        Thread.Sleep(RetryDelayMs);
                    }
                }
            }

            throw lastError ?? new InvalidOperationException("Failed to access Windows clipboard.");
        }

        internal async Task<T> RunAsync<T>(Func<T> action, CancellationToken cancellationToken = default)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            cancellationToken.ThrowIfCancellationRequested();

            if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            {
                return action();
            }

            EnsureStaWorkerStarted();

            var tcs = new TaskCompletionSource<object?>(TaskCreationOptions.RunContinuationsAsynchronously);
            var workItem = new StaWorkItem(() => action(), tcs, cancellationToken);

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeoutCts.CancelAfter(StaTimeout);

            try
            {
                await _staChannel.Writer.WriteAsync(workItem, timeoutCts.Token).ConfigureAwait(false);
            }
            catch (ChannelClosedException)
            {
                throw new ObjectDisposedException(nameof(WindowsClipboardService));
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                throw new TimeoutException("Timed out waiting to enqueue Windows clipboard STA operation.");
            }

            try
            {
                var result = await tcs.Task.WaitAsync(timeoutCts.Token).ConfigureAwait(false);
                return (T)result!;
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                throw new TimeoutException("Timed out waiting for Windows clipboard STA operation.");
            }
        }

        private void EnsureStaWorkerStarted()
        {
            if (_staWorkerThread is not null)
            {
                return;
            }

            lock (_staWorkerLock)
            {
                ObjectDisposedException.ThrowIf(_disposed, this);
                if (_staWorkerThread is not null)
                {
                    return;
                }

                var worker = new Thread(RunStaWorkerLoop)
                {
                    IsBackground = true,
                    Name = "CommandClipboardWorkerSTA",
                };

                if (OperatingSystem.IsWindows())
                {
                    worker.SetApartmentState(ApartmentState.STA);
                }

                _staWorkerThread = worker;
                Interlocked.Increment(ref _staWorkerCreationCount);
                worker.Start();
            }
        }

        private void RunStaWorkerLoop()
        {
            var reader = _staChannel.Reader;
            try
            {
                while (reader.WaitToReadAsync().AsTask().GetAwaiter().GetResult())
                {
                    while (reader.TryRead(out var item))
                    {
                        if (_disposed)
                        {
                            item.Completion.TrySetCanceled();
                            continue;
                        }

                        if (item.CancellationToken.IsCancellationRequested)
                        {
                            item.Completion.TrySetCanceled(item.CancellationToken);
                            continue;
                        }

                        try
                        {
                            var result = item.Work();
                            item.Completion.TrySetResult(result);
                        }
                        catch (ArgumentException ex)
                        {
                            item.Completion.TrySetException(ex);
                        }
#pragma warning disable CA1031 // Marshal any STA worker exception to the awaiting caller
                        catch (Exception ex)
                        {
                            item.Completion.TrySetException(
                                new InvalidOperationException("Windows clipboard operation failed.", ex));
                        }
#pragma warning restore CA1031
                    }
                }
            }
            finally
            {
                while (reader.TryRead(out var remaining))
                {
                    remaining.Completion.TrySetCanceled();
                }
            }
        }

        public void Dispose()
        {
            if (_disposed)
            {
                return;
            }

            _disposed = true;
            _staChannel.Writer.TryComplete();

            Thread? worker;
            lock (_staWorkerLock)
            {
                worker = _staWorkerThread;
                _staWorkerThread = null;
            }

            if (worker is not null && worker.IsAlive && Thread.CurrentThread != worker)
            {
                worker.Join(TimeSpan.FromSeconds(2));
            }
        }

        private sealed record StaWorkItem(
            Func<object?> Work,
            TaskCompletionSource<object?> Completion,
            CancellationToken CancellationToken);
    }
}
