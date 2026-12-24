using System;
using System.Net;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Authentication;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Command.Auth
{
    public class ApiKeyAuthenticationHandler : AuthenticationHandler<AuthenticationSchemeOptions>
    {
        private const string ApiKeyHeaderName = "X-API-KEY";
        private const string ApiKeyQueryName = "access_token"; // usado pelo WebSocket do SignalR

        public ApiKeyAuthenticationHandler(
            IOptionsMonitor<AuthenticationSchemeOptions> options,
            ILoggerFactory logger,
            UrlEncoder encoder) : base(options, logger, encoder)
        {
        }

        protected override Task<AuthenticateResult> HandleAuthenticateAsync()
        {
            if (Command.Services.ActionPolicy.IsUsbBridgeRequest(Context))
                return Task.FromResult(AuthenticateResult.Fail("API Key authentication is not allowed on the USB bridge port"));

            if (!Request.IsHttps && !IsLoopbackRequest())
                return Task.FromResult(AuthenticateResult.Fail("HTTPS required for non-loopback requests"));

            string? provided = null;

            if (Request.Headers.TryGetValue(ApiKeyHeaderName, out var header) && header.Count > 0)
            {
                provided = header.ToString();
            }
            else if (Request.Query.TryGetValue(ApiKeyQueryName, out var query) && query.Count > 0)
            {
                // SignalR via WebSocket não envia headers customizados; usa ?access_token=
                provided = query.ToString();
            }
            else if (Request.Headers.TryGetValue("Authorization", out var auth) &&
                     auth.ToString().StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
            {
                provided = auth.ToString()["Bearer ".Length..].Trim();
            }

            if (string.IsNullOrEmpty(provided))
                return Task.FromResult(AuthenticateResult.Fail("Missing API Key"));

            var expected = ApiKeyProvider.GetKey();
            if (!FixedTimeEquals(provided, expected))
                return Task.FromResult(AuthenticateResult.Fail("Invalid API Key"));

            var claims = new[] { new Claim(ClaimTypes.Name, "ApiKeyUser") };
            var identity = new ClaimsIdentity(claims, Scheme.Name);
            var principal = new ClaimsPrincipal(identity);
            var ticket = new AuthenticationTicket(principal, Scheme.Name);
            return Task.FromResult(AuthenticateResult.Success(ticket));
        }

        private bool IsLoopbackRequest()
        {
            var remoteIp = Context.Connection.RemoteIpAddress;
            if (remoteIp is not null)
                return IsLoopbackAddress(remoteIp);

            // In-memory TestServer has no TCP socket (RemoteIpAddress and LocalIpAddress are null).
            // Treat it as loopback only when targeting localhost explicitly.
            return Context.Connection.LocalIpAddress is null &&
                   (string.Equals(Request.Host.Host, "localhost", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(Request.Host.Host, "127.0.0.1", StringComparison.Ordinal) ||
                    string.Equals(Request.Host.Host, "::1", StringComparison.Ordinal));
        }

        private static bool IsLoopbackAddress(IPAddress ip) =>
            ip.IsIPv4MappedToIPv6 ? IPAddress.IsLoopback(ip.MapToIPv4()) : IPAddress.IsLoopback(ip);

        private static bool FixedTimeEquals(string a, string b)
        {
            // Comparação em tempo constante (evita timing attacks). Tamanhos diferentes -> false.
            return CryptographicOperations.FixedTimeEquals(
                Encoding.UTF8.GetBytes(a), Encoding.UTF8.GetBytes(b));
        }
    }
}
