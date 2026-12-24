using System.Collections.Generic;
using System.Threading.Tasks;
using Command.Actions;
using Command.Actions.Providers;
using Command.Hubs;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Controllers
{
    [Route("api/[controller]")]
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public class StreamDeckController : ControllerBase
    {
        private readonly StreamDeckConfigService _configService;
        private readonly ActionExecutorService _executorService;
        private readonly ILogger<StreamDeckController> _logger;
        private readonly IHubContext<DeckHub> _hubContext;
        private readonly ButtonToggleService _toggles;
        private readonly IInstalledAppDiscoveryService _installedApps;
        private readonly HeldKeyTracker? _heldKeys;

        public StreamDeckController(
            StreamDeckConfigService configService,
            ActionExecutorService executorService,
            ILogger<StreamDeckController> logger,
            IHubContext<DeckHub> hubContext,
            ButtonToggleService toggles,
            IInstalledAppDiscoveryService installedApps,
            HeldKeyTracker? heldKeys = null)
        {
            _configService = configService;
            _executorService = executorService;
            _logger = logger;
            _hubContext = hubContext;
            _toggles = toggles;
            _installedApps = installedApps;
            _heldKeys = heldKeys;
        }

        [HttpGet("profiles")]
        public ActionResult<IReadOnlyList<DeckProfile>> GetProfiles()
        {
            return Ok(_configService.GetProfilesSnapshot());
        }

        [HttpGet("profiles/{id}")]
        public ActionResult<DeckProfile> GetProfile(string id)
        {
            if (!_configService.TryGetProfile(id, out var profile)) return NotFound();
            return Ok(profile);
        }

        [HttpPost("profiles")]
        public async Task<ActionResult> SaveProfile([FromBody] DeckProfile profile)
        {
            if (profile == null) return BadRequest();
            if (!CanEdit) return ViewerForbidden();

            try
            {
                var saved = _configService.SaveEditedProfile(profile, !IsLocalRequest, IsPairedInstalledApp);
                await _hubContext.Clients.All.SendAsync("ReceiveDeckUpdate", new { profileId = saved.Id });
                return Ok(saved);
            }
            catch (DeckEditException ex)
            {
                return StatusCode(ex.Status, new { error = L.T(ex.Message) });
            }
        }

        [HttpPost("buttons/transfer")]
        public async Task<ActionResult> TransferButton([FromBody] DeckTransfer request)
        {
            if (!CanEdit) return ViewerForbidden();

            try
            {
                _configService.TransferButton(request, !IsLocalRequest, IsPairedInstalledApp);
            }
            catch (DeckEditException ex)
            {
                return StatusCode(ex.Status, new { error = L.T(ex.Message) });
            }
            await _hubContext.Clients.All.SendAsync("ReceiveDeckUpdate", new
            {
                profileId = request.TargetProfileId,
                sourceProfileId = request.SourceProfileId
            });
            return NoContent();
        }

        private bool CanEdit =>
            User.FindFirst("device_id") == null ||
            string.Equals(User.FindFirst("device_role")?.Value, "FullControl",
                System.StringComparison.OrdinalIgnoreCase);

        private ObjectResult ViewerForbidden() =>
            StatusCode(403, new { error = L.T("Dispositivos de visualização não podem editar o Deck.") });

        [HttpDelete("profiles/{id}")]
        public async Task<ActionResult> DeleteProfile(string id)
        {
            if (!CanEdit) return ViewerForbidden();
            try { _configService.DeleteProfile(id); }
            catch (DeckEditException ex)
            {
                return StatusCode(ex.Status, new { error = L.T(ex.Message) });
            }
            await _hubContext.Clients.All.SendAsync("ReceiveDeckUpdate", new { profileId = id });
            return Ok();
        }

        [HttpPost("profiles/{id}/duplicate")]
        public async Task<ActionResult<DeckProfile>> DuplicateProfile(string id)
        {
            if (!CanEdit) return ViewerForbidden();
            try
            {
                var duplicated = _configService.DuplicateProfile(id);
                await _hubContext.Clients.All.SendAsync("ReceiveDeckUpdate", new { profileId = duplicated.Id });
                return Ok(duplicated);
            }
            catch (DeckEditException ex)
            {
                return StatusCode(ex.Status, new { error = L.T(ex.Message) });
            }
        }

        [HttpPost("key")]
        public ActionResult KeyEvent([FromBody] HoldKeyRequest? request)
        {
            if (request == null || string.IsNullOrWhiteSpace(request.ProfileId) || string.IsNullOrWhiteSpace(request.ButtonId))
                return BadRequest();
            if (_heldKeys == null)
                return StatusCode(503);

            var owner = ResolveHoldOwner();
            var keyId = $"{request.ProfileId}:{request.ButtonId}";

            if (string.Equals(request.State, "up", System.StringComparison.OrdinalIgnoreCase))
            {
                _heldKeys.Release(owner, keyId);
                return Ok();
            }

            if (string.Equals(request.State, "renew", System.StringComparison.OrdinalIgnoreCase))
            {
                _heldKeys.Renew(owner, keyId);
                return Ok();
            }

            if (!string.Equals(request.State, "down", System.StringComparison.OrdinalIgnoreCase))
                return BadRequest();

            // Renovação via "down" repetido para clientes legados ou fallback HTTP sem duplicar KeyDown.
            if (_heldKeys.Renew(owner, keyId))
                return Ok();

            if (!_configService.TryGetButton(request.ProfileId, request.ButtonId, out var button))
                return NotFound();
            if (!button.HoldToPress || button.Action == null ||
                !string.Equals(button.Action.Type, "hotkey", System.StringComparison.OrdinalIgnoreCase))
                return BadRequest();

            button.Action.Parameters.TryGetValue("keys", out var keys);
            if (string.IsNullOrWhiteSpace(keys)) return BadRequest();

            try
            {
                var strokes = Lib.Input.KeySequence.Parse(keys);
                if (strokes.Count == 0) return BadRequest();
                _heldKeys.Hold(owner, keyId, strokes[0], button.HoldRepeat);
                return Ok();
            }
            catch (System.FormatException)
            {
                return BadRequest();
            }
        }

        private string ResolveHoldOwner()
        {
            var claim = User?.FindFirst("device_id")?.Value;
            if (!string.IsNullOrWhiteSpace(claim)) return claim.Trim();

            if (Request?.Headers != null &&
                Request.Headers.TryGetValue("X-Device-Id", out var header) &&
                !string.IsNullOrWhiteSpace(header))
            {
                return header.ToString().Trim();
            }

            return "http";
        }

        [HttpPost("profiles/reorder")]
        public async Task<ActionResult<List<DeckProfile>>> ReorderProfiles([FromBody] ReorderProfilesRequest? request)
        {
            if (!CanEdit) return ViewerForbidden();
            if (request?.ProfileIds == null)
                return BadRequest(new { error = L.T("Lista de perfis inválida.") });

            try
            {
                var reordered = _configService.ReorderProfiles(request.ProfileIds);
                await _hubContext.Clients.All.SendAsync("ReceiveDeckUpdate", new { reordered = true });
                return Ok(reordered);
            }
            catch (DeckEditException ex)
            {
                return StatusCode(ex.Status, new { error = L.T(ex.Message) });
            }
        }

        /// <summary>
        /// Aperta um botao salvo: o servidor le a acao do perfil, entao o cliente nao escolhe
        /// o que roda. E o caminho do celular para qualquer tipo de acao.
        /// </summary>
        [HttpPost("press")]
        public async Task<ActionResult> PressButton([FromBody] PressRequest request)
        {
            if (request == null || string.IsNullOrEmpty(request.ProfileId) || string.IsNullOrEmpty(request.ButtonId))
                return BadRequest();

            if (!_configService.TryGetButton(request.ProfileId, request.ButtonId, out var button))
                return NotFound();

            // Botao de dois estados: o toque alterna e escolhe a acao do estado.
            var tap = string.IsNullOrEmpty(request.Gesture) || request.Gesture.Equals("tap", System.StringComparison.OrdinalIgnoreCase);
            var action = button.Toggle && tap ? _toggles.Press(button) : button.ActionFor(request.Gesture);
            if (string.Equals(action?.Type, "catalog_app", System.StringComparison.OrdinalIgnoreCase) &&
                action!.Parameters.TryGetValue("appId", out var appId) &&
                InstalledAppIds.TryParse(appId, out var installedId) && !PairedLaunchAllowed(installedId))
                return Conflict(new { errorCode = "APP_NOT_FOUND", error = L.T("App não encontrado. Edite o botão para escolher outro aplicativo.") });
            if (WindowsProvider.NeedsConfirmation(action) && request.Confirmed != true)
                return StatusCode(409, new { errorCode = "CONFIRMATION_REQUIRED", error = L.T("Confirmação explícita obrigatória.") });
            if (action != null)
            {
                var result = await _executorService.ExecuteActionAsync(action, button.Id, request.Confirmed);
                if (!result.Success)
                    return ActionExecutionError(result);
            }
            return Ok();
        }

        private bool PairedLaunchAllowed(string installedId)
        {
            var app = _installedApps.Find(installedId);
            return app != null && _installedApps.IsLaunchable(installedId)
                && InstalledAppLaunchPolicy.IsAllowed(app.Target, app.Arguments);
        }

        /// <summary>
        /// Unica acao privilegiada que o celular pareado pode gravar: um ID opaco do inventario
        /// deste PC, ainda permitido pela InstalledAppLaunchPolicy e sem nenhum outro parametro.
        /// </summary>
        private bool IsPairedInstalledApp(DeckAction action) =>
            User?.Identity?.IsAuthenticated == true && CanEdit &&
            string.Equals(action.Type, "catalog_app", System.StringComparison.OrdinalIgnoreCase) &&
            action.Parameters != null && action.Parameters.Count == 1 &&
            action.Parameters.TryGetValue("appId", out var appId) &&
            InstalledAppIds.TryParse(appId, out var installedId) && PairedLaunchAllowed(installedId);

        /// <summary>
        /// Executa uma acao avulsa (API/automacoes). De fora do PC, so tipos que nao executam
        /// codigo; os privilegiados exigem /press de um botao salvo pelo configurador.
        /// </summary>
        [HttpPost("execute")]
        public async Task<ActionResult> ExecuteAction([FromBody] DeckAction action)
        {
            if (action == null) return BadRequest();
            var confirmed = string.Equals(Request.Headers["X-Confirmed"], "true", System.StringComparison.OrdinalIgnoreCase);
            if (WindowsProvider.NeedsConfirmation(action) && !confirmed)
                return StatusCode(409, new { errorCode = "CONFIRMATION_REQUIRED", error = L.T("Confirmação explícita obrigatória.") });
            if (!IsLocalRequest && ActionPolicy.IsPrivileged(action))
            {
                _logger.LogWarning("Execute remoto recusado: acao privilegiada {Type}", action.Type);
                return PrivilegedOnlyOnPc(null);
            }
            var result = await _executorService.ExecuteActionAsync(action, confirmed: confirmed);
            if (!result.Success)
                return ActionExecutionError(result);
            return Ok();
        }

        private ActionResult ActionExecutionError(ActionExecutionResult result)
        {
            var status = string.Equals(result.ErrorCode, ActionExecutionResult.UnknownActionCode, System.StringComparison.Ordinal)
                || string.Equals(result.ErrorCode, ActionExecutionResult.InvalidParametersCode, System.StringComparison.Ordinal)
                ? 400
                : 500;
            return StatusCode(status, new
            {
                errorCode = result.ErrorCode ?? ActionExecutionResult.ExecutionFailedCode,
                error = result.ErrorMessage ?? L.T("Não foi possível executar a ação.")
            });
        }

        private bool IsLocalRequest => ActionPolicy.IsLocal(HttpContext.Connection.RemoteIpAddress);

        private ObjectResult PrivilegedOnlyOnPc(string? label) => StatusCode(403, new
        {
            error = L.T("Botões que abrem programas, enviam atalhos, ativam janelas ou fazem requisições HTTP só podem ser criados ou alterados no configurador do PC (http://localhost:4787).")
                + (string.IsNullOrWhiteSpace(label) ? "" : L.T(" Botão: \"{label}\".", ("label", label)))
        });

        // ---- Grade física do deck (o celular envia quantos botões cabem na tela) ----
        [HttpGet("layout")]
        public ActionResult<DeviceLayout> GetLayout()
        {
            return Ok(_configService.GetLayout());
        }

        [HttpPost("layout")]
        public async Task<ActionResult> SaveLayout([FromBody] DeviceLayout layout)
        {
            if (!CanEdit) return ViewerForbidden();
            if (layout == null || layout.Rows < 1 || layout.Columns < 1) return BadRequest();
            _configService.SaveLayout(layout);
            var saved = _configService.GetLayout();
            // Avisa o configurador web (e outros clientes) da nova grade, ao vivo.
            await _hubContext.Clients.All.SendAsync("ReceiveLayoutUpdate",
                new { rows = saved.Rows, columns = saved.Columns });
            return Ok(saved);
        }
    }

    public class PressRequest
    {
        public string ProfileId { get; set; } = "";
        public string ButtonId { get; set; } = "";

        /// <summary>"tap" (padrao), "longPress" ou "doubleTap".</summary>
        public string? Gesture { get; set; }

        /// <summary>Obrigatorio para desligar ou reiniciar. Nao fica gravado no botao.</summary>
        public bool Confirmed { get; set; }
    }

    public class HoldKeyRequest
    {
        public string ProfileId { get; set; } = "";
        public string ButtonId { get; set; } = "";

        /// <summary>"down" ou "up".</summary>
        public string State { get; set; } = "";
    }
}
