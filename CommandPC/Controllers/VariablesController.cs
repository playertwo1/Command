using System;
using System.Collections.Generic;
using System.Linq;
using Command.Actions;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    /// <summary>CRUD de variáveis personalizadas tipadas do deck.</summary>
    [Route("api/[controller]")]
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public class VariablesController : ControllerBase
    {
        private readonly VariableService _variables;

        public VariablesController(VariableService variables) => _variables = variables;

        [HttpGet]
        public ActionResult<IReadOnlyList<UserVariable>> List() =>
            Ok(_variables.GetAll());

        [HttpGet("options")]
        public ActionResult<List<FieldOption>> Options()
        {
            var options = _variables.GetAll()
                .Select(v => new FieldOption(v.Name, $"{v.Name} ({v.Type})"))
                .ToList();
            return Ok(options);
        }

        [HttpGet("{name}")]
        public ActionResult<UserVariable> Get(string name) =>
            _variables.TryGet(name, out var variable) ? Ok(variable) : NotFound();

        [HttpPost]
        public ActionResult<UserVariable> Create([FromBody] UpsertVariableRequest request)
        {
            if (request == null) return BadRequest(new { error = "Payload obrigatório." });
            try
            {
                var saved = _variables.Upsert(
                    request.Name ?? string.Empty,
                    request.Type,
                    request.Value,
                    request.InitialValue);
                return Ok(saved);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpPut("{name}")]
        public ActionResult<UserVariable> Put(string name, [FromBody] UpsertVariableRequest request)
        {
            if (request == null) return BadRequest(new { error = "Payload obrigatório." });
            try
            {
                var saved = _variables.Upsert(
                    name,
                    request.Type,
                    request.Value,
                    request.InitialValue);
                return Ok(saved);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { error = ex.Message });
            }
        }

        [HttpDelete("{name}")]
        public IActionResult Delete(string name) =>
            _variables.Delete(name) ? NoContent() : NotFound();
    }
}
