using System;
using System.Threading.Tasks;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    /// <summary>
    /// Endpoint autenticado para controle de áudio do PC disparado por ligações no Android.
    /// Protegido pela FallbackPolicy padrão (PairedDevice ou ApiKey); chamadas sem auth retornam 401.
    /// Ações mutáveis exigem a política FullControl (PairedDevice FullControl ou ApiKey).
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
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<ActionResult<CallStateEventResult>> PostCallState([FromBody] CallStateEventRequest? request)
        {
            var sourceId = CallerIdentityHelper.GetAuditCallerId(User) ?? "api_key";
            var result = await _policyService.HandleCallStateAsync(request, sourceId).ConfigureAwait(false);
            if (!result.Accepted)
            {
                return BadRequest(result);
            }
            return Ok(result);
        }

        [HttpPost("resume")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<ActionResult<CallStateEventResult>> ResumeNow()
        {
            var sourceId = CallerIdentityHelper.GetCallStateScopeId(User);
            var result = await _policyService.ResumeNowAsync(sourceId).ConfigureAwait(false);
            return Ok(result);
        }

        [HttpPost("dismiss")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<ActionResult<CallStateEventResult>> Dismiss()
        {
            var sourceId = CallerIdentityHelper.GetCallStateScopeId(User);
            var result = await _policyService.DismissAsync(sourceId).ConfigureAwait(false);
            return Ok(result);
        }
    }
}
