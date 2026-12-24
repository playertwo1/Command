using System;
using System.Collections.Generic;
using Command.Auth;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/display")]
    [Route("api/v1/display")]
    [Authorize]
    public sealed class DisplayController : ControllerBase
    {
        private static readonly HashSet<string> AllowedProjectionModes =
            new(StringComparer.OrdinalIgnoreCase) { "internal", "clone", "extend", "external" };

        private readonly IDisplayControlAdapter _display;

        public DisplayController(IDisplayControlAdapter display)
        {
            _display = display;
        }

        [HttpGet("capabilities")]
        public ActionResult<DisplayCapabilitiesDto> GetCapabilities()
        {
            return Ok(_display.GetCapabilities());
        }

        [HttpPost("brightness")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult SetBrightness([FromBody] SetDisplayBrightnessRequest? body)
        {
            if (body is null || string.IsNullOrWhiteSpace(body.MonitorId))
                return BadRequest(new { errorCode = "INVALID_MONITOR_ID", error = "monitorId é obrigatório." });

            if (!body.Brightness.HasValue || body.Brightness.Value < 0 || body.Brightness.Value > 100)
                return BadRequest(new { errorCode = "BRIGHTNESS_OUT_OF_RANGE", error = "brightness deve estar entre 0 e 100." });

            var ok = _display.SetBrightness(body.MonitorId.Trim(), body.Brightness.Value);
            if (!ok)
                return UnprocessableEntity(new { errorCode = "DISPLAY_BRIGHTNESS_FAILED", error = "Monitor não suportado ou indisponível." });

            return Ok(new { success = true, monitorId = body.MonitorId.Trim(), brightness = body.Brightness.Value });
        }

        [HttpPost("projection")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult SetProjection([FromBody] SetDisplayProjectionRequest? body)
        {
            if (body is null || string.IsNullOrWhiteSpace(body.Mode))
                return BadRequest(new { errorCode = "INVALID_PROJECTION_MODE", error = "mode é obrigatório." });

            var mode = body.Mode.Trim().ToLowerInvariant();
            if (!AllowedProjectionModes.Contains(mode))
            {
                return BadRequest(new
                {
                    errorCode = "INVALID_PROJECTION_MODE",
                    error = "mode inválido. Use internal, clone, extend ou external.",
                });
            }

            var ok = _display.SetProjectionMode(mode);
            if (!ok)
                return UnprocessableEntity(new { errorCode = "DISPLAY_PROJECTION_FAILED", error = "Não foi possível alterar o modo de projeção." });

            return Ok(new { success = true, mode });
        }
    }

    public sealed class SetDisplayBrightnessRequest
    {
        public string? MonitorId { get; set; }
        public int? Brightness { get; set; }
    }

    public sealed class SetDisplayProjectionRequest
    {
        public string? Mode { get; set; }
    }
}
