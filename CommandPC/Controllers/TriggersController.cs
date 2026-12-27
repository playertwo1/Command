using System;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/triggers")]
    [Authorize]
    public sealed class TriggersController : ControllerBase
    {
        private readonly TriggerService _triggers;

        public TriggersController(TriggerService triggers)
        {
            _triggers = triggers;
        }

        [HttpGet]
        public IActionResult List() => Ok(new { triggers = _triggers.List() });

        [HttpPost]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Create([FromBody] DeckTrigger? body)
        {
            if (body is null)
                return BadRequest(new { error = "Corpo da requisição obrigatório." });

            try
            {
                var created = _triggers.Upsert(body with { Id = string.Empty });
                return Created($"/api/triggers/{created.Id}", created);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpPut("{id}")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Update(string id, [FromBody] DeckTrigger? body)
        {
            if (body is null)
                return BadRequest(new { error = "Corpo da requisição obrigatório." });

            try
            {
                var updated = _triggers.Upsert(body with { Id = id });
                return Ok(updated);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpPatch("{id}/enabled")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult SetEnabled(string id, [FromBody] SetTriggerEnabledRequest? body)
        {
            if (body is null)
                return BadRequest(new { error = "Corpo da requisição obrigatório." });

            try
            {
                var updated = _triggers.SetEnabled(id, body.Enabled);
                if (updated is null)
                    return NotFound(new { error = "Gatilho não encontrado." });
                return Ok(updated);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpPost("{id}/test")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public async Task<IActionResult> Test(string id, CancellationToken ct)
        {
            var result = await _triggers.TestFireAsync(id, ct);
            if (result.Code == "TRIGGER_NOT_FOUND")
                return NotFound(result);
            if (!result.Success)
                return UnprocessableEntity(result);
            return Ok(result);
        }

        [HttpDelete("{id}")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Delete(string id)
        {
            if (!_triggers.Delete(id))
                return NotFound(new { error = "Gatilho não encontrado." });
            return NoContent();
        }
    }

    public sealed class SetTriggerEnabledRequest
    {
        public bool Enabled { get; set; }
    }
}
