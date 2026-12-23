using System;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    public sealed record AssistantPlanRequest(
        string RequestId,
        string PcId,
        AssistantInputMode Mode,
        string Text,
        DateTimeOffset? ExpiresAtUtc = null,
        IReadOnlyList<string>? AuthorizedApps = null,
        string? SessionGeneration = null);

    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    [Route("api/v1/assistant")]
    public sealed class AssistantController : ControllerBase
    {
        private readonly LocalTaskIntentParser _parser;
        private readonly OperationIdempotencyStore _idempotency;

        public AssistantController(
            LocalTaskIntentParser parser,
            OperationIdempotencyStore idempotency)
        {
            _parser = parser;
            _idempotency = idempotency;
        }

        [HttpGet("catalog")]
        public IActionResult GetCatalog()
        {
            return Ok(new
            {
                catalogVersion = LocalTaskIntentParser.CatalogVersion,
                localOnly = true,
                requiresAi = false,
                actions = new[]
                {
                    new { id = "sensors.battery.read", risk = "read", requiresConfirmation = false },
                    new { id = "sensors.thermal.read", risk = "read", requiresConfirmation = false },
                    new { id = "audio.volume.set", risk = "low", requiresConfirmation = false },
                    new { id = "audio.mute", risk = "low", requiresConfirmation = false },
                    new { id = "apps.open_authorized", risk = "low", requiresConfirmation = false },
                    new { id = "power.display_off", risk = "low", requiresConfirmation = false },
                    new { id = "power.lock", risk = "medium", requiresConfirmation = true },
                    new { id = "power.sleep", risk = "high", requiresConfirmation = true },
                    new { id = "power.shutdown", risk = "critical", requiresConfirmation = true },
                }
            });
        }

        [HttpPost("plan")]
        public ActionResult<AssistantPlanResult> Plan([FromBody] AssistantPlanRequest request)
        {
            if (!DeviceAuthorizationGuard.HasFullControl(User))
            {
                return StatusCode(403, new { error = CommandErrorCodes.PermissionDenied });
            }

            if (request is null || string.IsNullOrWhiteSpace(request.RequestId) || string.IsNullOrWhiteSpace(request.PcId))
            {
                return BadRequest(new { error = "INVALID_REQUEST" });
            }

            var deviceId = DeviceAuthorizationGuard.ResolveDeviceId(User);
            if (string.IsNullOrWhiteSpace(deviceId))
            {
                return StatusCode(403, new { error = CommandErrorCodes.PermissionDenied });
            }
            var now = DateTimeOffset.UtcNow;
            var payloadHash = Convert.ToHexString(SHA256.HashData(
                Encoding.UTF8.GetBytes($"{request.PcId}|{request.Mode}|{request.Text}")));
            var envelope = new OperationEnvelope(
                request.RequestId,
                request.PcId,
                deviceId,
                payloadHash,
                now,
                request.ExpiresAtUtc ?? now.AddMinutes(2));

            var decision = _idempotency.Evaluate(envelope);
            if (decision.Kind == IdempotencyDecisionKind.Conflict)
                return Conflict(new { error = CommandErrorCodes.IdempotencyConflict });
            if (decision.Kind == IdempotencyDecisionKind.Expired)
                return BadRequest(new { error = CommandErrorCodes.OperationExpired });
            if (decision.Kind == IdempotencyDecisionKind.Replay && decision.ExistingRecord is not null)
                return Ok(new AssistantPlanResult(decision.ExistingRecord.State, decision.ExistingRecord.ErrorCode, null));

            var result = _parser.Parse(
                request.PcId,
                request.Mode,
                request.Text,
                request.AuthorizedApps,
                request.SessionGeneration);

            // Não persiste o texto do usuário: apenas categoria, estado e código saneado
            _idempotency.RecordOutcome(
                envelope,
                category: "assistant.plan",
                state: result.State,
                errorCode: result.ErrorCode,
                summaryCode: result.Proposal?.Steps.Count > 0 ? result.Proposal.Steps[0].ActionId : "NO_ACTION");

            if (result.ErrorCode == CommandErrorCodes.DictationCommandBlocked)
                return BadRequest(result);

            return Ok(result);
        }
    }
}
