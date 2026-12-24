using System;
using System.Collections.Generic;
using System.ComponentModel.DataAnnotations;
using System.Linq;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Lib;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.DependencyInjection;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/v1/pairing")]
    public sealed class PairingController : ControllerBase
    {
        private readonly ControlPairingTicketStore _tickets;
        private readonly PairedDeviceCredentialStore _credentials;
        private readonly Func<string> _apiKeyProvider;
        private readonly IRemoteControlSessionService? _sessionService;
        private readonly ConnectedDeviceRegistry? _deviceRegistry;
        private readonly Func<string> _lanIpProvider;
        private readonly Func<string> _pinProvider;
        private readonly Func<string?> _tailscaleIpProvider;
        private readonly PinExchangeRateLimiter _pinRateLimiter;

        [ActivatorUtilitiesConstructor]
        public PairingController(
            ControlPairingTicketStore tickets,
            PairedDeviceCredentialStore credentials,
            IRemoteControlSessionService? sessionService = null,
            ConnectedDeviceRegistry? deviceRegistry = null)
            : this(tickets, credentials, ApiKeyProvider.GetKey, sessionService, NetworkInfo.GetLanIp, BridgeCertificateProvider.GetSha256Pin, deviceRegistry, NetworkInfo.GetTailscaleIp, PinExchangeRateLimiter.Shared)
        {
        }

        internal PairingController(
            ControlPairingTicketStore tickets,
            PairedDeviceCredentialStore credentials,
            Func<string> apiKeyProvider,
            IRemoteControlSessionService? sessionService = null,
            Func<string>? lanIpProvider = null,
            Func<string>? pinProvider = null,
            ConnectedDeviceRegistry? deviceRegistry = null,
            Func<string?>? tailscaleIpProvider = null,
            PinExchangeRateLimiter? pinRateLimiter = null)
        {
            _tickets = tickets;
            _credentials = credentials;
            _apiKeyProvider = apiKeyProvider;
            _sessionService = sessionService;
            _deviceRegistry = deviceRegistry;
            _lanIpProvider = lanIpProvider ?? NetworkInfo.GetLanIp;
            _pinProvider = pinProvider ?? BridgeCertificateProvider.GetSha256Pin;
            _tailscaleIpProvider = tailscaleIpProvider ?? NetworkInfo.GetTailscaleIp;
            _pinRateLimiter = pinRateLimiter ?? PinExchangeRateLimiter.Shared;
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpPost("session")]
        public ActionResult<CreatePairingSessionResponse> CreateSession()
        {
            if (!IsLoopbackBrowserRequest()) return StatusCode(403);

            var lanIp = _lanIpProvider();
            var rawTailscaleIp = _tailscaleIpProvider();
            var tailscaleIp = string.IsNullOrWhiteSpace(rawTailscaleIp) ? null : rawTailscaleIp.Trim();
            var certPin = _pinProvider();
            var issued = _tickets.IssueSession();
            var uri = PairingInfo.BuildControlUri(lanIp, issued.Ticket, certPin, PairingInfo.Port, PairingInfo.ControlPort, tailscaleIp);
            var qrPngBase64 = Convert.ToBase64String(PairingInfo.BuildQrPng(uri));

            return Ok(new CreatePairingSessionResponse(
                issued.SessionId,
                qrPngBase64,
                issued.ExpiresAtUtc,
                lanIp,
                PairingInfo.Port,
                PairingInfo.ControlPort,
                tailscaleIp,
                issued.Pin,
                PairingInfo.FormatShortCertificateCode(certPin),
                uri));
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpGet("session/{sessionId}")]
        public ActionResult<PairingSessionStatusResponse> GetSessionStatus(string sessionId)
        {
            if (!IsLoopbackBrowserRequest()) return StatusCode(403);

            var snapshot = _tickets.GetSession(sessionId);
            if (snapshot is null) return NotFound();

            var status = snapshot.Status switch
            {
                PairingSessionStatus.Paired => "paired",
                PairingSessionStatus.Expired => "expired",
                _ => "pending",
            };

            return Ok(new PairingSessionStatusResponse(
                snapshot.SessionId,
                status,
                snapshot.ExpiresAtUtc,
                snapshot.DeviceId,
                snapshot.PairedAtUtc));
        }

        [AllowAnonymous]
        [HttpPost("exchange")]
        public ActionResult<ExchangeControlTicketResponse> Exchange([FromBody] ExchangeControlTicketRequest request)
        {
            if (!Request.IsHttps) return StatusCode(403);
            if (request is null || !_tickets.TryConsume(request.Ticket, out var sessionId)) return Unauthorized();

            try
            {
                var created = _credentials.Create(request.DeviceName, request.Platform);
                var apiKey = _apiKeyProvider();
                if (!string.IsNullOrEmpty(sessionId))
                {
                    _tickets.MarkPaired(sessionId, created.DeviceId);
                }

                return Ok(new ExchangeControlTicketResponse(created.DeviceId, created.Credential, apiKey));
            }
#pragma warning disable CA1031 // Fail closed with HTTP 500 after ticket consumption if credential creation fails
            catch (Exception ex)
            {
                if (!string.IsNullOrEmpty(sessionId))
                {
                    _tickets.MarkExpired(sessionId);
                }

                // The ticket has already been consumed. Fail closed; the user can display a new QR.
                Lib.Log.Warning(ex, "PairingController: falha ao criar credenciais de controle apos consumir ticket");
                return StatusCode(500);
            }
#pragma warning restore CA1031
        }

        [AllowAnonymous]
        [HttpPost("exchange-pin")]
        public ActionResult<ExchangeControlPinResponse> ExchangePin([FromBody] ExchangeControlPinRequest request)
        {
            if (!Request.IsHttps) return StatusCode(403);

            var remoteIpKey = ResolveRemoteIpKey();
            if (!_pinRateLimiter.TryAcquire(remoteIpKey))
            {
                return StatusCode(429, new { error = "RATE_LIMITED" });
            }

            if (request is null || !_tickets.TryConsumePin(request.Pin, out var sessionId))
            {
                return Unauthorized();
            }

            try
            {
                var created = _credentials.Create(request.DeviceName, request.Platform);
                var apiKey = _apiKeyProvider();
                var certificatePin = _pinProvider();
                if (!string.IsNullOrEmpty(sessionId))
                {
                    _tickets.MarkPaired(sessionId, created.DeviceId);
                }

                return Ok(new ExchangeControlPinResponse(
                    created.DeviceId,
                    created.Credential,
                    apiKey,
                    certificatePin));
            }
#pragma warning disable CA1031 // Fail closed with HTTP 500 after PIN consumption if credential creation fails
            catch (Exception ex)
            {
                if (!string.IsNullOrEmpty(sessionId))
                {
                    _tickets.MarkExpired(sessionId);
                }

                Lib.Log.Warning(ex, "PairingController: falha ao criar credenciais de controle apos consumir PIN");
                return StatusCode(500);
            }
#pragma warning restore CA1031
        }

        private string ResolveRemoteIpKey()
        {
            var ip = HttpContext?.Connection?.RemoteIpAddress;
            if (ip is null) return "unknown";
            var normalized = ip.IsIPv4MappedToIPv6 ? ip.MapToIPv4() : ip;
            return normalized.ToString();
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpGet("devices")]
        public ActionResult<IReadOnlyList<PairedDeviceDto>> ListDevices()
        {
            var activeDeviceId = _sessionService?.ActiveSession?.DeviceId;
            var devices = _credentials.List()
                .Select(r =>
                {
                    var state = _deviceRegistry?.GetDeviceState(r.DeviceId);
                    return new PairedDeviceDto(
                        r.DeviceId,
                        r.DeviceName,
                        r.Platform,
                        r.Role,
                        r.CreatedAtUtc,
                        r.LastSeenAtUtc,
                        IsSessionActive: activeDeviceId is not null &&
                            string.Equals(activeDeviceId, r.DeviceId, StringComparison.OrdinalIgnoreCase),
                        IsConnected: state is not null && state.ActiveConnections > 0,
                        BatteryPercent: state?.Battery?.Percent,
                        IsCharging: state?.Battery?.IsCharging);
                })
                .ToList();
            return Ok(devices);
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpPost("devices/{deviceId}/ring")]
        [HttpPost("/api/pairing/devices/{deviceId}/ring")]
        public async Task<IActionResult> RingDevice(string deviceId, CancellationToken cancellationToken = default)
        {
            if (!_credentials.TryGetById(deviceId, out _)) return NotFound();

            if (_deviceRegistry is null || !await _deviceRegistry.RingDeviceAsync(deviceId, cancellationToken))
            {
                return Conflict(new
                {
                    error = "DEVICE_OFFLINE",
                    message = L.T("O dispositivo não está conectado no momento."),
                });
            }

            return Ok(new { ok = true, deviceId });
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpPost("devices/{deviceId}/revoke")]
        public IActionResult Revoke(string deviceId)
        {
            if (!_credentials.Revoke(deviceId)) return NotFound();
            _sessionService?.TryEndSession(deviceId, "DeviceRevoked");
            return NoContent();
        }

        public sealed record UpdateDeviceRoleRequest(string Role);

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpPost("devices/{deviceId}/role")]
        public IActionResult UpdateRole(string deviceId, [FromBody] UpdateDeviceRoleRequest request)
        {
            if (request is null || string.IsNullOrWhiteSpace(request.Role))
                return BadRequest(new { error = "ROLE_REQUIRED" });

            string normalizedRole;
            if (string.Equals(request.Role, "ViewerOnly", StringComparison.OrdinalIgnoreCase))
                normalizedRole = "ViewerOnly";
            else if (string.Equals(request.Role, "FullControl", StringComparison.OrdinalIgnoreCase))
                normalizedRole = "FullControl";
            else
                return BadRequest(new { error = "INVALID_ROLE" });

            if (!_credentials.UpdateRole(deviceId, normalizedRole))
                return NotFound();

            if (string.Equals(normalizedRole, "ViewerOnly", StringComparison.Ordinal))
            {
                _sessionService?.TryEndSession(deviceId, "RoleDowngraded");
            }

            return Ok(new { deviceId, role = normalizedRole });
        }

        private bool IsLoopbackBrowserRequest()
        {
            if (Command.Services.ActionPolicy.IsUsbBridgeRequest(HttpContext)) return false;
            if (User?.FindFirst("device_id") != null) return false;

            var ip = HttpContext?.Connection?.RemoteIpAddress;
            if (ip is null) return false;
            var normalizedIp = ip.IsIPv4MappedToIPv6 ? ip.MapToIPv4() : ip;
            if (!IPAddress.IsLoopback(normalizedIp)) return false;

            var secFetchSite = Request.Headers["Sec-Fetch-Site"].ToString();
            if (!string.IsNullOrEmpty(secFetchSite) &&
                !string.Equals(secFetchSite, "same-origin", StringComparison.Ordinal) &&
                !string.Equals(secFetchSite, "none", StringComparison.Ordinal))
            {
                return false;
            }

            var origin = Request.Headers["Origin"].ToString();
            if (!string.IsNullOrEmpty(origin))
            {
                if (!Uri.TryCreate(origin, UriKind.Absolute, out var originUri) || !originUri.IsLoopback)
                {
                    return false;
                }
            }

            return true;
        }
    }

    public sealed record CreatePairingSessionResponse(
        string SessionId,
        string QrPngBase64,
        DateTimeOffset ExpiresAtUtc,
        string LanIp,
        int HttpPort,
        int HttpsPort,
        string? TailscaleIp = null,
        string Pin = "",
        string CertificateCheckCode = "",
        string PairingUri = "");

    public sealed record PairingSessionStatusResponse(
        string SessionId,
        string Status,
        DateTimeOffset ExpiresAtUtc,
        string? DeviceId,
        DateTimeOffset? PairedAtUtc);

    public sealed record ExchangeControlTicketRequest(
        [Required] string Ticket,
        string? DeviceName = null,
        string? Platform = null);
    public sealed record ExchangeControlTicketResponse(string DeviceId, string Credential, string ApiKey);

    public sealed record ExchangeControlPinRequest(
        [Required] string Pin,
        string? DeviceName = null,
        string? Platform = null);
    public sealed record ExchangeControlPinResponse(
        string DeviceId,
        string Credential,
        string ApiKey,
        string CertificatePin);

    public sealed class PinExchangeRateLimiter
    {
        public static readonly TimeSpan DefaultWindow = TimeSpan.FromMinutes(1);
        public const int DefaultMaxRequestsPerWindow = 10;

        private readonly TimeSpan _window;
        private readonly int _maxRequests;
        private readonly TimeProvider _timeProvider;
        private readonly Dictionary<string, Queue<DateTimeOffset>> _requestsByIp = new(StringComparer.Ordinal);
        private readonly object _sync = new();

        public static PinExchangeRateLimiter Shared { get; } = new();

        public PinExchangeRateLimiter(
            TimeProvider? timeProvider = null,
            TimeSpan? window = null,
            int maxRequests = DefaultMaxRequestsPerWindow)
        {
            _timeProvider = timeProvider ?? TimeProvider.System;
            _window = window ?? DefaultWindow;
            _maxRequests = maxRequests;
        }

        public bool TryAcquire(string ipKey)
        {
            var key = string.IsNullOrWhiteSpace(ipKey) ? "unknown" : ipKey.Trim();
            var now = _timeProvider.GetUtcNow();
            lock (_sync)
            {
                if (_requestsByIp.Count > 256)
                {
                    List<string>? staleKeys = null;
                    foreach (var kv in _requestsByIp)
                    {
                        while (kv.Value.Count > 0 && now - kv.Value.Peek() >= _window)
                            kv.Value.Dequeue();
                        if (kv.Value.Count == 0)
                        {
                            staleKeys ??= new List<string>();
                            staleKeys.Add(kv.Key);
                        }
                    }

                    if (staleKeys is not null)
                    {
                        foreach (var stale in staleKeys) _requestsByIp.Remove(stale);
                    }
                }

                if (!_requestsByIp.TryGetValue(key, out var queue))
                {
                    queue = new Queue<DateTimeOffset>();
                    _requestsByIp[key] = queue;
                }

                while (queue.Count > 0 && now - queue.Peek() >= _window)
                {
                    queue.Dequeue();
                }

                if (queue.Count >= _maxRequests)
                {
                    return false;
                }

                queue.Enqueue(now);
                return true;
            }
        }
    }

    public sealed record PairedDeviceDto(
        string DeviceId,
        string? DeviceName,
        string? Platform,
        string Role,
        DateTimeOffset CreatedAtUtc,
        DateTimeOffset? LastSeenAtUtc,
        bool IsSessionActive,
        bool IsConnected = false,
        int? BatteryPercent = null,
        bool? IsCharging = null);
}
