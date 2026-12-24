using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System;
using Command.Actions;
using Command.Lib;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    /// <summary>Catalogo dos tipos de acao, usado pelo editor do app para montar o formulario.</summary>
    [Route("api/[controller]")]
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public class ActionsController : ControllerBase
    {
        private readonly ActionExecutorService _executor;

        public ActionsController(ActionExecutorService executor) => _executor = executor;

        [HttpGet("schema")]
        public ActionResult<List<ActionSchema>> Schema()
        {
            var schemas = _executor.DescribeAll();
            if (CanSeeInstalledApps)
            {
                var appPicker = schemas.FirstOrDefault(s => s.Type == "catalog_app");
                var field = appPicker?.Fields.FirstOrDefault(f => f.Key == "appId");
                if (field != null) field.OptionsSource = "/api/installed-apps";
                if (appPicker != null)
                    appPicker.Description = L.T("Selecione um app instalado neste PC; o app só abre quando você pressionar o botão.");
            }
            return Ok(L.English ? schemas.Select(Translated).ToList() : schemas);
        }

        // Celular pareado com FullControl (autenticado) ou configurador local: os dois passam.
        // O IP de origem não concede nada -- o celular chega por LAN/Tailscale, nunca por loopback.
        private bool CanSeeInstalledApps =>
            User?.Identity?.IsAuthenticated == true &&
            (User.FindFirst("device_id") == null ||
             string.Equals(User.FindFirst("device_role")?.Value, "FullControl", StringComparison.OrdinalIgnoreCase));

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

        /// <summary>Monitores disponíveis (acao windows/setBrightness).</summary>
        [HttpGet("windows/displays")]
        public IActionResult DisplayTargets([FromServices] IDisplayControlService? displayService) =>
            Ok(Actions.Providers.WindowsProvider.DisplayTargets(displayService));

        [HttpGet("/api/installed-apps")]
        public IActionResult InstalledApps([FromServices] IInstalledAppDiscoveryService apps)
        {
            if (!CanSeeInstalledApps) return Forbid();
            var snapshot = apps.GetAll();
            apps.TriggerRefreshIfStale();
            return Ok(InstalledAppOptions(snapshot));
        }

        [HttpPost("/api/installed-apps/refresh")]
        public IActionResult RefreshInstalledApps([FromServices] IInstalledAppDiscoveryService apps)
        {
            if (!CanSeeInstalledApps) return Forbid();
            return Ok(InstalledAppOptions(apps.Refresh()));
        }

        private static List<FieldOption> InstalledAppOptions(IReadOnlyList<InstalledApp> inventory)
        {
            // Homônimos do mesmo tipo ganham um pedaço do ID opaco; caminho e argumentos não saem do PC.
            var duplicates = inventory.GroupBy(a => (a.Name + " — " + a.Kind).ToUpperInvariant())
                .Where(g => g.Count() > 1).Select(g => g.Key).ToHashSet();
            return inventory.Select(a =>
            {
                var label = a.Name + " — " + a.Kind;
                if (duplicates.Contains(label.ToUpperInvariant())) label += " — #" + a.Id[..Math.Min(6, a.Id.Length)];
                return new FieldOption(InstalledAppIds.Encode(a.Id), label, a.IconBase64);
            }).ToList();
        }
    }
}
