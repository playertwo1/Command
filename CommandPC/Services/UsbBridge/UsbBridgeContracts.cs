using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services
{
    public enum UsbBridgeStatusKind
    {
        Disabled,
        AdbMissing,
        WaitingForDevice,
        WaitingForAuthorization,
        Connected,
        Error,
    }

    public sealed record UsbBridgeStatus(
        bool Enabled,
        bool AdbAvailable,
        string? AdbPath,
        int UsbControlPort,
        int ForwardedDeviceCount,
        int UnauthorizedDeviceCount,
        UsbBridgeStatusKind Kind,
        string? LastError = null);

    public sealed record AdbProcessResult(
        int ExitCode,
        string StandardOutput,
        string StandardError,
        bool TimedOut = false);

    public sealed record AdbDeviceEntry(string Serial, string State);

    public interface IAdbProcessRunner
    {
        Task<AdbProcessResult> RunAsync(
            string adbPath,
            IReadOnlyList<string> arguments,
            TimeSpan timeout,
            CancellationToken cancellationToken);
    }

    public interface IUsbBridgeService
    {
        event Action<UsbBridgeStatus>? StateChanged;

        UsbBridgeStatus GetStatus();

        string? FindAdbPath(string? customPath = null);

        Task<UsbBridgeStatus> SetEnabledAsync(bool enabled, CancellationToken cancellationToken = default);

        Task<UsbBridgeStatus> SetCustomAdbPathAsync(string? adbPath, CancellationToken cancellationToken = default);
    }
}
