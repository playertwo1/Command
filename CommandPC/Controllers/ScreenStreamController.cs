using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Command.Auth;
using Command.Models;
using Command.Services;
using Command.Services.Video;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    [Route("api/stream")]
    [Route("api/v1/stream")]
    public class ScreenStreamController : ControllerBase
    {
        private readonly IScreenStreamService _screenStreamService;
        private readonly IDesktopCaptureProvider? _captureProvider;
        private readonly IAudioStreamService? _audioStreamService;
        private readonly IH264StreamService? _h264StreamService;
        private readonly IHostPrivacyModeService? _hostPrivacyModeService;
        private readonly IMicUplinkService? _micUplinkService;

        public ScreenStreamController(
            IScreenStreamService screenStreamService,
            IDesktopCaptureProvider? captureProvider = null,
            IAudioStreamService? audioStreamService = null,
            IH264StreamService? h264StreamService = null,
            IHostPrivacyModeService? hostPrivacyModeService = null,
            IMicUplinkService? micUplinkService = null)
        {
            _screenStreamService = screenStreamService;
            _captureProvider = captureProvider;
            _audioStreamService = audioStreamService;
            _h264StreamService = h264StreamService;
            _hostPrivacyModeService = hostPrivacyModeService;
            _micUplinkService = micUplinkService;
        }

        /// <summary>
        /// Lista todos os monitores conectados na sessão interativa do Windows.
        /// </summary>
        [HttpGet("displays")]
        public ActionResult<IReadOnlyList<DisplayInfo>> GetDisplays()
        {
            var displays = _captureProvider?.GetDisplays() ?? Array.Empty<DisplayInfo>();
            return Ok(displays);
        }

        /// <summary>
        /// Negocia perfis adaptativos (H.264 sobre WebSocket com fallback MJPEG) e estado do transporte.
        /// WebRTC permanece em fallback seguro até homologação física.
        /// </summary>
        [HttpGet("profiles")]
        public ActionResult<TransportNegotiationResult> GetProfiles(
            [FromQuery] StreamQualityProfile profile = StreamQualityProfile.Balanced,
            [FromQuery] bool preferWebRtc = false,
            [FromQuery] bool preferH264 = true)
        {
            return Ok(StreamProfileCatalog.Negotiate(
                profile,
                clientRequestsWebRtc: preferWebRtc,
                clientSupportsH264: preferH264,
                hostH264Available: _screenStreamService.IsH264Available));
        }

        /// <summary>
        /// Lista monitores físicos disponíveis com origem (inclusive negativa), resolução e DPI (U3).
        /// </summary>
        [HttpGet("monitors")]
        public ActionResult<IReadOnlyList<MonitorInfoDto>> GetMonitors()
        {
            var screens = System.Windows.Forms.Screen.AllScreens;
            var result = screens
                .Select((s, index) => new MonitorInfoDto(
                    Index: index,
                    DeviceName: s.DeviceName,
                    X: s.Bounds.X,
                    Y: s.Bounds.Y,
                    Width: s.Bounds.Width,
                    Height: s.Bounds.Height,
                    IsPrimary: s.Primary,
                    ScaleFactor: 1.0))
                .ToList();
            return Ok(result);
        }

        /// <summary>
        /// Transmissão contínua em tempo real da tela do PC via HTTP Multipart MJPEG.
        /// Suporta controle cooperativo por CancellationToken e limite de 1 cliente ativo por vez.
        /// </summary>
        [HttpGet("desktop")]
        public async Task<IActionResult> StreamDesktop(
            [FromQuery] int fps = 10,
            [FromQuery] int quality = 70,
            [FromQuery] double scale = 0.67,
            [FromQuery] int maxShortSide = 0,
            [FromQuery] string? displayId = null,
            [FromQuery] bool showCursor = true)
        {
            Response.ContentType = "multipart/x-mixed-replace; boundary=frame";
            Response.Headers["Cache-Control"] = "no-cache, no-store, must-revalidate";
            Response.Headers["Pragma"] = "no-cache";

            try
            {
                if (!showCursor)
                {
                    await _screenStreamService.WriteStreamAsync(
                        Response.Body,
                        fps,
                        quality,
                        scale,
                        HttpContext.RequestAborted,
                        maxShortSide,
                        displayId,
                        showCursor);
                }
                else if (string.IsNullOrWhiteSpace(displayId))
                {
                    await _screenStreamService.WriteStreamAsync(
                        Response.Body,
                        fps,
                        quality,
                        scale,
                        HttpContext.RequestAborted,
                        maxShortSide);
                }
                else
                {
                    await _screenStreamService.WriteStreamAsync(
                        Response.Body,
                        fps,
                        quality,
                        scale,
                        HttpContext.RequestAborted,
                        maxShortSide,
                        displayId);
                }

                return new EmptyResult();
            }
            catch (ScreenStreamBusyException ex)
            {
                return Conflict(new { code = "STREAM_BUSY", message = ex.Message });
            }
            catch (OperationCanceledException)
            {
                return new EmptyResult();
            }
        }

        /// <summary>
        /// Transmissão em tempo real da tela do PC em H.264 Annex-B (frames length-prefixed)
        /// via WebSocket autenticado, compartilhando o bloqueio de cliente único com MJPEG.
        /// </summary>
        [HttpGet("h264")]
        public async Task<IActionResult> StreamH264(
            [FromQuery] int fps = 30,
            [FromQuery] int bitrateKbps = 4500,
            [FromQuery] int maxShortSide = 720,
            [FromQuery] string? displayId = null,
            [FromQuery] bool showCursor = true)
        {
            if (!_screenStreamService.IsH264Available)
            {
                return StatusCode(503, new { code = "H264_ENCODER_UNAVAILABLE", message = "Codificador H.264 indisponível neste host." });
            }

            if (_screenStreamService.IsStreamingActive)
            {
                return Conflict(new { code = "STREAM_BUSY", message = "STREAM_BUSY: Outro cliente já está conectado ao streaming de tela." });
            }

            if (!HttpContext.WebSockets.IsWebSocketRequest)
            {
                return BadRequest(new { code = "WEBSOCKET_REQUIRED", message = "Conexão WebSocket obrigatória para streaming H.264." });
            }

            using var webSocket = await HttpContext.WebSockets.AcceptWebSocketAsync();
            try
            {
                var options = new H264StreamOptions(fps, bitrateKbps, maxShortSide, displayId, showCursor);
                await _screenStreamService.StreamH264ToWebSocketAsync(webSocket, options, HttpContext.RequestAborted);
                return new EmptyResult();
            }
            catch (ScreenStreamBusyException)
            {
                return new EmptyResult();
            }
            catch (OperationCanceledException)
            {
                return new EmptyResult();
            }
        }

        /// <summary>
        /// Transmissão em tempo real do áudio do PC (WASAPI Loopback, 48 kHz 16-bit PCM estéreo,
        /// chunks de 20 ms) via WebSocket autenticado, com limite de 1 cliente ativo por vez.
        /// </summary>
        [HttpGet("audio")]
        public async Task<IActionResult> StreamAudio()
        {
            if (_audioStreamService == null)
            {
                return StatusCode(503, new { code = "AUDIO_STREAM_UNAVAILABLE", message = "Serviço de streaming de áudio indisponível." });
            }

            if (_audioStreamService.IsBusy)
            {
                return Conflict(new { code = "STREAM_BUSY", message = "Já existe um cliente recebendo o áudio do PC." });
            }

            if (!HttpContext.WebSockets.IsWebSocketRequest)
            {
                return BadRequest(new { code = "WEBSOCKET_REQUIRED", message = "Conexão WebSocket obrigatória para streaming de áudio." });
            }

            using var webSocket = await HttpContext.WebSockets.AcceptWebSocketAsync();
            try
            {
                await _audioStreamService.StreamToWebSocketAsync(webSocket, HttpContext.RequestAborted);
                return new EmptyResult();
            }
            catch (ScreenStreamBusyException)
            {
                return new EmptyResult();
            }
            catch (OperationCanceledException)
            {
                return new EmptyResult();
            }
        }

        /// <summary>
        /// Informa se o PC possui cabo virtual de áudio pronto para receber o microfone do celular.
        /// </summary>
        [HttpGet("mic/status")]
        public ActionResult<MicUplinkStatus> GetMicUplinkStatus()
        {
            var status = _micUplinkService?.GetStatus()
                ?? new MicUplinkStatus(false, false, null, null, "Serviço de microfone remoto indisponível.");
            return Ok(status);
        }

        /// <summary>
        /// Recebe PCM 48 kHz 16-bit mono (chunks de 20 ms) do celular via WebSocket autenticado
        /// e encaminha para o cabo virtual de áudio do Windows (ex.: VB-Cable Input).
        /// </summary>
        [HttpGet("mic")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<IActionResult> StreamMicUplink([FromQuery] string? deviceId = null)
        {
            if (_micUplinkService == null)
            {
                return StatusCode(503, new { code = "MIC_UPLINK_UNAVAILABLE", message = "Serviço de microfone remoto indisponível." });
            }

            if (_micUplinkService.IsBusy)
            {
                return Conflict(new { code = "STREAM_BUSY", message = "Já existe um celular transmitindo microfone para o PC." });
            }

            if (!HttpContext.WebSockets.IsWebSocketRequest)
            {
                return BadRequest(new { code = "WEBSOCKET_REQUIRED", message = "Conexão WebSocket obrigatória para envio de microfone." });
            }

            using var webSocket = await HttpContext.WebSockets.AcceptWebSocketAsync();
            try
            {
                await _micUplinkService.ReceiveFromWebSocketAsync(webSocket, HttpContext.RequestAborted, deviceId);
                return new EmptyResult();
            }
            catch (ScreenStreamBusyException)
            {
                return new EmptyResult();
            }
            catch (InvalidOperationException)
            {
                return new EmptyResult();
            }
            catch (OperationCanceledException)
            {
                return new EmptyResult();
            }
        }

        /// <summary>
        /// Informa se o host possui encoder H.264 disponível para streaming de baixa latência.
        /// </summary>
        [HttpGet("h264/capabilities")]
        public ActionResult<H264Capabilities> GetH264Capabilities()
        {
            if (_screenStreamService.IsH264Available)
            {
                return Ok(new H264Capabilities(true, "mf-h264", 60, 500, 25000));
            }

            var caps = _h264StreamService?.GetCapabilities()
                ?? new H264Capabilities(false, "none", 0, 1000, 12000);
            return Ok(caps);
        }
        /// <summary>
        /// Retorna o estado atual do modo privacidade do host (curtain + bloqueio de entrada local).
        /// </summary>
        [HttpGet("privacy")]
        public ActionResult<HostPrivacyModeState> GetPrivacyMode()
        {
            if (_hostPrivacyModeService == null)
            {
                return Ok(new HostPrivacyModeState(false, null, null, false, false));
            }

            return Ok(_hostPrivacyModeService.GetState());
        }

        /// <summary>
        /// Ativa ou desativa o modo privacidade do host para a sessão ativa de controle remoto.
        /// </summary>
        [HttpPost("privacy")]
        public IActionResult SetPrivacyMode([FromBody] HostPrivacyModeRequest? request)
        {
            if (request == null)
            {
                return BadRequest(new { error = "INVALID_REQUEST", message = "Corpo da requisição obrigatório." });
            }

            if (_hostPrivacyModeService == null)
            {
                return StatusCode(503, new { error = "PRIVACY_MODE_UNAVAILABLE", message = "Serviço de modo privacidade indisponível." });
            }

            var (deviceId, role) = GetCurrentDevice();
            var result = _hostPrivacyModeService.TrySetEnabled(request.Enabled, deviceId, role);
            if (result.Success)
            {
                return Ok(result.State);
            }

            return result.ErrorCode switch
            {
                "INSUFFICIENT_DEVICE_ROLE" or "SESSION_OWNED_BY_ANOTHER_DEVICE" =>
                    StatusCode(403, new { error = result.ErrorCode, message = result.Message }),
                "SESSION_LOCKED" =>
                    StatusCode(423, new { error = result.ErrorCode, message = result.Message }),
                "NO_ACTIVE_SESSION" =>
                    StatusCode(409, new { error = result.ErrorCode, message = result.Message }),
                "PRIVACY_MODE_UNAVAILABLE" =>
                    StatusCode(503, new { error = result.ErrorCode, message = result.Message }),
                _ => BadRequest(new { error = result.ErrorCode ?? "PRIVACY_MODE_ERROR", message = result.Message })
            };
        }

        private (string DeviceId, string Role) GetCurrentDevice()
        {
            var deviceId = User.FindFirst("device_id")?.Value;
            var role = User.FindFirst("device_role")?.Value;

            if (!string.IsNullOrEmpty(deviceId))
            {
                return (deviceId, role ?? "ViewerOnly");
            }

            if (User.Identity?.IsAuthenticated == true)
            {
                return ("local_admin", "FullControl");
            }

            return ("anonymous", "ViewerOnly");
        }
    }

    public sealed record HostPrivacyModeRequest(bool Enabled);
}
