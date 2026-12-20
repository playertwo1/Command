using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using Command.Models;

namespace Command.Services
{
    public sealed record AssistantPlanResult(
        OperationOutcomeState State,
        string? ErrorCode,
        TaskPlanProposal? Proposal,
        IReadOnlyList<string>? Candidates = null);

    /// <summary>
    /// Interpretador local determinístico de intenções PT-BR (T1.1 / T1.2).
    /// Funciona 100% offline sem IA ou provedor de terceiros.
    /// Nunca executa texto livre diretamente e nunca interpreta comandos no modo Dictation.
    /// </summary>
    public sealed class LocalTaskIntentParser
    {
        public const string CatalogVersion = "1.0.0";

        private static readonly Regex VolumeRegex = new(
            @"(?:volume|som)\s*(?:em|para|a)?\s*(\d{1,3})\s*%?",
            RegexOptions.IgnoreCase | RegexOptions.Compiled);

        private static readonly Regex NegationRegex = new(
            @"\b(nao|nunca|jamais|sem|evite|deixa pra la|cancela|cancelar)\b",
            RegexOptions.IgnoreCase | RegexOptions.Compiled);

        private static readonly Regex OpenAppRegex = new(
            @"\b(?:abr[ae]|abrir|inici[ae]|iniciar|execut[ae]|executar)\s+(?:o|a|um|uma)?\s*(.+)$",
            RegexOptions.IgnoreCase | RegexOptions.Compiled);

        private static readonly HashSet<string> BrowserAliases = new(StringComparer.OrdinalIgnoreCase)
        {
            "navegador", "browser", "internet"
        };

        private static readonly string[] KnownBrowsers = { "edge", "firefox", "chrome", "brave", "opera" };

        private readonly TimeProvider _time;

        public LocalTaskIntentParser(TimeProvider? time = null)
        {
            _time = time ?? TimeProvider.System;
        }

        public AssistantPlanResult Parse(
            string pcId,
            AssistantInputMode mode,
            string rawText,
            IReadOnlyList<string>? authorizedAppNames = null,
            string? sessionGeneration = null)
        {
            var now = _time.GetUtcNow();
            if (mode == AssistantInputMode.Dictation)
            {
                return new AssistantPlanResult(
                    OperationOutcomeState.Rejected,
                    CommandErrorCodes.DictationCommandBlocked,
                    null);
            }

            if (string.IsNullOrWhiteSpace(rawText))
            {
                return new AssistantPlanResult(
                    OperationOutcomeState.AwaitingClarification,
                    null,
                    BuildProposal(pcId, sessionGeneration, now, Array.Empty<TaskPlanStep>(), "Qual ação você deseja executar?"));
            }

            var normalized = NormalizeText(rawText);

            // Conteúdo citado explícito (ex.: "escreva 'desligue o computador'") nunca vira comando
            if (normalized.StartsWith("escrev", StringComparison.Ordinal) ||
                normalized.StartsWith("digit", StringComparison.Ordinal) ||
                normalized.StartsWith("dit", StringComparison.Ordinal))
            {
                return new AssistantPlanResult(
                    OperationOutcomeState.Rejected,
                    CommandErrorCodes.DictationCommandBlocked,
                    null);
            }

            // Negação explícita bloqueia geração de ação
            if (NegationRegex.IsMatch(normalized))
            {
                return new AssistantPlanResult(
                    OperationOutcomeState.Rejected,
                    "NEGATED_INTENT",
                    null);
            }

            // Consulta de bateria / sensores (somente leitura, sem vídeo)
            if (normalized.Contains("bateria", StringComparison.Ordinal) ||
                normalized.Contains("carregador", StringComparison.Ordinal) ||
                normalized.Contains("autonomia", StringComparison.Ordinal))
            {
                var step = new TaskPlanStep(
                    "step-1",
                    "sensors.battery.read",
                    new Dictionary<string, string>(),
                    RequiresConfirmation: false,
                    ExpectedVerification: "battery_snapshot");
                return new AssistantPlanResult(
                    OperationOutcomeState.AwaitingConfirmation,
                    null,
                    BuildProposal(pcId, sessionGeneration, now, new[] { step }));
            }

            if (normalized.Contains("temperatura", StringComparison.Ordinal) ||
                normalized.Contains("termic", StringComparison.Ordinal))
            {
                var step = new TaskPlanStep(
                    "step-1",
                    "sensors.thermal.read",
                    new Dictionary<string, string>(),
                    RequiresConfirmation: false,
                    ExpectedVerification: "thermal_snapshot");
                return new AssistantPlanResult(
                    OperationOutcomeState.AwaitingConfirmation,
                    null,
                    BuildProposal(pcId, sessionGeneration, now, new[] { step }));
            }

            // Silenciar / mutar
            if (normalized.Contains("mutar", StringComparison.Ordinal) ||
                normalized.Contains("silenci", StringComparison.Ordinal) ||
                normalized.Contains("sem som", StringComparison.Ordinal))
            {
                var step = new TaskPlanStep(
                    "step-1",
                    "audio.mute",
                    new Dictionary<string, string> { ["muted"] = "true" },
                    RequiresConfirmation: false,
                    ExpectedVerification: "audio_muted_true");
                return new AssistantPlanResult(
                    OperationOutcomeState.AwaitingConfirmation,
                    null,
                    BuildProposal(pcId, sessionGeneration, now, new[] { step }));
            }

            // Volume percentual
            var volMatch = VolumeRegex.Match(normalized);
            if (volMatch.Success && int.TryParse(volMatch.Groups[1].Value, out var percent))
            {
                var clamped = Math.Clamp(percent, 0, 100);
                var step = new TaskPlanStep(
                    "step-1",
                    "audio.volume.set",
                    new Dictionary<string, string> { ["percent"] = clamped.ToString(CultureInfo.InvariantCulture) },
                    RequiresConfirmation: false,
                    ExpectedVerification: $"volume_equals_{clamped}");
                return new AssistantPlanResult(
                    OperationOutcomeState.AwaitingConfirmation,
                    null,
                    BuildProposal(pcId, sessionGeneration, now, new[] { step }));
            }

            // Energia (com detecção de ambiguidade)
            if (normalized.Contains("deslig", StringComparison.Ordinal))
            {
                if (normalized.Contains("tela", StringComparison.Ordinal) ||
                    normalized.Contains("monitor", StringComparison.Ordinal))
                {
                    var step = new TaskPlanStep(
                        "step-1",
                        "power.display_off",
                        new Dictionary<string, string>(),
                        RequiresConfirmation: false,
                        ExpectedVerification: "display_off_sent");
                    return new AssistantPlanResult(
                        OperationOutcomeState.AwaitingConfirmation,
                        null,
                        BuildProposal(pcId, sessionGeneration, now, new[] { step }));
                }

                if (normalized.Contains("pc", StringComparison.Ordinal) ||
                    normalized.Contains("computador", StringComparison.Ordinal) ||
                    normalized.Contains("notebook", StringComparison.Ordinal))
                {
                    var step = new TaskPlanStep(
                        "step-1",
                        "power.shutdown",
                        new Dictionary<string, string>(),
                        RequiresConfirmation: true,
                        ExpectedVerification: "shutdown_requested");
                    return new AssistantPlanResult(
                        OperationOutcomeState.AwaitingConfirmation,
                        null,
                        BuildProposal(pcId, sessionGeneration, now, new[] { step }));
                }

                return new AssistantPlanResult(
                    OperationOutcomeState.AwaitingClarification,
                    "AMBIGUOUS_TARGET",
                    BuildProposal(pcId, sessionGeneration, now, Array.Empty<TaskPlanStep>(), "Desligar a tela ou o computador?"),
                    Candidates: new[] { "tela", "computador" });
            }

            if (normalized.Contains("bloque", StringComparison.Ordinal) ||
                normalized.Contains("trancar", StringComparison.Ordinal))
            {
                var step = new TaskPlanStep(
                    "step-1",
                    "power.lock",
                    new Dictionary<string, string>(),
                    RequiresConfirmation: true,
                    ExpectedVerification: "session_locked");
                return new AssistantPlanResult(
                    OperationOutcomeState.AwaitingConfirmation,
                    null,
                    BuildProposal(pcId, sessionGeneration, now, new[] { step }));
            }

            if (normalized.Contains("suspend", StringComparison.Ordinal) ||
                normalized.Contains("dormir", StringComparison.Ordinal))
            {
                var step = new TaskPlanStep(
                    "step-1",
                    "power.sleep",
                    new Dictionary<string, string>(),
                    RequiresConfirmation: true,
                    ExpectedVerification: "sleep_requested");
                return new AssistantPlanResult(
                    OperationOutcomeState.AwaitingConfirmation,
                    null,
                    BuildProposal(pcId, sessionGeneration, now, new[] { step }));
            }

            // Abrir aplicativo autorizado
            var openMatch = OpenAppRegex.Match(normalized);
            if (openMatch.Success)
            {
                var target = openMatch.Groups[1].Value.Trim().TrimEnd('.', '!', '?');
                var apps = authorizedAppNames ?? Array.Empty<string>();

                IReadOnlyList<string> matches;
                if (BrowserAliases.Contains(target))
                {
                    matches = apps
                        .Where(a => KnownBrowsers.Any(b => a.Contains(b, StringComparison.OrdinalIgnoreCase)))
                        .Distinct(StringComparer.OrdinalIgnoreCase)
                        .ToList();
                }
                else
                {
                    matches = apps
                        .Where(a => NormalizeText(a).Contains(target, StringComparison.Ordinal))
                        .Distinct(StringComparer.OrdinalIgnoreCase)
                        .ToList();
                }

                if (matches.Count == 1)
                {
                    var step = new TaskPlanStep(
                        "step-1",
                        "apps.open_authorized",
                        new Dictionary<string, string> { ["appName"] = matches[0] },
                        RequiresConfirmation: false,
                        ExpectedVerification: $"process_running:{matches[0]}");
                    return new AssistantPlanResult(
                        OperationOutcomeState.AwaitingConfirmation,
                        null,
                        BuildProposal(pcId, sessionGeneration, now, new[] { step }));
                }

                if (matches.Count > 1)
                {
                    return new AssistantPlanResult(
                        OperationOutcomeState.AwaitingClarification,
                        "AMBIGUOUS_APP",
                        BuildProposal(pcId, sessionGeneration, now, Array.Empty<TaskPlanStep>(), "Qual aplicativo você quer abrir?"),
                        Candidates: matches);
                }

                return new AssistantPlanResult(
                    OperationOutcomeState.Rejected,
                    "APP_NOT_AUTHORIZED",
                    null);
            }

            return new AssistantPlanResult(
                OperationOutcomeState.AwaitingClarification,
                "UNKNOWN_INTENT",
                BuildProposal(pcId, sessionGeneration, now, Array.Empty<TaskPlanStep>(), "Não entendi o pedido. Tente algo como 'volume em 30%' ou 'quanto de bateria'."));
        }

        private static TaskPlanProposal BuildProposal(
            string pcId,
            string? sessionGeneration,
            DateTimeOffset now,
            IReadOnlyList<TaskPlanStep> steps,
            string? clarification = null) =>
            new(
                PlanId: Guid.NewGuid().ToString("N"),
                PcId: pcId,
                Mode: AssistantInputMode.Task,
                SessionGeneration: sessionGeneration,
                ExpiresAtUtc: now.AddMinutes(2),
                Steps: steps,
                ClarificationPrompt: clarification);

        public static string NormalizeText(string input)
        {
            var decomposed = input.Trim().ToLowerInvariant().Normalize(NormalizationForm.FormD);
            var sb = new StringBuilder(decomposed.Length);
            foreach (var ch in decomposed)
            {
                if (CharUnicodeInfo.GetUnicodeCategory(ch) != UnicodeCategory.NonSpacingMark)
                {
                    sb.Append(ch);
                }
            }
            return sb.ToString().Normalize(NormalizationForm.FormC);
        }
    }
}
