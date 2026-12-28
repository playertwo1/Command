using System;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [Route("api/v1/remote-keyboard")]
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public sealed class RemoteKeyboardController : ControllerBase
    {
        private readonly IRemoteKeyboardService _service;

        public RemoteKeyboardController(IRemoteKeyboardService service)
        {
            _service = service;
        }

        private bool IsFullControl =>
            User.Identity?.AuthenticationType == "ApiKey" ||
            string.Equals(User.FindFirst("device_role")?.Value, "FullControl", StringComparison.OrdinalIgnoreCase);

        [HttpGet("status")]
        public ActionResult<RemoteKeyboardStatusDto> GetStatus()
        {
            return Ok(_service.GetStatus());
        }

        [HttpGet("ws")]
        public async Task<IActionResult> ConnectWebSocket(CancellationToken cancellationToken)
        {
            if (!IsFullControl)
                return StatusCode(StatusCodes.Status403Forbidden, new { error = "Permissão FullControl necessária." });

            if (!HttpContext.WebSockets.IsWebSocketRequest)
                return BadRequest(new { error = "WebSocket upgrade required." });

            var deviceId = User.FindFirst("device_id")?.Value
                ?? Request.Headers["X-Device-Id"].ToString();

            using var socket = await HttpContext.WebSockets.AcceptWebSocketAsync().ConfigureAwait(false);
            await _service.HandleWebSocketAsync(socket, deviceId, cancellationToken).ConfigureAwait(false);
            return new EmptyResult();
        }

        [HttpPost("send")]
        public async Task<ActionResult<RemoteKeyboardSendResultDto>> Send(
            [FromBody] RemoteKeyboardSendRequest? request,
            CancellationToken cancellationToken)
        {
            if (!IsFullControl && !ActionPolicy.IsLocal(HttpContext))
                return StatusCode(StatusCodes.Status403Forbidden, new { error = "Permissão FullControl necessária." });

            if (request == null)
                return BadRequest(new { error = "Requisição inválida." });

            var result = await _service.SendEventAsync(
                new RemoteKeyboardEvent(
                    Type: request.Type,
                    Text: request.Text,
                    Key: request.Key,
                    Shift: request.Shift,
                    Ctrl: request.Ctrl,
                    Alt: request.Alt,
                    TimestampUtc: DateTimeOffset.UtcNow),
                cancellationToken).ConfigureAwait(false);

            if (!result.Delivered && result.Error is "invalid_event_type" or "empty_text" or "text_too_long" or "unsupported_key")
                return BadRequest(result);

            return Ok(result);
        }
    }
}
