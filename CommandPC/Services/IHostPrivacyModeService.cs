using System;

namespace Command.Services
{
    public sealed record HostPrivacyModeState(
        bool Enabled,
        string? ActiveDeviceId,
        DateTimeOffset? EnabledAtUtc,
        bool CurtainActive,
        bool InputLocked,
        string? LastError = null);

    public sealed record HostPrivacyModeResult(
        bool Success,
        HostPrivacyModeState State,
        string? ErrorCode = null,
        string? Message = null);

    public interface IHostPrivacyModeNativeBackend : IDisposable
    {
        bool IsSupported { get; }
        bool TryEnableCurtainAndInputLock(out string? errorMessage);
        void DisableCurtainAndInputLock();
    }

    public interface IHostPrivacyModeService : IDisposable
    {
        HostPrivacyModeState GetState();
        HostPrivacyModeResult TrySetEnabled(bool enabled, string deviceId, string deviceRole);
        void ForceDisable(string reason);
    }
}
