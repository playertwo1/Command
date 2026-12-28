using Command.Models;
using Command.Services;
using Command.Hubs;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Controllers
{
    [Route("api/v1/[controller]")]
    [ApiController]
    public class MediaController : ControllerBase
    {
        private readonly MediaControlService _mediaService;
        private readonly ILogger<MediaController> _logger;
        private readonly IHubContext<DeckHub> _hubContext;
        private readonly ICallAudioPolicyService? _callAudioPolicy;
        private readonly IPhoneMediaBridgeService? _phoneMediaBridge;

        public MediaController(
            MediaControlService mediaService,
            ILogger<MediaController> logger,
            IHubContext<DeckHub> hubContext,
            ICallAudioPolicyService? callAudioPolicy = null,
            IPhoneMediaBridgeService? phoneMediaBridge = null)
        {
            _mediaService = mediaService;
            _logger = logger;
            _hubContext = hubContext;
            _callAudioPolicy = callAudioPolicy;
            _phoneMediaBridge = phoneMediaBridge;
        }

        [HttpGet("sessions")]
        public async Task<IActionResult> GetAllSessions([FromQuery] bool includeThumbnails = true)
        {
            _logger.LogDebug("GetAllSessions called (includeThumbnails={IncludeThumbnails})", includeThumbnails);
            var sessions = await _mediaService.GetAllSessionsAsync(includeThumbnails);
            return Ok(sessions);
        }

        [HttpGet("sessions/{id}")]
        public async Task<IActionResult> GetSession(string id, [FromQuery] bool includeThumbnails = true)
        {
            _logger.LogDebug("GetSession called for {Id} (includeThumbnails={IncludeThumbnails})", id, includeThumbnails);
            var session = await _mediaService.GetSessionByIdAsync(id, includeThumbnails);
            if (session != null)
                return Ok(session);
            return NotFound();
        }

        [HttpPost("sessions/{id}/command")]
        public async Task<IActionResult> SendCommand(string id, [FromBody] MediaCommandData command)
        {
            _logger.LogDebug("SendCommand called for {Id}: {Command}", id, command.Command);
            var result = await _mediaService.SendCommandAsync(id, command.Command);

            if (result.Success)
            {
                // O estado ja vem junto do comando. Buscar a sessao de novo aqui custava uma
                // terceira passagem pelo portao do WinRT (e a leitura da capa) so pra
                // preencher um campo que nenhum cliente le -- e, quando essa terceira
                // chamada perdia o portao, o endpoint ainda devolvia 400 para um comando que
                // ja tinha funcionado.
                await _hubContext.Clients.All.SendAsync("ReceiveMediaState", new
                {
                    sessionId = result.SessionId,
                    command = command.Command,
                    playing = result.Playing
                });

                // Corrige na hora o estado otimista dos botoes de play/pause do deck, em vez
                // de esperar ate 3s pelo proximo tique do SystemMonitorService.
                if (result.Playing.HasValue)
                    await _hubContext.Clients.All.SendAsync("ReceiveMediaStatus",
                        new { playing = result.Playing.Value });

                if (_callAudioPolicy != null && !string.IsNullOrWhiteSpace(result.SessionId))
                {
                    await _callAudioPolicy.NotifyManualMediaCommandAsync(result.SessionId, command.Command);
                }

                return Ok(new { sessionId = result.SessionId, playing = result.Playing });
            }

            // Erros estáveis: o app decide o texto. Nunca há redirecionamento silencioso
            // para outra sessão.
            return MapError(result);
        }

        [HttpPost("sessions/{id}/seek")]
        public async Task<IActionResult> Seek(string id, [FromBody] MediaSeekData? seek)
        {
            if (seek == null || !double.IsFinite(seek.PositionSeconds) || seek.PositionSeconds < 0)
            {
                return BadRequest(new { error = MediaErrors.InvalidPosition, candidates = 0 });
            }

            _logger.LogDebug("Seek called for {Id}: {PositionSeconds}s", id, seek.PositionSeconds);
            var result = await _mediaService.SendSeekAsync(id, seek.PositionSeconds);

            if (result.Success)
            {
                await _hubContext.Clients.All.SendAsync("ReceiveMediaState", new
                {
                    sessionId = result.SessionId,
                    command = "seek",
                    position = result.Position,
                    playing = result.Playing
                });

                return Ok(new
                {
                    sessionId = result.SessionId,
                    position = result.Position,
                    playing = result.Playing
                });
            }

            return MapError(result);
        }

        [HttpPost("sessions/{id}/shuffle")]
        public async Task<IActionResult> SetShuffle(string id, [FromBody] MediaShuffleData? data)
        {
            if (data == null)
            {
                return BadRequest(new { error = MediaErrors.UnknownCommand, candidates = 0 });
            }

            var result = await _mediaService.SendShuffleAsync(id, data.Enabled);
            if (result.Success)
            {
                await _hubContext.Clients.All.SendAsync("ReceiveMediaState", new
                {
                    sessionId = result.SessionId,
                    command = "shuffle",
                    shuffle = result.Shuffle,
                    playing = result.Playing
                });

                return Ok(new
                {
                    sessionId = result.SessionId,
                    shuffle = result.Shuffle,
                    playing = result.Playing
                });
            }

            return MapError(result);
        }

        [HttpPost("sessions/{id}/repeat")]
        public async Task<IActionResult> SetRepeat(string id, [FromBody] MediaRepeatData? data)
        {
            if (data == null || MediaCommandRunner.NormalizeRepeatMode(data.Mode) == null)
            {
                return BadRequest(new { error = MediaErrors.InvalidRepeatMode, candidates = 0 });
            }

            var result = await _mediaService.SendRepeatModeAsync(id, data.Mode);
            if (result.Success)
            {
                await _hubContext.Clients.All.SendAsync("ReceiveMediaState", new
                {
                    sessionId = result.SessionId,
                    command = "repeat",
                    repeatMode = result.RepeatMode,
                    playing = result.Playing
                });

                return Ok(new
                {
                    sessionId = result.SessionId,
                    repeatMode = result.RepeatMode,
                    playing = result.Playing
                });
            }

            return MapError(result);
        }

        [HttpPost("sessions/{id}/skip")]
        public async Task<IActionResult> SkipRelative(string id, [FromBody] MediaSkipData? data)
        {
            if (data == null || !double.IsFinite(data.DeltaSeconds))
            {
                return BadRequest(new { error = MediaErrors.InvalidPosition, candidates = 0 });
            }

            var result = await _mediaService.SendSkipRelativeAsync(id, data.DeltaSeconds);
            if (result.Success)
            {
                await _hubContext.Clients.All.SendAsync("ReceiveMediaState", new
                {
                    sessionId = result.SessionId,
                    command = "skip",
                    position = result.Position,
                    playing = result.Playing
                });

                return Ok(new
                {
                    sessionId = result.SessionId,
                    position = result.Position,
                    playing = result.Playing
                });
            }

            return MapError(result);
        }

        [HttpGet("phone")]
        public IActionResult GetPhoneMediaState()
        {
            var state = _phoneMediaBridge?.GetCurrentState();
            return Ok(new { active = state != null, state });
        }

        [HttpPost("phone/command")]
        public async Task<IActionResult> SendPhoneMediaCommand(
            [FromBody] PhoneMediaCommandRequest? request,
            CancellationToken ct)
        {
            if (_phoneMediaBridge == null)
            {
                return StatusCode(503, new { error = "PHONE_MEDIA_UNAVAILABLE" });
            }

            if (request == null || string.IsNullOrWhiteSpace(request.Command))
            {
                return BadRequest(new { error = "UNKNOWN_COMMAND" });
            }

            var result = await _phoneMediaBridge.SendCommandAsync(request.Command, request.DeviceId, ct);
            if (result.Dispatched)
            {
                return Ok(new { dispatched = true, deviceId = result.DeviceId });
            }

            return result.Error switch
            {
                "UNKNOWN_COMMAND" => BadRequest(new { error = result.Error }),
                "PHONE_MEDIA_UNAVAILABLE" => NotFound(new { error = result.Error }),
                "PHONE_DEVICE_MISMATCH" => Conflict(new { error = result.Error, deviceId = result.DeviceId }),
                _ => StatusCode(503, new { error = result.Error ?? "DISPATCH_FAILED" }),
            };
        }

        private IActionResult MapError(MediaCommandResult result)
        {
            var body = new { error = result.Error ?? "failed", candidates = result.Candidates };
            return result.Error switch
            {
                MediaErrors.NotFound or MediaErrors.NoSession => NotFound(body),
                MediaErrors.Ambiguous => Conflict(body),
                MediaErrors.Rejected or MediaErrors.SessionGone => UnprocessableEntity(body),
                MediaErrors.Unavailable => StatusCode(503, body),
                _ => BadRequest(body)
            };
        }
    }

    public class MediaCommandData
    {
        public string Command { get; set; } = string.Empty;
    }

    public class MediaSeekData
    {
        public double PositionSeconds { get; set; }
    }

    public class MediaShuffleData
    {
        public bool Enabled { get; set; }
    }

    public class MediaRepeatData
    {
        public string Mode { get; set; } = string.Empty;
    }

    public class MediaSkipData
    {
        public double DeltaSeconds { get; set; }
    }
}
