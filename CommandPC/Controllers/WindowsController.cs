using Command.Auth;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/windows")]
    [Route("api/v1/windows")]
    [Authorize]
    public sealed class WindowsController : ControllerBase
    {
        private readonly IWindowManagementService _windows;

        public WindowsController(IWindowManagementService windows)
        {
            _windows = windows;
        }

        [HttpGet]
        public IActionResult List() => Ok(new { windows = _windows.ListWindows() });

        [HttpPost("{handle:long}/focus")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Focus(long handle)
        {
            if (handle <= 0) return BadRequest(new { error = "Identificador de janela inválido." });
            if (!_windows.FocusWindow(handle))
                return NotFound(new { error = "Janela não encontrada ou indisponível." });
            return Ok(new { success = true, handle });
        }

        [HttpPost("{handle:long}/minimize")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Minimize(long handle)
        {
            if (handle <= 0) return BadRequest(new { error = "Identificador de janela inválido." });
            if (!_windows.MinimizeWindow(handle))
                return NotFound(new { error = "Janela não encontrada ou indisponível." });
            return Ok(new { success = true, handle });
        }

        [HttpPost("{handle:long}/maximize")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Maximize(long handle)
        {
            if (handle <= 0) return BadRequest(new { error = "Identificador de janela inválido." });
            if (!_windows.MaximizeWindow(handle))
                return NotFound(new { error = "Janela não encontrada ou indisponível." });
            return Ok(new { success = true, handle });
        }

        [HttpPost("{handle:long}/close")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Close(
            long handle,
            [FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] CloseWindowRequest? body = null,
            [FromQuery] bool? confirm = null)
        {
            if (handle <= 0) return BadRequest(new { error = "Identificador de janela inválido." });
            var confirmed = body?.Confirm == true || body?.Confirmed == true || confirm == true;
            if (!confirmed)
            {
                return BadRequest(new
                {
                    errorCode = "CONFIRMATION_REQUIRED",
                    error = "Fechar uma janela requer confirmação explícita (confirm=true).",
                });
            }

            if (!_windows.CloseWindow(handle))
                return NotFound(new { error = "Janela não encontrada ou indisponível." });
            return Ok(new { success = true, handle });
        }
    }

    public sealed class CloseWindowRequest
    {
        public bool Confirm { get; set; }
        public bool Confirmed { get; set; }
    }
}
