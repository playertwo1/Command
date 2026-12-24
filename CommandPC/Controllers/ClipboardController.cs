using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;

namespace Command.Controllers
{
    public sealed record ClipboardImageWriteRequest(string? PngBase64);

    [Authorize(Policy = AuthPolicies.FullControl, AuthenticationSchemes = "PairedDevice,ApiKey")]
    [ApiController]
    [Route("api/v1/clipboard")]
    public class ClipboardController : ControllerBase
    {
        private readonly IClipboardService _clipboardService;
        private readonly ClipboardHistoryService? _history;
        private readonly IHubContext<DeckHub>? _hubContext;

        public ClipboardController(
            IClipboardService clipboardService,
            ClipboardHistoryService? history = null,
            IHubContext<DeckHub>? hubContext = null)
        {
            _clipboardService = clipboardService ?? throw new ArgumentNullException(nameof(clipboardService));
            _history = history;
            _hubContext = hubContext;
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

            _history?.RecordText(result.Text);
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
            _history?.RecordText(request.Text);
            if (validatedUrl != null)
            {
                _clipboardService.OpenUrl(validatedUrl);
            }

            return Ok(new ClipboardWriteResponse(true, writtenBytes, validatedUrl != null));
        }

        [HttpGet("history")]
        public IActionResult GetHistory()
        {
            var entries = _history?.GetEntries() ?? Array.Empty<ClipboardHistoryMetadata>();
            return Ok(new { items = entries, maxEntries = ClipboardHistoryService.MaxEntries });
        }

        [HttpDelete("history")]
        public IActionResult ClearHistory()
        {
            _history?.Clear();
            return NoContent();
        }

        [HttpPost("history/{id}/restore")]
        public async Task<IActionResult> RestoreHistory(string id)
        {
            if (_history == null || !_history.TryGetEntry(id, out var entry) || entry == null)
            {
                return NotFound(new { error = "HISTORY_ITEM_NOT_FOUND" });
            }

            var ct = HttpContext?.RequestAborted ?? CancellationToken.None;
            if (entry.Kind == "text" && !string.IsNullOrEmpty(entry.Text))
            {
                await _clipboardService.WriteTextAsync(entry.Text, ct).ConfigureAwait(false);
                return Ok(new { restored = true, kind = "text", id = entry.Id });
            }

            if (entry.Kind == "image" && entry.PngBytes != null)
            {
                TryWritePngToWindowsClipboard(entry.PngBytes);
                return Ok(new { restored = true, kind = "image", id = entry.Id });
            }

            return BadRequest(new { error = "UNSUPPORTED_HISTORY_ITEM" });
        }

        [HttpGet("image")]
        public IActionResult GetImage()
        {
            var png = TryReadPngFromWindowsClipboard();
            ClipboardHistoryEntry? entry = null;
            if (png != null && ClipboardHistoryService.IsValidPng(png))
            {
                entry = _history?.RecordImage(png);
            }
            else
            {
                entry = _history?.GetLatestImage();
                png = entry?.PngBytes;
            }

            if (png == null || png.Length == 0)
            {
                return NoContent();
            }

            if (entry != null)
            {
                Response.Headers["X-Clipboard-Hash"] = entry.ContentHash;
            }

            return File(png, "image/png");
        }

        [HttpPost("image")]
        [RequestSizeLimit(ClipboardHistoryService.MaxImageBytes + 2 * 1024 * 1024)]
        public async Task<IActionResult> PostImage()
        {
            byte[]? pngBytes = null;
            var contentType = Request.ContentType ?? string.Empty;
            if (contentType.Contains("image/png", StringComparison.OrdinalIgnoreCase))
            {
                using var ms = new MemoryStream();
                await Request.Body.CopyToAsync(ms, HttpContext?.RequestAborted ?? CancellationToken.None).ConfigureAwait(false);
                pngBytes = ms.ToArray();
            }
            else
            {
                var req = await System.Text.Json.JsonSerializer.DeserializeAsync<ClipboardImageWriteRequest>(
                    Request.Body,
                    new System.Text.Json.JsonSerializerOptions { PropertyNameCaseInsensitive = true },
                    HttpContext?.RequestAborted ?? CancellationToken.None).ConfigureAwait(false);
                if (!string.IsNullOrWhiteSpace(req?.PngBase64))
                {
                    try
                    {
                        pngBytes = Convert.FromBase64String(req.PngBase64.Trim());
                    }
                    catch (FormatException)
                    {
                        return BadRequest(new { error = "INVALID_BASE64" });
                    }
                }
            }

            if (pngBytes == null || pngBytes.Length == 0)
            {
                return BadRequest(new { error = "MISSING_IMAGE" });
            }

            if (pngBytes.Length > ClipboardHistoryService.MaxImageBytes)
            {
                return StatusCode(413, new
                {
                    error = "CLIPBOARD_IMAGE_TOO_LARGE",
                    maxBytes = ClipboardHistoryService.MaxImageBytes,
                    byteLength = pngBytes.Length
                });
            }

            if (!ClipboardHistoryService.IsValidPng(pngBytes))
            {
                return BadRequest(new { error = "INVALID_PNG" });
            }

            TryWritePngToWindowsClipboard(pngBytes);
            var entry = _history?.RecordImage(pngBytes);
            if (entry != null && _hubContext != null)
            {
                await _hubContext.Clients.All.SendAsync(
                    "ReceiveClipboardImageUpdate",
                    ClipboardHistoryService.BuildSignalRNotification(entry),
                    HttpContext?.RequestAborted ?? CancellationToken.None).ConfigureAwait(false);
            }

            return Ok(new
            {
                ok = true,
                id = entry?.Id,
                contentHash = entry?.ContentHash,
                byteLength = pngBytes.Length,
                width = entry?.Width,
                height = entry?.Height,
            });
        }

        private static byte[]? TryReadPngFromWindowsClipboard()
        {
            if (!OperatingSystem.IsWindows()) return null;
            byte[]? result = null;
            var thread = new Thread(() =>
            {
                try
                {
                    if (!System.Windows.Forms.Clipboard.ContainsImage()) return;
                    using var img = System.Windows.Forms.Clipboard.GetImage();
                    if (img == null) return;
                    using var ms = new MemoryStream();
                    img.Save(ms, System.Drawing.Imaging.ImageFormat.Png);
                    if (ms.Length <= ClipboardHistoryService.MaxImageBytes)
                    {
                        result = ms.ToArray();
                    }
                }
#pragma warning disable CA1031 // Best-effort WinForms STA clipboard image read.
                catch (Exception)
                {
                }
#pragma warning restore CA1031
            });
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            thread.Join(TimeSpan.FromSeconds(3));
            return result;
        }

        private static void TryWritePngToWindowsClipboard(byte[] pngBytes)
        {
            if (!OperatingSystem.IsWindows()) return;
            var thread = new Thread(() =>
            {
                try
                {
                    using var ms = new MemoryStream(pngBytes);
                    using var img = System.Drawing.Image.FromStream(ms);
                    System.Windows.Forms.Clipboard.SetImage(img);
                }
#pragma warning disable CA1031 // Best-effort WinForms STA clipboard image write.
                catch (Exception)
                {
                }
#pragma warning restore CA1031
            });
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            thread.Join(TimeSpan.FromSeconds(3));
        }
    }
}
