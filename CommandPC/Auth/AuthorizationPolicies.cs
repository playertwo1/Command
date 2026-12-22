using System;
using System.Linq;
using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;

namespace Command.Auth
{
    public static class AuthSchemes
    {
        public const string PairedDevice = "PairedDevice";
        public const string ApiKey = "ApiKey";
    }

    public static class AuthPolicies
    {
        public const string FullControl = "FullControl";

        public static void Configure(AuthorizationOptions options)
        {
            // Exige dispositivo pareado (HTTPS) ou API key em TODOS os endpoints,
            // exceto os marcados [AllowAnonymous].
            options.FallbackPolicy = new AuthorizationPolicyBuilder(
                    AuthSchemes.PairedDevice,
                    AuthSchemes.ApiKey)
                .RequireAuthenticatedUser()
                .Build();

            options.AddPolicy(FullControl, policy =>
            {
                policy.AddAuthenticationSchemes(
                    AuthSchemes.PairedDevice,
                    AuthSchemes.ApiKey);
                policy.RequireAuthenticatedUser();
                policy.RequireAssertion(context =>
                    CallerIdentityHelper.HasFullControl(context.User));
            });
        }
    }

    /// <summary>
    /// Resolves caller authorization and authenticated identity exclusively from verified claims.
    /// </summary>
    public static class CallerIdentityHelper
    {
        public static bool IsApiKey(ClaimsPrincipal? user) =>
            user?.Identities.Any(i =>
                i.IsAuthenticated &&
                string.Equals(i.AuthenticationType, AuthSchemes.ApiKey, StringComparison.Ordinal)) == true;

        public static bool HasFullControl(ClaimsPrincipal? user)
        {
            if (IsApiKey(user))
            {
                return true;
            }

            return user?.Identities.Any(i =>
                i.IsAuthenticated &&
                string.Equals(i.AuthenticationType, AuthSchemes.PairedDevice, StringComparison.Ordinal) &&
                string.Equals(i.FindFirst("device_role")?.Value, "FullControl", StringComparison.OrdinalIgnoreCase)) == true;
        }

        public static string? GetAuthenticatedDeviceId(ClaimsPrincipal? user)
        {
            if (user is null)
            {
                return null;
            }

            var pairedIdentity = user.Identities.FirstOrDefault(i =>
                i.IsAuthenticated &&
                string.Equals(i.AuthenticationType, AuthSchemes.PairedDevice, StringComparison.Ordinal));
            var value = pairedIdentity?.FindFirst("device_id")?.Value
                ?? user.FindFirst("device_id")?.Value;
            return string.IsNullOrWhiteSpace(value) ? null : value.Trim();
        }

        public static string? GetAuditCallerId(ClaimsPrincipal? user)
        {
            var deviceId = GetAuthenticatedDeviceId(user);
            if (deviceId is not null)
            {
                return deviceId;
            }

            return IsApiKey(user) ? "api_key" : null;
        }

        /// <summary>
        /// Returns the authenticated paired device ID to scope call-state resume/dismiss actions,
        /// or <see langword="null"/> only for host <c>ApiKey</c> callers so local host controls
        /// can clear all active snapshots.
        /// </summary>
        public static string? GetCallStateScopeId(ClaimsPrincipal? user)
        {
            var deviceId = GetAuthenticatedDeviceId(user);
            if (deviceId is not null)
            {
                return deviceId;
            }

            return IsApiKey(user) ? null : "unknown_caller";
        }
    }
}
