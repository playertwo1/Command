using System;
using System.Collections.Generic;
using System.ComponentModel.DataAnnotations;
using System.Linq;
using Command.Auth;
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

        [ActivatorUtilitiesConstructor]
        public PairingController(
            ControlPairingTicketStore tickets,
            PairedDeviceCredentialStore credentials,
            IRemoteControlSessionService? sessionService = null)
            : this(tickets, credentials, ApiKeyProvider.GetKey, sessionService)
        {
        }

        internal PairingController(
            ControlPairingTicketStore tickets,
            PairedDeviceCredentialStore credentials,
            Func<string> apiKeyProvider,
            IRemoteControlSessionService? sessionService = null)
        {
            _tickets = tickets;
            _credentials = credentials;
            _apiKeyProvider = apiKeyProvider;
            _sessionService = sessionService;
        }

        [AllowAnonymous]
        [HttpPost("exchange")]
        public ActionResult<ExchangeControlTicketResponse> Exchange([FromBody] ExchangeControlTicketRequest request)
        {
            if (!Request.IsHttps) return StatusCode(403);
            if (request is null || !_tickets.TryConsume(request.Ticket)) return Unauthorized();

            try
            {
                var created = _credentials.Create(request.DeviceName, request.Platform);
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
        [HttpGet("devices")]
        public ActionResult<IReadOnlyList<PairedDeviceDto>> ListDevices()
        {
            var activeDeviceId = _sessionService?.ActiveSession?.DeviceId;
            var devices = _credentials.List()
                .Select(r => new PairedDeviceDto(
                    r.DeviceId,
                    r.DeviceName,
                    r.Platform,
                    r.Role,
                    r.CreatedAtUtc,
                    r.LastSeenAtUtc,
                    IsSessionActive: activeDeviceId is not null &&
                        string.Equals(activeDeviceId, r.DeviceId, StringComparison.OrdinalIgnoreCase)))
                .ToList();
            return Ok(devices);
        }

        [Authorize(AuthenticationSchemes = "ApiKey")]
        [HttpPost("devices/{deviceId}/revoke")]
        public IActionResult Revoke(string deviceId)
        {
            if (!_credentials.Revoke(deviceId)) return NotFound();
            _sessionService?.TryEndSession(deviceId, "DeviceRevoked");
            return NoContent();
        }
    }

    public sealed record ExchangeControlTicketRequest(
        [Required] string Ticket,
        string? DeviceName = null,
        string? Platform = null);

    public sealed record ExchangeControlTicketResponse(string DeviceId, string Credential, string ApiKey);

    public sealed record PairedDeviceDto(
        string DeviceId,
        string? DeviceName,
        string? Platform,
        string Role,
        DateTimeOffset CreatedAtUtc,
        DateTimeOffset? LastSeenAtUtc,
        bool IsSessionActive);
}
