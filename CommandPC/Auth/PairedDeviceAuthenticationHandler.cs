using System;
using System.Security.Claims;
using System.Text.Encodings.Web;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Authentication;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Command.Auth
{
    public sealed class PairedDeviceAuthenticationHandler : AuthenticationHandler<AuthenticationSchemeOptions>
    {
        private readonly PairedDeviceCredentialStore _credentials;

        public PairedDeviceAuthenticationHandler(
            IOptionsMonitor<AuthenticationSchemeOptions> options,
            ILoggerFactory logger,
            UrlEncoder encoder,
            PairedDeviceCredentialStore credentials) : base(options, logger, encoder) =>
            _credentials = credentials;

        private const string AccessTokenQueryName = "access_token";

        protected override Task<AuthenticateResult> HandleAuthenticateAsync()
        {
            if (!Request.IsHttps)
                return Task.FromResult(AuthenticateResult.Fail("HTTPS required"));

            string? credential = null;
            var header = Request.Headers["Authorization"].ToString();
            if (header.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
            {
                credential = header["Bearer ".Length..].Trim();
            }
            else if (Request.Path.StartsWithSegments("/deckHub", StringComparison.OrdinalIgnoreCase) &&
                     Request.Query.TryGetValue(AccessTokenQueryName, out var queryToken) &&
                     queryToken.Count > 0)
            {
                credential = queryToken.ToString().Trim();
            }

            if (string.IsNullOrEmpty(credential))
                return Task.FromResult(AuthenticateResult.Fail("Missing device credential"));

            if (!_credentials.TryAuthenticate(credential, out var device) || device is null)
                return Task.FromResult(AuthenticateResult.Fail("Invalid device credential"));

            _credentials.TouchLastSeen(device.DeviceId);

            var claims = new[]
            {
                new Claim("device_id", device.DeviceId),
                new Claim("device_role", device.Role),
            };
            var identity = new ClaimsIdentity(claims, Scheme.Name);
            return Task.FromResult(AuthenticateResult.Success(
                new AuthenticationTicket(new ClaimsPrincipal(identity), Scheme.Name)));
        }
    }
}
