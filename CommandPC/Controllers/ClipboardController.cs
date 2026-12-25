using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [Authorize(Policy = AuthPolicies.FullControl, AuthenticationSchemes = "PairedDevice,ApiKey")]
    [ApiController]
    [Route("api/v1/clipboard")]
    public class ClipboardController : ControllerBase
    {
        private readonly IClipboardService _clipboardService;

        public ClipboardController(IClipboardService clipboardService)
        {
            _clipboardService = clipboardService ?? throw new ArgumentNullException(nameof(clipboardService));
        }

        [HttpGet]
        public async Task<IActionResult> Get()
        {
            var cancellationToken = HttpContext?.RequestAborted ?? CancellationToken.None;
            var result = await _clipboardService.ReadTextAsync(cancellationToken).ConfigureAwait(false);
            if (result.TooLarge)
            {
                return StatusCode(413, new
                {
                    error = "CLIPBOARD_TEXT_TOO_LARGE",
                    maxBytes = ClipboardLimits.MaxUtf8Bytes,
                    byteLength = result.ByteLength
                });
            }

            if (!result.HasText || string.IsNullOrEmpty(result.Text))
            {
                return Ok(new ClipboardReadResponse(false, null, 0));
            }

            return Ok(new ClipboardReadResponse(true, result.Text, result.ByteLength));
        }

        [HttpPost]
        public async Task<IActionResult> Post([FromBody] ClipboardWriteRequest? request)
        {
            if (request == null || string.IsNullOrEmpty(request.Text))
            {
                return BadRequest(new { error = "MISSING_TEXT" });
            }

            var byteLength = Encoding.UTF8.GetByteCount(request.Text);
            if (byteLength > ClipboardLimits.MaxUtf8Bytes)
            {
                return StatusCode(413, new
                {
                    error = "CLIPBOARD_TEXT_TOO_LARGE",
                    maxBytes = ClipboardLimits.MaxUtf8Bytes,
                    byteLength
                });
            }

            Uri? validatedUrl = null;
            if (request.OpenUrl)
            {
                if (!_clipboardService.TryValidateWebUrl(request.Text, out validatedUrl) || validatedUrl == null)
                {
                    return BadRequest(new { error = "UNSUPPORTED_URL_SCHEME" });
                }
            }

            var cancellationToken = HttpContext?.RequestAborted ?? CancellationToken.None;
            var writtenBytes = await _clipboardService.WriteTextAsync(request.Text, cancellationToken).ConfigureAwait(false);
            if (validatedUrl != null)
            {
                _clipboardService.OpenUrl(validatedUrl);
            }

            return Ok(new ClipboardWriteResponse(true, writtenBytes, validatedUrl != null));
        }

        [HttpGet("image")]
        public async Task<IActionResult> GetImage()
        {
            var cancellationToken = HttpContext?.RequestAborted ?? CancellationToken.None;
            var result = await _clipboardService.ReadImageAsync(cancellationToken).ConfigureAwait(false);
            if (result.TooLarge)
            {
                return StatusCode(413, new
                {
                    error = "CLIPBOARD_IMAGE_TOO_LARGE",
                    maxBytes = ClipboardLimits.MaxImageBytes,
                    byteLength = result.ByteLength
                });
            }

            if (!result.HasImage || result.ImageBytes is null || result.ImageBytes.Length == 0)
            {
                return NotFound(new { error = "CLIPBOARD_NO_IMAGE" });
            }

            if (Response is not null)
            {
                if (result.Width > 0)
                {
                    Response.Headers["X-Clipboard-Width"] = result.Width.ToString();
                }

                if (result.Height > 0)
                {
                    Response.Headers["X-Clipboard-Height"] = result.Height.ToString();
                }

                if (!string.IsNullOrWhiteSpace(result.ContentHash))
                {
                    Response.Headers["X-Clipboard-Hash"] = result.ContentHash;
                }
            }

            return File(result.ImageBytes, result.MimeType ?? "image/png");
        }

        [HttpPost("image")]
        public async Task<IActionResult> PostImage()
        {
            var mimeType = WindowsClipboardService.NormalizeAllowedImageMimeType(Request?.ContentType);
            if (mimeType is null)
            {
                return StatusCode(415, new
                {
                    error = "UNSUPPORTED_IMAGE_MIME_TYPE",
                    allowedMimeTypes = ClipboardLimits.AllowedImageMimeTypes
                });
            }

            if (Request?.ContentLength is long contentLength && contentLength > ClipboardLimits.MaxImageBytes)
            {
                return StatusCode(413, new
                {
                    error = "CLIPBOARD_IMAGE_TOO_LARGE",
                    maxBytes = ClipboardLimits.MaxImageBytes,
                    byteLength = contentLength
                });
            }

            var cancellationToken = HttpContext?.RequestAborted ?? CancellationToken.None;
            if (Request?.Body is null)
            {
                return BadRequest(new { error = "MISSING_IMAGE" });
            }

            using var buffer = new MemoryStream();
            var chunk = new byte[81920];
            var totalRead = 0;
            while (true)
            {
                var read = await Request.Body.ReadAsync(chunk, cancellationToken).ConfigureAwait(false);
                if (read == 0)
                {
                    break;
                }

                totalRead += read;
                if (totalRead > ClipboardLimits.MaxImageBytes)
                {
                    return StatusCode(413, new
                    {
                        error = "CLIPBOARD_IMAGE_TOO_LARGE",
                        maxBytes = ClipboardLimits.MaxImageBytes,
                        byteLength = totalRead
                    });
                }

                buffer.Write(chunk, 0, read);
            }

            if (totalRead == 0)
            {
                return BadRequest(new { error = "MISSING_IMAGE" });
            }

            try
            {
                var writeResult = await _clipboardService
                    .WriteImageAsync(buffer.ToArray(), mimeType, cancellationToken)
                    .ConfigureAwait(false);

                return Ok(new ClipboardImageWriteResponse(
                    true,
                    writeResult.EntryId,
                    writeResult.MimeType,
                    writeResult.Width,
                    writeResult.Height,
                    writeResult.ByteLength,
                    writeResult.ContentHash));
            }
            catch (ClipboardPayloadTooLargeException ex)
            {
                return StatusCode(413, new
                {
                    error = "CLIPBOARD_IMAGE_TOO_LARGE",
                    maxBytes = ex.MaxBytes,
                    byteLength = ex.ByteLength
                });
            }
            catch (ArgumentException)
            {
                return BadRequest(new { error = "INVALID_IMAGE" });
            }
        }

        [HttpGet("history")]
        public IActionResult GetHistory()
        {
            return Ok(_clipboardService.GetHistory());
        }

        [HttpGet("history/{id}/image")]
        public IActionResult GetHistoryImage(string id, [FromQuery] int? maxDimension = null)
        {
            var result = _clipboardService.GetHistoryImage(id, maxDimension);
            if (!result.Found || result.ImageBytes is null || result.ImageBytes.Length == 0)
            {
                return NotFound(new { error = "HISTORY_IMAGE_NOT_FOUND" });
            }

            if (Response is not null && !string.IsNullOrWhiteSpace(result.ContentHash))
            {
                Response.Headers["X-Clipboard-Hash"] = result.ContentHash;
            }

            return File(result.ImageBytes, result.MimeType ?? "image/png");
        }

        [HttpPost("history/{id}/restore")]
        public async Task<IActionResult> RestoreHistoryEntry(string id)
        {
            var cancellationToken = HttpContext?.RequestAborted ?? CancellationToken.None;
            var result = await _clipboardService.RestoreHistoryEntryAsync(id, cancellationToken).ConfigureAwait(false);
            if (!result.Found || string.IsNullOrWhiteSpace(result.Id) || string.IsNullOrWhiteSpace(result.Kind))
            {
                return NotFound(new { error = "HISTORY_ENTRY_NOT_FOUND" });
            }

            return Ok(new ClipboardHistoryRestoreResponse(true, result.Id, result.Kind, result.ByteLength));
        }

        [HttpDelete("history")]
        public IActionResult ClearHistory()
        {
            var cleared = _clipboardService.ClearHistory();
            return Ok(new { cleared });
        }
    }
}
