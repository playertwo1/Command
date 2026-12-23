using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading.Tasks;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.Logging;

namespace Command.Actions.Providers
{
    /// <summary>
    /// Executa uma sequência de ações. parameters["steps"] = JSON de
    /// [{type, parameters, delayMs, continueOnError, if}]; delayMs é aguardado ANTES de cada passo.
    /// </summary>
    public class MultiProvider : IActionProvider
    {
        public const int MaxStepDelayMs = 60000;

        private static readonly JsonSerializerOptions JsonOpts = new() { PropertyNameCaseInsensitive = true };

        private readonly ILogger<MultiProvider> _logger;
        private readonly StepConditionEvaluator? _conditionEvaluator;

        public MultiProvider(ILogger<MultiProvider> logger, StepConditionEvaluator? conditionEvaluator = null)
        {
            _logger = logger;
            _conditionEvaluator = conditionEvaluator;
        }

        public string Type => "multi";

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Multi-ação",
            Icon = "playlist_play",
            Category = "Utilidades",
            Description = "Vários passos em sequência, com espera entre eles.",
            Editor = "multi",
        };

        public async Task ExecuteAsync(ActionContext c)
        {
            var stepsJson = c.Get("steps");
            if (string.IsNullOrWhiteSpace(stepsJson)) return;

            List<MultiStep>? steps;
            try
            {
                steps = JsonSerializer.Deserialize<List<MultiStep>>(stepsJson, JsonOpts);
            }
#pragma warning disable CA1031 // Deserializacao de passos de multi-acao registra erro e aborta execucao sem derrubar pipeline
            catch (Exception ex)
            {
                _logger.LogError(ex, "Multi-ação: JSON de passos inválido");
                return;
            }
#pragma warning restore CA1031
            if (steps == null) return;

            for (var i = 0; i < steps.Count; i++)
            {
                var step = steps[i];
                if (string.IsNullOrWhiteSpace(step.Type)) continue;
                if (string.Equals(step.Type, Type, StringComparison.OrdinalIgnoreCase))
                    continue; // não aninha multi
                var delayMs = Math.Clamp(step.DelayMs, 0, MaxStepDelayMs);
                if (delayMs > 0)
                    await Task.Delay(delayMs);
                if (step.If != null && !string.IsNullOrWhiteSpace(step.If.Type))
                {
                    var evaluator = _conditionEvaluator ?? new StepConditionEvaluator();
                    if (!evaluator.Evaluate(step.If, c.ButtonId))
                    {
                        _logger.LogDebug("Multi-ação: passo {StepNumber} ({StepType}) ignorado pela condição {CondType}", i + 1, step.Type, step.If.Type);
                        continue;
                    }
                }
                var result = await c.ExecuteAsync(new DeckAction
                {
                    Type = step.Type!,
                    Parameters = step.Parameters ?? new Dictionary<string, string>()
                }, continueOnError: step.ContinueOnError);
                if (!result.Success)
                {
                    if (step.ContinueOnError)
                    {
                        _logger.LogWarning(
                            "Multi-ação: passo {StepNumber} ({StepType}) falhou ({ErrorCode}: {ErrorMessage}), continuando por continueOnError=true",
                            i + 1,
                            step.Type,
                            result.ErrorCode,
                            result.ErrorMessage);
                        continue;
                    }

                    _logger.LogWarning(
                        "Multi-ação: passo {StepNumber} ({StepType}) falhou ({ErrorCode}: {ErrorMessage}), interrompendo sequência",
                        i + 1,
                        step.Type,
                        result.ErrorCode,
                        result.ErrorMessage);
                    c.ReportFailure(ActionExecutionResult.Fail(
                        ActionExecutionResult.ExecutionFailedCode,
                        L.T("Passo {step} ({type}) falhou: {error}",
                            ("step", i + 1),
                            ("type", step.Type!),
                            ("error", result.ErrorMessage ?? L.T("Não foi possível executar a ação.")))));
                    break;
                }
            }
        }
    }
}
