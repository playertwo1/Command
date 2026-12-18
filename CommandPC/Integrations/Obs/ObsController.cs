using System.Threading.Tasks;
using Command.Services;
using Command.Lib;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [Route("api/[controller]")]
    [ApiController]
    public class ObsController : ControllerBase
    {
        private readonly ObsService _obs;

        public ObsController(ObsService obs)
        {
            _obs = obs;
        }

        public class ObsConfigDto
        {
            public string? Host { get; set; }
            public int? Port { get; set; }
            public string? Password { get; set; }
        }

        [HttpPost("config")]
        public IActionResult Config([FromBody] ObsConfigDto? dto)
        {
            var cfg = _obs.LoadConfig();
            if (!string.IsNullOrWhiteSpace(dto?.Host)) cfg.Host = dto!.Host!;
            if (dto?.Port is int p && p > 0) cfg.Port = p;
            cfg.Password = dto?.Password; // pode ser vazio/null (OBS sem senha)
            _obs.SaveConfig(cfg);
            return Ok();
        }

        [HttpPost("connect")]
        public async Task<IActionResult> Connect()
        {
            try { await _obs.ConnectAsync(); return Ok(_obs.GetStatePayload()); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao OBS traduz falhas WebSocket em 502
            catch (System.Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        [HttpGet("state")]
        public IActionResult State() => Ok(_obs.GetStatePayload());

        [HttpGet("scenes")]
        public async Task<IActionResult> Scenes()
        {
            try { return Ok(await _obs.GetScenesAsync()); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao OBS traduz falhas WebSocket em 502
            catch (System.Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        [HttpGet("sources")]
        public async Task<IActionResult> Sources()
        {
            try { return Ok(await _obs.GetSourcesAsync()); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao OBS traduz falhas WebSocket em 502
            catch (System.Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        [HttpGet("scene-items")]
        public async Task<IActionResult> SceneItems([FromQuery] string scene)
        {
            try { return Ok(await _obs.GetSceneItemsAsync(scene)); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao OBS traduz falhas WebSocket em 502
            catch (System.Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        [HttpGet("filters")]
        public async Task<IActionResult> Filters([FromQuery] string source)
        {
            try { return Ok(await _obs.GetFiltersAsync(source)); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao OBS traduz falhas WebSocket em 502
            catch (System.Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }

        [HttpGet("audio-inputs")]
        public async Task<IActionResult> AudioInputs()
        {
            try { return Ok(await _obs.GetAudioInputsAsync()); }
#pragma warning disable CA1031 // Fronteira HTTP da integracao OBS traduz falhas WebSocket em 502
            catch (System.Exception ex) { return StatusCode(502, new { error = L.T(ex.Message) }); }
#pragma warning restore CA1031
        }
    }
}
