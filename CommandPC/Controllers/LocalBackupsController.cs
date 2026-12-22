using System;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;

namespace Command.Controllers
{
    /// <summary>
    /// REST endpoints for local backup catalog, schedule/retention settings,
    /// on-demand local snapshots, dry-run restore preview, snapshot restore, and rollback.
    /// </summary>
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    [Route("api/backup/local")]
    [Route("api/v1/backup/local")]
    public class LocalBackupsController : ControllerBase
    {
        private readonly LocalBackupCatalogService _catalog;
        private readonly StagedRestoreCoordinator _stagedRestore;
        private readonly IHubContext<DeckHub>? _hub;

        public LocalBackupsController(
            LocalBackupCatalogService catalog,
            StagedRestoreCoordinator stagedRestore,
            IHubContext<DeckHub>? hub = null)
        {
            _catalog = catalog ?? throw new ArgumentNullException(nameof(catalog));
            _stagedRestore = stagedRestore ?? throw new ArgumentNullException(nameof(stagedRestore));
            _hub = hub;
        }

        private bool CanEdit =>
            User?.FindFirst("device_id") == null ||
            string.Equals(
                User.FindFirst("device_role")?.Value,
                "FullControl",
                StringComparison.OrdinalIgnoreCase);

        private ObjectResult ViewerForbidden() =>
            StatusCode(
                StatusCodes.Status403Forbidden,
                new { error = L.T("Dispositivos de visualização não podem editar o Deck.") });

        [HttpGet]
        public ActionResult<LocalBackupCatalogResponse> GetCatalog() =>
            Ok(_catalog.GetCatalog());

        [HttpGet("settings")]
        public ActionResult<LocalBackupScheduleSettings> GetSettings() =>
            Ok(_catalog.GetSettings());

        [HttpPut("settings")]
        [HttpPost("settings")]
        public ActionResult<LocalBackupScheduleSettings> UpdateSettings([FromBody] LocalBackupScheduleUpdateRequest request)
        {
            if (!CanEdit) return ViewerForbidden();
            if (request == null) return BadRequest(new { error = L.T("Configurações inválidas.") });

            return Ok(_catalog.UpdateSettings(request));
        }

        [HttpPost("run")]
        public ActionResult<LocalBackupSnapshotMetadata> TriggerBackup([FromBody] LocalBackupRunRequest? request = null)
        {
            if (!CanEdit) return ViewerForbidden();

            try
            {
                var created = _catalog.CreateSnapshot(
                    LocalBackupKind.Manual,
                    note: request?.Note,
                    checkDiskSpace: false);
                if (created == null)
                {
                    return StatusCode(StatusCodes.Status507InsufficientStorage, new { error = L.T("Espaço em disco insuficiente para backup.") });
                }
                return Ok(created);
            }
            catch (InvalidOperationException ex)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpPost("{id}/pin")]
        public ActionResult<LocalBackupSnapshotMetadata> SetPinned(string id, [FromBody] LocalBackupPinRequest request)
        {
            if (!CanEdit) return ViewerForbidden();
            if (request == null) return BadRequest(new { error = L.T("Requisição inválida.") });

            if (!_catalog.TrySetPinned(id, request.IsPinned, out var updated) || updated == null)
            {
                return NotFound(new { error = L.T("Snapshot de backup local não encontrado.") });
            }
            return Ok(updated);
        }

        [HttpDelete("{id}")]
        public IActionResult Delete(string id)
        {
            if (!CanEdit) return ViewerForbidden();

            if (!_catalog.DeleteSnapshot(id))
            {
                return NotFound(new { error = L.T("Snapshot de backup local não encontrado.") });
            }
            return NoContent();
        }

        [HttpGet("{id}/preview")]
        public ActionResult<BackupRestorePreviewDto> PreviewRestore(string id)
        {
            var isLocal = ActionPolicy.IsLocal(HttpContext?.Connection?.RemoteIpAddress);
            var preview = _stagedRestore.PreviewSnapshot(id, isLocalRequest: isLocal);
            if (!preview.Success && string.Equals(preview.ErrorCode, "SNAPSHOT_NOT_FOUND", StringComparison.Ordinal))
            {
                return NotFound(preview);
            }
            return Ok(preview);
        }

        [HttpPost("{id}/restore")]
        public async Task<ActionResult<StagedRestoreResult>> Restore(string id, [FromQuery] bool stripPrivileged = false)
        {
            if (!CanEdit) return ViewerForbidden();

            var isLocal = ActionPolicy.IsLocal(HttpContext?.Connection?.RemoteIpAddress);
            var result = _stagedRestore.RestoreFromSnapshot(
                id,
                isLocalRequest: isLocal,
                stripPrivileged: stripPrivileged,
                createSafetySnapshot: true);

            return await FormatRestoreResponseAsync(result);
        }

        [HttpPost("rollback")]
        public async Task<ActionResult<StagedRestoreResult>> Rollback([FromBody] LocalBackupRollbackRequest? request = null)
        {
            if (!CanEdit) return ViewerForbidden();

            var isLocal = ActionPolicy.IsLocal(HttpContext?.Connection?.RemoteIpAddress);
            var result = _stagedRestore.RollbackToSnapshot(
                request?.SnapshotId,
                isLocalRequest: isLocal,
                stripPrivileged: request?.StripPrivileged ?? false);

            return await FormatRestoreResponseAsync(result);
        }

        private async Task<ActionResult<StagedRestoreResult>> FormatRestoreResponseAsync(StagedRestoreResult result)
        {
            if (!result.Success)
            {
                if (string.Equals(result.ErrorCode, "SNAPSHOT_NOT_FOUND", StringComparison.Ordinal))
                {
                    return NotFound(result);
                }
                if (string.Equals(result.ErrorCode, "PRIVILEGED_ACTIONS_BLOCKED", StringComparison.Ordinal))
                {
                    return StatusCode(StatusCodes.Status403Forbidden, result);
                }
                return StatusCode(StatusCodes.Status500InternalServerError, result);
            }

            if (_hub != null)
            {
                await _hub.Clients.All.SendAsync("ReceiveDeckUpdate", new { profileId = (string?)null });
            }

            return Ok(result);
        }
    }
}
