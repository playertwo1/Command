using System;
using System.Collections.Generic;
using System.Threading;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public class PowerControlService : IPowerControlService, IDisposable
    {
        public const string PowerScheduleEvent = "ReceivePowerSchedule";
        public const int MaxDelaySeconds = 86400;

        private sealed class ActivePowerSchedule
        {
            public required string ScheduleId { get; init; }
            public required string Action { get; init; }
            public required DateTime ScheduledAtUtc { get; init; }
            public required DateTime ExecuteAtUtc { get; init; }
            public string? JobId { get; init; }
            public string? RequestedByDeviceId { get; init; }
            public required string RequestId { get; init; }
            public required CancellationTokenSource Cts { get; init; }
            public ITimer? Timer { get; set; }
        }

        private readonly WakeOnLanDiscoveryService _wakeDiscovery;
        private readonly PowerActionExecutor _powerActionExecutor;
        private readonly LidPolicyService _lidPolicyService;
        private readonly IJobHistoryService? _jobHistory;
        private readonly TimeProvider _time;
        private readonly IHubContext<DeckHub>? _hubContext;
        private readonly ILogger<PowerControlService>? _logger;
        private readonly object _scheduleLock = new();
        private ActivePowerSchedule? _activeSchedule;
        private bool _disposed;

        /// <summary>
        /// Quando falso (padrão em dev/testes), ações nativas são simuladas com sucesso seguro
        /// para não bloquear ou suspender acidentalmente a máquina do desenvolvedor ou ambiente de CI.
        /// </summary>
        public bool AllowNativeExecution { get; set; } = false;

        public PowerControlService(
            IJobHistoryService? jobHistory = null,
            Func<bool>? lockWorkstationInvoker = null,
            Func<bool>? suspendStateInvoker = null,
            ILogger<PowerControlService>? logger = null,
            Func<bool, bool>? exitWindowsInvoker = null,
            Func<IEnumerable<WakeInterfaceSnapshot>>? networkInterfaceProvider = null,
            IDisplayPowerAdapter? displayPowerAdapter = null,
            ILidPowerAdapter? lidPowerAdapter = null,
            string? lidStateFilePath = null,
            Func<bool>? hibernateInvoker = null,
            Func<bool>? logoffInvoker = null,
            TimeProvider? timeProvider = null,
            IHubContext<DeckHub>? hubContext = null)
        {
            _jobHistory = jobHistory;
            _time = timeProvider ?? TimeProvider.System;
            _hubContext = hubContext;
            _logger = logger;
            _wakeDiscovery = new WakeOnLanDiscoveryService(networkInterfaceProvider, logger);
            _powerActionExecutor = new PowerActionExecutor(
                jobHistory: jobHistory,
                lockWorkstationInvoker: lockWorkstationInvoker,
                suspendStateInvoker: suspendStateInvoker,
                exitWindowsInvoker: exitWindowsInvoker,
                displayPowerAdapter: displayPowerAdapter,
                allowNativeExecutionProvider: () => AllowNativeExecution,
                logger: logger,
                hibernateInvoker: hibernateInvoker,
                logoffInvoker: logoffInvoker);
            _lidPolicyService = new LidPolicyService(
                jobHistory: jobHistory,
                lidPowerAdapter: lidPowerAdapter,
                lidStateFilePath: lidStateFilePath,
                allowNativeExecutionProvider: () => AllowNativeExecution,
                logger: logger);
        }

        internal PowerControlService(
            WakeOnLanDiscoveryService wakeDiscovery,
            PowerActionExecutor powerActionExecutor,
            LidPolicyService lidPolicyService,
            IJobHistoryService? jobHistory = null,
            TimeProvider? timeProvider = null,
            IHubContext<DeckHub>? hubContext = null,
            ILogger<PowerControlService>? logger = null)
        {
            ArgumentNullException.ThrowIfNull(wakeDiscovery);
            ArgumentNullException.ThrowIfNull(powerActionExecutor);
            ArgumentNullException.ThrowIfNull(lidPolicyService);

            _wakeDiscovery = wakeDiscovery;
            _powerActionExecutor = powerActionExecutor;
            _lidPolicyService = lidPolicyService;
            _jobHistory = jobHistory;
            _time = timeProvider ?? TimeProvider.System;
            _hubContext = hubContext;
            _logger = logger;
        }

        public string FormatMacAddress(byte[]? physicalBytes) =>
            _wakeDiscovery.FormatMacAddress(physicalBytes);

        public bool IsValidMacAddress(string? macAddress) =>
            _wakeDiscovery.IsValidMacAddress(macAddress);

        public string NormalizeMacAddress(string? macAddress) =>
            _wakeDiscovery.NormalizeMacAddress(macAddress);

        public static string CalculateBroadcastIp(string? ipv4Address, string? subnetMask) =>
            WakeOnLanDiscoveryService.CalculateBroadcastIp(ipv4Address, subnetMask);

        public static bool IsTailscaleOrCgnatIp(string? ipv4Address) =>
            WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp(ipv4Address);

        public NetworkWakeInfoDto GetWakeInfo() =>
            _wakeDiscovery.GetWakeInfo();

        public PowerActionResultDto ExecutePowerAction(PowerActionRequest request, string? deviceId = null)
        {
            if (request == null || !request.DelaySeconds.HasValue || request.DelaySeconds.Value == 0)
            {
                return _powerActionExecutor.ExecutePowerAction(request!, deviceId);
            }

            return SchedulePowerAction(request, deviceId);
        }

        public ScheduledPowerActionDto GetScheduledPowerAction()
        {
            lock (_scheduleLock)
            {
                return BuildScheduleSnapshotLocked();
            }
        }

        public CancelScheduledPowerActionResultDto CancelScheduledPowerAction(string? scheduleId = null, string? deviceId = null)
        {
            ActivePowerSchedule? cancelled = null;
            ScheduledPowerActionDto snapshot;

            lock (_scheduleLock)
            {
                if (_activeSchedule == null)
                {
                    return new CancelScheduledPowerActionResultDto
                    {
                        Success = true,
                        Cancelled = false,
                        Message = "Nenhum agendamento de energia ativo.",
                        ScheduledAction = ScheduledPowerActionDto.Inactive()
                    };
                }

                if (!string.IsNullOrWhiteSpace(scheduleId) &&
                    !string.Equals(_activeSchedule.ScheduleId, scheduleId.Trim(), StringComparison.Ordinal))
                {
                    return new CancelScheduledPowerActionResultDto
                    {
                        Success = false,
                        Cancelled = false,
                        ErrorCode = "SCHEDULE_MISMATCH",
                        ErrorMessage = "O agendamento informado não corresponde ao timer ativo.",
                        ScheduledAction = BuildScheduleSnapshotLocked()
                    };
                }

                cancelled = _activeSchedule;
                _activeSchedule = null;
                DisposeScheduleLocked(cancelled);
                snapshot = ScheduledPowerActionDto.Inactive();
            }

            if (!string.IsNullOrWhiteSpace(cancelled.JobId))
            {
                TryUpdateJob(cancelled.JobId, "cancelled", "Agendamento de energia cancelado pelo usuário.");
            }

            BroadcastScheduleState(snapshot);
            _logger?.LogInformation("Agendamento de energia '{Action}' ({ScheduleId}) cancelado por {DeviceId}.",
                cancelled.Action, cancelled.ScheduleId, deviceId ?? "local");

            return new CancelScheduledPowerActionResultDto
            {
                Success = true,
                Cancelled = true,
                ScheduleId = cancelled.ScheduleId,
                JobId = cancelled.JobId,
                Message = "Agendamento de energia cancelado.",
                ScheduledAction = snapshot
            };
        }

        private PowerActionResultDto SchedulePowerAction(PowerActionRequest request, string? deviceId)
        {
            var now = _time.GetUtcNow().UtcDateTime;

            if (!request.Confirmed)
            {
                _logger?.LogWarning("Agendamento de energia abortado: falta de confirmação explícita.");
                return new PowerActionResultDto
                {
                    Success = false,
                    Action = request.Action ?? string.Empty,
                    Status = "aborted",
                    ErrorCode = "CONFIRMATION_REQUIRED",
                    ErrorMessage = "Confirmação explícita obrigatória para ações de energia/sessão.",
                    TimestampUtc = now
                };
            }

            int delaySeconds = request.DelaySeconds ?? 0;
            if (delaySeconds < 1 || delaySeconds > MaxDelaySeconds)
            {
                return new PowerActionResultDto
                {
                    Success = false,
                    Action = request.Action ?? string.Empty,
                    Status = "failed",
                    ErrorCode = "INVALID_DELAY",
                    ErrorMessage = $"O atraso deve estar entre 1 e {MaxDelaySeconds} segundos.",
                    TimestampUtc = now
                };
            }

            string action = request.Action?.Trim().ToLowerInvariant() ?? string.Empty;
            if (!PowerActionExecutor.IsActionAllowed(action))
            {
                return new PowerActionResultDto
                {
                    Success = false,
                    Action = request.Action ?? string.Empty,
                    Status = "failed",
                    ErrorCode = "ACTION_NOT_ALLOWED",
                    ErrorMessage = "Ação não permitida. Use lock, sleep, hibernate, logoff, shutdown, restart ou display_off.",
                    TimestampUtc = now
                };
            }

            ActivePowerSchedule? replaced = null;
            ScheduledPowerActionDto snapshot;
            string reqId = string.IsNullOrWhiteSpace(request.RequestId) ? Guid.NewGuid().ToString("N") : request.RequestId;
            string? jobId = null;

            lock (_scheduleLock)
            {
                if (_disposed)
                {
                    return new PowerActionResultDto
                    {
                        Success = false,
                        Action = action,
                        Status = "failed",
                        ErrorCode = "SERVICE_DISPOSED",
                        ErrorMessage = "Serviço de energia indisponível.",
                        TimestampUtc = now
                    };
                }

                if (_activeSchedule != null)
                {
                    if (!request.ReplaceExisting)
                    {
                        return new PowerActionResultDto
                        {
                            Success = false,
                            Action = action,
                            Status = "aborted",
                            ErrorCode = "TIMER_ALREADY_ACTIVE",
                            ErrorMessage = "Já existe uma ação de energia agendada. Cancele-a ou substitua o timer ativo.",
                            ScheduledAction = BuildScheduleSnapshotLocked(),
                            TimestampUtc = now
                        };
                    }

                    replaced = _activeSchedule;
                    _activeSchedule = null;
                    DisposeScheduleLocked(replaced);
                }

                if (_jobHistory != null)
                {
                    try
                    {
                        var actionType = PowerActionExecutor.GetAuditActionType(action);
                        var job = _jobHistory.GetOrCreateJob(reqId, actionType, Environment.MachineName, deviceId, out _);
                        jobId = job?.Id;
                        if (!string.IsNullOrWhiteSpace(jobId))
                        {
                            _jobHistory.UpdateJob(jobId, "scheduled");
                        }
                    }
#pragma warning disable CA1031 // Job tracking failure must not block power scheduling
                    catch (Exception ex)
                    {
                        _logger?.LogWarning(ex, "Falha ao registrar job agendado de energia para '{Action}'", action);
                    }
#pragma warning restore CA1031
                }

                var scheduleId = Guid.NewGuid().ToString("N");
                var executeAtUtc = now.AddSeconds(delaySeconds);
                var cts = new CancellationTokenSource();
                var entry = new ActivePowerSchedule
                {
                    ScheduleId = scheduleId,
                    Action = action,
                    ScheduledAtUtc = now,
                    ExecuteAtUtc = executeAtUtc,
                    JobId = jobId,
                    RequestedByDeviceId = deviceId,
                    RequestId = reqId,
                    Cts = cts
                };
                _activeSchedule = entry;
                entry.Timer = _time.CreateTimer(
                    callback: OnScheduledTimerFired,
                    state: scheduleId,
                    dueTime: TimeSpan.FromSeconds(delaySeconds),
                    period: Timeout.InfiniteTimeSpan);
                snapshot = BuildScheduleSnapshotLocked();
            }

            if (replaced != null && !string.IsNullOrWhiteSpace(replaced.JobId))
            {
                TryUpdateJob(replaced.JobId, "cancelled", "Substituído por um novo agendamento de energia.");
            }

            BroadcastScheduleState(snapshot);
            _logger?.LogInformation("Ação de energia '{Action}' agendada para {ExecuteAtUtc:O} ({DelaySeconds}s, scheduleId={ScheduleId}).",
                action, snapshot.ExecuteAtUtc, delaySeconds, snapshot.ScheduleId);

            return new PowerActionResultDto
            {
                Success = true,
                Action = action,
                Status = "scheduled",
                JobId = jobId,
                Message = $"Ação '{action}' agendada para daqui a {delaySeconds}s.",
                ScheduledAction = snapshot,
                TimestampUtc = now
            };
        }

        private void OnScheduledTimerFired(object? state)
        {
            if (state is not string scheduleId)
            {
                return;
            }

            ActivePowerSchedule? toExecute = null;
            lock (_scheduleLock)
            {
                if (_disposed ||
                    _activeSchedule == null ||
                    !string.Equals(_activeSchedule.ScheduleId, scheduleId, StringComparison.Ordinal) ||
                    _activeSchedule.Cts.IsCancellationRequested)
                {
                    return;
                }

                toExecute = _activeSchedule;
                _activeSchedule = null;
                DisposeScheduleLocked(toExecute, cancel: false);
            }

            BroadcastScheduleState(ScheduledPowerActionDto.Inactive());

            _powerActionExecutor.ExecutePowerActionInternal(
                new PowerActionRequest
                {
                    Action = toExecute.Action,
                    Confirmed = true,
                    RequestId = toExecute.RequestId
                },
                toExecute.RequestedByDeviceId,
                existingJobId: toExecute.JobId);
        }

        private ScheduledPowerActionDto BuildScheduleSnapshotLocked()
        {
            if (_activeSchedule == null)
            {
                return ScheduledPowerActionDto.Inactive();
            }

            var now = _time.GetUtcNow().UtcDateTime;
            var remaining = (int)Math.Ceiling((_activeSchedule.ExecuteAtUtc - now).TotalSeconds);
            return new ScheduledPowerActionDto
            {
                Active = true,
                ScheduleId = _activeSchedule.ScheduleId,
                Action = _activeSchedule.Action,
                ScheduledAtUtc = _activeSchedule.ScheduledAtUtc,
                ExecuteAtUtc = _activeSchedule.ExecuteAtUtc,
                RemainingSeconds = Math.Max(0, remaining),
                JobId = _activeSchedule.JobId,
                RequestedByDeviceId = _activeSchedule.RequestedByDeviceId
            };
        }

        private static void DisposeScheduleLocked(ActivePowerSchedule entry, bool cancel = true)
        {
            if (cancel)
            {
                try { entry.Cts.Cancel(); } catch (ObjectDisposedException) { }
            }
            try { entry.Timer?.Dispose(); } catch (ObjectDisposedException) { }
            try { entry.Cts.Dispose(); } catch (ObjectDisposedException) { }
        }

        private void TryUpdateJob(string jobId, string status, string? errorMessage = null)
        {
            try
            {
                _jobHistory?.UpdateJob(jobId, status, errorMessage);
            }
#pragma warning disable CA1031 // Best-effort job history update
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Falha ao atualizar job agendado {JobId} para {Status}", jobId, status);
            }
#pragma warning restore CA1031
        }

        private void BroadcastScheduleState(ScheduledPowerActionDto state)
        {
            if (_hubContext == null)
            {
                return;
            }

            _ = System.Threading.Tasks.Task.Run(async () =>
            {
                try
                {
                    await _hubContext.Clients.All.SendAsync(PowerScheduleEvent, state).ConfigureAwait(false);
                }
#pragma warning disable CA1031 // Best-effort SignalR broadcast
                catch (Exception ex)
                {
                    _logger?.LogDebug(ex, "Falha ao transmitir estado de agendamento de energia ({Event})", PowerScheduleEvent);
                }
#pragma warning restore CA1031
            });
        }

        public LidPowerPolicyStatusDto GetLidPolicyStatus() =>
            _lidPolicyService.GetLidPolicyStatus();

        public LidPowerPolicyStatusDto SetLidPolicy(LidPowerPolicyUpdateRequest request, string? deviceId = null) =>
            _lidPolicyService.SetLidPolicy(request, deviceId);

        public void Dispose()
        {
            lock (_scheduleLock)
            {
                if (_disposed) return;
                _disposed = true;
                if (_activeSchedule != null)
                {
                    DisposeScheduleLocked(_activeSchedule);
                    _activeSchedule = null;
                }
            }
        }
    }
}
