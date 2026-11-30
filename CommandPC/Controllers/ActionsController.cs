using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using Command.Actions;
using Command.Lib;
using Command.Services;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    /// <summary>Catalogo dos tipos de acao, usado pelo editor do app para montar o formulario.</summary>
    [Route("api/[controller]")]
    [ApiController]
    public class ActionsController : ControllerBase
    {
        private readonly ActionExecutorService _executor;

        public ActionsController(ActionExecutorService executor) => _executor = executor;

        [HttpGet("schema")]
        public ActionResult<List<ActionSchema>> Schema()
        {
            var schemas = _executor.DescribeAll();
            if (!ActionPolicy.IsLocal(HttpContext.Connection.RemoteIpAddress))
                schemas.RemoveAll(s => s.Type == "installed_app");
            return Ok(L.English ? schemas.Select(Translated).ToList() : schemas);
        }

        /// <summary>
        /// Copia do schema com os textos em ingles. Copia (pelo JSON, para nao esquecer campo
        /// novo) porque os provedores podem devolver objetos guardados.
        /// </summary>
        private static ActionSchema Translated(ActionSchema source)
        {
            var s = JsonSerializer.Deserialize<ActionSchema>(JsonSerializer.Serialize(source))!;
            s.Title = L.T(s.Title);
            s.Category = L.T(s.Category);
            s.Description = L.TOrNull(s.Description);
            foreach (var f in s.Fields)
            {
                f.Label = L.T(f.Label);
                f.Help = L.TOrNull(f.Help);
                f.Hint = L.TOrNull(f.Hint);
                f.Unit = L.TOrNull(f.Unit);
                foreach (var o in f.Options ?? new List<FieldOption>())
                    o.Label = L.T(o.Label);
            }
            return s;
        }

        /// <summary>Estado atual de um provedor (o mesmo que vai pelo SignalR).</summary>
        [HttpGet("state/{type}")]
        public IActionResult State(string type) =>
            _executor.Find(type) is IStatefulActionProvider p ? Ok(p.GetState()) : NotFound();

        /// <summary>Timers que um botao pode controlar (campo "target" da acao timer).</summary>
        [HttpGet("timer/targets")]
        public IActionResult TimerTargets() =>
            _executor.Find("timer") is Actions.Providers.TimerProvider t ? Ok(t.Targets()) : NotFound();

        /// <summary>Dispositivos de audio ativos (acao windows/setDefaultAudio).</summary>
        [HttpGet("windows/audio-devices")]
        public IActionResult AudioDevices([FromQuery] string? kind, [FromQuery] bool optional = false) =>
            Ok(Actions.Providers.WindowsProvider.AudioDevices(kind == "input", optional));

        [HttpGet("/api/installed-apps")]
        public IActionResult InstalledApps([FromServices] InstalledAppDiscoveryService apps)
        {
            if (!ActionPolicy.IsLocal(HttpContext.Connection.RemoteIpAddress)) return Forbid();
            var inventory = apps.Refresh();
            var duplicateNames = inventory.GroupBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase)
                .Where(g => g.Count() > 1).Select(g => g.Key).ToHashSet(StringComparer.CurrentCultureIgnoreCase);
            var result = inventory.Select(a => new
            {
                value = a.Id,
                label = duplicateNames.Contains(a.Name)
                    ? $"{a.Name} — {a.Kind} — {a.Target} {a.Arguments}".Trim()
                    : a.Name + " — " + a.Kind
            }).ToList();
            return Ok(result);
        }
    }
}
