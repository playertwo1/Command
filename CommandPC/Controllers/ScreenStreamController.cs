using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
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

        public ScreenStreamController(
            IScreenStreamService screenStreamService,
            IDesktopCaptureProvider? captureProvider = null,
            IAudioStreamService? audioStreamService = null,
            IH264StreamService? h264StreamService = null)
        {
            _screenStreamService = screenStreamService;
            _captureProvider = captureProvider;
            _audioStreamService = audioStreamService;
            _h264StreamService = h264StreamService;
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
        /// Negocia perfis adaptativos MJPEG e estado do transporte (U4).
        /// WebRTC permanece em fallback seguro para MJPEG até homologação física.
        /// </summary>
        [HttpGet("profiles")]
        public ActionResult<TransportNegotiationResult> GetProfiles(
            [FromQuery] StreamQualityProfile profile = StreamQualityProfile.Balanced,
            [FromQuery] bool preferWebRtc = false)
        {
            return Ok(StreamProfileCatalog.Negotiate(profile, clientRequestsWebRtc: preferWebRtc));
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
            [FromQuery] string? displayId = null)
        {
            Response.ContentType = "multipart/x-mixed-replace; boundary=frame";
            Response.Headers["Cache-Control"] = "no-cache, no-store, must-revalidate";
            Response.Headers["Pragma"] = "no-cache";

            try
            {
                if (string.IsNullOrWhiteSpace(displayId))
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
        /// Informa se o host possui encoder H.264 disponível para streaming de baixa latência.
        /// </summary>
        [HttpGet("h264/capabilities")]
        public ActionResult<H264Capabilities> GetH264Capabilities()
        {
            var caps = _h264StreamService?.GetCapabilities()
                ?? new H264Capabilities(false, "none", 0, 1000, 12000);
            return Ok(caps);
        }

        /// <summary>
        /// Transmissão em tempo real da tela do PC em H.264 sobre WebSocket autenticado
        /// (até 60 FPS com encoder por hardware). Retorna 503 H264_UNAVAILABLE quando
        /// o host não dispõe de encoder para permitir fallback automático para MJPEG.
        /// </summary>
        [HttpGet("h264")]
        public async Task<IActionResult> StreamH264(
            [FromQuery] int fps = 30,
            [FromQuery] int bitrateKbps = 4000,
            [FromQuery] int maxShortSide = 720,
            [FromQuery] string? displayId = null)
        {
            if (_h264StreamService == null || !_h264StreamService.GetCapabilities().Supported)
            {
                return StatusCode(503, new
                {
                    code = "H264_UNAVAILABLE",
                    message = "Encoder H.264 indisponível neste PC; utilize MJPEG."
                });
            }

            if (_h264StreamService.IsBusy)
            {
                return Conflict(new
                {
                    code = "STREAM_BUSY",
                    message = "Já existe um cliente conectado ao streaming H.264."
                });
            }

            if (!HttpContext.WebSockets.IsWebSocketRequest)
            {
                return BadRequest(new
                {
                    code = "WEBSOCKET_REQUIRED",
                    message = "Conexão WebSocket obrigatória para streaming H.264."
                });
            }

            using var webSocket = await HttpContext.WebSockets.AcceptWebSocketAsync();
            try
            {
                await _h264StreamService.StreamToWebSocketAsync(
                    webSocket, fps, bitrateKbps, maxShortSide, displayId, HttpContext.RequestAborted);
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
    }
}
