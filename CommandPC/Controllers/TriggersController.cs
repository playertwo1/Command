using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/triggers")]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public class TriggersController : ControllerBase
    {
        private readonly TriggerService _triggers;

        public TriggersController(TriggerService triggers)
        {
            _triggers = triggers;
        }

        private bool CanEdit =>
            User?.FindFirst("device_id") == null ||
            string.Equals(
                User.FindFirst("device_role")?.Value,
                "FullControl",
                StringComparison.OrdinalIgnoreCase);

        private ObjectResult ViewerForbidden() =>
            StatusCode(403, new { error = L.T("Dispositivos de visualização não podem editar o Deck.") });

        [HttpGet]
        public ActionResult<IReadOnlyList<DeckTrigger>> GetTriggers()
        {
            return Ok(_triggers.GetAll());
        }

        [HttpPost]
        public ActionResult<DeckTrigger> SaveTrigger([FromBody] DeckTrigger? trigger)
        {
            if (!CanEdit) return ViewerForbidden();
            if (trigger == null) return BadRequest(new { error = L.T("Gatilho inválido.") });

            try
            {
                var saved = _triggers.Save(trigger);
                return Ok(saved);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpDelete("{id}")]
        public ActionResult DeleteTrigger(string id)
        {
            if (!CanEdit) return ViewerForbidden();
            if (string.IsNullOrWhiteSpace(id)) return BadRequest(new { error = L.T("ID de gatilho inválido.") });

            if (!_triggers.Delete(id))
            {
                return NotFound(new { error = L.T("Gatilho não encontrado.") });
            }

            return NoContent();
        }

        [HttpPost("{id}/test")]
        public async Task<ActionResult<TriggerExecutionResult>> TestTrigger(string id, CancellationToken ct)
        {
            if (!CanEdit) return ViewerForbidden();
            if (string.IsNullOrWhiteSpace(id)) return BadRequest(new { error = L.T("ID de gatilho inválido.") });

            var result = await _triggers.TestAsync(id, ct);
            if (result == null)
            {
                return NotFound(new
                {
                    errorCode = "TRIGGER_NOT_FOUND",
                    error = L.T("Gatilho não encontrado.")
                });
            }

            if (result.Success)
            {
                return Ok(result);
            }

            var statusCode = result.ErrorCode switch
            {
                "BUTTON_NOT_FOUND" => 404,
                "CONFIRMATION_REQUIRED" => 409,
                "NO_ACTION_CONFIGURED" or ActionExecutionResult.UnknownActionCode or ActionExecutionResult.InvalidParametersCode => 400,
                _ => 500
            };

            return StatusCode(statusCode, new
            {
                executed = result.Executed,
                success = result.Success,
                status = result.Status,
                errorCode = result.ErrorCode ?? ActionExecutionResult.ExecutionFailedCode,
                error = result.ErrorMessage ?? L.T("Não foi possível executar a ação.")
            });
        }
    }
}
