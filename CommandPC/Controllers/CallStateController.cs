using System;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    /// <summary>
    /// Endpoint autenticado para controle de áudio do PC disparado por ligações no Android.
    /// Protegido pela FallbackPolicy padrão (PairedDevice ou ApiKey); chamadas sem auth retornam 401.
    /// </summary>
    [ApiController]
    [Route("api/v1/call-state")]
    public sealed class CallStateController : ControllerBase
    {
        private readonly ICallAudioPolicyService _policyService;

        public CallStateController(ICallAudioPolicyService policyService)
        {
            _policyService = policyService ?? throw new ArgumentNullException(nameof(policyService));
        }

        [HttpGet]
        public ActionResult<CallAudioPolicyStateDto> GetState()
        {
            return Ok(_policyService.GetState());
        }

        [HttpPost]
        public async Task<ActionResult<CallStateEventResult>> PostCallState([FromBody] CallStateEventRequest? request)
        {
            var sourceId = User?.FindFirst("device_id")?.Value ?? "api_key";
            var result = await _policyService.HandleCallStateAsync(request, sourceId).ConfigureAwait(false);
            if (!result.Accepted)
            {
                return BadRequest(result);
            }
            return Ok(result);
        }

        [HttpPost("resume")]
        public async Task<ActionResult<CallStateEventResult>> ResumeNow()
        {
            var result = await _policyService.ResumeNowAsync().ConfigureAwait(false);
            return Ok(result);
        }

        [HttpPost("dismiss")]
        public async Task<ActionResult<CallStateEventResult>> Dismiss()
        {
            var result = await _policyService.DismissAsync().ConfigureAwait(false);
            return Ok(result);
        }
    }
}
