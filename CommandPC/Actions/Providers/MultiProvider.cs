using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Actions.Providers
{
    /// <summary>
    /// Executa uma sequência de ações. parameters["steps"] = JSON de
    /// [{type, parameters, delayMs}]; delayMs é aguardado ANTES de cada passo.
    /// </summary>
    public class MultiProvider : IActionProvider
    {
        private static readonly JsonSerializerOptions JsonOpts = new() { PropertyNameCaseInsensitive = true };

        private readonly ILogger<MultiProvider> _logger;

        public MultiProvider(ILogger<MultiProvider> logger) => _logger = logger;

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

            foreach (var step in steps)
            {
                if (string.IsNullOrWhiteSpace(step.Type)) continue;
                if (string.Equals(step.Type, Type, StringComparison.OrdinalIgnoreCase))
                    continue; // não aninha multi
                if (step.DelayMs > 0)
                    await Task.Delay(step.DelayMs);
                var result = await c.ExecuteAsync(new DeckAction
                {
                    Type = step.Type!,
                    Parameters = step.Parameters ?? new Dictionary<string, string>()
                });
                if (!result.Success)
                    break;
            }
        }
    }
}
