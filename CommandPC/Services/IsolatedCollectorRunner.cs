using System.Collections.Concurrent;

namespace Command.Services
{
    public enum CollectorStatus
    {
        Ok,
        TimedOut,
        Busy,
        Unavailable,
        Error
    }

    public sealed record CollectorResult<T>(
        string CollectorId,
        CollectorStatus Status,
        T? Value,
        DateTimeOffset SampledAtUtc,
        TimeSpan Duration,
        string? ErrorCode = null);

    /// <summary>
    /// Prova de compatibilidade em .NET 8 do padrão ExecutorColetorIsolado (Notebook Bot N3 / U1.3).
    /// Garante prazo real por coletor, impede acúmulo de execuções sobrepostas da mesma chave e
    /// nunca propaga exceções não tratadas ou dados privados para o chamador.
    /// </summary>
    public sealed class IsolatedCollectorRunner
    {
        private readonly ConcurrentDictionary<string, byte> _inFlight = new(StringComparer.Ordinal);
        private readonly TimeProvider _time;

        public IsolatedCollectorRunner(TimeProvider? time = null)
        {
            _time = time ?? TimeProvider.System;
        }

        public bool IsRunning(string collectorId) =>
            !string.IsNullOrWhiteSpace(collectorId) && _inFlight.ContainsKey(collectorId);

        public async Task<CollectorResult<T>> RunAsync<T>(
            string collectorId,
            Func<CancellationToken, Task<T>> probe,
            TimeSpan timeout,
            CancellationToken cancellationToken = default)
        {
            ArgumentException.ThrowIfNullOrWhiteSpace(collectorId);
            ArgumentNullException.ThrowIfNull(probe);

            var start = _time.GetUtcNow();
            if (!_inFlight.TryAdd(collectorId, 0))
            {
                return new CollectorResult<T>(
                    collectorId,
                    CollectorStatus.Busy,
                    default,
                    start,
                    TimeSpan.Zero,
                    "COLLECTOR_BUSY");
            }

            CancellationTokenSource? timeoutCts = null;
            CancellationTokenSource? linkedCts = null;
            Task<T>? probeTask = null;

            try
            {
                timeoutCts = timeout > TimeSpan.Zero
                    ? new CancellationTokenSource(timeout)
                    : new CancellationTokenSource();
                linkedCts = CancellationTokenSource.CreateLinkedTokenSource(
                    cancellationToken,
                    timeoutCts.Token);

                probeTask = Task.Run(() => probe(linkedCts.Token), linkedCts.Token);
                var completed = await Task.WhenAny(probeTask, Task.Delay(timeout, cancellationToken))
                    .ConfigureAwait(false);

                if (completed != probeTask)
                {
                    await linkedCts.CancelAsync().ConfigureAwait(false);
                    var elapsed = _time.GetUtcNow() - start;
                    return new CollectorResult<T>(
                        collectorId,
                        CollectorStatus.TimedOut,
                        default,
                        _time.GetUtcNow(),
                        elapsed,
                        "COLLECTOR_TIMEOUT");
                }

                var value = await probeTask.ConfigureAwait(false);
                return new CollectorResult<T>(
                    collectorId,
                    CollectorStatus.Ok,
                    value,
                    _time.GetUtcNow(),
                    _time.GetUtcNow() - start);
            }
            catch (OperationCanceledException) when (timeoutCts is { IsCancellationRequested: true } && !cancellationToken.IsCancellationRequested)
            {
                return new CollectorResult<T>(
                    collectorId,
                    CollectorStatus.TimedOut,
                    default,
                    _time.GetUtcNow(),
                    _time.GetUtcNow() - start,
                    "COLLECTOR_TIMEOUT");
            }
            catch (OperationCanceledException)
            {
                return new CollectorResult<T>(
                    collectorId,
                    CollectorStatus.Unavailable,
                    default,
                    _time.GetUtcNow(),
                    _time.GetUtcNow() - start,
                    "COLLECTOR_CANCELLED");
            }
            catch (PlatformNotSupportedException)
            {
                return new CollectorResult<T>(
                    collectorId,
                    CollectorStatus.Unavailable,
                    default,
                    _time.GetUtcNow(),
                    _time.GetUtcNow() - start,
                    "PLATFORM_UNSUPPORTED");
            }
#pragma warning disable CA1031 // Coletor isolado converte qualquer falha de sensor em resultado tipado sem derrubar o host.
            catch (Exception ex)
            {
                return new CollectorResult<T>(
                    collectorId,
                    CollectorStatus.Error,
                    default,
                    _time.GetUtcNow(),
                    _time.GetUtcNow() - start,
                    ex.GetType().Name);
            }
#pragma warning restore CA1031
            finally
            {
                if (probeTask is { IsCompleted: false })
                {
                    var ctsToDispose = linkedCts;
                    var timeoutCtsToDispose = timeoutCts;
                    _ = probeTask.ContinueWith(
                        t =>
                        {
                            try
                            {
                                _ = t.Exception;
                            }
                            finally
                            {
                                ctsToDispose?.Dispose();
                                timeoutCtsToDispose?.Dispose();
                                _inFlight.TryRemove(collectorId, out _);
                            }
                        },
                        CancellationToken.None,
                        TaskContinuationOptions.ExecuteSynchronously,
                        TaskScheduler.Default);
                }
                else
                {
                    if (probeTask is { IsFaulted: true })
                    {
                        _ = probeTask.Exception;
                    }

                    linkedCts?.Dispose();
                    timeoutCts?.Dispose();
                    _inFlight.TryRemove(collectorId, out _);
                }
            }
        }
    }
}
