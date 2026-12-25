using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Services.Sliders;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [Route("api/v1/slider")]
    [ApiController]
    public sealed class SliderController : ControllerBase
    {
        private readonly SliderService _sliders;

        public SliderController(SliderService sliders)
        {
            _sliders = sliders;
        }

        [HttpGet("targets")]
        public async Task<IActionResult> GetTargets(CancellationToken ct)
        {
            var targets = await _sliders.GetTargetsAsync(ct).ConfigureAwait(false);
            return Ok(targets);
        }

        [HttpGet("value")]
        public async Task<IActionResult> GetValue(
            [FromQuery] string? target,
            [FromQuery] string? entityId,
            CancellationToken ct)
        {
            try
            {
                var value = await _sliders.GetValueAsync(target ?? string.Empty, entityId ?? string.Empty, ct).ConfigureAwait(false);
                return Ok(value);
            }
            catch (SliderTargetInvalidException ex)
            {
                return BadRequest(new { error = ex.Code, message = ex.Message });
            }
            catch (SliderTargetUnavailableException ex)
            {
                return StatusCode(503, new { error = ex.Code, message = ex.Message, available = false });
            }
        }

        [HttpPut("value")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<IActionResult> SetValue(
            [FromBody] SliderWriteRequest? request,
            CancellationToken ct)
        {
            if (request == null)
            {
                return BadRequest(new { error = "invalid_request", message = "Request body is required." });
            }

            try
            {
                var value = await _sliders.SetValueAsync(request.Target, request.EntityId, request.Value, ct).ConfigureAwait(false);
                return Ok(value);
            }
            catch (SliderTargetInvalidException ex)
            {
                return BadRequest(new { error = ex.Code, message = ex.Message });
            }
            catch (SliderTargetUnavailableException ex)
            {
                return StatusCode(503, new { error = ex.Code, message = ex.Message, available = false });
            }
        }
    }
}
