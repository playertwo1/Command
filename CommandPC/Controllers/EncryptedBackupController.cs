using System;
using System.Threading.Tasks;
using Command.Auth;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;

namespace Command.Controllers
{
    [Authorize(Policy = AuthPolicies.FullControl)]
    [ApiController]
    [Route("api/backup/encrypted")]
    [Route("api/v1/backup/encrypted")]
    public class EncryptedBackupController : ControllerBase
    {
        private readonly IEncryptedBackupService _backupService;
        private readonly IHubContext<DeckHub>? _hub;

        public EncryptedBackupController(
            IEncryptedBackupService backupService,
            IHubContext<DeckHub>? hub = null)
        {
            _backupService = backupService ?? throw new ArgumentNullException(nameof(backupService));
            _hub = hub;
        }

        [HttpPost("export")]
        public ActionResult<EncryptedBackupEnvelopeDto> Export([FromBody] EncryptedBackupExportRequest request)
        {
            if (request == null || string.IsNullOrWhiteSpace(request.Passphrase))
            {
                return BadRequest("Passphrase is required.");
            }

            try
            {
                var envelope = _backupService.ExportEncrypted(request.Passphrase);
                return Ok(envelope);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(ex.Message);
            }
        }

        [HttpPost("preview")]
        [RequestSizeLimit(BackupService.MaxSize)]
        public ActionResult<BackupRestorePreviewDto> Preview([FromBody] EncryptedBackupRestoreRequest request)
        {
            if (request == null || request.Envelope == null)
            {
                return BadRequest("Payload and Envelope are required.");
            }

            var isLocal = ActionPolicy.IsLocal(HttpContext?.Connection?.RemoteIpAddress);
            var preview = _backupService.PreviewRestoreEncrypted(
                request.Envelope,
                request.Passphrase,
                isLocalRequest: isLocal);
            return Ok(preview);
        }

        [HttpPost("restore")]
        [RequestSizeLimit(BackupService.MaxSize)]
        public async Task<ActionResult<EncryptedBackupRestoreResponse>> Restore([FromBody] EncryptedBackupRestoreRequest request)
        {
            if (request == null || request.Envelope == null)
            {
                return BadRequest("Payload and Envelope are required.");
            }

            var isLocal = ActionPolicy.IsLocal(HttpContext?.Connection?.RemoteIpAddress);
            var result = _backupService.RestoreEncrypted(
                request.Envelope,
                request.Passphrase,
                isLocalRequest: isLocal,
                stripPrivileged: request.StripPrivileged);

            if (!result.Success && string.Equals(result.ErrorCode, "PRIVILEGED_ACTIONS_BLOCKED", StringComparison.Ordinal))
            {
                return StatusCode(StatusCodes.Status403Forbidden, result);
            }

            if (result.Success && result.RestoredProfilesCount > 0 && _hub != null)
            {
                await _hub.Clients.All.SendAsync("ReceiveDeckUpdate", new { profileId = (string?)null });
            }

            return Ok(result);
        }
    }
}
