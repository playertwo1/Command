using System;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace Command.Controllers
{
    /// <summary>Jogos da Steam, apps abertos (troca de perfil), modelos prontos e backup dos perfis.</summary>
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public class LibraryController : ControllerBase
    {
        private readonly SteamLibrary _steam;
        private readonly BackupService _backup;
        private readonly StarterTemplateService _templates;
        private readonly StreamDeckConfigService _config;
        private readonly IHubContext<DeckHub> _hub;
        private readonly ILogger<LibraryController> _logger;
        private readonly Func<string?> _lanIpProvider;
        private readonly Func<string?> _tailscaleIpProvider;
        private readonly IUsbBridgeService? _usbBridge;

        [ActivatorUtilitiesConstructor]
        public LibraryController(SteamLibrary steam, BackupService backup, StarterTemplateService templates,
            StreamDeckConfigService config, IHubContext<DeckHub> hub, ILogger<LibraryController> logger,
            IUsbBridgeService? usbBridge = null)
            : this(steam, backup, templates, config, hub, logger, NetworkInfo.GetLanIp, NetworkInfo.GetTailscaleIp, usbBridge)
        {
        }

        internal LibraryController(SteamLibrary steam, BackupService backup, StarterTemplateService templates,
            StreamDeckConfigService config, IHubContext<DeckHub> hub, ILogger<LibraryController> logger,
            Func<string?>? lanIpProvider, Func<string?>? tailscaleIpProvider, IUsbBridgeService? usbBridge = null)
        {
            _steam = steam;
            _backup = backup;
            _templates = templates;
            _config = config;
            _hub = hub;
            _logger = logger;
            _lanIpProvider = lanIpProvider ?? NetworkInfo.GetLanIp;
            _tailscaleIpProvider = tailscaleIpProvider ?? NetworkInfo.GetTailscaleIp;
            _usbBridge = usbBridge;
        }

        private bool CanEdit =>
            User.FindFirst("device_id") == null ||
            string.Equals(User.FindFirst("device_role")?.Value, "FullControl",
                System.StringComparison.OrdinalIgnoreCase);

        private ObjectResult ViewerForbidden() =>
            StatusCode(StatusCodes.Status403Forbidden,
                new { error = L.T("Dispositivos de visualização não podem editar o Deck.") });

        // ---- Steam ----

        [HttpGet("api/steam/games")]
        public IActionResult Games() =>
            Ok(_steam.Games().Select(g => new { value = g.AppId, label = g.Name }));

        [HttpGet("api/steam/icon/{appId}")]
        public IActionResult Icon(string appId) =>
            _steam.IconBase64(appId) is { } icon ? Ok(new { iconBase64 = icon }) : NotFound();

        // ---- Apps abertos (troca automatica de perfil) ----

        [HttpGet("api/system/apps")]
        public IActionResult Apps() => Ok(ForegroundWatcher.RunningApps());

        /// <summary>Nome do PC, versao e enderecos conhecidos: o celular usa para identificar cada PC pareado e atualizar rotas LAN/Tailscale.</summary>
        [HttpGet("api/system/info")]
        public IActionResult Info()
        {
            var rawLanIp = _lanIpProvider()?.Trim();
            var lanIp = string.IsNullOrWhiteSpace(rawLanIp)
                || string.Equals(rawLanIp, "127.0.0.1", StringComparison.Ordinal)
                || NetworkInfo.IsTailscaleIp(rawLanIp)
                ? null
                : rawLanIp;
            var rawTailscaleIp = _tailscaleIpProvider()?.Trim();
            var tailscaleIp = string.IsNullOrWhiteSpace(rawTailscaleIp) || !NetworkInfo.IsTailscaleIp(rawTailscaleIp)
                ? null
                : rawTailscaleIp;

            var usbEnabled = _usbBridge?.GetStatus().Enabled ?? false;

            return Ok(new SystemInfoResponse(
                Name: Environment.MachineName,
                Version: typeof(LibraryController).Assembly.GetName().Version?.ToString(3),
                LanIp: lanIp,
                TailscaleIp: tailscaleIp,
                UsbBridgeEnabled: usbEnabled,
                UsbControlPort: PairingInfo.UsbControlPort));
        }

        // ---- Modelos prontos (Starter Templates) ----

        [HttpGet("api/templates")]
        public IActionResult ListTemplates() => Ok(_templates.ListTemplates());

        [HttpPost("api/templates/{id}/apply")]
        public async Task<IActionResult> ApplyTemplate(string id)
        {
            if (!CanEdit) return ViewerForbidden();

            var created = _templates.ApplyTemplate(id);
            if (created == null)
                return NotFound(new { error = L.T("Modelo não encontrado.") });

            _logger.LogInformation("Modelo inicial aplicado: {TemplateId} -> perfil {ProfileId}", id, created.Id);
            await _hub.Clients.All.SendAsync("ReceiveDeckUpdate", new { profileId = created.Id });
            return Ok(created);
        }

        // ---- Backup e Importacao ----

        [HttpGet("api/backup")]
        public IActionResult Export()
        {
            var name = $"Command-{System.DateTime.Now:yyyy-MM-dd}.command";
            return File(_backup.Export(), "application/zip", name);
        }

        /// <summary>
        /// Pré-visualiza as alterações de um arquivo .command, .droiddeck ou .streamDeckProfile
        /// sem modificar perfis ativos.
        /// </summary>
        [HttpPost("api/backup/preview")]
        [RequestSizeLimit(BackupService.MaxSize)]
        public async Task<IActionResult> PreviewImport()
        {
            if (!CanEdit) return ViewerForbidden();

            using var ms = new MemoryStream();
            await Request.Body.CopyToAsync(ms);
            ms.Position = 0;

            BackupReadResult parsed;
            try { parsed = BackupService.ReadWithReport(ms); }
            catch (InvalidDataException ex) { return BadRequest(new { error = L.T(ex.Message) }); }

            var isLocal = ActionPolicy.IsLocal(HttpContext);
            var preview = _backup.PreviewImport(parsed, isLocalRequest: isLocal);
            return Ok(preview);
        }

        /// <summary>
        /// Restaura um .command, backup legado .droiddeck ou perfil Elgato .streamDeckProfile
        /// (corpo da requisicao = o arquivo). De fora do PC, recusa se o arquivo criaria ou
        /// mudaria botoes que executam codigo, a menos que stripPrivileged=true remova os
        /// botoes privilegiados de forma segura sem contornar a ActionPolicy.
        /// </summary>
        [HttpPost("api/backup")]
        [RequestSizeLimit(BackupService.MaxSize)]
        public async Task<IActionResult> Import([FromQuery] bool stripPrivileged = false)
        {
            if (!CanEdit) return ViewerForbidden();

            using var ms = new MemoryStream();
            await Request.Body.CopyToAsync(ms);
            ms.Position = 0;

            BackupReadResult parsed;
            try { parsed = BackupService.ReadWithReport(ms); }
            catch (InvalidDataException ex) { return BadRequest(new { error = L.T(ex.Message) }); }

            var strippedPrivileged = 0;
            var isLocal = ActionPolicy.IsLocal(HttpContext);
            if (!isLocal)
            {
                DeckProfile? FindExistingProfile(string id) =>
                    _config.TryGetProfile(id, out var existing) ? existing : null;

                var hasViolation = parsed.Profiles.Any(p =>
                    ActionPolicy.FindRemoteViolation(p, FindExistingProfile(p.Id)) != null);

                if (hasViolation && !stripPrivileged)
                {
                    var (privilegedCount, safeButtonCount, privilegedLabels) =
                        BackupService.InspectRemoteViolations(parsed.Profiles, FindExistingProfile);

                    return StatusCode(StatusCodes.Status403Forbidden, new
                    {
                        error = L.T("O backup tem botões que abrem programas, enviam atalhos ou fazem requisições. " +
                                    "Importe pelo configurador no PC (http://localhost:4787)."),
                        errorCode = "PRIVILEGED_ACTIONS_BLOCKED",
                        canStripPrivileged = true,
                        privilegedCount,
                        safeButtonCount,
                        privilegedButtons = privilegedLabels.Take(20).ToList(),
                    });
                }

                if (hasViolation && stripPrivileged)
                {
                    strippedPrivileged = BackupService.StripPrivilegedForRemote(
                        parsed.Profiles, FindExistingProfile, parsed.SkippedActions);

                    // Garantia defensiva: nenhuma acao privilegiada pode passar apos o filtro.
                    foreach (var p in parsed.Profiles)
                    {
                        if (ActionPolicy.FindRemoteViolation(p, FindExistingProfile(p.Id)) != null)
                        {
                            return StatusCode(StatusCodes.Status403Forbidden, new
                            {
                                error = L.T("O backup tem botões que abrem programas, enviam atalhos ou fazem requisições. " +
                                            "Importe pelo configurador no PC (http://localhost:4787)."),
                            });
                        }
                    }
                }
            }

            var convertedButtons = parsed.Profiles.Sum(p => p.Buttons?.Count ?? 0);
            var staged = _backup.ImportWithResult(parsed.Profiles, isLocalRequest: isLocal, stripPrivileged: stripPrivileged);
            if (!staged.Success)
            {
                return StatusCode(StatusCodes.Status500InternalServerError, new
                {
                    error = staged.ErrorMessage ?? L.T("Falha ao importar backup; alterações revertidas."),
                    errorCode = staged.ErrorCode,
                    rolledBack = staged.RolledBack,
                    safetySnapshotId = staged.SafetySnapshotId,
                });
            }

            var count = staged.RestoredProfilesCount;
            _logger.LogInformation("Backup importado ({Format}): {Count} perfis, {Buttons} botões, {Stripped} privilegiados removidos, {Skipped} ignorados, safety={SafetySnapshotId}",
                parsed.Format, count, convertedButtons, strippedPrivileged, parsed.SkippedActions.Count, staged.SafetySnapshotId);
            await _hub.Clients.All.SendAsync("ReceiveDeckUpdate", new { profileId = (string?)null });
            return Ok(new
            {
                imported = count,
                format = parsed.Format,
                convertedButtons,
                strippedPrivileged,
                skippedActions = parsed.SkippedActions,
                safetySnapshotId = staged.SafetySnapshotId,
            });
        }
    }

    public sealed record SystemInfoResponse(
        string Name,
        string? Version,
        string? LanIp = null,
        string? TailscaleIp = null,
        bool? UsbBridgeEnabled = null,
        int? UsbControlPort = null);
}
