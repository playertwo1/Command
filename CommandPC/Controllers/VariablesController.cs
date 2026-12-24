using System;
using System.Linq;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/variables")]
    [Authorize]
    public sealed class VariablesController : ControllerBase
    {
        private readonly VariableService _variables;

        public VariablesController(VariableService variables)
        {
            _variables = variables;
        }

        [HttpGet]
        public IActionResult List()
        {
            return Ok(new
            {
                variables = _variables.GetAll(),
                values = _variables.GetStatePayload(),
            });
        }

        [HttpGet("options")]
        public IActionResult Options()
        {
            var options = _variables.GetAll()
                .Select(v => new { value = v.Name, label = $"{v.Name} ({v.Type} = {v.Value})" })
                .ToList();
            return Ok(options);
        }

        [HttpGet("{name}")]
        public IActionResult GetByName(string name)
        {
            if (!_variables.TryGet(name, out var variable))
                return NotFound(new { error = "Variável não encontrada." });
            return Ok(variable);
        }

        [HttpPost]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Create([FromBody] UpsertVariableRequest? body)
        {
            if (body is null || string.IsNullOrWhiteSpace(body.Name))
                return BadRequest(new { error = "Corpo da requisição obrigatório." });

            try
            {
                var updated = _variables.Set(body.Name, body.Type, body.Value, body.InitialValue);
                return Ok(updated);
            }
            catch (Exception ex) when (ex is ArgumentException or InvalidOperationException)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpPut("{name}")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Set(string name, [FromBody] SetVariableRequest? body)
        {
            if (body is null)
                return BadRequest(new { error = "Corpo da requisição obrigatório." });

            try
            {
                var updated = _variables.Set(name, body.Type, body.Value, body.InitialValue);
                return Ok(updated);
            }
            catch (Exception ex) when (ex is ArgumentException or InvalidOperationException)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpPost("{name}/increment")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Increment(string name, [FromBody] IncrementVariableRequest? body)
        {
            try
            {
                var updated = _variables.Increment(name, body?.Delta ?? 1);
                return Ok(updated);
            }
            catch (Exception ex) when (ex is ArgumentException or InvalidOperationException)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpPost("{name}/toggle")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Toggle(string name)
        {
            try
            {
                var updated = _variables.Toggle(name);
                return Ok(updated);
            }
            catch (Exception ex) when (ex is ArgumentException or InvalidOperationException)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpDelete("{name}")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult Delete(string name)
        {
            if (!_variables.Delete(name))
                return NotFound(new { error = "Variável não encontrada." });
            return NoContent();
        }
    }

    public sealed class SetVariableRequest
    {
        public string Type { get; set; } = VariableService.TypeString;
        public string Value { get; set; } = string.Empty;
        public string? InitialValue { get; set; }
    }

    public sealed class IncrementVariableRequest
    {
        public double Delta { get; set; } = 1;
    }
}
