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
            Description = "Alterna o modo de projeção de tela (Win+P) ou ajusta brilho, contraste e entrada DDC/CI.",
            Fields =
            {
                ActionField.Select("operation", "Ação",
                    ("projection", "Modo de projeção"),
                    ("brightness", "Definir brilho"),
                    ("contrast", "Definir contraste"),
                    ("input", "Trocar entrada de vídeo")),
                ActionField.Select("mode", "Projeção",
                    ("internal", "Somente tela do PC"),
                    ("clone", "Duplicar"),
                    ("extend", "Estender"),
                    ("external", "Somente segunda tela"))
                    .When("operation", "projection"),
                ActionField.Text("monitorId", "Monitor (ex.: wmi:... ou ddcci:DISPLAY2)")
                    .When("operation", "brightness", "contrast", "input"),
                ActionField.Number("brightness", "Brilho", 70, min: 0, max: 100, unit: "%")
                    .When("operation", "brightness"),
                ActionField.Number("contrast", "Contraste", 50, min: 0, max: 100, unit: "%")
                    .When("operation", "contrast"),
                ActionField.Select("inputSource", "Entrada de vídeo",
                    ("hdmi1", "Entrada HDMI-1"),
                    ("hdmi2", "Entrada HDMI-2"),
                    ("dp1", "Entrada DisplayPort-1"),
                    ("dp2", "Entrada DisplayPort-2"),
                    ("dvi1", "Entrada DVI-1"),
                    ("vga1", "Entrada VGA-1"))
                    .When("operation", "input"),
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

            if (op == "contrast")
            {
                var monitorId = c.Get("monitorId").Trim();
                var level = c.Int("contrast", -1);
                if (string.IsNullOrEmpty(monitorId) || level < 0 || level > 100)
                {
                    c.ReportFailure(ActionExecutionResult.Fail(
                        ActionExecutionResult.InvalidParametersCode,
                        "Monitor ou contraste (0..100) inválido."));
                    return;
                }

                var result = await _display.SetContrastAsync(new SetDisplayContrastRequest
                {
                    MonitorId = monitorId,
                    Contrast = level,
                }).ConfigureAwait(false);
                if (!result.Success)
                {
                    c.ReportFailure(ActionExecutionResult.Fail(
                        ActionExecutionResult.ExecutionFailedCode,
                        result.ErrorMessage ?? "Não foi possível ajustar o contraste do monitor."));
                }
                return;
            }

            if (op == "input")
            {
                var monitorId = c.Get("monitorId").Trim();
                var inputSource = c.Get("inputSource").Trim();
                var inputCode = c.Int("inputCode", -1);
                if (string.IsNullOrEmpty(monitorId) || (string.IsNullOrEmpty(inputSource) && inputCode < 0))
                {
                    c.ReportFailure(ActionExecutionResult.Fail(
                        ActionExecutionResult.InvalidParametersCode,
                        "Monitor ou entrada de vídeo inválida."));
                    return;
                }

                var result = await _display.SetInputSourceAsync(new SetDisplayInputSourceRequest
                {
                    MonitorId = monitorId,
                    InputSource = string.IsNullOrEmpty(inputSource) ? null : inputSource,
                    InputCode = inputCode >= 0 ? inputCode : null,
                }).ConfigureAwait(false);
                if (!result.Success)
                {
                    c.ReportFailure(ActionExecutionResult.Fail(
                        ActionExecutionResult.ExecutionFailedCode,
                        result.ErrorMessage ?? "Não foi possível alterar a entrada de vídeo do monitor."));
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
