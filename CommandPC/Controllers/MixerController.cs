using Command.Services;
using Command.Hubs;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using NAudio.CoreAudioApi;
using Microsoft.Extensions.Logging;

namespace Command.Controllers
{
    [Route("api/v1/[controller]")]
    [ApiController]
    public class MixerController : ControllerBase
    {
        private readonly MixerService _mixerService;
        private readonly Microsoft.Extensions.Logging.ILogger<MixerController> _logger;
        private readonly IHubContext<DeckHub> _hubContext;
        private readonly ICallAudioPolicyService? _callAudioPolicy;

        public MixerController(
            MixerService mixerService,
            Microsoft.Extensions.Logging.ILogger<MixerController> logger,
            IHubContext<DeckHub> hubContext,
            ICallAudioPolicyService? callAudioPolicy = null)
        {
            _mixerService = mixerService;
            _logger = logger;
            _hubContext = hubContext;
            _callAudioPolicy = callAudioPolicy;
        }

        [HttpGet("out")]
        public IActionResult GetAllOutputs()
        {
            _logger.LogDebug("GetAllOutputs called");
            return Ok(_mixerService.FindAllOutputs());
        }

        [HttpGet("out/{id}")]
        public IActionResult GetOutput(string id)
        {
            var mixer = _mixerService.FindOne(id);
            if (mixer != null)
                return Ok(mixer);
            return BadRequest();
        }

        [HttpPut("out/{id}")]
        public async Task<IActionResult> SetOutput(string id, [FromBody] MixerData data)
        {
            _logger.LogDebug("SetOutput called for {Id}", id);

            MixerMaster? result;
            try
            {
                // O caminho tipado do controle deslizante também precisa aceitar volume zero.
                // A aplicação antiga de MixerMaster interpreta zero como ausência de mudança.
                if (data.Session < 0 && data.Volume.HasValue)
                {
                    var state = _mixerService.SetDeviceAudio(id, volume: data.Volume.Value, mute: data.Mute);
                    result = state == null ? null : new MixerMaster(id);
                }
                else result = MixerMaster.ApplyOptions(id, data);
            }
#pragma warning disable CA1031 // Fronteira HTTP do mixer traduz falhas COM/audio em BadRequest com log
            catch (Exception ex)
            {
                // Ex.: COMException se o device sumiu durante a aplicação.
                _logger.LogWarning(ex, "SetOutput falhou para {Id}", id);
                return BadRequest();
            }
#pragma warning restore CA1031
            if (result == null || result.Id == null) return NotFound();

            // Broadcast volume change to all connected clients
            await _hubContext.Clients.All.SendAsync("ReceiveVolumeChange", new
            {
                deviceId = id,
                type = "output",
                data = result
            });
            await _hubContext.Clients.All.SendAsync(DeckHub.SliderValueEvent, new
            {
                target = "audio_output",
                entityId = id,
                value = (double)result.Volume,
                min = 0.0,
                max = 100.0,
                step = 1.0,
                unit = "%",
                muted = result.Mute,
                available = true,
                updatedAtUtc = System.DateTime.UtcNow,
            });

            if (_callAudioPolicy != null)
            {
                await _callAudioPolicy.NotifyManualOutputChangeAsync(id, result.Mute);
            }

            return Ok(result);
        }

        [HttpGet("in")]
        public IActionResult GetAllInputs()
        {
            _logger.LogDebug("GetAllInputs called");
            return Ok(_mixerService.FindAllInputs());
        }

        [HttpGet("in/{id}")]
        public IActionResult GetInput(string id)
        {
            var device = _mixerService.FindOne(id);
            if (device == null)
                return BadRequest();
            return Ok(device);
        }

        [HttpPut("in/{id}")]
        public async Task<IActionResult> SetInput(string id, [FromBody] MixerData data)
        {
            _logger.LogDebug("SetInput called for {Id}", id);

            MixerMaster? result;
            try
            {
                if (data.Session < 0 && data.Volume.HasValue)
                {
                    var state = _mixerService.SetDeviceAudio(id, volume: data.Volume.Value, mute: data.Mute);
                    result = state == null ? null : new MixerMaster(id);
                }
                else result = MixerMaster.ApplyOptions(id, data);
            }
#pragma warning disable CA1031 // Fronteira HTTP do mixer traduz falhas COM/audio em BadRequest com log
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "SetInput falhou para {Id}", id);
                return BadRequest();
            }
#pragma warning restore CA1031
            if (result == null || result.Id == null) return NotFound();

            // Broadcast volume change to all connected clients
            await _hubContext.Clients.All.SendAsync("ReceiveVolumeChange", new
            {
                deviceId = id,
                type = "input",
                data = result
            });
            await _hubContext.Clients.All.SendAsync(DeckHub.SliderValueEvent, new
            {
                target = "audio_input",
                entityId = id,
                value = (double)result.Volume,
                min = 0.0,
                max = 100.0,
                step = 1.0,
                unit = "%",
                muted = result.Mute,
                available = true,
                updatedAtUtc = System.DateTime.UtcNow,
            });

            return Ok(result);
        }

        [HttpGet("default")]
        public IActionResult GetDefaultDevices()
        {
            _logger.LogDebug("GetDefaultDevices called");
            return Ok(new
            {
                defaultOutput = _mixerService.GetDefaultDevice(input: false),
                defaultInput = _mixerService.GetDefaultDevice(input: true),
            });
        }

        [HttpPut("default/{id}")]
        public async Task<IActionResult> SetDefaultDevice(string id)
        {
            _logger.LogDebug("SetDefaultDevice called for {Id}", id);
            if (!_mixerService.DeviceExists(id)) return NotFound();

            try
            {
                _mixerService.SetDefaultDevice(id);
            }
#pragma warning disable CA1031 // Fronteira HTTP do mixer traduz falhas COM/audio em BadRequest com log
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "SetDefaultDevice falhou para {Id}", id);
                return BadRequest();
            }
#pragma warning restore CA1031

            var state = new
            {
                defaultOutput = _mixerService.GetDefaultDevice(input: false),
                defaultInput = _mixerService.GetDefaultDevice(input: true),
            };

            await _hubContext.Clients.All.SendAsync("ReceiveWindowsState", state);

            return Ok(state);
        }

        [HttpPut("app/{pid}/output")]
        public async Task<IActionResult> SetAppOutputDevice(uint pid, [FromBody] SetAppOutputRequest? body)
        {
            var deviceId = string.IsNullOrWhiteSpace(body?.DeviceId) ? null : body!.DeviceId!.Trim();
            _logger.LogDebug("SetAppOutputDevice called for PID {Pid} -> {DeviceId}", pid, deviceId ?? "<default>");

            var result = _mixerService.SetAppOutputDevice(pid, deviceId);
            if (!result.Success)
            {
                if (result.ErrorCode == "DEVICE_NOT_FOUND")
                    return NotFound(new { error = result.ErrorMessage, code = result.ErrorCode });
                return BadRequest(new { error = result.ErrorMessage, code = result.ErrorCode });
            }

            var payload = new { pid, deviceId };
            await _hubContext.Clients.All.SendAsync("ReceiveAppAudioRouteChanged", payload);
            return Ok(payload);
        }
    }

    public sealed class SetAppOutputRequest
    {
        public string? DeviceId { get; set; }
    }
}
