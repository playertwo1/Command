using System;
using System.Security.Claims;

namespace Command.Auth
{
    /// <summary>
    /// Validação compartilhada de role (<c>FullControl</c> / <c>ApiKey</c>) e propriedade de sessão por dispositivo.
    /// Alinhada às capacidades anunciadas em <see cref="Command.Controllers.CapabilitiesController"/>.
    /// </summary>
    public static class DeviceAuthorizationGuard
    {
        public static bool IsApiKey(ClaimsPrincipal? user) =>
            string.Equals(user?.Identity?.AuthenticationType, "ApiKey", StringComparison.Ordinal);

        public static bool HasFullControl(ClaimsPrincipal? user)
        {
            if (IsApiKey(user))
                return true;

            var role = user?.FindFirst("device_role")?.Value ?? "ViewerOnly";
            return string.Equals(role, "FullControl", StringComparison.OrdinalIgnoreCase);
        }

        public static string ResolveDeviceId(ClaimsPrincipal? user) =>
            IsApiKey(user)
                ? "api_key"
                : user?.FindFirst("device_id")?.Value ?? string.Empty;

        public static bool IsSessionOwner(ClaimsPrincipal? user, string sessionDeviceId)
        {
            if (IsApiKey(user))
                return true;

            var callerDeviceId = user?.FindFirst("device_id")?.Value;
            return !string.IsNullOrWhiteSpace(callerDeviceId) &&
                   string.Equals(callerDeviceId, sessionDeviceId, StringComparison.Ordinal);
        }
    }
}
