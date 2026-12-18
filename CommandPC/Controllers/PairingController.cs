using System;
using System.ComponentModel.DataAnnotations;
using Command.Auth;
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

        public PairingController(ControlPairingTicketStore tickets, PairedDeviceCredentialStore credentials)
            : this(tickets, credentials, ApiKeyProvider.GetKey)
        {
        }

        internal PairingController(
            ControlPairingTicketStore tickets,
            PairedDeviceCredentialStore credentials,
            Func<string> apiKeyProvider)
        {
            _tickets = tickets;
            _credentials = credentials;
            _apiKeyProvider = apiKeyProvider;
        }

        [AllowAnonymous]
        [HttpPost("exchange")]
        public ActionResult<ExchangeControlTicketResponse> Exchange([FromBody] ExchangeControlTicketRequest request)
        {
            if (!Request.IsHttps) return StatusCode(403);
            if (request is null || !_tickets.TryConsume(request.Ticket)) return Unauthorized();

            try
            {
                var created = _credentials.Create();
                var apiKey = _apiKeyProvider();
                return Ok(new ExchangeControlTicketResponse(created.DeviceId, created.Credential, apiKey));
            }
#pragma warning disable CA1031 // Fail closed with HTTP 500 after ticket consumption if credential creation fails
            catch (Exception ex)
            {
                // The ticket has already been consumed. Fail closed; the user can display a new QR.
                Lib.Log.Warning(ex, "PairingController: falha ao criar credenciais de controle apos consumir ticket");
                return StatusCode(500);
            }
#pragma warning restore CA1031
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpPost("devices/{deviceId}/revoke")]
        public IActionResult Revoke(string deviceId) =>
            _credentials.Revoke(deviceId) ? NoContent() : NotFound();
    }

    public sealed record ExchangeControlTicketRequest([Required] string Ticket);
    public sealed record ExchangeControlTicketResponse(string DeviceId, string Credential, string ApiKey);
}
