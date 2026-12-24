using System.Collections.Generic;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;

namespace Command.Actions.Providers
{
    /// <summary>
    /// Ação do Stream Deck para alternar projeção de monitores (`internal`, `clone`,
    /// `extend`, `external`) ou definir brilho de um monitor tipado.
    /// </summary>
    public sealed class DisplayProvider : IActionProvider
    {
        private readonly IDisplayControlService _display;

        public DisplayProvider(IDisplayControlService display)
        {
            _display = display;
        }

        public string Type => "display_projection";
        public IReadOnlyCollection<string> Aliases => new[] { "display" };

        public ActionSchema Describe() => new()
        {
            Type = Type,
            Title = "Monitor e Projeção",
            Icon = "monitor",
            Category = "Sistema",
            Description = "Alterna o modo de projeção de tela (Win+P) ou ajusta o brilho de um monitor.",
            Fields =
            {
                ActionField.Select("operation", "Ação",
                    ("projection", "Modo de projeção"),
                    ("brightness", "Definir brilho")),
                ActionField.Select("mode", "Projeção",
                    ("internal", "Somente tela do PC"),
                    ("clone", "Duplicar"),
                    ("extend", "Estender"),
                    ("external", "Somente segunda tela"))
                    .When("operation", "projection"),
                ActionField.Text("monitorId", "Monitor (ex.: wmi:... ou ddc:1)")
                    .When("operation", "brightness"),
                ActionField.Number("brightness", "Brilho", 70, min: 0, max: 100, unit: "%")
                    .When("operation", "brightness"),
            },
        };

        public async Task ExecuteAsync(ActionContext c)
        {
            var op = c.Operation("projection");
            if (op == "brightness")
            {
                var monitorId = c.Get("monitorId").Trim();
                var level = c.Int("brightness", -1);
                if (string.IsNullOrEmpty(monitorId) || level < 0 || level > 100)
                {
                    c.ReportFailure(ActionExecutionResult.Fail(
                        ActionExecutionResult.InvalidParametersCode,
                        "Monitor ou brilho (0..100) inválido."));
                    return;
                }

                var result = await _display.SetBrightnessAsync(new SetDisplayBrightnessRequest
                {
                    MonitorId = monitorId,
                    Brightness = level,
                }).ConfigureAwait(false);
                if (!result.Success)
                {
                    c.ReportFailure(ActionExecutionResult.Fail(
                        ActionExecutionResult.ExecutionFailedCode,
                        result.ErrorMessage ?? "Não foi possível ajustar o brilho do monitor."));
                }
                return;
            }

            var mode = c.Get("mode", "extend").Trim().ToLowerInvariant();
            var modeResult = await _display.SetDisplayModeAsync(new SetDisplayModeRequest
            {
                Mode = mode,
            }).ConfigureAwait(false);
            if (!modeResult.Success)
            {
                c.ReportFailure(ActionExecutionResult.Fail(
                    ActionExecutionResult.ExecutionFailedCode,
                    modeResult.ErrorMessage ?? $"Não foi possível aplicar o modo de projeção '{mode}'."));
            }
        }
    }
}
