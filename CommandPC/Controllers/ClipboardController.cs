using System;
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
    }
}
