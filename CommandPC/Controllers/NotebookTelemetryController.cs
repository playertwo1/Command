using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    [Route("api/v1/telemetry")]
    public sealed class NotebookTelemetryController : ControllerBase
    {
        private readonly NotebookTelemetryService _telemetry;

        public NotebookTelemetryController(NotebookTelemetryService telemetry)
        {
            _telemetry = telemetry;
        }

        [HttpGet("notebook")]
        public async Task<ActionResult<NotebookTelemetrySnapshot>> GetNotebookTelemetry(CancellationToken cancellationToken)
        {
            var snapshot = await _telemetry.CaptureSnapshotAsync(cancellationToken: cancellationToken);
            return Ok(snapshot);
        }
    }
}
