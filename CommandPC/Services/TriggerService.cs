using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Runtime.Versioning;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Actions.Providers;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Win32;

namespace Command.Services
{
    /// <summary>
    /// Servico de gatilhos do deck: executa botoes salvos automaticamente em eventos do PC
    /// (startup, resume, app_start, app_exit) e agendamentos (schedule), mesmo sem celular conectado.
    /// Preserva ActionPolicy (somente referencia botoes salvos por ID), bloqueia acoes que exigem
    /// confirmacao explicita e valida StepConditionEvaluator (fail-closed) + ProtectedScheduleService.
    /// </summary>
    public class TriggerService : BackgroundService
    {
        private static readonly TimeSpan DefaultPollInterval = TimeSpan.FromSeconds(2);
        private static readonly TimeSpan ScheduleMaxLateWindow = TimeSpan.FromSeconds(90);
        private static readonly TimeSpan EventMaxLateWindow = TimeSpan.FromMinutes(1);
        private const int MaxCooldownSeconds = 86400;

        private readonly StreamDeckConfigService _config;
        private readonly ButtonToggleService _toggles;
        private readonly ActionExecutorService _executor;
        private readonly StepConditionEvaluator _conditions;
        private readonly ProtectedScheduleService _scheduleGuard;
        private readonly ILogger<TriggerService> _logger;
        private readonly string _filePath;
        private readonly Func<IReadOnlySet<string>> _processProvider;
        private readonly TimeProvider _timeProvider;
        private readonly Func<DateTime> _localNow;
        private readonly TimeSpan _pollInterval;
        private readonly bool _subscribeToPowerEvents;

        private readonly object _lock = new();
        private readonly JsonSerializerOptions _jsonOptions = new()
        {
            WriteIndented = true,
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true
        };

        private List<DeckTrigger> _triggers = new();
        private HashSet<string>? _knownProcesses;
        private readonly Dictionary<string, DateTime> _evaluatedScheduleMinutes = new(StringComparer.Ordinal);
        private bool _powerSubscribed;

        [ActivatorUtilitiesConstructor]
        public TriggerService(
            StreamDeckConfigService config,
            ButtonToggleService toggles,
            ActionExecutorService executor,
            StepConditionEvaluator conditions,
            ProtectedScheduleService scheduleGuard,
            ILogger<TriggerService> logger)
            : this(config, toggles, executor, conditions, scheduleGuard, logger, null, null, null, null, null, true)
        {
        }

        internal TriggerService(
            StreamDeckConfigService config,
            ButtonToggleService toggles,
            ActionExecutorService executor,
            StepConditionEvaluator conditions,
            ProtectedScheduleService scheduleGuard,
            ILogger<TriggerService> logger,
            string? baseDir = null,
            Func<IReadOnlySet<string>>? processProvider = null,
            TimeProvider? timeProvider = null,
            Func<DateTime>? localNow = null,
            TimeSpan? pollInterval = null,
            bool subscribeToPowerEvents = true)
        {
            _config = config ?? throw new ArgumentNullException(nameof(config));
            _toggles = toggles ?? throw new ArgumentNullException(nameof(toggles));
            _executor = executor ?? throw new ArgumentNullException(nameof(executor));
            _conditions = conditions ?? throw new ArgumentNullException(nameof(conditions));
            _scheduleGuard = scheduleGuard ?? throw new ArgumentNullException(nameof(scheduleGuard));
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));

            var dir = string.IsNullOrWhiteSpace(baseDir) ? AppPaths.RoamingDir : baseDir;
            Directory.CreateDirectory(dir);
            _filePath = Path.Combine(dir, "triggers.json");

            _processProvider = processProvider ?? DefaultCaptureRunningProcesses;
            _timeProvider = timeProvider ?? TimeProvider.System;
            _localNow = localNow ?? (() => _timeProvider.GetLocalNow().DateTime);
            _pollInterval = pollInterval ?? DefaultPollInterval;
            _subscribeToPowerEvents = subscribeToPowerEvents;

            Load();
        }

        public IReadOnlyList<DeckTrigger> GetAll()
        {
            lock (_lock)
            {
                return _triggers.Select(Clone).ToList();
            }
        }

        public DeckTrigger? Get(string id)
        {
            if (string.IsNullOrWhiteSpace(id)) return null;
            lock (_lock)
            {
                var found = _triggers.Find(t => string.Equals(t.Id, id, StringComparison.Ordinal));
                return found == null ? null : Clone(found);
            }
        }

        public DeckTrigger Save(DeckTrigger trigger)
        {
            ArgumentNullException.ThrowIfNull(trigger);
            var normalized = NormalizeAndValidate(trigger);

            lock (_lock)
            {
                var idx = _triggers.FindIndex(t => string.Equals(t.Id, normalized.Id, StringComparison.Ordinal));
                if (idx >= 0)
                {
                    normalized.LastFiredUtc ??= _triggers[idx].LastFiredUtc;
                    normalized.LastStatus ??= _triggers[idx].LastStatus;
                    _triggers[idx] = normalized;
                }
                else
                {
                    _triggers.Add(normalized);
                }

                _evaluatedScheduleMinutes.Remove(normalized.Id);
                PersistLocked();
                return Clone(normalized);
            }
        }

        public bool Delete(string id)
        {
            if (string.IsNullOrWhiteSpace(id)) return false;

            lock (_lock)
            {
                var removed = _triggers.RemoveAll(t => string.Equals(t.Id, id, StringComparison.Ordinal)) > 0;
                if (removed)
                {
                    _evaluatedScheduleMinutes.Remove(id);
                    PersistLocked();
                }
                return removed;
            }
        }

        public async Task<TriggerExecutionResult?> TestAsync(string id, CancellationToken ct = default)
        {
            var trigger = Get(id);
            if (trigger == null) return null;

            return await ExecuteTriggerAsync(
                trigger,
                isManualTest: true,
                scheduledForUtc: _timeProvider.GetUtcNow(),
                ct: ct);
        }

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            SubscribePowerEvents();
            InitializeProcessSnapshot();

            try
            {
                await FireStartupAsync(stoppingToken);

                while (!stoppingToken.IsCancellationRequested)
                {
                    await PollOnceAsync(stoppingToken);

                    try
                    {
                        await Task.Delay(_pollInterval, stoppingToken);
                    }
                    catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                    {
                        break;
                    }
                }
            }
            finally
            {
                UnsubscribePowerEvents();
            }
        }

        public override void Dispose()
        {
            UnsubscribePowerEvents();
            base.Dispose();
        }

        internal void InitializeProcessSnapshot()
        {
            try
            {
                var snapshot = _processProvider();
                _knownProcesses = new HashSet<string>(snapshot.Select(NormalizeProcessName).Where(s => s.Length > 0), StringComparer.OrdinalIgnoreCase);
            }
#pragma warning disable CA1031 // Process inspection errors must never crash host background workers
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "TriggerService: failed to initialize process snapshot");
                _knownProcesses = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            }
#pragma warning restore CA1031
        }

        internal async Task FireStartupAsync(CancellationToken ct = default)
        {
            var triggers = SnapshotEnabledByEvent(TriggerEventTypes.Startup);
            foreach (var trigger in triggers)
            {
                if (ct.IsCancellationRequested) break;
                await ExecuteTriggerSafeAsync(trigger, _timeProvider.GetUtcNow(), ct);
            }
        }

        internal async Task HandleResumeAsync(CancellationToken ct = default)
        {
            var triggers = SnapshotEnabledByEvent(TriggerEventTypes.Resume);
            foreach (var trigger in triggers)
            {
                if (ct.IsCancellationRequested) break;
                await ExecuteTriggerSafeAsync(trigger, _timeProvider.GetUtcNow(), ct);
            }
        }

        internal async Task PollOnceAsync(CancellationToken ct = default)
        {
            await EvaluateProcessTransitionsAsync(ct);
            await EvaluateSchedulesAsync(ct);
        }

        private async Task EvaluateProcessTransitionsAsync(CancellationToken ct)
        {
            List<DeckTrigger> appStartTriggers;
            List<DeckTrigger> appExitTriggers;
            lock (_lock)
            {
                appStartTriggers = _triggers
                    .Where(t => t.Enabled && string.Equals(t.Event, TriggerEventTypes.AppStart, StringComparison.Ordinal))
                    .Select(Clone)
                    .ToList();
                appExitTriggers = _triggers
                    .Where(t => t.Enabled && string.Equals(t.Event, TriggerEventTypes.AppExit, StringComparison.Ordinal))
                    .Select(Clone)
                    .ToList();
            }

            if (appStartTriggers.Count == 0 && appExitTriggers.Count == 0)
            {
                return;
            }

            HashSet<string> current;
            try
            {
                current = new HashSet<string>(
                    _processProvider().Select(NormalizeProcessName).Where(s => s.Length > 0),
                    StringComparer.OrdinalIgnoreCase);
            }
#pragma warning disable CA1031 // Process inspection errors must never crash host background workers
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "TriggerService: process poll failed");
                return;
            }
#pragma warning restore CA1031

            if (_knownProcesses == null)
            {
                _knownProcesses = current;
                return;
            }

            var previous = _knownProcesses;
            _knownProcesses = current;

            if (appStartTriggers.Count > 0)
            {
                var started = new HashSet<string>(current, StringComparer.OrdinalIgnoreCase);
                started.ExceptWith(previous);
                if (started.Count > 0)
                {
                    foreach (var trigger in appStartTriggers)
                    {
                        if (ct.IsCancellationRequested) break;
                        if (MatchesProcessTrigger(trigger, started))
                        {
                            await ExecuteTriggerSafeAsync(trigger, _timeProvider.GetUtcNow(), ct);
                        }
                    }
                }
            }

            if (appExitTriggers.Count > 0)
            {
                var exited = new HashSet<string>(previous, StringComparer.OrdinalIgnoreCase);
                exited.ExceptWith(current);
                if (exited.Count > 0)
                {
                    foreach (var trigger in appExitTriggers)
                    {
                        if (ct.IsCancellationRequested) break;
                        if (MatchesProcessTrigger(trigger, exited))
                        {
                            await ExecuteTriggerSafeAsync(trigger, _timeProvider.GetUtcNow(), ct);
                        }
                    }
                }
            }
        }

        private async Task EvaluateSchedulesAsync(CancellationToken ct)
        {
            var scheduleTriggers = SnapshotEnabledByEvent(TriggerEventTypes.Schedule);
            if (scheduleTriggers.Count == 0) return;

            var nowLocal = _localNow();
            var nowUtc = _timeProvider.GetUtcNow();

            foreach (var trigger in scheduleTriggers)
            {
                if (ct.IsCancellationRequested) break;

                if (!TryGetScheduleTime(trigger, out var targetTime))
                {
                    continue;
                }

                if (trigger.Parameters.TryGetValue("days", out var daysSpec) &&
                    !string.IsNullOrWhiteSpace(daysSpec))
                {
                    var dayMatch = StepConditionEvaluator.TryEvaluateWeekday(daysSpec, nowLocal.DayOfWeek);
                    if (dayMatch != true)
                    {
                        continue;
                    }
                }

                var scheduledLocal = nowLocal.Date + targetTime;
                if (nowLocal < scheduledLocal)
                {
                    continue;
                }

                lock (_lock)
                {
                    if (_evaluatedScheduleMinutes.TryGetValue(trigger.Id, out var lastEvaluated) &&
                        lastEvaluated == scheduledLocal)
                    {
                        continue;
                    }
                    _evaluatedScheduleMinutes[trigger.Id] = scheduledLocal;
                }

                // Preserva o delta real independente de fuso horario para ProtectedScheduleService avaliar MaxLateWindow.
                var elapsedSinceScheduled = nowLocal - scheduledLocal;
                var scheduledForUtc = nowUtc - elapsedSinceScheduled;

                await ExecuteTriggerSafeAsync(trigger, scheduledForUtc, ct);
            }
        }

        private async Task ExecuteTriggerSafeAsync(DeckTrigger trigger, DateTimeOffset scheduledForUtc, CancellationToken ct)
        {
            try
            {
                await ExecuteTriggerAsync(trigger, isManualTest: false, scheduledForUtc: scheduledForUtc, ct: ct);
            }
#pragma warning disable CA1031 // Background trigger execution failures must be logged and never crash the worker
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "TriggerService: unexpected error executing trigger {TriggerId}", trigger.Id);
                UpdateTriggerStatus(trigger.Id, fired: false, "error");
            }
#pragma warning restore CA1031
        }

        internal async Task<TriggerExecutionResult> ExecuteTriggerAsync(
            DeckTrigger trigger,
            bool isManualTest,
            DateTimeOffset scheduledForUtc,
            CancellationToken ct = default)
        {
            if (ct.IsCancellationRequested)
            {
                return TriggerExecutionResult.Skipped("cancelled");
            }

            if (!_config.TryGetButton(trigger.ProfileId, trigger.ButtonId, out var button))
            {
                UpdateTriggerStatus(trigger.Id, fired: false, "button_not_found");
                return TriggerExecutionResult.Failed(
                    "button_not_found",
                    "BUTTON_NOT_FOUND",
                    L.T("Botão alvo não encontrado no perfil configurado."));
            }

            var tap = string.IsNullOrEmpty(trigger.Gesture) ||
                trigger.Gesture.Equals("tap", StringComparison.OrdinalIgnoreCase);

            // Verifica acao antes de alternar Toggle para nunca mudar estado se confirmacao for bloqueada.
            var previewAction = button.Toggle && tap
                ? (_toggles.IsOn(button.Id) && button.ActiveAction != null ? button.ActiveAction : button.Action)
                : button.ActionFor(trigger.Gesture);

            if (WindowsProvider.NeedsConfirmation(previewAction))
            {
                _logger.LogWarning(
                    "TriggerService: blocked destructive action requiring confirmation for trigger {TriggerId} ({ProfileId}/{ButtonId})",
                    trigger.Id, trigger.ProfileId, trigger.ButtonId);
                UpdateTriggerStatus(trigger.Id, fired: false, "blocked_confirmation");
                return TriggerExecutionResult.Failed(
                    "blocked_confirmation",
                    "CONFIRMATION_REQUIRED",
                    L.T("Confirmação explícita obrigatória."));
            }

            if (!isManualTest)
            {
                if (!_conditions.Evaluate(trigger.Condition, trigger.ButtonId))
                {
                    UpdateTriggerStatus(trigger.Id, fired: false, "skipped_condition");
                    return TriggerExecutionResult.Skipped("skipped_condition", "CONDITION_NOT_MET");
                }

                var isSchedule = string.Equals(trigger.Event, TriggerEventTypes.Schedule, StringComparison.Ordinal);
                var cooldownSeconds = isSchedule
                    ? Math.Max(60, trigger.CooldownSeconds)
                    : Math.Max(0, trigger.CooldownSeconds);

                var rule = new ProtectedScheduleRule(
                    RuleId: $"trigger:{trigger.Id}",
                    ActionId: $"{trigger.ProfileId}:{trigger.ButtonId}",
                    Cooldown: TimeSpan.FromSeconds(cooldownSeconds),
                    MaxLateWindow: isSchedule ? ScheduleMaxLateWindow : EventMaxLateWindow,
                    DeferWhenUserActive: false);

                var decision = _scheduleGuard.Evaluate(rule, scheduledForUtc, isUserActive: false);
                if (decision.Kind != ScheduleDecisionKind.Execute)
                {
                    var status = decision.Kind == ScheduleDecisionKind.Expired
                        ? "skipped_expired"
                        : "skipped_cooldown";
                    UpdateTriggerStatus(trigger.Id, fired: false, status);
                    return TriggerExecutionResult.Skipped(status, decision.ReasonCode);
                }
            }

            var action = button.Toggle && tap
                ? _toggles.Press(button)
                : button.ActionFor(trigger.Gesture);

            if (action == null)
            {
                UpdateTriggerStatus(trigger.Id, fired: false, "no_action");
                return TriggerExecutionResult.Failed(
                    "no_action",
                    "NO_ACTION_CONFIGURED",
                    L.T("O botão selecionado não possui ação configurada para este gesto."));
            }

            var execResult = await _executor.ExecuteActionAsync(action, button.Id, confirmed: false);
            if (!execResult.Success)
            {
                UpdateTriggerStatus(trigger.Id, fired: false, "error");
                return TriggerExecutionResult.Failed(
                    "error",
                    execResult.ErrorCode ?? ActionExecutionResult.ExecutionFailedCode,
                    execResult.ErrorMessage ?? L.T("Não foi possível executar a ação."));
            }

            UpdateTriggerStatus(trigger.Id, fired: true, "executed");
            return TriggerExecutionResult.Ok();
        }

        private void SubscribePowerEvents()
        {
            if (!_subscribeToPowerEvents || !OperatingSystem.IsWindows() || _powerSubscribed)
            {
                return;
            }

            try
            {
                SubscribeWindowsPowerModeChanged();
                _powerSubscribed = true;
            }
#pragma warning disable CA1031 // Best-effort Windows power event subscription
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "TriggerService: could not subscribe to Windows PowerModeChanged events");
            }
#pragma warning restore CA1031
        }

        private void UnsubscribePowerEvents()
        {
            if (!_powerSubscribed || !OperatingSystem.IsWindows())
            {
                return;
            }

            try
            {
                UnsubscribeWindowsPowerModeChanged();
            }
#pragma warning disable CA1031 // Teardown unsubscribe must remain non-throwing
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "TriggerService: failed to unsubscribe from PowerModeChanged");
            }
#pragma warning restore CA1031
            finally
            {
                _powerSubscribed = false;
            }
        }

        [SupportedOSPlatform("windows")]
        [MethodImpl(MethodImplOptions.NoInlining)]
        private void SubscribeWindowsPowerModeChanged()
        {
            SystemEvents.PowerModeChanged += OnPowerModeChanged;
        }

        [SupportedOSPlatform("windows")]
        [MethodImpl(MethodImplOptions.NoInlining)]
        private void UnsubscribeWindowsPowerModeChanged()
        {
            SystemEvents.PowerModeChanged -= OnPowerModeChanged;
        }

        [SupportedOSPlatform("windows")]
        private void OnPowerModeChanged(object? sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode != PowerModes.Resume) return;

            _ = Task.Run(async () =>
            {
                try
                {
                    await HandleResumeAsync(CancellationToken.None);
                }
#pragma warning disable CA1031 // Background resume handler must never crash the host
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "TriggerService: error handling Windows resume event");
                }
#pragma warning restore CA1031
            });
        }

        private List<DeckTrigger> SnapshotEnabledByEvent(string eventType)
        {
            lock (_lock)
            {
                return _triggers
                    .Where(t => t.Enabled && string.Equals(t.Event, eventType, StringComparison.Ordinal))
                    .Select(Clone)
                    .ToList();
            }
        }

        private void UpdateTriggerStatus(string id, bool fired, string status)
        {
            lock (_lock)
            {
                var found = _triggers.Find(t => string.Equals(t.Id, id, StringComparison.Ordinal));
                if (found == null) return;
                found.LastStatus = status;
                if (fired)
                {
                    found.LastFiredUtc = _timeProvider.GetUtcNow();
                }
            }
        }

        private static bool MatchesProcessTrigger(DeckTrigger trigger, HashSet<string> processNames)
        {
            if (!trigger.Parameters.TryGetValue("process", out var raw) || string.IsNullOrWhiteSpace(raw))
            {
                return false;
            }
            var target = NormalizeProcessName(raw);
            return target.Length > 0 && processNames.Contains(target);
        }

        private static bool TryGetScheduleTime(DeckTrigger trigger, out TimeSpan time)
        {
            time = default;
            if (!trigger.Parameters.TryGetValue("time", out var raw) || string.IsNullOrWhiteSpace(raw))
            {
                return false;
            }

            var trimmed = raw.Trim();
            return TimeSpan.TryParseExact(trimmed, @"hh\:mm", CultureInfo.InvariantCulture, out time)
                || TimeSpan.TryParseExact(trimmed, @"h\:mm", CultureInfo.InvariantCulture, out time);
        }

        private DeckTrigger NormalizeAndValidate(DeckTrigger trigger)
        {
            var eventType = TriggerEventTypes.Normalize(trigger.Event);
            if (!TriggerEventTypes.IsValid(eventType))
            {
                throw new ArgumentException(L.T("Tipo de evento de gatilho inválido."));
            }

            var profileId = (trigger.ProfileId ?? string.Empty).Trim();
            var buttonId = (trigger.ButtonId ?? string.Empty).Trim();
            if (string.IsNullOrEmpty(profileId) || string.IsNullOrEmpty(buttonId))
            {
                throw new ArgumentException(L.T("Selecione um perfil e um botão salvos para o gatilho."));
            }

            var gesture = NormalizeGesture(trigger.Gesture);
            var id = string.IsNullOrWhiteSpace(trigger.Id)
                ? Guid.NewGuid().ToString("N")
                : trigger.Id.Trim();

            if (!StreamDeckConfigService.IsValidProfileId(id))
            {
                throw new ArgumentException(L.T("ID de gatilho inválido."));
            }

            var parameters = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (trigger.Parameters != null)
            {
                foreach (var kv in trigger.Parameters)
                {
                    if (!string.IsNullOrWhiteSpace(kv.Key) && kv.Value != null)
                    {
                        parameters[kv.Key.Trim()] = kv.Value.Trim();
                    }
                }
            }

            if (eventType is TriggerEventTypes.AppStart or TriggerEventTypes.AppExit)
            {
                if (!parameters.TryGetValue("process", out var proc) || string.IsNullOrWhiteSpace(NormalizeProcessName(proc)))
                {
                    throw new ArgumentException(L.T("Informe o nome do processo para gatilhos de aplicativo."));
                }
                parameters["process"] = NormalizeProcessName(proc);
            }
            else if (eventType == TriggerEventTypes.Schedule)
            {
                if (!parameters.TryGetValue("time", out var timeStr) ||
                    !(TimeSpan.TryParseExact(timeStr.Trim(), @"hh\:mm", CultureInfo.InvariantCulture, out var parsed)
                      || TimeSpan.TryParseExact(timeStr.Trim(), @"h\:mm", CultureInfo.InvariantCulture, out parsed)))
                {
                    throw new ArgumentException(L.T("Informe um horário válido no formato HH:mm."));
                }
                parameters["time"] = $"{parsed.Hours:D2}:{parsed.Minutes:D2}";

                if (parameters.TryGetValue("days", out var days) && !string.IsNullOrWhiteSpace(days))
                {
                    if (StepConditionEvaluator.TryEvaluateWeekday(days, DayOfWeek.Monday) == null)
                    {
                        throw new ArgumentException(L.T("Dias da semana inválidos no agendamento."));
                    }
                }
            }

            StepCondition? condition = null;
            if (trigger.Condition != null && !string.IsNullOrWhiteSpace(trigger.Condition.Type))
            {
                condition = new StepCondition
                {
                    Type = trigger.Condition.Type.Trim().ToLowerInvariant(),
                    Target = string.IsNullOrWhiteSpace(trigger.Condition.Target) ? null : trigger.Condition.Target.Trim(),
                    Value = string.IsNullOrWhiteSpace(trigger.Condition.Value) ? null : trigger.Condition.Value.Trim(),
                    Negate = trigger.Condition.Negate
                };
            }

            var name = string.IsNullOrWhiteSpace(trigger.Name)
                ? $"{eventType} -> {buttonId}"
                : trigger.Name.Trim();

            return new DeckTrigger
            {
                Id = id,
                Name = name,
                Enabled = trigger.Enabled,
                Event = eventType,
                Parameters = parameters,
                Condition = condition,
                CooldownSeconds = Math.Clamp(trigger.CooldownSeconds, 0, MaxCooldownSeconds),
                ProfileId = profileId,
                ButtonId = buttonId,
                Gesture = gesture,
                LastFiredUtc = trigger.LastFiredUtc,
                LastStatus = trigger.LastStatus
            };
        }

        private static string NormalizeGesture(string? gesture)
        {
            return (gesture ?? string.Empty).Trim().ToLowerInvariant() switch
            {
                "longpress" => "longPress",
                "doubletap" => "doubleTap",
                _ => "tap"
            };
        }

        private static string NormalizeProcessName(string? name)
        {
            if (string.IsNullOrWhiteSpace(name)) return string.Empty;
            var trimmed = name.Trim();
            if (trimmed.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
            {
                trimmed = trimmed[..^4];
            }
            return trimmed.ToLowerInvariant();
        }

        private static IReadOnlySet<string> DefaultCaptureRunningProcesses()
        {
            var result = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            Process[] processes;
            try
            {
                processes = Process.GetProcesses();
            }
            catch (Exception ex) when (ex is InvalidOperationException or Win32Exception or PlatformNotSupportedException)
            {
                return result;
            }

            foreach (var proc in processes)
            {
                try
                {
                    var name = NormalizeProcessName(proc.ProcessName);
                    if (name.Length > 0) result.Add(name);
                }
                catch (Exception ex) when (ex is InvalidOperationException or Win32Exception or NotSupportedException)
                {
                    // Processo pode ter encerrado ou negar acesso sob UAC.
                }
                finally
                {
                    proc.Dispose();
                }
            }

            return result;
        }

        private void Load()
        {
            lock (_lock)
            {
                try
                {
                    if (!File.Exists(_filePath))
                    {
                        _triggers = new List<DeckTrigger>();
                        return;
                    }

                    var loaded = JsonSerializer.Deserialize<List<DeckTrigger>>(File.ReadAllText(_filePath), _jsonOptions);
                    _triggers = loaded ?? new List<DeckTrigger>();
                }
#pragma warning disable CA1031 // Fallback to empty trigger list if triggers.json is unreadable or corrupt
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "TriggerService: failed to load triggers.json, starting empty");
                    _triggers = new List<DeckTrigger>();
                }
#pragma warning restore CA1031
            }
        }

        private void PersistLocked()
        {
            var temporary = _filePath + ".tmp";
            using (var stream = new FileStream(temporary, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                JsonSerializer.Serialize(stream, _triggers, _jsonOptions);
                stream.Flush(flushToDisk: true);
            }
            File.Move(temporary, _filePath, overwrite: true);
        }

        private DeckTrigger Clone(DeckTrigger source) =>
            JsonSerializer.Deserialize<DeckTrigger>(JsonSerializer.SerializeToUtf8Bytes(source, _jsonOptions), _jsonOptions)!;
    }
}
