using System.Diagnostics.CodeAnalysis;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Integrations
{
    /// <summary>
    /// Base compartilhada para watchdogs de reconexao automatica (Discord, OBS, Tuya).
    /// Centraliza o atraso inicial, o laco de polling, o cancelamento no encerramento e
    /// o escalonamento opcional de logs de falhas consecutivas.
    /// </summary>
    public abstract partial class AutoConnectWatchdogService : BackgroundService
    {
        private readonly ILogger _logger;
        private int _consecutiveFailures;
        private string? _lastWarning;

        protected AutoConnectWatchdogService(ILogger logger) =>
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));

        protected abstract string ServiceName { get; }
        protected abstract TimeSpan StartupDelay { get; }
        protected abstract TimeSpan PollInterval { get; }
        protected virtual bool EscalateRepeatedFailures => false;
        protected virtual bool DeduplicateFailureWarnings => false;
        protected virtual bool ReportRetryCountOnConnect => false;

        protected virtual bool IsExpectedTransientError(Exception exception) => false;
        protected abstract Task<bool> TryConnectAsync(CancellationToken cancellationToken);
        protected virtual Task OnShutdownAsync(CancellationToken cancellationToken) => Task.CompletedTask;
        protected virtual Task DelayAsync(TimeSpan delay, CancellationToken cancellationToken) =>
            Task.Delay(delay, cancellationToken);

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            try
            {
                await DelayAsync(StartupDelay, stoppingToken);

                while (!stoppingToken.IsCancellationRequested)
                {
                    await RunAttemptAsync(stoppingToken);
                    await DelayAsync(PollInterval, stoppingToken);
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                // Encerramento normal do servico.
            }
        }

        public override async Task StopAsync(CancellationToken cancellationToken)
        {
            await base.StopAsync(cancellationToken);
            await OnShutdownAsync(cancellationToken);
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Auto-connect watchdogs must keep polling across arbitrary integration and transport errors.")]
        private async Task RunAttemptAsync(CancellationToken stoppingToken)
        {
            try
            {
                if (await TryConnectAsync(stoppingToken))
                {
                    if (ReportRetryCountOnConnect && _consecutiveFailures > 1)
                        LogConnectedAfterRetries(_logger, ServiceName, _consecutiveFailures);
                    else
                        LogConnected(_logger, ServiceName);

                    _consecutiveFailures = 0;
                    _lastWarning = null;
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex) when (IsExpectedTransientError(ex))
            {
                LogAttemptFailedDebug(_logger, ServiceName, ex.Message);
            }
            catch (Exception ex)
            {
                if (!EscalateRepeatedFailures)
                {
                    LogAttemptFailedDebug(_logger, ServiceName, ex.Message);
                    return;
                }

                _consecutiveFailures++;
                if (_consecutiveFailures > 1 && (!DeduplicateFailureWarnings || ex.Message != _lastWarning))
                {
                    LogRepeatedFailuresWarning(_logger, ServiceName, _consecutiveFailures, ex.Message);
                    if (DeduplicateFailureWarnings)
                        _lastWarning = ex.Message;
                }
                else
                {
                    LogAttemptFailedDebug(_logger, ServiceName, ex.Message);
                }
            }
        }

        [LoggerMessage(Level = LogLevel.Information, Message = "{Service} auto-connect: conectado.")]
        private static partial void LogConnected(ILogger logger, string service);

        [LoggerMessage(Level = LogLevel.Information, Message = "{Service} auto-connect: conectado depois de {Attempts} tentativas.")]
        private static partial void LogConnectedAfterRetries(ILogger logger, string service, int attempts);

        [LoggerMessage(Level = LogLevel.Warning, Message = "{Service} auto-connect: {Attempts} tentativas seguidas falharam ({Message})")]
        private static partial void LogRepeatedFailuresWarning(ILogger logger, string service, int attempts, string message);

        [LoggerMessage(Level = LogLevel.Debug, Message = "{Service} auto-connect: {Message}")]
        private static partial void LogAttemptFailedDebug(ILogger logger, string service, string message);
    }
}
