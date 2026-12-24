using System;
using System.IO;
using System.Threading.Tasks;
using Command.Auth;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/icon-packs")]
    [Authorize]
    public sealed class IconPacksController : ControllerBase
    {
        private readonly IconPackService _packs;

        public IconPacksController(IconPackService packs)
        {
            _packs = packs;
        }

        [HttpGet]
        public IActionResult List() => Ok(new { packs = _packs.ListPacks() });

        [HttpGet("search")]
        public IActionResult Search([FromQuery] string? q = null, [FromQuery] string? packId = null, [FromQuery] int limit = 200)
        {
            return Ok(new { icons = _packs.SearchIcons(q, packId, limit) });
        }

        [HttpGet("{packId}/icons/{iconId}")]
        public IActionResult GetIcon(string packId, string iconId)
        {
            if (!_packs.TryReadIconBase64(packId, iconId, out var base64, out var mimeType))
                return NotFound(new { error = "Ícone não encontrado." });

            return Ok(new
            {
                packId,
                iconId,
                mimeType,
                base64,
            });
        }

        [HttpPost("import")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        [RequestSizeLimit(IconPackService.MaxTotalPackBytes)]
        public async Task<IActionResult> Import(IFormFile? file)
        {
            try
            {
                if (file is not null && file.Length > 0)
                {
                    await using var stream = file.OpenReadStream();
                    var summary = _packs.ImportPack(stream, file.FileName);
                    return Created($"/api/icon-packs/{summary.Id}", summary);
                }

                if (Request.Body is not null && Request.ContentLength is > 0)
                {
                    using var ms = new MemoryStream();
                    await Request.Body.CopyToAsync(ms);
                    ms.Position = 0;
                    var fallbackName = Request.Query["name"].ToString();
                    var summary = _packs.ImportPack(ms, string.IsNullOrWhiteSpace(fallbackName) ? "Icon Pack" : fallbackName);
                    return Created($"/api/icon-packs/{summary.Id}", summary);
                }

                return BadRequest(new { error = "Envie um arquivo .streamDeckIconPack ou .zip." });
            }
            catch (Exception ex) when (ex is ArgumentException or InvalidDataException)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpDelete("{packId}")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Delete(string packId)
        {
            if (!_packs.DeletePack(packId))
                return NotFound(new { error = "Pacote de ícones não encontrado." });
            return NoContent();
        }
    }
}
