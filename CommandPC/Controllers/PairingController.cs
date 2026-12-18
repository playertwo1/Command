using System;
using System.ComponentModel.DataAnnotations;
using System.Net;
using Command.Auth;
using Command.Lib;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/v1/pairing")]
    public sealed class PairingController : ControllerBase
    {
        private readonly ControlPairingTicketStore _tickets;
        private readonly PairedDeviceCredentialStore _credentials;
        private readonly Func<string> _apiKeyProvider;
        private readonly Func<string> _lanIpProvider;
        private readonly Func<string> _pinProvider;

        public PairingController(ControlPairingTicketStore tickets, PairedDeviceCredentialStore credentials)
            : this(tickets, credentials, ApiKeyProvider.GetKey, NetworkInfo.GetLanIp, BridgeCertificateProvider.GetSha256Pin)
        {
        }

        internal PairingController(
            ControlPairingTicketStore tickets,
            PairedDeviceCredentialStore credentials,
            Func<string> apiKeyProvider,
            Func<string>? lanIpProvider = null,
            Func<string>? pinProvider = null)
        {
            _tickets = tickets;
            _credentials = credentials;
            _apiKeyProvider = apiKeyProvider;
            _lanIpProvider = lanIpProvider ?? NetworkInfo.GetLanIp;
            _pinProvider = pinProvider ?? BridgeCertificateProvider.GetSha256Pin;
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpPost("session")]
        public ActionResult<CreatePairingSessionResponse> CreateSession()
        {
            if (!IsLoopbackBrowserRequest()) return StatusCode(403);

            var lanIp = _lanIpProvider();
            var pin = _pinProvider();
            var issued = _tickets.IssueSession();
            var uri = PairingInfo.BuildControlUri(lanIp, issued.Ticket, pin, PairingInfo.Port, PairingInfo.ControlPort);
            var qrPngBase64 = Convert.ToBase64String(PairingInfo.BuildQrPng(uri));

            return Ok(new CreatePairingSessionResponse(
                issued.SessionId,
                qrPngBase64,
                issued.ExpiresAtUtc,
                lanIp,
                PairingInfo.Port,
                PairingInfo.ControlPort));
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
                var created = _credentials.Create();
                var apiKey = _apiKeyProvider();
                if (!string.IsNullOrEmpty(sessionId))
                {
                    _tickets.MarkPaired(sessionId, created.DeviceId);
                }

                return Ok(new ExchangeControlTicketResponse(created.DeviceId, created.Credential, apiKey));
            }
            catch
            {
                if (!string.IsNullOrEmpty(sessionId))
                {
                    _tickets.MarkExpired(sessionId);
                }

                // The ticket has already been consumed. Fail closed; the user can display a new QR.
                return StatusCode(500);
            }
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpPost("devices/{deviceId}/revoke")]
        public IActionResult Revoke(string deviceId) =>
            _credentials.Revoke(deviceId) ? NoContent() : NotFound();

        private bool IsLoopbackBrowserRequest()
        {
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
        int HttpsPort);

    public sealed record PairingSessionStatusResponse(
        string SessionId,
        string Status,
        DateTimeOffset ExpiresAtUtc,
        string? DeviceId,
        DateTimeOffset? PairedAtUtc);

    public sealed record ExchangeControlTicketRequest([Required] string Ticket);
    public sealed record ExchangeControlTicketResponse(string DeviceId, string Credential, string ApiKey);
}
