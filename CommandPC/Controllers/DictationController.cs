using System;
using Command.Lib.Input;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    public sealed record StartDictationRequest(string PcId, AssistantInputMode Mode);
    public sealed record CommitDictationRequest(string Text, string CurrentFocusToken, bool IsProtectedField = false);

    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    [Route("api/v1/dictation")]
    public sealed class DictationController : ControllerBase
    {
        private readonly DictationSessionService _dictation;
        private readonly IRemoteInputInjector _injector;

        public DictationController(
            DictationSessionService dictation,
            IRemoteInputInjector injector)
        {
            _dictation = dictation;
            _injector = injector;
        }

        [HttpGet("limits")]
        public ActionResult<DictationSessionLimits> GetLimits() => Ok(_dictation.DefaultLimits);

        [HttpGet("models")]
        public IActionResult GetModels()
        {
            return Ok(new
            {
                cloudFallbackAllowed = false,
                models = new[]
                {
                    new { id = "whisper-local-small-pt", engine = "whisper", status = "not_downloaded", localOnly = true, license = "MIT" },
                    new { id = "parakeet-tdt-eval", engine = "parakeet", status = "evaluation_only", localOnly = true, license = "CC-BY-4.0" },
                }
            });
        }

        [HttpPost("session/start")]
        public IActionResult Start([FromBody] StartDictationRequest request)
        {
            if (request is null || string.IsNullOrWhiteSpace(request.PcId))
                return BadRequest(new { error = "INVALID_REQUEST" });

            var role = User.FindFirst("device_role")?.Value ?? "ViewerOnly";
            var isApiKey = User.Identity?.AuthenticationType == "ApiKey";
            if (!isApiKey && string.Equals(role, "ViewerOnly", StringComparison.OrdinalIgnoreCase))
                return StatusCode(403, new { error = CommandErrorCodes.PermissionDenied });

            var deviceId = User.FindFirst("device_id")?.Value ?? "api_key";
            var session = _dictation.StartSession(request.PcId, deviceId, request.Mode);
            return Ok(new
            {
                sessionId = session.SessionId,
                mode = session.Mode,
                limits = session.Limits
            });
        }

        [HttpPost("session/{sessionId}/cancel")]
        public IActionResult Cancel(string sessionId)
        {
            var result = _dictation.CancelSession(sessionId);
            if (!result.Ok) return NotFound(new { error = result.ErrorCode });
            return Ok(new { sessionId, state = result.State });
        }

        [HttpPost("session/{sessionId}/commit")]
        public IActionResult Commit(string sessionId, [FromBody] CommitDictationRequest request)
        {
            if (request is null) return BadRequest(new { error = "INVALID_REQUEST" });

            var result = _dictation.ValidateCommit(
                sessionId,
                request.CurrentFocusToken ?? string.Empty,
                request.Text ?? string.Empty,
                request.IsProtectedField);

            if (!result.Ok)
                return Conflict(new { error = result.ErrorCode, state = result.State });

            // Envia texto literal SEM pressionar Enter
            if (!string.IsNullOrEmpty(result.Text))
            {
                _injector.SendText(result.Text);
            }

            return Ok(new { sessionId, state = result.State, enterSent = false });
        }
    }
}
