using System;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/processes")]
    [Route("api/v1/processes")]
    public class ProcessesController : ControllerBase
    {
        private readonly ITopProcessesService _topProcessesService;
        private readonly IJobHistoryService _jobHistory;

        public ProcessesController(
            ITopProcessesService topProcessesService,
            IJobHistoryService jobHistory)
        {
            _topProcessesService = topProcessesService;
            _jobHistory = jobHistory;
        }

        /// <summary>
        /// Encerra um processo específico por PID mediante confirmação explícita, validação de startTimeUtc e política FullControl.
        /// </summary>
        [HttpPost("{pid:int}/terminate")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<ActionResult<CommandJob>> TerminateProcess(
            int pid,
            [FromBody] TerminateProcessRequest? request,
            CancellationToken cancellationToken)
        {
            if (string.IsNullOrWhiteSpace(request?.RequestId))
            {
                return BadRequest(new
                {
                    error = "O campo requestId é obrigatório.",
                    errorCode = "missing_request_id"
                });
            }

            if (!request.Confirmed)
            {
                return BadRequest(new
                {
                    error = "Confirmação explícita é obrigatória para encerrar um processo.",
                    errorCode = "confirmation_required"
                });
            }

            var mode = string.IsNullOrWhiteSpace(request.Mode)
                ? "graceful"
                : request.Mode.Trim().ToLowerInvariant();
            if (mode != "graceful" && mode != "force")
            {
                return BadRequest(new
                {
                    error = "Modo inválido. Use 'graceful' ou 'force'.",
                    errorCode = "invalid_mode"
                });
            }

            if (_topProcessesService.IsProtectedProcess(pid, null))
            {
                return StatusCode(StatusCodes.Status403Forbidden, new
                {
                    error = "Este processo do sistema ou do host CommandPC é protegido e não pode ser encerrado remotamente.",
                    errorCode = "protected_process"
                });
            }

            var deviceId = !string.IsNullOrWhiteSpace(request.DeviceId)
                ? request.DeviceId
                : CallerIdentityHelper.GetAuditCallerId(User);

            CommandJob job;
            bool isExisting;
            try
            {
                job = _jobHistory.GetOrCreateJob(
                    request.RequestId,
                    "process.terminate",
                    pid.ToString(CultureInfo.InvariantCulture),
                    deviceId,
                    out isExisting);
            }
            catch (InvalidOperationException ex)
            {
                return Conflict(new { error = ex.Message, errorCode = "request_id_conflict" });
            }

            if (isExisting)
            {
                return Ok(job);
            }

            _jobHistory.UpdateJob(job.Id, "running");
            var result = await _topProcessesService
                .TerminateProcessAsync(pid, mode, request.ExpectedStartTimeUtc, cancellationToken)
                .ConfigureAwait(false);

            if (result.Success)
            {
                _jobHistory.UpdateJob(job.Id, "succeeded");
                return Ok(_jobHistory.GetJob(job.Id));
            }

            _jobHistory.UpdateJob(job.Id, "failed", result.ErrorMessage);
            var updatedJob = _jobHistory.GetJob(job.Id);
            var errorPayload = new
            {
                error = result.ErrorMessage,
                errorCode = result.ErrorCode,
                job = updatedJob
            };

            return result.Outcome switch
            {
                ProcessTerminationOutcome.ProtectedProcess => StatusCode(StatusCodes.Status403Forbidden, errorPayload),
                ProcessTerminationOutcome.NotFound => NotFound(errorPayload),
                ProcessTerminationOutcome.PidReused => Conflict(errorPayload),
                ProcessTerminationOutcome.GracefulTimeout => StatusCode(StatusCodes.Status408RequestTimeout, errorPayload),
                ProcessTerminationOutcome.AccessDenied => UnprocessableEntity(errorPayload),
                ProcessTerminationOutcome.InvalidRequest => BadRequest(errorPayload),
                _ => UnprocessableEntity(errorPayload)
            };
        }
    }
}
