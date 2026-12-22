using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/power")]
    [Route("api/v1/power")]
    [Route("api/system")]
    public class PowerController : ControllerBase
    {
        private readonly IPowerControlService _powerService;

        public PowerController(IPowerControlService powerService)
        {
            _powerService = powerService;
        }

        /// <summary>
        /// Obtém informações de rede do host para disparo de pacotes mágicos Wake-on-LAN (MAC address, IP e porta).
        /// </summary>
        [HttpGet("wake-info")]
        public ActionResult<NetworkWakeInfoDto> GetWakeInfo()
        {
            return Ok(_powerService.GetWakeInfo());
        }

        /// <summary>
        /// Executa uma ação de energia ou bloqueio de sessão com confirmação explícita obrigatória.
        /// </summary>
        [HttpPost("action")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult<PowerActionResultDto> ExecuteAction([FromBody] PowerActionRequest request)
        {
            var callerId = CallerIdentityHelper.GetAuditCallerId(User);
            var result = _powerService.ExecutePowerAction(request, callerId);
            if (!result.Success)
            {
                return BadRequest(result);
            }
            return Ok(result);
        }

        /// <summary>
        /// Atalho para bloqueio imediato da estação de trabalho (LockWorkStation).
        /// </summary>
        [HttpPost("lock")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult<PowerActionResultDto> Lock(
            [FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] PowerActionRequest? body = null,
            [FromQuery] bool? confirmed = null,
            [FromQuery] string? requestId = null)
        {
            var request = new PowerActionRequest
            {
                Action = "lock",
                Confirmed = body?.Confirmed ?? confirmed ?? false,
                RequestId = body?.RequestId ?? requestId
            };
            return ExecuteAction(request);
        }

        /// <summary>
        /// Atalho para suspensão de energia do computador (Sleep / SetSuspendState).
        /// </summary>
        [HttpPost("sleep")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult<PowerActionResultDto> Sleep(
            [FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] PowerActionRequest? body = null,
            [FromQuery] bool? confirmed = null,
            [FromQuery] string? requestId = null)
        {
            var request = new PowerActionRequest
            {
                Action = "sleep",
                Confirmed = body?.Confirmed ?? confirmed ?? false,
                RequestId = body?.RequestId ?? requestId
            };
            return ExecuteAction(request);
        }

        /// <summary>
        /// Atalho para desligar o PC (ExitWindowsEx). Exige confirmed=true.
        /// </summary>
        [HttpPost("shutdown")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult<PowerActionResultDto> Shutdown(
            [FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] PowerActionRequest? body = null,
            [FromQuery] bool? confirmed = null,
            [FromQuery] string? requestId = null)
        {
            var request = new PowerActionRequest
            {
                Action = "shutdown",
                Confirmed = body?.Confirmed ?? confirmed ?? false,
                RequestId = body?.RequestId ?? requestId
            };
            return ExecuteAction(request);
        }

        /// <summary>
        /// Atalho para reiniciar o PC (ExitWindowsEx). Exige confirmed=true.
        /// </summary>
        [HttpPost("restart")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult<PowerActionResultDto> Restart(
            [FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] PowerActionRequest? body = null,
            [FromQuery] bool? confirmed = null,
            [FromQuery] string? requestId = null)
        {
            var request = new PowerActionRequest
            {
                Action = "restart",
                Confirmed = body?.Confirmed ?? confirmed ?? false,
                RequestId = body?.RequestId ?? requestId
            };
            return ExecuteAction(request);
        }

        /// <summary>
        /// Atalho para desligar as telas da sessão interativa sem bloquear ou suspender o PC. Exige confirmed=true.
        /// </summary>
        [HttpPost("display-off")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult<PowerActionResultDto> DisplayOff(
            [FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] PowerActionRequest? body = null,
            [FromQuery] bool? confirmed = null,
            [FromQuery] string? requestId = null)
        {
            var request = new PowerActionRequest
            {
                Action = "display_off",
                Confirmed = body?.Confirmed ?? confirmed ?? false,
                RequestId = body?.RequestId ?? requestId
            };
            return ExecuteAction(request);
        }

        /// <summary>
        /// Consulta somente leitura da compatibilidade e estado atual da política ao fechar a tampa.
        /// </summary>
        [HttpGet("lid-policy")]
        public ActionResult<LidPowerPolicyStatusDto> GetLidPolicy()
        {
            return Ok(_powerService.GetLidPolicyStatus());
        }

        /// <summary>
        /// Altera ou restaura a política de fechamento da tampa somente na tomada (AC). Exige confirmed=true.
        /// </summary>
        [HttpPost("lid-policy")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult<LidPowerPolicyStatusDto> SetLidPolicy([FromBody] LidPowerPolicyUpdateRequest request)
        {
            var callerId = CallerIdentityHelper.GetAuditCallerId(User);
            var result = _powerService.SetLidPolicy(request, callerId);
            if (!string.IsNullOrEmpty(result.ErrorCode))
            {
                return BadRequest(result);
            }
            return Ok(result);
        }
    }
}
