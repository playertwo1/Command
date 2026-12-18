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

        public MixerController(
            MixerService mixerService,
            Microsoft.Extensions.Logging.ILogger<MixerController> logger,
            IHubContext<DeckHub> hubContext)
        {
            _mixerService = mixerService;
            _logger = logger;
            _hubContext = hubContext;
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
            _logger.LogDebug("SetOutput called for {id}", id);
            var device = new MixerMaster(id);
            if (device.Id == null) return NotFound(); // id inexistente/desconectado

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
                else result = device.SetOptions(id, data);
            }
#pragma warning disable CA1031 // Fronteira HTTP do mixer traduz falhas COM/audio em BadRequest com log
            catch (Exception ex)
            {
                // Ex.: COMException se o device sumiu entre a checagem e o SetOptions.
                _logger.LogWarning(ex, "SetOutput falhou para {id}", id);
                return BadRequest();
            }
#pragma warning restore CA1031
            if (result == null) return NotFound();

            // Broadcast volume change to all connected clients
            await _hubContext.Clients.All.SendAsync("ReceiveVolumeChange", new
            {
                deviceId = id,
                type = "output",
                data = result
            });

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
            _logger.LogDebug("SetInput called for {id}", id);
            var device = new MixerMaster(id);
            if (device.Id == null) return NotFound(); // id inexistente/desconectado

            MixerMaster? result;
            try
            {
                if (data.Session < 0 && data.Volume.HasValue)
                {
                    var state = _mixerService.SetDeviceAudio(id, volume: data.Volume.Value, mute: data.Mute);
                    result = state == null ? null : new MixerMaster(id);
                }
                else result = device.SetOptions(id, data);
            }
#pragma warning disable CA1031 // Fronteira HTTP do mixer traduz falhas COM/audio em BadRequest com log
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "SetInput falhou para {id}", id);
                return BadRequest();
            }
#pragma warning restore CA1031
            if (result == null) return NotFound();

            // Broadcast volume change to all connected clients
            await _hubContext.Clients.All.SendAsync("ReceiveVolumeChange", new
            {
                deviceId = id,
                type = "input",
                data = result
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
            _logger.LogDebug("SetDefaultDevice called for {id}", id);
            var device = _mixerService.FindOne(id);
            if (device == null) return NotFound();

            try
            {
                _mixerService.SetDefaultDevice(id);
            }
#pragma warning disable CA1031 // Fronteira HTTP do mixer traduz falhas COM/audio em BadRequest com log
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "SetDefaultDevice falhou para {id}", id);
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
    }
}
