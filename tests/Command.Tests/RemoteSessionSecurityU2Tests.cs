using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Claims;
using Command.Auth;
using Command.Controllers;
using Command.Lib.Input;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Xunit;

namespace Command.Tests
{
    public sealed class RemoteSessionSecurityU2Tests
    {
        private sealed class FakeDesktopCapture : IDesktopCaptureProvider
        {
            public DesktopSessionState State { get; set; } = DesktopSessionState.Ready;
            public DesktopSessionState CheckSessionState() => State;
            public byte[] CapturePreview(double scale, int quality, int maxShortSide) => Array.Empty<byte>();
            public byte[] CapturePrimaryScreen(out int width, out int height)
            {
                width = 0; height = 0; return Array.Empty<byte>();
            }
        }

        private sealed class FakeInputInjector : IRemoteInputInjector
        {
            public int Moves { get; private set; }
            public void SendMouseMove(int dx, int dy) => Moves++;
            public void SendMouseButton(MouseButton button, MouseAction action) { }
            public void SendMouseClickAt(MouseButton button, MouseAction action, double normalizedX, double normalizedY) { }
            public void SendMouseScroll(int deltaX, int deltaY) { }
            public void SendKey(string normalizedSequence) { }
            public void SendText(string text) { }
        }

        private static (RemoteInputController controller, RemoteControlSessionService sessions, PairedDeviceCredentialStore store, FakeDesktopCapture capture, string tempFile) BuildFixture()
        {
            var tempFile = Path.Combine(Path.GetTempPath(), $"cmd-u2-{Guid.NewGuid():N}.json");
            var store = new PairedDeviceCredentialStore(tempFile);
            var capture = new FakeDesktopCapture();
            var policy = new SecurityPolicyService(store);
            var sessions = new RemoteControlSessionService(capture, policy);
            var injector = new FakeInputInjector();
            var controller = new RemoteInputController(sessions, injector);
            return (controller, sessions, store, capture, tempFile);
        }

        private static void SetUser(ControllerBase controller, string deviceId, string role)
        {
            var identity = new ClaimsIdentity(
                new[]
                {
                    new Claim("device_id", deviceId),
                    new Claim("device_role", role)
                },
                authenticationType: "PairedDevice");
            controller.ControllerContext = new ControllerContext
            {
                HttpContext = new DefaultHttpContext
                {
                    User = new ClaimsPrincipal(identity)
                }
            };
        }

        [Fact]
        public void ScreenStreamController_RequiresPairedDeviceOrApiKey()
        {
            var attr = typeof(ScreenStreamController).GetCustomAttribute<AuthorizeAttribute>();
            Assert.NotNull(attr);
            Assert.Contains("PairedDevice", attr!.AuthenticationSchemes);
            Assert.Contains("ApiKey", attr.AuthenticationSchemes);

            var routes = typeof(ScreenStreamController)
                .GetCustomAttributes<RouteAttribute>()
                .Select(r => r.Template)
                .ToList();
            Assert.Contains("api/stream", routes);
            Assert.Contains("api/v1/stream", routes);
        }

        [Fact]
        public void TwoDevices_SecondStartReturnsConflict_NonOwnerEndReturnsForbidden()
        {
            var (controller, _, store, _, tempFile) = BuildFixture();
            try
            {
                var (devA, _) = store.Create("Phone A", "android");
                var (devB, _) = store.Create("Phone B", "android");

                SetUser(controller, devA, "FullControl");
                var startA = Assert.IsType<OkObjectResult>(controller.StartSession());
                var json = System.Text.Json.JsonSerializer.Serialize(startA.Value);
                Assert.Contains("expiresAtUtc", json);
                Assert.Contains("timeoutSeconds", json);

                SetUser(controller, devB, "FullControl");
                var startB = Assert.IsType<ObjectResult>(controller.StartSession());
                Assert.Equal(409, startB.StatusCode);

                var endB = Assert.IsType<ObjectResult>(controller.EndSession());
                Assert.Equal(403, endB.StatusCode);

                SetUser(controller, devA, "FullControl");
                Assert.IsType<NoContentResult>(controller.EndSession());
                Assert.IsType<NoContentResult>(controller.EndSession()); // idempotente sem sessão
            }
            finally
            {
                if (File.Exists(tempFile)) File.Delete(tempFile);
            }
        }

        [Fact]
        public void ViewerOnly_CannotStartSession_AndRoleDowngradeRevokesActiveSession()
        {
            var (_, sessions, store, _, tempFile) = BuildFixture();
            try
            {
                var (dev1, _) = store.Create("S25", "android");
                store.UpdateRole(dev1, "ViewerOnly");
                var viewerStart = sessions.TryStartSession(dev1, "ViewerOnly");
                Assert.Equal(SessionStartStatus.Forbidden, viewerStart.Status);

                store.UpdateRole(dev1, "FullControl");
                var fullStart = sessions.TryStartSession(dev1, "FullControl");
                Assert.Equal(SessionStartStatus.Success, fullStart.Status);
                Assert.NotNull(sessions.ActiveSession);

                var pairing = new PairingController(
                    new ControlPairingTicketStore(),
                    store,
                    sessions);
                var result = Assert.IsType<OkObjectResult>(
                    pairing.UpdateRole(dev1, new PairingController.UpdateDeviceRoleRequest("ViewerOnly")));
                Assert.Null(sessions.ActiveSession);
                Assert.Contains("ViewerOnly", System.Text.Json.JsonSerializer.Serialize(result.Value));
            }
            finally
            {
                if (File.Exists(tempFile)) File.Delete(tempFile);
            }
        }

        [Fact]
        public void LockedDesktop_BlocksSessionStartWith423()
        {
            var (controller, _, store, capture, tempFile) = BuildFixture();
            try
            {
                var (devA, _) = store.Create("S25", "android");
                capture.State = DesktopSessionState.SessionLocked;

                SetUser(controller, devA, "FullControl");
                var start = Assert.IsType<ObjectResult>(controller.StartSession());
                Assert.Equal(423, start.StatusCode);
            }
            finally
            {
                if (File.Exists(tempFile)) File.Delete(tempFile);
            }
        }
    }
}
