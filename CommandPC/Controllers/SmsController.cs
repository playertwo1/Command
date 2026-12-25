using System;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/v1/sms")]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey", Policy = AuthPolicies.FullControl)]
    public sealed class SmsController : ControllerBase
    {
        private readonly ISmsBridgeService _sms;

        public SmsController(ISmsBridgeService sms)
        {
            _sms = sms;
        }

        [HttpGet("status")]
        public ActionResult<SmsBridgeStatusDto> GetStatus() => Ok(_sms.GetStatus());

        [HttpGet("threads")]
        public async Task<IActionResult> ListThreads([FromQuery] int limit = 30, CancellationToken ct = default)
        {
            try
            {
                var threads = await _sms.ListThreadsAsync(limit, ct);
                return Ok(new { threads });
            }
            catch (SmsBridgeOfflineException ex)
            {
                return StatusCode(503, new { code = "SMS_BRIDGE_OFFLINE", error = ex.Message });
            }
            catch (OperationCanceledException)
            {
                return StatusCode(504, new { code = "SMS_BRIDGE_TIMEOUT", error = "O celular não respondeu a tempo." });
            }
            catch (InvalidOperationException ex)
            {
                return BadRequest(new { code = "SMS_BRIDGE_ERROR", error = ex.Message });
            }
        }

        [HttpGet("threads/{threadId}/messages")]
        public async Task<IActionResult> GetMessages(string threadId, [FromQuery] int limit = 50, CancellationToken ct = default)
        {
            try
            {
                var messages = await _sms.GetMessagesAsync(threadId, limit, ct);
                return Ok(new { messages });
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { code = "INVALID_ARGUMENT", error = ex.Message });
            }
            catch (SmsBridgeOfflineException ex)
            {
                return StatusCode(503, new { code = "SMS_BRIDGE_OFFLINE", error = ex.Message });
            }
            catch (OperationCanceledException)
            {
                return StatusCode(504, new { code = "SMS_BRIDGE_TIMEOUT", error = "O celular não respondeu a tempo." });
            }
            catch (InvalidOperationException ex)
            {
                return BadRequest(new { code = "SMS_BRIDGE_ERROR", error = ex.Message });
            }
        }

        [HttpPost("send")]
        public async Task<IActionResult> Send([FromBody] SendSmsRequest? body, CancellationToken ct = default)
        {
            if (body is null)
                return BadRequest(new { code = "INVALID_BODY", error = "Corpo da requisição obrigatório." });

            try
            {
                var result = await _sms.SendSmsAsync(body.Address ?? string.Empty, body.Body ?? string.Empty, ct);
                return Ok(result);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { code = "INVALID_ARGUMENT", error = ex.Message });
            }
            catch (SmsBridgeRateLimitException ex)
            {
                return StatusCode(429, new { code = "SMS_RATE_LIMITED", error = ex.Message });
            }
            catch (SmsBridgeOfflineException ex)
            {
                return StatusCode(503, new { code = "SMS_BRIDGE_OFFLINE", error = ex.Message });
            }
            catch (OperationCanceledException)
            {
                return StatusCode(504, new { code = "SMS_BRIDGE_TIMEOUT", error = "O celular não respondeu a tempo." });
            }
            catch (InvalidOperationException ex)
            {
                return BadRequest(new { code = "SMS_BRIDGE_ERROR", error = ex.Message });
            }
        }
    }

    public sealed class SendSmsRequest
    {
        public string? Address { get; set; }
        public string? Body { get; set; }
    }
}
