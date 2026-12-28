using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Controllers
{
    [Route("api/icon-packs")]
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public sealed class IconPacksController : ControllerBase
    {
        private readonly IconPackService _iconPacks;
        private readonly IHubContext<DeckHub> _hubContext;
        private readonly ILogger<IconPacksController> _logger;

        public IconPacksController(
            IconPackService iconPacks,
            IHubContext<DeckHub> hubContext,
            ILogger<IconPacksController> logger)
        {
            _iconPacks = iconPacks;
            _hubContext = hubContext;
            _logger = logger;
        }

        private bool CanEdit =>
            User.FindFirst("device_id") == null ||
            string.Equals(User.FindFirst("device_role")?.Value, "FullControl",
                StringComparison.OrdinalIgnoreCase);

        private ObjectResult ViewerForbidden() =>
            StatusCode(StatusCodes.Status403Forbidden,
                new { error = L.T("Dispositivos de visualização não podem gerenciar pacotes de ícones.") });

        [HttpGet]
        public ActionResult<IReadOnlyList<IconPackSummaryDto>> ListPacks() =>
            Ok(_iconPacks.ListPacks());

        [HttpGet("search")]
        public ActionResult<IconPackSearchResponse> SearchIcons(
            [FromQuery] string? q = null,
            [FromQuery] string? packId = null) =>
            Ok(_iconPacks.SearchIcons(q, packId));

        [HttpGet("{packId}")]
        public ActionResult<IconPackDetailDto> GetPack(string packId)
        {
            var pack = _iconPacks.GetPack(packId);
            if (pack == null)
                return NotFound(new { error = L.T("Pacote de ícones não encontrado.") });
            return Ok(pack);
        }

        [HttpGet("{packId}/icons/{iconId}")]
        public async Task<IActionResult> GetIconAsset(string packId, string iconId, CancellationToken ct)
        {
            var asset = await _iconPacks.ReadIconAssetAsync(packId, iconId, ct);
            if (asset == null)
                return NotFound(new { error = L.T("Ícone não encontrado.") });

            Response.Headers.CacheControl = "private, max-age=3600";
            return File(asset.Value.Bytes, asset.Value.ContentType);
        }

        [HttpPost("import")]
        [RequestSizeLimit(IconPackService.MaxArchiveBytes + 1024 * 1024)]
        public async Task<ActionResult<IconPackDetailDto>> ImportPack(
            [FromQuery] string? name = null,
            [FromQuery] string? fileName = null)
        {
            if (!CanEdit) return ViewerForbidden();

            Stream? archiveStream = null;
            string? resolvedFileName = fileName;
            string? resolvedName = name;
            var ownsStream = false;

            try
            {
                if (Request.HasFormContentType)
                {
                    var form = await Request.ReadFormAsync();
                    var file = form.Files.GetFile("file") ?? form.Files.FirstOrDefault();
                    if (file == null || file.Length == 0)
                        return BadRequest(new { error = L.T("Nenhum arquivo enviado.") });

                    archiveStream = file.OpenReadStream();
                    ownsStream = true;
                    resolvedFileName ??= file.FileName;
                    if (string.IsNullOrWhiteSpace(resolvedName) && form.TryGetValue("name", out var formName))
                        resolvedName = formName.ToString();
                }
                else
                {
                    archiveStream = Request.Body;
                }

                var imported = _iconPacks.ImportZipArchive(archiveStream, resolvedFileName, resolvedName);
                _logger.LogInformation("Pacote de ícones importado: {PackId} ({Count} ícones)", imported.Id, imported.IconCount);
                await _hubContext.Clients.All.SendAsync(DeckHub.IconPacksUpdateEvent, new
                {
                    action = "imported",
                    packId = imported.Id,
                });
                return Ok(imported);
            }
            catch (InvalidDataException ex)
            {
                return BadRequest(new { error = L.T(ex.Message) });
            }
            finally
            {
                if (ownsStream && archiveStream != null)
                    await archiveStream.DisposeAsync();
            }
        }

        [HttpPost("personal/icons")]
        [RequestSizeLimit(IconPackService.MaxSvgOrGifIconBytes + 256 * 1024)]
        public async Task<ActionResult<IconPackIconDto>> UploadPersonalIcon(
            [FromQuery] string? fileName = null,
            [FromQuery] string? name = null,
            [FromQuery] string? tags = null)
        {
            if (!CanEdit) return ViewerForbidden();

            Stream? imageStream = null;
            string? resolvedFileName = fileName;
            string? resolvedName = name;
            string? resolvedTags = tags;
            var ownsStream = false;

            try
            {
                if (Request.HasFormContentType)
                {
                    var form = await Request.ReadFormAsync();
                    var file = form.Files.GetFile("file") ?? form.Files.FirstOrDefault();
                    if (file == null || file.Length == 0)
                        return BadRequest(new { error = L.T("Nenhum arquivo enviado.") });

                    imageStream = file.OpenReadStream();
                    ownsStream = true;
                    resolvedFileName ??= file.FileName;
                    if (string.IsNullOrWhiteSpace(resolvedName) && form.TryGetValue("name", out var formName))
                        resolvedName = formName.ToString();
                    if (string.IsNullOrWhiteSpace(resolvedTags) && form.TryGetValue("tags", out var formTags))
                        resolvedTags = formTags.ToString();
                }
                else
                {
                    imageStream = Request.Body;
                }

                var tagList = string.IsNullOrWhiteSpace(resolvedTags)
                    ? Array.Empty<string>()
                    : resolvedTags.Split(',', StringSplitOptions.RemoveEmptyEntries);

                var added = _iconPacks.AddPersonalIcon(imageStream, resolvedFileName, resolvedName, tagList);
                await _hubContext.Clients.All.SendAsync(DeckHub.IconPacksUpdateEvent, new
                {
                    action = "icon_added",
                    packId = added.PackId,
                    iconId = added.IconId,
                });
                return Ok(added);
            }
            catch (InvalidDataException ex)
            {
                return BadRequest(new { error = L.T(ex.Message) });
            }
            finally
            {
                if (ownsStream && imageStream != null)
                    await imageStream.DisposeAsync();
            }
        }

        [HttpDelete("{packId}")]
        public async Task<IActionResult> DeletePack(string packId)
        {
            if (!CanEdit) return ViewerForbidden();

            if (!_iconPacks.DeletePack(packId))
                return NotFound(new { error = L.T("Pacote de ícones não encontrado.") });

            _logger.LogInformation("Pacote de ícones removido: {PackId}", packId);
            await _hubContext.Clients.All.SendAsync(DeckHub.IconPacksUpdateEvent, new
            {
                action = "deleted",
                packId,
            });
            return NoContent();
        }

        [HttpDelete("{packId}/icons/{iconId}")]
        public async Task<IActionResult> DeleteIcon(string packId, string iconId)
        {
            if (!CanEdit) return ViewerForbidden();

            if (!_iconPacks.DeleteIcon(packId, iconId))
                return NotFound(new { error = L.T("Ícone não encontrado.") });

            await _hubContext.Clients.All.SendAsync(DeckHub.IconPacksUpdateEvent, new
            {
                action = "icon_deleted",
                packId,
                iconId,
            });
            return NoContent();
        }
    }
}
