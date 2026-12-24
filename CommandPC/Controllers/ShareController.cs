using System;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Lib;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;

namespace Command.Controllers
{
    public sealed class ShareEncodeRequest
    {
        public string ProfileId { get; set; } = string.Empty;
    }

    public sealed class ShareCodeRequest
    {
        public string Code { get; set; } = string.Empty;
        public string? Name { get; set; }
    }

    [Route("api/streamdeck/share")]
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public sealed class ShareController : ControllerBase
    {
        private readonly StreamDeckConfigService _configService;
        private readonly ProfileShareService _shareService;
        private readonly IHubContext<DeckHub> _hubContext;

        public ShareController(
            StreamDeckConfigService configService,
            ProfileShareService shareService,
            IHubContext<DeckHub> hubContext)
        {
            _configService = configService;
            _shareService = shareService;
            _hubContext = hubContext;
        }

        private bool CanEdit =>
            User.FindFirst("device_id") == null ||
            string.Equals(User.FindFirst("device_role")?.Value, "FullControl", StringComparison.OrdinalIgnoreCase);

        private bool IsLocalRequest => ActionPolicy.IsLocal(HttpContext.Connection.RemoteIpAddress);

        [HttpPost("encode")]
        public ActionResult Encode([FromBody] ShareEncodeRequest? request)
        {
            if (request == null || string.IsNullOrWhiteSpace(request.ProfileId))
                return BadRequest(new { error = L.T("Perfil inválido.") });

            var profile = _configService.GetProfile(request.ProfileId.Trim());
            if (profile == null)
                return NotFound(new { error = L.T("Perfil não encontrado.") });

            var encoded = _shareService.Encode(profile);
            string? qrPngBase64 = null;
            if (encoded.Code.Length <= 2200)
            {
                try
                {
                    qrPngBase64 = Convert.ToBase64String(PairingInfo.BuildQrPng(encoded.Code, pixelsPerModule: 6));
                }
                catch (ArgumentException)
                {
                    qrPngBase64 = null;
                }
            }

            return Ok(new
            {
                code = encoded.Code,
                name = encoded.Name,
                buttonCount = encoded.ButtonCount,
                strippedSecrets = encoded.StrippedSecrets,
                qrPngBase64,
            });
        }

        [HttpPost("preview")]
        public ActionResult Preview([FromBody] ShareCodeRequest? request)
        {
            if (request == null || string.IsNullOrWhiteSpace(request.Code))
                return BadRequest(new { error = L.T("Código de compartilhamento inválido.") });

            try
            {
                var preview = _shareService.DecodeAndPreview(request.Code);
                return Ok(new
                {
                    name = preview.Name,
                    buttonCount = preview.ButtonCount,
                    rows = preview.Rows,
                    columns = preview.Columns,
                    actionTypes = preview.ActionTypes,
                    containsPrivilegedActions = preview.ContainsPrivilegedActions,
                });
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = L.T(ex.Message) });
            }
        }

        [HttpPost("import")]
        public async Task<ActionResult> Import([FromBody] ShareCodeRequest? request)
        {
            if (!CanEdit)
                return StatusCode(403, new { error = L.T("Dispositivos de visualização não podem editar o Deck.") });

            if (request == null || string.IsNullOrWhiteSpace(request.Code))
                return BadRequest(new { error = L.T("Código de compartilhamento inválido.") });

            try
            {
                var preview = _shareService.DecodeAndPreview(request.Code);
                if (!string.IsNullOrWhiteSpace(request.Name))
                {
                    preview.Profile.Name = request.Name.Trim();
                }

                var imported = _configService.ImportSharedProfile(preview.Profile, remote: !IsLocalRequest);
                await _hubContext.Clients.All.SendAsync("ReceiveDeckUpdate", new { profileId = imported.Id });
                return Ok(imported);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = L.T(ex.Message) });
            }
            catch (DeckEditException ex)
            {
                return StatusCode(ex.Status, new { error = L.T(ex.Message) });
            }
        }
    }
}
