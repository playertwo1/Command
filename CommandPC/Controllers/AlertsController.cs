using System.Collections.Generic;
using System.Text;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    [Route("api/v1/alerts")]
    public sealed class AlertsController : ControllerBase
    {
        private readonly AlertLifecycleService _alerts;

        public AlertsController(AlertLifecycleService alerts)
        {
            _alerts = alerts;
        }

        [HttpGet]
        public ActionResult<IReadOnlyList<AlertEntry>> List([FromQuery] AlertLifecycleState? state = null) =>
            Ok(_alerts.List(state));

        [HttpPost("{id}/ack")]
        public IActionResult Acknowledge(string id) =>
            _alerts.Acknowledge(id) ? NoContent() : NotFound();

        [HttpPost("{id}/resolve")]
        public IActionResult Resolve(string id) =>
            _alerts.Resolve(id) ? NoContent() : NotFound();

        [HttpGet("export.csv")]
        public FileContentResult ExportCsv() =>
            File(Encoding.UTF8.GetBytes(_alerts.ExportCsv()), "text/csv; charset=utf-8", "command-alerts.csv");
    }
}
