using System;
using Command.Auth;
using Command.Lib.Input;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    public sealed record StartDictationRequest(string PcId, AssistantInputMode Mode);
    public sealed record AppendDictationChunkRequest(
        string PcId,
        int SequenceNumber,
        string? AudioBase64,
        bool IsFinal = false,
        int? ByteLength = null);
    public sealed record ReviewDictationRequest(string FocusToken);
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
            if (!DeviceAuthorizationGuard.HasFullControl(User))
                return ForbiddenPermissionDenied();

            var deviceId = DeviceAuthorizationGuard.ResolveDeviceId(User);
            if (string.IsNullOrWhiteSpace(deviceId))
                return ForbiddenPermissionDenied();

            if (request is null || string.IsNullOrWhiteSpace(request.PcId))
                return BadRequest(new { error = "INVALID_REQUEST" });

            var session = _dictation.StartSession(request.PcId, deviceId, request.Mode);
            return Ok(new
            {
                sessionId = session.SessionId,
                mode = session.Mode,
                limits = session.Limits
            });
        }

        [HttpPost("session/{sessionId}/chunks")]
        public IActionResult AppendChunk(string sessionId, [FromBody] AppendDictationChunkRequest request)
        {
            if (!DeviceAuthorizationGuard.HasFullControl(User))
                return ForbiddenPermissionDenied();

            if (request is null ||
                string.IsNullOrWhiteSpace(request.PcId) ||
                request.SequenceNumber < 0 ||
                request.AudioBase64 is null)
            {
                return BadRequest(new { error = "INVALID_REQUEST" });
            }

            var session = _dictation.GetSession(sessionId);
            if (session is null)
                return NotFound(new { error = "SESSION_NOT_FOUND" });

            if (!DeviceAuthorizationGuard.IsSessionOwner(User, session.DeviceId))
                return ForbiddenPermissionDenied();

            var maxBase64Length = ((session.Limits.MaxTotalBytes + 2) / 3) * 4 + 4;
            if (request.AudioBase64.Length > maxBase64Length)
                return StatusCode(413, new { error = "AUDIO_LIMIT_EXCEEDED", state = session.State });

            byte[] payload;
            try
            {
                payload = request.AudioBase64.Length == 0
                    ? Array.Empty<byte>()
                    : Convert.FromBase64String(request.AudioBase64);
            }
            catch (FormatException)
            {
                return BadRequest(new { error = "INVALID_AUDIO_ENCODING" });
            }

            var byteLength = request.ByteLength ?? payload.Length;
            var header = new DictationAudioChunkHeader(
                sessionId,
                request.PcId,
                request.SequenceNumber,
                byteLength,
                request.IsFinal);

            var result = _dictation.AppendChunk(header, payload);
            if (!result.Ok)
            {
                if (result.ErrorCode == "SESSION_NOT_FOUND")
                    return NotFound(new { error = result.ErrorCode, state = result.State });
                if (result.ErrorCode == "AUDIO_LIMIT_EXCEEDED")
                    return StatusCode(413, new { error = result.ErrorCode, state = result.State });
                return Conflict(new { error = result.ErrorCode, state = result.State });
            }

            return Ok(new
            {
                sessionId,
                state = result.State,
                sequenceNumber = request.SequenceNumber,
                isFinal = request.IsFinal
            });
        }

        [HttpPost("session/{sessionId}/review")]
        public IActionResult Review(string sessionId, [FromBody] ReviewDictationRequest request)
        {
            if (!DeviceAuthorizationGuard.HasFullControl(User))
                return ForbiddenPermissionDenied();

            if (request is null || string.IsNullOrWhiteSpace(request.FocusToken))
                return BadRequest(new { error = "INVALID_REQUEST" });

            var session = _dictation.GetSession(sessionId);
            if (session is null)
                return NotFound(new { error = "SESSION_NOT_FOUND" });

            if (!DeviceAuthorizationGuard.IsSessionOwner(User, session.DeviceId))
                return ForbiddenPermissionDenied();

            var result = _dictation.SetReviewFocusToken(sessionId, request.FocusToken);
            if (!result.Ok)
            {
                if (result.ErrorCode == "SESSION_NOT_FOUND")
                    return NotFound(new { error = result.ErrorCode, state = result.State });
                return Conflict(new { error = result.ErrorCode, state = result.State });
            }

            return Ok(new
            {
                sessionId,
                state = result.State,
                focusTokenRegistered = true
            });
        }

        [HttpPost("session/{sessionId}/cancel")]
        public IActionResult Cancel(string sessionId)
        {
            if (!DeviceAuthorizationGuard.HasFullControl(User))
                return ForbiddenPermissionDenied();

            var session = _dictation.GetSession(sessionId);
            if (session is null)
                return NotFound(new { error = "SESSION_NOT_FOUND" });

            if (!DeviceAuthorizationGuard.IsSessionOwner(User, session.DeviceId))
                return ForbiddenPermissionDenied();

            var result = _dictation.CancelSession(sessionId);
            if (!result.Ok) return NotFound(new { error = result.ErrorCode });
            return Ok(new { sessionId, state = result.State });
        }

        [HttpPost("session/{sessionId}/commit")]
        public IActionResult Commit(string sessionId, [FromBody] CommitDictationRequest request)
        {
            if (!DeviceAuthorizationGuard.HasFullControl(User))
                return ForbiddenPermissionDenied();

            if (request is null) return BadRequest(new { error = "INVALID_REQUEST" });

            var session = _dictation.GetSession(sessionId);
            if (session is null)
                return NotFound(new { error = "SESSION_NOT_FOUND" });

            if (!DeviceAuthorizationGuard.IsSessionOwner(User, session.DeviceId))
                return ForbiddenPermissionDenied();

            var result = _dictation.ValidateCommit(
                sessionId,
                request.CurrentFocusToken ?? string.Empty,
                request.Text ?? string.Empty,
                request.IsProtectedField);

            if (!result.Ok)
            {
                if (result.ErrorCode == "SESSION_NOT_FOUND")
                    return NotFound(new { error = result.ErrorCode, state = result.State });
                return Conflict(new { error = result.ErrorCode, state = result.State });
            }

            // Envia texto literal SEM pressionar Enter
            if (!string.IsNullOrEmpty(result.Text))
            {
                _injector.SendText(result.Text);
            }

            return Ok(new { sessionId, state = result.State, enterSent = false });
        }

        private ObjectResult ForbiddenPermissionDenied() =>
            StatusCode(403, new { error = CommandErrorCodes.PermissionDenied });
    }
}
