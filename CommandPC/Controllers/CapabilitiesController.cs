using System.Reflection;
using Command.Auth;
using Command.Models;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    /// <summary>
    /// Publica capacidades por PC, versão e permissão efetiva do dispositivo autenticado (U1.4).
    /// Schema/capacidade anunciada não substitui checagem de autorização em cada rota.
    /// </summary>
    [Route("api/v1/capabilities")]
    [ApiController]
    [Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]
    public sealed class CapabilitiesController : ControllerBase
    {
        public const string ProtocolVersion = "1.0.0";
        private const int DefaultTtlSeconds = 60;

        [HttpGet]
        public ActionResult<CapabilitiesManifest> Get()
        {
            var isApiKey = User.Identity?.AuthenticationType == "ApiKey";
            var role = isApiKey
                ? "ApiKey"
                : User.FindFirst("device_role")?.Value ?? "ViewerOnly";
            var isFullControl = isApiKey || string.Equals(role, "FullControl", StringComparison.OrdinalIgnoreCase);

            var version = Assembly.GetExecutingAssembly()
                .GetCustomAttribute<AssemblyInformationalVersionAttribute>()
                ?.InformationalVersion ?? Assembly.GetExecutingAssembly().GetName().Version?.ToString() ?? "0.0.0";

            var hostId = Environment.MachineName;

            var capabilities = new Dictionary<string, CapabilityEntry>(StringComparer.Ordinal)
            {
                ["screen.view"] = new("screen.view", true, true, "1.16.0", "ViewerOnly"),
                ["input.control"] = new(
                    "input.control",
                    true,
                    isFullControl,
                    "1.16.0",
                    "FullControl",
                    isFullControl ? null : CommandErrorCodes.PermissionDenied),
                ["sensors.read"] = new("sensors.read", true, true, "1.16.0", "ViewerOnly"),
                ["power.control"] = new(
                    "power.control",
                    true,
                    isFullControl,
                    "1.16.0",
                    "FullControl",
                    isFullControl ? null : CommandErrorCodes.PermissionDenied),
                ["display.control"] = new(
                    "display.control",
                    true,
                    isFullControl,
                    "1.16.0",
                    "FullControl",
                    isFullControl ? null : CommandErrorCodes.PermissionDenied),
                ["actions.execute"] = new(
                    "actions.execute",
                    true,
                    isFullControl,
                    "1.16.0",
                    "FullControl",
                    isFullControl ? null : CommandErrorCodes.PermissionDenied),
                ["routines.manage"] = new(
                    "routines.manage",
                    true,
                    isFullControl,
                    "1.16.0",
                    "FullControl",
                    isFullControl ? null : CommandErrorCodes.PermissionDenied),
                ["assistant.text"] = new(
                    "assistant.text",
                    true,
                    isFullControl,
                    "1.16.0",
                    "FullControl",
                    isFullControl ? null : CommandErrorCodes.PermissionDenied),
                ["voice.dictation"] = new(
                    "voice.dictation",
                    true,
                    isFullControl,
                    "1.16.0",
                    "FullControl",
                    isFullControl ? null : CommandErrorCodes.PermissionDenied),
                ["alerts.history"] = new("alerts.history", true, true, "1.16.0", "ViewerOnly"),
            };

            return Ok(new CapabilitiesManifest(
                HostId: hostId,
                HostVersion: version,
                ProtocolVersion: ProtocolVersion,
                EffectiveRole: role,
                GeneratedAtUtc: DateTimeOffset.UtcNow,
                TtlSeconds: DefaultTtlSeconds,
                Capabilities: capabilities));
        }
    }
}
