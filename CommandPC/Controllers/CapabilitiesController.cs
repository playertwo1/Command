using System.Reflection;
using Command.Auth;
using Command.Models;
using Command.Services;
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
        private readonly IMicUplinkService? _micUplinkService;
        private readonly ISmsBridgeService? _smsBridgeService;
        private readonly IRemoteKeyboardService? _remoteKeyboardService;

        public CapabilitiesController(
            IMicUplinkService? micUplinkService = null,
            ISmsBridgeService? smsBridgeService = null,
            IRemoteKeyboardService? remoteKeyboardService = null)
        {
            _micUplinkService = micUplinkService;
            _smsBridgeService = smsBridgeService;
            _remoteKeyboardService = remoteKeyboardService;
        }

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
            var micStatus = _micUplinkService?.GetStatus();
            var micReady = micStatus?.Ready ?? false;
            var smsConnected = _smsBridgeService?.IsPhoneConnected ?? false;
            var remoteKeyboardConnected = _remoteKeyboardService?.GetStatus().Connected ?? false;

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
                ["mic.uplink"] = new(
                    "mic.uplink",
                    true,
                    isFullControl && micReady,
                    "1.17.0",
                    "FullControl",
                    !isFullControl
                        ? CommandErrorCodes.PermissionDenied
                        : (micReady ? null : "VIRTUAL_AUDIO_CABLE_MISSING")),
                ["sms.inbox"] = new(
                    "sms.inbox",
                    true,
                    isFullControl && smsConnected,
                    "1.17.0",
                    "FullControl",
                    !isFullControl
                        ? CommandErrorCodes.PermissionDenied
                        : (smsConnected ? null : "SMS_BRIDGE_OFFLINE")),
                ["remote.keyboard"] = new(
                    "remote.keyboard",
                    true,
                    isFullControl && remoteKeyboardConnected,
                    "1.18.0",
                    "FullControl",
                    !isFullControl
                        ? CommandErrorCodes.PermissionDenied
                        : (remoteKeyboardConnected ? null : "REMOTE_KEYBOARD_OFFLINE")),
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
