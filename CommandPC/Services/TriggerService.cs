using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.Versioning;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Win32;

namespace Command.Services
{
    /// <summary>
    /// Serviço hospedado que executa botões salvos do Stream Deck em eventos do PC
    /// (`startup`, `resume`, `app_start`, `app_exit`, `schedule`), mesmo sem celular conectado.
    /// Reutiliza `StepConditionEvaluator`, `ProtectedScheduleService`, `ActionExecutorService`
    /// e `ActionPolicy` em modo fail-closed e sem ações destrutivas não confirmadas.
    /// </summary>
    public sealed class TriggerService : BackgroundService
    {
        public static readonly IReadOnlySet<string> ValidEventTypes =
            new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                "startup",
                "resume",
                "app_start",
                "app_exit",
                "schedule",
                "hotkey",
            };

        private static readonly HashSet<string> DestructiveWindowsOps =
            new(StringComparer.OrdinalIgnoreCase)
            {
                "shutdown",
                "restart",
                "reboot",
                "sleep",
                "hibernate",
                "logoff",
                "signout",
            };

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            WriteIndented = true,
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
        };

        private readonly StreamDeckConfigService _config;
        private readonly ActionExecutorService _executor;
        private readonly StepConditionEvaluator _conditions;
        private readonly ProtectedScheduleService _schedule;
        private readonly IGlobalHotkeyRegistrar? _hotkeyRegistrar;
        private readonly ILogger<TriggerService>? _logger;
        private readonly string _storagePath;
        private readonly Func<DateTimeOffset> _utcNow;
        private readonly Func<DateTime> _localNow;
        private readonly Func<IReadOnlySet<string>> _runningProcesses;
        private readonly TimeSpan _pollInterval;

        private readonly object _lock = new();
        private readonly List<DeckTrigger> _triggers = new();
        private readonly SemaphoreSlim _wakeSignal = new(0, 1);
        private HashSet<string> _previousProcesses = new(StringComparer.OrdinalIgnoreCase);
        private bool _processesSeeded;
        private bool _startupFired;
        private bool _disposed;

        public TriggerService(
            StreamDeckConfigService config,
            ActionExecutorService executor,
            StepConditionEvaluator conditions,
            ProtectedScheduleService schedule,
            ILogger<TriggerService>? logger = null,
            IGlobalHotkeyRegistrar? hotkeyRegistrar = null,
            string? storagePath = null,
            Func<DateTimeOffset>? utcNow = null,
            Func<DateTime>? localNow = null,
            Func<IReadOnlySet<string>>? runningProcesses = null,
            TimeSpan? pollInterval = null)
        {
            _config = config;
            _executor = executor;
            _conditions = conditions;
            _schedule = schedule;
            _hotkeyRegistrar = hotkeyRegistrar;
            _logger = logger;
            _storagePath = string.IsNullOrWhiteSpace(storagePath)
                ? Path.Combine(AppPaths.RoamingDir, "triggers.json")
                : storagePath;
            _utcNow = utcNow ?? (() => DateTimeOffset.UtcNow);
            _localNow = localNow ?? (() => DateTime.Now);
            _runningProcesses = runningProcesses ?? DefaultRunningProcesses;
            _pollInterval = pollInterval ?? TimeSpan.FromSeconds(5);
            Load();
        }

        public IReadOnlyList<DeckTrigger> List()
        {
            lock (_lock)
            {
                return _triggers.Select(t => t with { }).ToList();
            }
        }

        public DeckTrigger? Get(string id)
        {
            if (string.IsNullOrWhiteSpace(id)) return null;
            lock (_lock)
            {
                var found = _triggers.FirstOrDefault(t => string.Equals(t.Id, id.Trim(), StringComparison.OrdinalIgnoreCase));
                return found is null ? null : found with { };
            }
        }

        public DeckTrigger Upsert(DeckTrigger incoming)
        {
            ArgumentNullException.ThrowIfNull(incoming);
            var normalized = ValidateAndNormalize(incoming);

            lock (_lock)
            {
                if (normalized.Enabled && string.Equals(normalized.EventType, "hotkey", StringComparison.OrdinalIgnoreCase))
                {
                    EnsureNoDuplicateHotkeyLocked(normalized.Id, normalized.Hotkey!);
                    RegisterHotkeyOrThrow(normalized.Id, normalized.Hotkey!);
                }
                else
                {
                    _hotkeyRegistrar?.Unregister(normalized.Id);
                }

                var index = _triggers.FindIndex(t => string.Equals(t.Id, normalized.Id, StringComparison.OrdinalIgnoreCase));
                if (index >= 0)
                {
                    normalized = normalized with
                    {
                        LastFiredUtc = _triggers[index].LastFiredUtc,
                        LastResult = _triggers[index].LastResult,
                    };
                    _triggers[index] = normalized;
                }
                else
                {
                    _triggers.Add(normalized);
                }

                SaveLocked();
                if (HasEnabledPollableTriggersLocked())
                {
                    SignalWakeLocked();
                }
                return normalized with { };
            }
        }

        public DeckTrigger? SetEnabled(string id, bool enabled)
        {
            if (string.IsNullOrWhiteSpace(id)) return null;
            lock (_lock)
            {
                var index = _triggers.FindIndex(t => string.Equals(t.Id, id.Trim(), StringComparison.OrdinalIgnoreCase));
                if (index < 0) return null;
                var updated = _triggers[index] with { Enabled = enabled };
                if (string.Equals(updated.EventType, "hotkey", StringComparison.OrdinalIgnoreCase))
                {
                    if (enabled)
                    {
                        if (string.IsNullOrWhiteSpace(updated.Hotkey))
                        {
                            throw new ArgumentException("Atalho global inválido para este gatilho.");
                        }
                        EnsureNoDuplicateHotkeyLocked(updated.Id, updated.Hotkey);
                        RegisterHotkeyOrThrow(updated.Id, updated.Hotkey);
                    }
                    else
                    {
                        _hotkeyRegistrar?.Unregister(updated.Id);
                    }
                }
                _triggers[index] = updated;
                SaveLocked();
                if (HasEnabledPollableTriggersLocked())
                {
                    SignalWakeLocked();
                }
                return updated with { };
            }
        }

        public bool Delete(string id)
        {
            if (string.IsNullOrWhiteSpace(id)) return false;
            lock (_lock)
            {
                var trimmed = id.Trim();
                var removed = _triggers.RemoveAll(t => string.Equals(t.Id, trimmed, StringComparison.OrdinalIgnoreCase)) > 0;
                if (removed)
                {
                    _hotkeyRegistrar?.Unregister(trimmed);
                    SaveLocked();
                    if (HasEnabledPollableTriggersLocked())
                    {
                        SignalWakeLocked();
                    }
                }
                return removed;
            }
        }

        public async Task<TriggerExecutionResult> NotifyHotkeyAsync(string triggerId, CancellationToken ct = default)
        {
            var trigger = Get(triggerId);
            if (trigger is null)
                return new TriggerExecutionResult(false, "TRIGGER_NOT_FOUND", "Gatilho não encontrado.");
            if (!trigger.Enabled || !string.Equals(trigger.EventType, "hotkey", StringComparison.OrdinalIgnoreCase))
                return new TriggerExecutionResult(false, "TRIGGER_DISABLED", "Gatilho desativado.");

            var now = _utcNow();
            var cooldown = TimeSpan.FromSeconds(Math.Clamp(trigger.CooldownSeconds, 1, 86400));
            if (trigger.LastFiredUtc.HasValue && (now - trigger.LastFiredUtc.Value) < cooldown)
            {
                return new TriggerExecutionResult(false, "COOLDOWN_ACTIVE", "Aguarde o intervalo de cooldown do gatilho.");
            }

            return await ExecuteTriggerAsync(trigger, isTest: false, ct);
        }

        public async Task<TriggerExecutionResult> TestFireAsync(string id, CancellationToken ct = default)
        {
            var trigger = Get(id);
            if (trigger is null)
            {
                return new TriggerExecutionResult(false, "TRIGGER_NOT_FOUND", "Gatilho não encontrado.");
            }
            return await ExecuteTriggerAsync(trigger, isTest: true, ct);
        }

        public async Task NotifyResumeAsync(CancellationToken ct = default)
        {
            var resumeTriggers = List().Where(t => t.Enabled && string.Equals(t.EventType, "resume", StringComparison.OrdinalIgnoreCase)).ToList();
            foreach (var trigger in resumeTriggers)
            {
                if (ct.IsCancellationRequested) break;
                await ExecuteTriggerAsync(trigger, isTest: false, ct);
            }
        }

        public async Task EvaluateTickAsync(CancellationToken ct = default)
        {
            var runStartup = !_startupFired;
            if (runStartup)
            {
                _startupFired = true;
            }

            List<DeckTrigger>? startupTriggers = null;
            List<DeckTrigger>? appTriggers = null;
            List<DeckTrigger>? scheduleTriggers = null;

            lock (_lock)
            {
                foreach (var trigger in _triggers)
                {
                    if (!trigger.Enabled) continue;

                    if (runStartup && string.Equals(trigger.EventType, "startup", StringComparison.OrdinalIgnoreCase))
                    {
                        (startupTriggers ??= new List<DeckTrigger>()).Add(trigger);
                    }
                    else if (string.Equals(trigger.EventType, "app_start", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(trigger.EventType, "app_exit", StringComparison.OrdinalIgnoreCase))
                    {
                        (appTriggers ??= new List<DeckTrigger>()).Add(trigger);
                    }
                    else if (string.Equals(trigger.EventType, "schedule", StringComparison.OrdinalIgnoreCase))
                    {
                        (scheduleTriggers ??= new List<DeckTrigger>()).Add(trigger);
                    }
                }
            }

            if (startupTriggers is not null)
            {
                foreach (var trigger in startupTriggers)
                {
                    if (ct.IsCancellationRequested) break;
                    await ExecuteTriggerAsync(trigger, isTest: false, ct);
                }
            }

            // Process lifecycle triggers (`app_start`, `app_exit`)
            if (appTriggers is null)
            {
                if (_processesSeeded || _previousProcesses.Count > 0)
                {
                    _previousProcesses.Clear();
                    _processesSeeded = false;
                }
            }
            else
            {
                var currentProcesses = _runningProcesses();
                if (!_processesSeeded)
                {
                    _previousProcesses.Clear();
                    foreach (var proc in currentProcesses)
                    {
                        _previousProcesses.Add(proc);
                    }
                    _processesSeeded = true;
                }
                else
                {
                    List<DeckTrigger>? matchedAppTriggers = null;
                    foreach (var trigger in appTriggers)
                    {
                        var target = NormalizeProcessName(trigger.TargetApp);
                        if (string.IsNullOrEmpty(target)) continue;

                        var isStart = string.Equals(trigger.EventType, "app_start", StringComparison.OrdinalIgnoreCase);
                        var matched = isStart
                            ? currentProcesses.Contains(target) && !_previousProcesses.Contains(target)
                            : !currentProcesses.Contains(target) && _previousProcesses.Contains(target);
                        if (matched)
                        {
                            (matchedAppTriggers ??= new List<DeckTrigger>()).Add(trigger);
                        }
                    }

                    _previousProcesses.Clear();
                    foreach (var proc in currentProcesses)
                    {
                        _previousProcesses.Add(proc);
                    }

                    if (matchedAppTriggers is not null)
                    {
                        foreach (var trigger in matchedAppTriggers)
                        {
                            if (ct.IsCancellationRequested) break;
                            await ExecuteTriggerAsync(trigger, isTest: false, ct);
                        }
                    }
                }
            }

            // Schedule triggers (`schedule`)
            if (scheduleTriggers is not null)
            {
                var localNow = _localNow();
                var utcNow = _utcNow();
                foreach (var trigger in scheduleTriggers)
                {
                    if (ct.IsCancellationRequested) break;
                    if (!TryParseScheduleTime(trigger.ScheduleTime, out var scheduledTime)) continue;
                    if (!string.IsNullOrWhiteSpace(trigger.Weekdays))
                    {
                        var dayMatch = StepConditionEvaluator.TryEvaluateWeekday(trigger.Weekdays, localNow.DayOfWeek);
                        if (dayMatch != true) continue;
                    }

                    var scheduledLocal = localNow.Date.Add(scheduledTime);
                    var delta = localNow - scheduledLocal;
                    if (delta < TimeSpan.Zero || delta > TimeSpan.FromMinutes(2)) continue;

                    var scheduledUtc = utcNow - delta;
                    var cooldown = TimeSpan.FromSeconds(Math.Clamp(trigger.CooldownSeconds, 30, 86400));
                    var rule = new ProtectedScheduleRule(
                        RuleId: $"trigger:{trigger.Id}",
                        ActionId: trigger.ButtonId,
                        Cooldown: cooldown,
                        MaxLateWindow: TimeSpan.FromMinutes(2),
                        DeferWhenUserActive: false);
                    var decision = _schedule.Evaluate(rule, scheduledUtc, isUserActive: false);
                    if (decision.Kind == ScheduleDecisionKind.Execute)
                    {
                        await ExecuteTriggerAsync(trigger, isTest: false, ct);
                    }
                }
            }
        }

        private static bool IsPollableEventType(string? eventType) =>
            string.Equals(eventType, "app_start", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(eventType, "app_exit", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(eventType, "schedule", StringComparison.OrdinalIgnoreCase);

        private bool HasEnabledPollableTriggersLocked()
        {
            foreach (var trigger in _triggers)
            {
                if (trigger.Enabled && IsPollableEventType(trigger.EventType))
                {
                    return true;
                }
            }
            return false;
        }

        private bool HasEnabledPollableTriggers()
        {
            lock (_lock)
            {
                return HasEnabledPollableTriggersLocked();
            }
        }

        private void SignalWakeLocked()
        {
            if (_disposed || _wakeSignal.CurrentCount > 0) return;
            try
            {
                _wakeSignal.Release();
            }
            catch (SemaphoreFullException) { }
            catch (ObjectDisposedException) { }
        }

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            if (OperatingSystem.IsWindows())
            {
                HookPowerEvents();
            }

            if (_hotkeyRegistrar is not null)
            {
                _hotkeyRegistrar.HotkeyPressed += OnHotkeyPressed;
                SyncAllHotkeysBestEffort();
            }

            try
            {
                while (!stoppingToken.IsCancellationRequested)
                {
                    if (!_startupFired || HasEnabledPollableTriggers())
                    {
                        try
                        {
                            await EvaluateTickAsync(stoppingToken);
                        }
                        catch (Exception ex) when (ex is not OperationCanceledException)
                        {
                            _logger?.LogWarning(ex, "TriggerService: erro ao avaliar gatilhos");
                        }
                    }

                    if (!HasEnabledPollableTriggers())
                    {
                        try
                        {
                            await _wakeSignal.WaitAsync(stoppingToken);
                        }
                        catch (OperationCanceledException)
                        {
                            break;
                        }
                        continue;
                    }

                    try { await Task.Delay(_pollInterval, stoppingToken); }
                    catch (OperationCanceledException) { break; }
                }
            }
            finally
            {
                if (_hotkeyRegistrar is not null)
                {
                    _hotkeyRegistrar.HotkeyPressed -= OnHotkeyPressed;
                    _hotkeyRegistrar.UnregisterAll();
                }

                if (OperatingSystem.IsWindows())
                {
                    UnhookPowerEvents();
                }
            }
        }

        public override void Dispose()
        {
            lock (_lock)
            {
                _disposed = true;
            }
            base.Dispose();
            _wakeSignal.Dispose();
        }

        private void OnHotkeyPressed(string triggerId)
        {
            _ = Task.Run(async () =>
            {
                try
                {
                    await NotifyHotkeyAsync(triggerId, CancellationToken.None);
                }
#pragma warning disable CA1031 // Background hotkey handler must not throw unobserved exceptions
                catch (Exception ex)
                {
                    _logger?.LogWarning(ex, "TriggerService: erro ao executar gatilho de atalho {TriggerId}", triggerId);
                }
#pragma warning restore CA1031
            });
        }

        private void SyncAllHotkeysBestEffort()
        {
            if (_hotkeyRegistrar is null) return;
            foreach (var trigger in List())
            {
                if (!trigger.Enabled || !string.Equals(trigger.EventType, "hotkey", StringComparison.OrdinalIgnoreCase))
                    continue;
                if (!HotkeyChordParser.TryParse(trigger.Hotkey, out var chord, out var parseErr))
                {
                    _logger?.LogWarning("TriggerService: atalho inválido no gatilho {Id}: {Err}", trigger.Id, parseErr);
                    continue;
                }
                if (!_hotkeyRegistrar.TryRegister(trigger.Id, chord, out var osErr))
                {
                    _logger?.LogWarning("TriggerService: falha ao registrar atalho {Hotkey} do gatilho {Id}: {Err}", chord.CanonicalString, trigger.Id, osErr);
                }
            }
        }

        private void EnsureNoDuplicateHotkeyLocked(string triggerId, string canonicalHotkey)
        {
            var conflict = _triggers.FirstOrDefault(t =>
                t.Enabled &&
                string.Equals(t.EventType, "hotkey", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(t.Id, triggerId, StringComparison.OrdinalIgnoreCase) &&
                string.Equals(t.Hotkey, canonicalHotkey, StringComparison.OrdinalIgnoreCase));
            if (conflict is not null)
            {
                throw new ArgumentException($"O atalho '{canonicalHotkey}' já está vinculado ao gatilho '{conflict.Name}'.");
            }
        }

        private void RegisterHotkeyOrThrow(string triggerId, string canonicalHotkey)
        {
            if (_hotkeyRegistrar is null) return;
            if (!HotkeyChordParser.TryParse(canonicalHotkey, out var chord, out var parseErr))
            {
                throw new ArgumentException($"Atalho global inválido: {parseErr}.");
            }
            if (!_hotkeyRegistrar.TryRegister(triggerId, chord, out var osErr))
            {
                throw new ArgumentException($"Não foi possível registrar o atalho global '{chord.CanonicalString}' ({osErr ?? "CONFLICT"}).");
            }
        }

        [SupportedOSPlatform("windows")]
        private void HookPowerEvents()
        {
            try { SystemEvents.PowerModeChanged += OnPowerModeChanged; }
#pragma warning disable CA1031 // Best-effort Windows power event subscription
            catch (Exception ex) { _logger?.LogDebug(ex, "TriggerService: falha ao assinar PowerModeChanged"); }
#pragma warning restore CA1031
        }

        [SupportedOSPlatform("windows")]
        private void UnhookPowerEvents()
        {
            try { SystemEvents.PowerModeChanged -= OnPowerModeChanged; }
#pragma warning disable CA1031 // Best-effort cleanup
            catch (Exception ex) { _logger?.LogDebug(ex, "TriggerService: falha ao desassinar PowerModeChanged"); }
#pragma warning restore CA1031
        }

        [SupportedOSPlatform("windows")]
        private void OnPowerModeChanged(object? sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode == PowerModes.Resume)
            {
                _ = Task.Run(() => NotifyResumeAsync(CancellationToken.None));
            }
        }

        private async Task<TriggerExecutionResult> ExecuteTriggerAsync(DeckTrigger trigger, bool isTest, CancellationToken ct)
        {
            if (ct.IsCancellationRequested)
                return new TriggerExecutionResult(false, "CANCELLED", "Execução cancelada.");

            if (!isTest && trigger.Condition is not null && !string.IsNullOrWhiteSpace(trigger.Condition.Type))
            {
                if (!_conditions.Evaluate(trigger.Condition, trigger.ButtonId))
                {
                    return RecordResult(trigger.Id, new TriggerExecutionResult(false, "CONDITION_NOT_MET", "Condição não satisfeita."));
                }
            }

            var button = FindSavedButton(trigger.ButtonId, trigger.ProfileId);
            if (button?.Action is null)
            {
                return RecordResult(trigger.Id, new TriggerExecutionResult(false, "BUTTON_NOT_FOUND", "Botão salvo não encontrado."));
            }

            if (IsDestructiveAction(button.Action))
            {
                return RecordResult(trigger.Id, new TriggerExecutionResult(
                    false,
                    "DESTRUCTIVE_TRIGGER_BLOCKED",
                    "Ações destrutivas não podem ser disparadas automaticamente sem confirmação."));
            }

            // Always execute with confirmed: false so providers never run unconfirmed destructive steps.
            var result = await _executor.ExecuteActionAsync(button.Action, button.Id, confirmed: false);
            return RecordResult(trigger.Id, new TriggerExecutionResult(
                result.Success,
                result.ErrorCode ?? (result.Success ? "OK" : ActionExecutionResult.ExecutionFailedCode),
                result.ErrorMessage ?? (result.Success ? "Executado com sucesso." : "Falha ao executar botão.")));
        }

        private TriggerExecutionResult RecordResult(string id, TriggerExecutionResult result)
        {
            lock (_lock)
            {
                var idx = _triggers.FindIndex(t => string.Equals(t.Id, id, StringComparison.OrdinalIgnoreCase));
                if (idx >= 0)
                {
                    _triggers[idx] = _triggers[idx] with
                    {
                        LastFiredUtc = _utcNow(),
                        LastResult = result.Code,
                    };
                    SaveLocked();
                }
            }
            return result;
        }

        private DeckTrigger ValidateAndNormalize(DeckTrigger incoming)
        {
            var eventType = (incoming.EventType ?? string.Empty).Trim().ToLowerInvariant();
            if (!ValidEventTypes.Contains(eventType))
            {
                throw new ArgumentException($"Tipo de evento inválido: '{incoming.EventType}'.", nameof(incoming));
            }

            var buttonId = (incoming.ButtonId ?? string.Empty).Trim();
            if (string.IsNullOrEmpty(buttonId))
            {
                throw new ArgumentException("buttonId é obrigatório.", nameof(incoming));
            }

            var savedButton = FindSavedButton(buttonId, incoming.ProfileId);
            if (savedButton?.Action is null)
            {
                throw new ArgumentException($"Botão salvo '{buttonId}' não encontrado.", nameof(incoming));
            }

            if (IsDestructiveAction(savedButton.Action))
            {
                throw new ArgumentException("Gatilhos não podem acionar ações destrutivas sem confirmação.", nameof(incoming));
            }

            if (eventType is "app_start" or "app_exit" && string.IsNullOrWhiteSpace(incoming.TargetApp))
            {
                throw new ArgumentException("targetApp é obrigatório para gatilhos de aplicativo.", nameof(incoming));
            }

            if (eventType == "schedule" && !TryParseScheduleTime(incoming.ScheduleTime, out _))
            {
                throw new ArgumentException("scheduleTime inválido. Use formato HH:mm.", nameof(incoming));
            }

            if (!string.IsNullOrWhiteSpace(incoming.Weekdays) &&
                StepConditionEvaluator.TryEvaluateWeekday(incoming.Weekdays, DayOfWeek.Monday) is null)
            {
                throw new ArgumentException("weekdays inválido. Use dias da semana válidos separados por vírgula (ex.: seg,ter,qua).", nameof(incoming));
            }

            string? normalizedHotkey = null;
            if (eventType == "hotkey")
            {
                if (!HotkeyChordParser.TryParse(incoming.Hotkey, out var chord, out var hotkeyError))
                {
                    throw new ArgumentException(
                        hotkeyError == "MODIFIER_REQUIRED"
                            ? "O atalho global deve incluir ao menos um modificador (Ctrl, Alt, Shift, Win) ou tecla de função (F1-F12)."
                            : $"Atalho global inválido ({hotkeyError ?? "INVALID"}).",
                        nameof(incoming));
                }
                normalizedHotkey = chord.CanonicalString;
            }

            var id = string.IsNullOrWhiteSpace(incoming.Id) ? Guid.NewGuid().ToString("N") : incoming.Id.Trim();
            var name = string.IsNullOrWhiteSpace(incoming.Name)
                ? $"{eventType} -> {(string.IsNullOrWhiteSpace(savedButton.Label) ? buttonId : savedButton.Label)}"
                : incoming.Name.Trim();

            return incoming with
            {
                Id = id,
                Name = name,
                EventType = eventType,
                ButtonId = buttonId,
                TargetApp = string.IsNullOrWhiteSpace(incoming.TargetApp) ? null : NormalizeProcessName(incoming.TargetApp),
                ScheduleTime = string.IsNullOrWhiteSpace(incoming.ScheduleTime) ? null : incoming.ScheduleTime.Trim(),
                Weekdays = string.IsNullOrWhiteSpace(incoming.Weekdays) ? null : incoming.Weekdays.Trim(),
                CooldownSeconds = Math.Clamp(incoming.CooldownSeconds <= 0 ? 30 : incoming.CooldownSeconds, 5, 86400),
                Hotkey = normalizedHotkey,
            };
        }

        internal static bool IsDestructiveAction(DeckAction? action)
        {
            if (action is null) return false;
            if (string.Equals(action.Type, "windows", StringComparison.OrdinalIgnoreCase) &&
                action.Parameters.TryGetValue("operation", out var op) &&
                DestructiveWindowsOps.Contains(op.Trim()))
            {
                return true;
            }

            if (string.Equals(action.Type, "multi", StringComparison.OrdinalIgnoreCase) &&
                action.Parameters.TryGetValue("steps", out var stepsJson) &&
                !string.IsNullOrWhiteSpace(stepsJson))
            {
                try
                {
                    var steps = JsonSerializer.Deserialize<List<MultiStep>>(stepsJson, JsonOptions);
                    if (steps is null) return true; // fail-closed
                    return steps.Any(s => IsDestructiveAction(new DeckAction
                    {
                        Type = s.Type ?? string.Empty,
                        Parameters = s.Parameters ?? new Dictionary<string, string>(),
                    }));
                }
                catch (JsonException)
                {
                    return true; // fail-closed
                }
            }

            // Also respect ActionPolicy: unparseable/corrupt privileged payloads fail closed.
            _ = ActionPolicy.IsPrivileged(action);
            return false;
        }

        private DeckButton? FindSavedButton(string buttonId, string? profileId)
        {
            var profiles = _config.GetProfilesSnapshot();
            if (!string.IsNullOrWhiteSpace(profileId))
            {
                var profile = profiles.FirstOrDefault(p => string.Equals(p.Id, profileId.Trim(), StringComparison.OrdinalIgnoreCase));
                var foundInProfile = profile?.Buttons?.FirstOrDefault(b => string.Equals(b.Id, buttonId, StringComparison.OrdinalIgnoreCase));
                if (foundInProfile is not null) return foundInProfile;
            }

            return profiles
                .SelectMany(p => p.Buttons ?? new List<DeckButton>())
                .FirstOrDefault(b => string.Equals(b.Id, buttonId, StringComparison.OrdinalIgnoreCase));
        }

        private static bool TryParseScheduleTime(string? spec, out TimeSpan time)
        {
            if (string.IsNullOrWhiteSpace(spec))
            {
                time = default;
                return false;
            }
            var trimmed = spec.Trim();
            return TimeSpan.TryParseExact(trimmed, @"hh\:mm", CultureInfo.InvariantCulture, out time) ||
                   TimeSpan.TryParseExact(trimmed, @"h\:mm", CultureInfo.InvariantCulture, out time);
        }

        private static string NormalizeProcessName(string? name)
        {
            if (string.IsNullOrWhiteSpace(name)) return string.Empty;
            var trimmed = name.Trim();
            return trimmed.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)
                ? trimmed[..^4]
                : trimmed;
        }

        private static IReadOnlySet<string> DefaultRunningProcesses()
        {
            var result = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                var procs = Process.GetProcesses();
                foreach (var p in procs)
                {
                    try
                    {
                        if (!string.IsNullOrWhiteSpace(p.ProcessName))
                            result.Add(p.ProcessName);
                    }
#pragma warning disable CA1031 // Process may exit during enumeration
                    catch (Exception) { }
#pragma warning restore CA1031
                    finally
                    {
                        p.Dispose();
                    }
                }
            }
#pragma warning disable CA1031 // Best-effort process enumeration
            catch (Exception) { }
#pragma warning restore CA1031
            return result;
        }

        private void Load()
        {
            try
            {
                if (!File.Exists(_storagePath)) return;
                var loaded = JsonSerializer.Deserialize<List<DeckTrigger>>(File.ReadAllText(_storagePath), JsonOptions);
                if (loaded is null) return;
                lock (_lock)
                {
                    _triggers.Clear();
                    _triggers.AddRange(loaded.Where(t => !string.IsNullOrWhiteSpace(t.Id) && ValidEventTypes.Contains(t.EventType ?? "")));
                }
            }
#pragma warning disable CA1031 // Corrupt triggers file should not crash startup
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "TriggerService: falha ao ler {Path}", _storagePath);
            }
#pragma warning restore CA1031
        }

        private void SaveLocked()
        {
            try
            {
                var dir = Path.GetDirectoryName(_storagePath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                var tmp = _storagePath + ".tmp";
                File.WriteAllText(tmp, JsonSerializer.Serialize(_triggers, JsonOptions));
                File.Move(tmp, _storagePath, overwrite: true);
            }
#pragma warning disable CA1031 // Best-effort atomic persistence
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "TriggerService: falha ao salvar {Path}", _storagePath);
            }
#pragma warning restore CA1031
        }
    }

    public sealed record DeckTrigger(
        string Id,
        string Name,
        bool Enabled,
        string EventType,
        string ButtonId,
        string? ProfileId = null,
        string? TargetApp = null,
        string? ScheduleTime = null,
        string? Weekdays = null,
        int CooldownSeconds = 30,
        StepCondition? Condition = null,
        DateTimeOffset? LastFiredUtc = null,
        string? LastResult = null,
        string? Hotkey = null);

    public sealed record TriggerExecutionResult(
        bool Success,
        string Code,
        string Message);
}
