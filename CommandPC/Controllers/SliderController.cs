using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/v1/slider")]
    [Authorize]
    public sealed class SliderController : ControllerBase
    {
        private readonly UnifiedSliderService _sliders;

        public SliderController(UnifiedSliderService sliders)
        {
            _sliders = sliders;
        }

        [HttpGet("targets")]
        public async Task<IActionResult> ListTargets(CancellationToken ct)
        {
            var targets = await _sliders.ListTargetsAsync(ct);
            return Ok(new { targets });
        }

        [HttpGet("value")]
        public async Task<IActionResult> GetValue([FromQuery] string? targetId, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(targetId))
                return BadRequest(new { error = "targetId é obrigatório." });

            var result = await _sliders.GetValueAsync(targetId, ct);
            if (result is null)
                return NotFound(new { error = "Alvo de slider não encontrado ou indisponível." });
            return Ok(result);
        }

        [HttpPost("value")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<IActionResult> SetValue([FromBody] SetSliderValueRequest? body, CancellationToken ct)
        {
            if (body is null || string.IsNullOrWhiteSpace(body.TargetId) || !body.Value.HasValue)
                return BadRequest(new { error = "targetId e value são obrigatórios." });

            try
            {
                var updated = await _sliders.SetValueAsync(body.TargetId, body.Value.Value, ct);
                return Ok(updated);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = ex.Message });
            }
            catch (KeyNotFoundException ex)
            {
                return NotFound(new { error = ex.Message });
            }
            catch (InvalidOperationException ex)
            {
                return UnprocessableEntity(new { error = ex.Message });
            }
        }
    }

    public sealed class SetSliderValueRequest
    {
        public string? TargetId { get; set; }
        public double? Value { get; set; }
    }
}
