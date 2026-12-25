using System;
using System.Collections.Generic;
using Command.Models;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class HostPrivacyModeServiceTests
    {
        private sealed class FakeDesktopCaptureProvider : IDesktopCaptureProvider
        {
            public DesktopSessionState State { get; set; } = DesktopSessionState.Ready;
            public DesktopSessionState CheckSessionState() => State;
            public byte[] CapturePreview(double scale, int quality, int maxShortSide) => Array.Empty<byte>();
            public byte[] CapturePrimaryScreen(out int width, out int height)
            {
                width = 1920;
                height = 1080;
                return Array.Empty<byte>();
            }
        }

        private sealed class FakeSecurityPolicyService : ISecurityPolicyService
        {
            public bool Allow { get; set; } = true;
            public IReadOnlyList<DevicePermissionDto> GetDevicePermissions() => Array.Empty<DevicePermissionDto>();
            public DevicePermissionDto SetDeviceRole(string deviceId, string role) =>
                new(deviceId, role, DateTime.UtcNow);
            public bool CanExecuteMutation(string? deviceId, string actionType, out string? denialReason)
            {
                denialReason = Allow ? null : "DENIED";
                return Allow;
            }
            public IReadOnlyList<SecurityAuditEntryDto> GetAuditLog(int limit = 100) => Array.Empty<SecurityAuditEntryDto>();
        }

        private sealed class FakePrivacyBackend : IHostPrivacyModeNativeBackend
        {
            public bool IsSupported { get; set; } = true;
            public bool SucceedOnEnable { get; set; } = true;
            public int EnableCount { get; private set; }
            public int DisableCount { get; private set; }

            public bool TryEnableCurtainAndInputLock(out string? errorMessage)
            {
                EnableCount++;
                errorMessage = SucceedOnEnable ? null : "Native failure";
                return SucceedOnEnable;
            }

            public void DisableCurtainAndInputLock()
            {
                DisableCount++;
            }

            public void Dispose() { }
        }

        [Fact]
        public void TrySetEnabled_RejectsViewerOnlyAndNoActiveSession()
        {
            var capture = new FakeDesktopCaptureProvider();
            var session = new RemoteControlSessionService(capture, new FakeSecurityPolicyService());
            var backend = new FakePrivacyBackend();
            using var service = new HostPrivacyModeService(session, capture, backend);

            var viewerResult = service.TrySetEnabled(true, "dev-1", "ViewerOnly");
            Assert.False(viewerResult.Success);
            Assert.Equal("INSUFFICIENT_DEVICE_ROLE", viewerResult.ErrorCode);

            var noSessionResult = service.TrySetEnabled(true, "dev-1", "FullControl");
            Assert.False(noSessionResult.Success);
            Assert.Equal("NO_ACTIVE_SESSION", noSessionResult.ErrorCode);
            Assert.Equal(0, backend.EnableCount);
        }

        [Fact]
        public void TrySetEnabled_RejectsLockedSession()
        {
            var capture = new FakeDesktopCaptureProvider { State = DesktopSessionState.Ready };
            var session = new RemoteControlSessionService(capture, new FakeSecurityPolicyService());
            Assert.Equal(SessionStartStatus.Success, session.TryStartSession("dev-1", "FullControl").Status);

            capture.State = DesktopSessionState.SessionLocked;
            var backend = new FakePrivacyBackend();
            using var service = new HostPrivacyModeService(session, capture, backend);

            var result = service.TrySetEnabled(true, "dev-1", "FullControl");
            Assert.False(result.Success);
            Assert.Equal("SESSION_LOCKED", result.ErrorCode);
            Assert.False(service.GetState().Enabled);
        }

        [Fact]
        public void TrySetEnabled_EnablesAndAutoDisablesWhenSessionEnds()
        {
            var capture = new FakeDesktopCaptureProvider();
            var session = new RemoteControlSessionService(capture, new FakeSecurityPolicyService());
            Assert.Equal(SessionStartStatus.Success, session.TryStartSession("dev-1", "FullControl").Status);

            var backend = new FakePrivacyBackend();
            using var service = new HostPrivacyModeService(session, capture, backend);

            var enabled = service.TrySetEnabled(true, "dev-1", "FullControl");
            Assert.True(enabled.Success);
            Assert.True(enabled.State.Enabled);
            Assert.True(enabled.State.CurtainActive);
            Assert.True(enabled.State.InputLocked);
            Assert.Equal("dev-1", enabled.State.ActiveDeviceId);
            Assert.Equal(1, backend.EnableCount);

            // Another device cannot disable it
            var otherDevice = service.TrySetEnabled(false, "dev-2", "FullControl");
            Assert.False(otherDevice.Success);
            Assert.Equal("SESSION_OWNED_BY_ANOTHER_DEVICE", otherDevice.ErrorCode);

            // Ending the remote control session automatically disables privacy mode (fail-safe)
            Assert.True(session.TryEndSession("dev-1", "UserRequested"));
            Assert.False(service.GetState().Enabled);
            Assert.False(service.GetState().CurtainActive);
            Assert.False(service.GetState().InputLocked);
            Assert.Equal(1, backend.DisableCount);
        }
    }
}
