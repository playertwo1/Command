using System;
using System.Threading.Tasks;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/v1/display")]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public sealed class DisplayController : ControllerBase
    {
        private readonly IDisplayControlService _displayService;

        public DisplayController(IDisplayControlService displayService)
        {
            _displayService = displayService;
        }

        [HttpGet("state")]
        public ActionResult<DisplayStateDto> GetState()
        {
            var canModify = HasFullControl();
            return Ok(_displayService.GetState(canModify));
        }

        [HttpPut("brightness")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<ActionResult<DisplayControlResultDto>> SetBrightness([FromBody] SetDisplayBrightnessRequest? request)
        {
            var callerId = CallerIdentityHelper.GetAuditCallerId(User);
            var result = await _displayService.SetBrightnessAsync(request, callerId).ConfigureAwait(false);
            if (!result.Success)
            {
                return BadRequest(result);
            }

            return Ok(result);
        }

        [HttpPost("mode")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<ActionResult<DisplayControlResultDto>> SetMode([FromBody] SetDisplayModeRequest? request)
        {
            var callerId = CallerIdentityHelper.GetAuditCallerId(User);
            var result = await _displayService.SetDisplayModeAsync(request, callerId).ConfigureAwait(false);
            if (!result.Success)
            {
                return BadRequest(result);
            }

            return Ok(result);
        }

        [HttpPut("contrast")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<ActionResult<DisplayControlResultDto>> SetContrast([FromBody] SetDisplayContrastRequest? request)
        {
            var callerId = CallerIdentityHelper.GetAuditCallerId(User);
            var result = await _displayService.SetContrastAsync(request, callerId).ConfigureAwait(false);
            if (!result.Success)
            {
                return BadRequest(result);
            }

            return Ok(result);
        }

        [HttpPut("input")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<ActionResult<DisplayControlResultDto>> SetInputSource([FromBody] SetDisplayInputSourceRequest? request)
        {
            var callerId = CallerIdentityHelper.GetAuditCallerId(User);
            var result = await _displayService.SetInputSourceAsync(request, callerId).ConfigureAwait(false);
            if (!result.Success)
            {
                return BadRequest(result);
            }

            return Ok(result);
        }

        private bool HasFullControl()
        {
            if (User?.Identity?.IsAuthenticated != true)
            {
                return false;
            }

            if (string.Equals(User.Identity.AuthenticationType, "ApiKey", StringComparison.Ordinal))
            {
                return true;
            }

            var role = User.FindFirst("device_role")?.Value;
            return string.Equals(role, "FullControl", StringComparison.OrdinalIgnoreCase);
        }
    }
}
