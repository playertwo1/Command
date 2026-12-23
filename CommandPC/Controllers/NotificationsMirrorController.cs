using System;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    /// <summary>
    /// Endpoint autenticado para espelhamento unidirecional de notificações Android -> Windows.
    /// Protegido pela FallbackPolicy padrão (PairedDevice ou ApiKey); chamadas sem auth retornam 401.
    /// </summary>
    [ApiController]
    [Route("api/v1/notifications")]
    public sealed class NotificationsMirrorController : ControllerBase
    {
        private readonly INotificationMirrorService _mirrorService;

        public NotificationsMirrorController(INotificationMirrorService mirrorService)
        {
            _mirrorService = mirrorService ?? throw new ArgumentNullException(nameof(mirrorService));
        }

        [HttpPost("mirror")]
        public ActionResult<MirroredNotificationResult> Mirror([FromBody] MirroredNotificationRequest? request)
        {
            var sourceId = User?.FindFirst("device_id")?.Value ?? "api_key";
            var result = _mirrorService.Ingest(request, sourceId);

            return result.Status switch
            {
                MirroredNotificationStatus.Invalid => BadRequest(result),
                MirroredNotificationStatus.RateLimited => StatusCode(StatusCodes.Status429TooManyRequests, result),
                _ => Ok(result),
            };
        }

        [HttpPost("dismiss")]
        public ActionResult Dismiss([FromBody] MirroredNotificationDismissRequest? request)
        {
            var sourceId = User?.FindFirst("device_id")?.Value ?? "api_key";
            if (request is null || string.IsNullOrWhiteSpace(request.NotificationKey))
            {
                return BadRequest(new { dismissed = false, reason = "notificationKey is required." });
            }

            var dismissed = _mirrorService.DismissFromPhone(request.NotificationKey, sourceId);
            return Ok(new { dismissed });
        }

        [HttpGet("mirror/status")]
        public ActionResult<NotificationMirrorStateDto> GetStatus()
        {
            return Ok(new NotificationMirrorStateDto(_mirrorService.IsPaused));
        }
    }
}
