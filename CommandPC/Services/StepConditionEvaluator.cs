using System;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using Command.Integrations;
using Command.Models;

namespace Command.Services
{
    /// <summary>
    /// Avalia condições de estado embutidas (`StepCondition`) para passos de multi-ação.
    /// Opera em modo fail-closed: tipos desconhecidos, parâmetros inválidos ou integrações
    /// indisponíveis retornam falso (mesmo quando `Negate` é verdadeiro).
    /// </summary>
    public sealed class StepConditionEvaluator
    {
        private readonly ObsService? _obs;
        private readonly DiscordRpcService? _discord;
        private readonly ButtonToggleService? _toggles;
        private readonly ForegroundWatcher? _foreground;
        private readonly IAudioControlService? _audio;
        private readonly Func<DateTime> _localNow;
        private readonly Func<string, bool> _isProcessRunning;

        public StepConditionEvaluator(
            ObsService? obs = null,
            DiscordRpcService? discord = null,
            ButtonToggleService? toggles = null,
            ForegroundWatcher? foreground = null,
            IAudioControlService? audio = null,
            Func<DateTime>? localNow = null,
            Func<string, bool>? isProcessRunning = null)
        {
            _obs = obs;
            _discord = discord;
            _toggles = toggles;
            _foreground = foreground;
            _audio = audio;
            _localNow = localNow ?? (() => DateTime.Now);
            _isProcessRunning = isProcessRunning ?? DefaultIsProcessRunning;
        }

        public bool Evaluate(StepCondition? condition, string? buttonId = null)
        {
            if (condition == null || string.IsNullOrWhiteSpace(condition.Type))
            {
                return true;
            }

            bool? raw = TryEvaluateRaw(condition, buttonId);
            if (!raw.HasValue)
            {
                // Fail-closed: condição inválida ou serviço indisponível nunca dispara o passo.
                return false;
            }

            return condition.Negate ? !raw.Value : raw.Value;
        }

        private bool? TryEvaluateRaw(StepCondition condition, string? buttonId)
        {
            var type = condition.Type!.Trim().ToLowerInvariant();
            switch (type)
            {
                case "obs_streaming":
                    return _obs is { IsConnected: true } ? _obs.Streaming : null;

                case "obs_recording":
                    return _obs is { IsConnected: true } ? _obs.Recording : null;

                case "discord_mute":
                    return _discord is { IsConnected: true } ? _discord.SelfMute : null;

                case "discord_deaf":
                    return _discord is { IsConnected: true } ? _discord.SelfDeaf : null;

                case "toggle_on":
                    {
                        if (_toggles == null) return null;
                        var targetId = !string.IsNullOrWhiteSpace(condition.Target) ? condition.Target.Trim() : buttonId;
                        if (string.IsNullOrWhiteSpace(targetId)) return null;
                        return _toggles.IsOn(targetId);
                    }

                case "app_focused":
                    {
                        var target = NormalizeProcessName(condition.Target ?? condition.Value);
                        if (string.IsNullOrEmpty(target) || _foreground == null) return null;
                        var current = NormalizeProcessName(_foreground.CurrentProcess);
                        return string.Equals(current, target, StringComparison.OrdinalIgnoreCase);
                    }

                case "app_running":
                    {
                        var target = NormalizeProcessName(condition.Target ?? condition.Value);
                        if (string.IsNullOrEmpty(target)) return null;
                        return _isProcessRunning(target);
                    }

                case "app_muted":
                    {
                        var target = NormalizeProcessName(condition.Target ?? condition.Value);
                        if (string.IsNullOrEmpty(target) || _audio == null) return null;
                        return _audio.GetMuteStateByProcessName(target) ?? false;
                    }

                case "time_between":
                    return TryEvaluateTimeBetween(condition.Value ?? condition.Target, _localNow().TimeOfDay);

                case "weekday":
                    return TryEvaluateWeekday(condition.Value ?? condition.Target, _localNow().DayOfWeek);

                default:
                    return null;
            }
        }

        internal static bool? TryEvaluateTimeBetween(string? spec, TimeSpan now)
        {
            if (string.IsNullOrWhiteSpace(spec)) return null;
            var parts = spec.Split('-', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length != 2) return null;

            if (!TimeSpan.TryParseExact(parts[0], @"hh\:mm", CultureInfo.InvariantCulture, out var start) &&
                !TimeSpan.TryParseExact(parts[0], @"h\:mm", CultureInfo.InvariantCulture, out start))
            {
                return null;
            }

            if (!TimeSpan.TryParseExact(parts[1], @"hh\:mm", CultureInfo.InvariantCulture, out var end) &&
                !TimeSpan.TryParseExact(parts[1], @"h\:mm", CultureInfo.InvariantCulture, out end))
            {
                return null;
            }

            if (start <= end)
            {
                return now >= start && now <= end;
            }

            // Janela que cruza a meia-noite (ex.: 22:00-06:00).
            return now >= start || now <= end;
        }

        internal static bool? TryEvaluateWeekday(string? spec, DayOfWeek today)
        {
            if (string.IsNullOrWhiteSpace(spec)) return null;
            var tokens = spec.Split(new[] { ',', ';', ' ' }, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
            if (tokens.Length == 0) return null;

            bool matched = false;
            foreach (var token in tokens)
            {
                if (!TryParseDayOfWeek(token, out var day))
                {
                    return null; // Fail-closed em token inválido
                }
                if (day == today) matched = true;
            }

            return matched;
        }

        private static bool TryParseDayOfWeek(string token, out DayOfWeek day)
        {
            switch (token.Trim().ToLowerInvariant())
            {
                case "0":
                case "sun":
                case "sunday":
                case "dom":
                case "domingo":
                    day = DayOfWeek.Sunday; return true;
                case "1":
                case "mon":
                case "monday":
                case "seg":
                case "segunda":
                    day = DayOfWeek.Monday; return true;
                case "2":
                case "tue":
                case "tuesday":
                case "ter":
                case "terca":
                case "terça":
                    day = DayOfWeek.Tuesday; return true;
                case "3":
                case "wed":
                case "wednesday":
                case "qua":
                case "quarta":
                    day = DayOfWeek.Wednesday; return true;
                case "4":
                case "thu":
                case "thursday":
                case "qui":
                case "quinta":
                    day = DayOfWeek.Thursday; return true;
                case "5":
                case "fri":
                case "friday":
                case "sex":
                case "sexta":
                    day = DayOfWeek.Friday; return true;
                case "6":
                case "sat":
                case "saturday":
                case "sab":
                case "sáb":
                case "sabado":
                case "sábado":
                    day = DayOfWeek.Saturday; return true;
                default:
                    day = default; return false;
            }
        }

        private static string NormalizeProcessName(string? name)
        {
            if (string.IsNullOrWhiteSpace(name)) return string.Empty;
            var trimmed = name.Trim();
            return trimmed.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)
                ? trimmed[..^4]
                : trimmed;
        }

        private static bool DefaultIsProcessRunning(string processName)
        {
            try
            {
                var procs = Process.GetProcessesByName(processName);
                try { return procs.Length > 0; }
                finally
                {
                    foreach (var p in procs) p.Dispose();
                }
            }
            catch (InvalidOperationException)
            {
                return false;
            }
        }
    }
}
