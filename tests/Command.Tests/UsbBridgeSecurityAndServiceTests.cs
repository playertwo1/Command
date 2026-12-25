using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Reflection;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Controllers;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.ApplicationParts;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class UsbBridgeSecurityAndServiceTests
    {
        private sealed class FakeAdbRunner : IAdbProcessRunner
        {
            public List<(string AdbPath, string[] Args)> Invocations { get; } = new();
            public Func<string[], AdbProcessResult> Handler { get; set; } =
                _ => new AdbProcessResult(0, string.Empty, string.Empty);

            public Task<AdbProcessResult> RunAsync(
                string adbPath,
                IReadOnlyList<string> arguments,
                TimeSpan timeout,
                CancellationToken cancellationToken)
            {
                var args = arguments.ToArray();
                Invocations.Add((adbPath, args));
                return Task.FromResult(Handler(args));
            }
        }

        private sealed class CapturingLogger<T> : ILogger<T>
        {
            public List<string> Messages { get; } = new();

            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

            public bool IsEnabled(LogLevel logLevel) => true;

            public void Log<TState>(
                LogLevel logLevel,
                EventId eventId,
                TState state,
                Exception? exception,
                Func<TState, Exception?, string> formatter)
            {
                Messages.Add(formatter(state, exception));
            }
        }

        private sealed class SingleControllerApplicationPart : ApplicationPart, IApplicationPartTypeProvider
        {
            private readonly TypeInfo[] _types;

            public SingleControllerApplicationPart(params Type[] controllerTypes)
            {
                _types = controllerTypes.Select(t => t.GetTypeInfo()).ToArray();
            }

            public override string Name => nameof(SingleControllerApplicationPart);
            public IEnumerable<TypeInfo> Types => _types;
        }

        private sealed class FakeUsbBridgeService : IUsbBridgeService
        {
            private UsbBridgeStatus _status;

            public FakeUsbBridgeService(bool enabled)
            {
                _status = new UsbBridgeStatus(
                    Enabled: enabled,
                    AdbAvailable: true,
                    AdbPath: "/usr/bin/adb",
                    UsbControlPort: PairingInfo.UsbControlPort,
                    ForwardedDeviceCount: enabled ? 1 : 0,
                    UnauthorizedDeviceCount: 0,
                    Kind: enabled ? UsbBridgeStatusKind.Connected : UsbBridgeStatusKind.Disabled);
            }

            public event Action<UsbBridgeStatus>? StateChanged;

            public UsbBridgeStatus GetStatus() => _status;

            public string? FindAdbPath(string? customPath = null) => _status.AdbPath;

            public Task<UsbBridgeStatus> SetEnabledAsync(bool enabled, CancellationToken cancellationToken = default)
            {
                _status = _status with
                {
                    Enabled = enabled,
                    Kind = enabled ? UsbBridgeStatusKind.Connected : UsbBridgeStatusKind.Disabled,
                };
                StateChanged?.Invoke(_status);
                return Task.FromResult(_status);
            }

            public Task<UsbBridgeStatus> SetCustomAdbPathAsync(string? adbPath, CancellationToken cancellationToken = default)
            {
                _status = _status with { AdbPath = adbPath };
                StateChanged?.Invoke(_status);
                return Task.FromResult(_status);
            }
        }

        [Fact]
        public void EnsureRequiredUrls_BindsUsbPortLoopbackOnly()
        {
            var defaultUrls = Program.EnsureRequiredUrls(null);
            Assert.Contains($"http://0.0.0.0:{PairingInfo.Port}", defaultUrls);
            Assert.Contains($"https://0.0.0.0:{PairingInfo.ControlPort}", defaultUrls);
            Assert.Contains($"https://127.0.0.1:{PairingInfo.UsbControlPort}", defaultUrls);
            Assert.DoesNotContain($"0.0.0.0:{PairingInfo.UsbControlPort}", defaultUrls);

            var customUrls = Program.EnsureRequiredUrls("http://127.0.0.1:4787");
            Assert.Contains($"https://0.0.0.0:{PairingInfo.ControlPort}", customUrls);
            Assert.Contains($"https://127.0.0.1:{PairingInfo.UsbControlPort}", customUrls);
        }

        [Fact]
        public void ActionPolicy_IsLocal_RejectsUsbPortAndPairedDevicesEvenOnLoopback()
        {
            // Local PC browser on HTTP 4787 without device_id -> local.
            var localCtx = new DefaultHttpContext();
            localCtx.Connection.RemoteIpAddress = IPAddress.Loopback;
            localCtx.Connection.LocalPort = PairingInfo.Port;
            localCtx.Request.Host = new HostString("127.0.0.1", PairingInfo.Port);
            Assert.True(ActionPolicy.IsLocal(localCtx));

            // Request arriving via ADB reverse on dedicated USB port 4789 -> NOT local.
            var usbCtx = new DefaultHttpContext();
            usbCtx.Connection.RemoteIpAddress = IPAddress.Loopback;
            usbCtx.Connection.LocalPort = PairingInfo.UsbControlPort;
            usbCtx.Request.Host = new HostString("127.0.0.1", PairingInfo.UsbControlPort);
            Assert.True(ActionPolicy.IsUsbBridgeRequest(usbCtx));
            Assert.False(ActionPolicy.IsLocal(usbCtx));

            // Request authenticated as PairedDevice (device_id claim) even on port 4787 loopback -> NOT local.
            var pairedCtx = new DefaultHttpContext();
            pairedCtx.Connection.RemoteIpAddress = IPAddress.Loopback;
            pairedCtx.Connection.LocalPort = PairingInfo.Port;
            pairedCtx.Request.Host = new HostString("127.0.0.1", PairingInfo.Port);
            pairedCtx.User = new ClaimsPrincipal(new ClaimsIdentity(
                new[] { new Claim("device_id", "dev-123"), new Claim("device_role", "FullControl") },
                "PairedDevice"));
            Assert.False(ActionPolicy.IsLocal(pairedCtx));
        }

        [Fact]
        public async Task UsbPort4789_RejectsApiKey_LocalKey_PairingSession_AndUnauthenticatedDiagnostics()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-sec-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var credStore = new PairedDeviceCredentialStore(
                Path.Combine(tempDir, "creds.json"),
                File.ReadAllText,
                File.WriteAllText);
            var (deviceId, credential) = credStore.Create("Pixel 9", "Android");
            var ticketStore = new ControlPairingTicketStore();

            try
            {
                var builder = new WebHostBuilder()
                    .ConfigureServices(services =>
                    {
                        services.AddRouting();
                        services.AddAuthentication("ApiKey")
                            .AddScheme<AuthenticationSchemeOptions, ApiKeyAuthenticationHandler>("ApiKey", null)
                            .AddScheme<AuthenticationSchemeOptions, PairedDeviceAuthenticationHandler>("PairedDevice", null);
                        services.AddAuthorization(AuthPolicies.Configure);
                        services.AddSingleton(ticketStore);
                        services.AddSingleton(credStore);
                        services.AddSingleton<IUsbBridgeService>(new FakeUsbBridgeService(enabled: true));
                        services.AddControllers()
                            .ConfigureApplicationPartManager(m =>
                            {
                                m.ApplicationParts.Clear();
                                m.ApplicationParts.Add(new SingleControllerApplicationPart(typeof(PairingController)));
                            });
                    })
                    .Configure(app =>
                    {
                        // Simulate TCP loopback socket on port 4789 when Host port is 4789.
                        app.Use(async (ctx, next) =>
                        {
                            ctx.Connection.RemoteIpAddress = IPAddress.Loopback;
                            ctx.Connection.LocalIpAddress = IPAddress.Loopback;
                            ctx.Connection.LocalPort = ctx.Request.Host.Port ?? PairingInfo.Port;
                            await next();
                        });
                        app.UseRouting();
                        app.Use(async (ctx, next) =>
                        {
                            if (ActionPolicy.IsUsbBridgeRequest(ctx) &&
                                (ctx.Request.Path.StartsWithSegments("/api/pairing/local-key", StringComparison.OrdinalIgnoreCase) ||
                                 ctx.Request.Path.StartsWithSegments("/api/v1/pairing/session", StringComparison.OrdinalIgnoreCase)))
                            {
                                ctx.Response.StatusCode = StatusCodes.Status403Forbidden;
                                return;
                            }

                            await next();
                        });
                        app.UseAuthentication();
                        app.UseAuthorization();
                        app.UseEndpoints(endpoints =>
                        {
                            endpoints.MapGet("/api/pairing/local-key", (HttpContext ctx) =>
                            {
                                if (ActionPolicy.IsUsbBridgeRequest(ctx) ||
                                    ctx.User?.FindFirst("device_id") != null)
                                    return Results.StatusCode(403);
                                return Results.Ok(new { key = "ok" });
                            }).AllowAnonymous();

                            endpoints.MapGet("/api/v1/diagnostics/network", async (HttpContext ctx) =>
                            {
                                var err = await Program.AuthorizeDiagnosticsAccessAsync(ctx);
                                if (err != null) return err;
                                return Results.Ok(new { ok = true });
                            }).AllowAnonymous();

                            endpoints.MapGet("/api/test-apikey-only", () => Results.Ok(new { ok = true }))
                                .RequireAuthorization(new Microsoft.AspNetCore.Authorization.AuthorizeAttribute
                                {
                                    AuthenticationSchemes = "ApiKey",
                                });

                            endpoints.MapGet("/api/test-paired", (HttpContext ctx) =>
                                Results.Ok(new
                                {
                                    isLocal = ActionPolicy.IsLocal(ctx),
                                    deviceId = ctx.User.FindFirst("device_id")?.Value,
                                }))
                                .RequireAuthorization(new Microsoft.AspNetCore.Authorization.AuthorizeAttribute
                                {
                                    AuthenticationSchemes = "PairedDevice,ApiKey",
                                });

                            endpoints.MapControllers();
                        });
                    });

                using var server = new TestServer(builder);
                using var client = server.CreateClient();

                // 1. GET /api/pairing/local-key over USB port 4789 -> 403 Forbidden
                var localKeyReq = new HttpRequestMessage(HttpMethod.Get, $"https://127.0.0.1:{PairingInfo.UsbControlPort}/api/pairing/local-key");
                var localKeyResp = await client.SendAsync(localKeyReq);
                Assert.Equal(HttpStatusCode.Forbidden, localKeyResp.StatusCode);

                // 2. POST /api/v1/pairing/session over USB port 4789 -> 403 Forbidden
                var pairSessionReq = new HttpRequestMessage(HttpMethod.Post, $"https://127.0.0.1:{PairingInfo.UsbControlPort}/api/v1/pairing/session");
                var pairSessionResp = await client.SendAsync(pairSessionReq);
                Assert.Equal(HttpStatusCode.Forbidden, pairSessionResp.StatusCode);

                // 3. Unauthenticated GET /api/v1/diagnostics/network over USB port 4789 -> 401 Unauthorized
                var diagReq = new HttpRequestMessage(HttpMethod.Get, $"https://127.0.0.1:{PairingInfo.UsbControlPort}/api/v1/diagnostics/network");
                var diagResp = await client.SendAsync(diagReq);
                Assert.Equal(HttpStatusCode.Unauthorized, diagResp.StatusCode);

                // 4. ApiKey authentication rejected on USB port 4789 -> 401 Unauthorized
                var apiKeyReq = new HttpRequestMessage(HttpMethod.Get, $"https://127.0.0.1:{PairingInfo.UsbControlPort}/api/test-apikey-only");
                apiKeyReq.Headers.Add("X-API-KEY", "any-key");
                var apiKeyResp = await client.SendAsync(apiKeyReq);
                Assert.Equal(HttpStatusCode.Unauthorized, apiKeyResp.StatusCode);

                // 5. PairedDevice Bearer auth works over HTTPS on port 4789, and ActionPolicy.IsLocal is false
                var pairedReq = new HttpRequestMessage(HttpMethod.Get, $"https://127.0.0.1:{PairingInfo.UsbControlPort}/api/test-paired");
                pairedReq.Headers.Authorization = new AuthenticationHeaderValue("Bearer", credential);
                var pairedResp = await client.SendAsync(pairedReq);
                Assert.Equal(HttpStatusCode.OK, pairedResp.StatusCode);
                var body = await pairedResp.Content.ReadAsStringAsync();
                Assert.Contains("\"isLocal\":false", body);
                Assert.Contains(deviceId, body);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public async Task StreamDeckController_ExecutePrivilegedAction_OnUsbPort4789_Returns403()
        {
            var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
            var executor = new ActionExecutorService(
                NullLogger<ActionExecutorService>.Instance,
                Array.Empty<Command.Actions.IActionProvider>());
            var toggles = new ButtonToggleService(NullLogger<ButtonToggleService>.Instance);
            var controller = new StreamDeckController(
                config,
                executor,
                NullLogger<StreamDeckController>.Instance,
                hubContext: null!,
                toggles: toggles,
                installedApps: null!);

            var ctx = new DefaultHttpContext();
            ctx.Connection.RemoteIpAddress = IPAddress.Loopback;
            ctx.Connection.LocalPort = PairingInfo.UsbControlPort;
            ctx.Request.Host = new HostString("127.0.0.1", PairingInfo.UsbControlPort);
            ctx.User = new ClaimsPrincipal(new ClaimsIdentity(
                new[] { new Claim("device_id", "usb-phone-1"), new Claim("device_role", "FullControl") },
                "PairedDevice"));
            controller.ControllerContext = new ControllerContext { HttpContext = ctx };

            var privilegedAction = new DeckAction
            {
                Type = "launch_app",
                Parameters = new Dictionary<string, string> { ["path"] = "calc.exe" },
            };

            var result = await controller.ExecuteAction(privilegedAction);
            var objResult = Assert.IsType<ObjectResult>(result);
            Assert.Equal(StatusCodes.Status403Forbidden, objResult.StatusCode);
        }

        [Fact]
        public void LibraryController_Info_ExposesUsbBridgeEnabledAndPort()
        {
            var fakeUsb = new FakeUsbBridgeService(enabled: true);
            var controller = new LibraryController(
                steam: null!,
                backup: null!,
                templates: null!,
                config: null!,
                hub: null!,
                logger: NullLogger<LibraryController>.Instance,
                lanIpProvider: () => "192.168.1.42",
                tailscaleIpProvider: () => "100.80.1.5",
                usbBridge: fakeUsb);

            var ok = Assert.IsType<OkObjectResult>(controller.Info());
            var info = Assert.IsType<SystemInfoResponse>(ok.Value);
            Assert.Equal("192.168.1.42", info.LanIp);
            Assert.Equal("100.80.1.5", info.TailscaleIp);
            Assert.True(info.UsbBridgeEnabled);
            Assert.Equal(PairingInfo.UsbControlPort, info.UsbControlPort);
        }

        [Fact]
        public async Task UsbBridgeService_DisabledByDefault_NeverInvokesAdb()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-svc-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var runner = new FakeAdbRunner();
            var logger = new CapturingLogger<UsbBridgeService>();

            try
            {
                using var service = new UsbBridgeService(
                    logger,
                    runner,
                    adbLocator: _ => "/fake/adb",
                    configPath: Path.Combine(tempDir, "usb-bridge.json"),
                    pollInterval: TimeSpan.FromMinutes(10));

                await service.StartAsync(CancellationToken.None);
                var status = service.GetStatus();

                Assert.False(status.Enabled);
                Assert.Equal(UsbBridgeStatusKind.Disabled, status.Kind);
                Assert.Empty(runner.Invocations);
                await service.StopAsync(CancellationToken.None);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public async Task UsbBridgeService_ForwardsAuthorizedDevices_RemovesOnDetachOrDisable_AndRedactsSerialsInLogs()
        {
            const string rawAuthorizedSerial = "R5CT999SECRET01";
            const string rawUnauthorizedSerial = "UNAUTH888SECRET02";
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-svc-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var runner = new FakeAdbRunner();
            var logger = new CapturingLogger<UsbBridgeService>();
            var deviceListOutput =
                $"List of devices attached\n{rawAuthorizedSerial}\tdevice\n{rawUnauthorizedSerial}\tunauthorized\n";

            runner.Handler = args =>
            {
                if (args.Length == 1 && args[0] == "devices")
                {
                    return new AdbProcessResult(0, deviceListOutput, string.Empty);
                }

                return new AdbProcessResult(0, string.Empty, string.Empty);
            };

            try
            {
                using var service = new UsbBridgeService(
                    logger,
                    runner,
                    adbLocator: _ => "/fake/adb",
                    configPath: Path.Combine(tempDir, "usb-bridge.json"),
                    pollInterval: TimeSpan.FromMinutes(10));

                // 1. Enable USB bridge -> forwards ONLY the authorized device on port 4789.
                var status = await service.SetEnabledAsync(true);
                Assert.True(status.Enabled);
                Assert.Equal(UsbBridgeStatusKind.Connected, status.Kind);
                Assert.Equal(1, status.ForwardedDeviceCount);
                Assert.Equal(1, status.UnauthorizedDeviceCount);

                Assert.Contains(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", rawAuthorizedSerial, "reverse", "tcp:4789", "tcp:4789" }));
                Assert.DoesNotContain(runner.Invocations, inv =>
                    inv.Args.Contains(rawUnauthorizedSerial));

                // 2. Disable USB bridge -> removes reverse rule cleanly.
                var disabledStatus = await service.SetEnabledAsync(false);
                Assert.False(disabledStatus.Enabled);
                Assert.Equal(UsbBridgeStatusKind.Disabled, disabledStatus.Kind);
                Assert.Equal(0, disabledStatus.ForwardedDeviceCount);
                Assert.Contains(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", rawAuthorizedSerial, "reverse", "--remove", "tcp:4789" }));

                // 3. Re-enable and detach device -> removes reverse rule on detach.
                runner.Invocations.Clear();
                await service.SetEnabledAsync(true);
                deviceListOutput = "List of devices attached\n";
                await service.SyncOnceAsync();
                Assert.Contains(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", rawAuthorizedSerial, "reverse", "--remove", "tcp:4789" }));
                Assert.Equal(UsbBridgeStatusKind.WaitingForDevice, service.GetStatus().Kind);

                // 4. Verify zero raw Android serials ever appear in server logs.
                Assert.NotEmpty(logger.Messages);
                foreach (var msg in logger.Messages)
                {
                    Assert.DoesNotContain(rawAuthorizedSerial, msg, StringComparison.OrdinalIgnoreCase);
                    Assert.DoesNotContain(rawUnauthorizedSerial, msg, StringComparison.OrdinalIgnoreCase);
                }

                await service.StopAsync(CancellationToken.None);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public void FormatUsbStatusText_ReturnsLocalizedTextForAllStates()
        {
            foreach (UsbBridgeStatusKind kind in Enum.GetValues(typeof(UsbBridgeStatusKind)))
            {
                var status = new UsbBridgeStatus(
                    Enabled: kind != UsbBridgeStatusKind.Disabled,
                    AdbAvailable: kind != UsbBridgeStatusKind.AdbMissing,
                    AdbPath: null,
                    UsbControlPort: PairingInfo.UsbControlPort,
                    ForwardedDeviceCount: kind == UsbBridgeStatusKind.Connected ? 1 : 0,
                    UnauthorizedDeviceCount: kind == UsbBridgeStatusKind.WaitingForAuthorization ? 1 : 0,
                    Kind: kind);

                var text = UsbBridgeService.FormatStatusText(status);
                Assert.False(string.IsNullOrWhiteSpace(text));
            }
        }

        private sealed class AsyncFakeAdbRunner : IAdbProcessRunner
        {
            private readonly object _gate = new();
            public List<(string AdbPath, string[] Args)> Invocations { get; } = new();
            public Func<string, string[], CancellationToken, Task<AdbProcessResult>> Handler { get; set; } =
                (_, _, _) => Task.FromResult(new AdbProcessResult(0, string.Empty, string.Empty));

            public Task<AdbProcessResult> RunAsync(
                string adbPath,
                IReadOnlyList<string> arguments,
                TimeSpan timeout,
                CancellationToken cancellationToken)
            {
                var args = arguments.ToArray();
                lock (_gate)
                {
                    Invocations.Add((adbPath, args));
                }

                return Handler(adbPath, args, cancellationToken);
            }
        }

        [Theory]
        [InlineData(1)]
        [InlineData(3)]
        public async Task UsbBridgeService_SteadyState_CachesAdbPath_AndSkipsRedundantReverseSpawns(int deviceCount)
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-steady-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var runner = new FakeAdbRunner();
            var logger = new CapturingLogger<UsbBridgeService>();
            var now = new DateTimeOffset(2026, 12, 25, 12, 0, 0, TimeSpan.Zero);
            var locatorCalls = 0;

            var serials = Enumerable.Range(1, deviceCount).Select(i => $"DEV00{i}").ToArray();
            var deviceListOutput = "List of devices attached\n"
                + string.Join("\n", serials.Select(s => $"{s}\tdevice")) + "\n";

            runner.Handler = args =>
            {
                if (args.Length == 1 && args[0] == "devices")
                {
                    return new AdbProcessResult(0, deviceListOutput, string.Empty);
                }

                return new AdbProcessResult(0, string.Empty, string.Empty);
            };

            try
            {
                using var service = new UsbBridgeService(
                    logger,
                    runner,
                    adbLocator: _ =>
                    {
                        locatorCalls++;
                        return "/fake/adb";
                    },
                    configPath: Path.Combine(tempDir, "usb-bridge.json"),
                    pollInterval: TimeSpan.FromMinutes(10),
                    utcNowProvider: () => now,
                    reverseVerifyInterval: TimeSpan.FromSeconds(30));

                // Tick 1 via SetEnabledAsync(true), then 9 consecutive steady-state ticks (10 ticks total, <30s elapsed).
                var status = await service.SetEnabledAsync(true);
                Assert.Equal(UsbBridgeStatusKind.Connected, status.Kind);
                Assert.Equal(deviceCount, status.ForwardedDeviceCount);

                for (var tick = 2; tick <= 10; tick++)
                {
                    now = now.AddSeconds(2);
                    await service.SyncOnceAsync();
                }

                Assert.Equal(1, locatorCalls);
                var devicesCalls = runner.Invocations.Count(inv => inv.Args.SequenceEqual(new[] { "devices" }));
                var reverseCalls = runner.Invocations.Count(inv =>
                    inv.Args.Length == 5 && inv.Args[2] == "reverse" && inv.Args[3] == "tcp:4789");

                Assert.Equal(10, devicesCalls);
                Assert.Equal(deviceCount, reverseCalls);
                Assert.Equal(10 + deviceCount, runner.Invocations.Count);

                await service.StopAsync(CancellationToken.None);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public async Task UsbBridgeService_InvalidatesAdbCache_OnCustomPath_MissingBinary_AndProcessStartFailure()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-cache-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var adbBinary = Path.Combine(tempDir, "adb");
            File.WriteAllText(adbBinary, "stub");

            var runner = new FakeAdbRunner();
            var logger = new CapturingLogger<UsbBridgeService>();
            var locatorCalls = 0;
            var failStartWithExitCode = false;
            var failStartWithException = false;

            runner.Handler = args =>
            {
                if (failStartWithException)
                {
                    throw new Win32Exception("No such file");
                }

                if (failStartWithExitCode)
                {
                    return new AdbProcessResult(-1, string.Empty, "Failed to start adb process.");
                }

                if (args.Length == 1 && args[0] == "devices")
                {
                    return new AdbProcessResult(0, "List of devices attached\nSERIAL1\tdevice\n", string.Empty);
                }

                return new AdbProcessResult(0, string.Empty, string.Empty);
            };

            try
            {
                using var service = new UsbBridgeService(
                    logger,
                    runner,
                    adbLocator: custom =>
                    {
                        locatorCalls++;
                        var candidate = custom ?? adbBinary;
                        return File.Exists(candidate) ? candidate : null;
                    },
                    configPath: Path.Combine(tempDir, "usb-bridge.json"),
                    pollInterval: TimeSpan.FromMinutes(10));

                // 1. Initial resolve caches path.
                await service.SetEnabledAsync(true);
                await service.SyncOnceAsync();
                Assert.Equal(1, locatorCalls);
                Assert.Equal(UsbBridgeStatusKind.Connected, service.GetStatus().Kind);

                // 2. Removing the cached binary invalidates cache on next sync.
                File.Delete(adbBinary);
                await service.SyncOnceAsync();
                Assert.Equal(2, locatorCalls);
                Assert.Equal(UsbBridgeStatusKind.AdbMissing, service.GetStatus().Kind);

                // 3. SetCustomAdbPathAsync invalidates cache and re-resolves immediately.
                var customAdb = Path.Combine(tempDir, "custom-adb");
                File.WriteAllText(customAdb, "stub");
                var customStatus = await service.SetCustomAdbPathAsync(customAdb);
                Assert.Equal(3, locatorCalls);
                Assert.Equal(customAdb, customStatus.AdbPath);
                Assert.Equal(UsbBridgeStatusKind.Connected, customStatus.Kind);

                // 4. Process start failure (exit code -1, not timed out) invalidates cache for next sync.
                failStartWithExitCode = true;
                await service.SyncOnceAsync();
                failStartWithExitCode = false;
                await service.SyncOnceAsync();
                Assert.Equal(4, locatorCalls);

                // 5. Process start failure (Win32Exception) invalidates cache for next sync.
                failStartWithException = true;
                await service.SyncOnceAsync();
                failStartWithException = false;
                await service.SyncOnceAsync();
                Assert.Equal(5, locatorCalls);

                await service.StopAsync(CancellationToken.None);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public async Task UsbBridgeService_ThrottlesMissingAdbProbes_UntilIntervalOrExplicitAction()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-throttle-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var runner = new FakeAdbRunner();
            var logger = new CapturingLogger<UsbBridgeService>();
            var now = new DateTimeOffset(2026, 12, 25, 12, 0, 0, TimeSpan.Zero);
            var locatorCalls = 0;

            try
            {
                using var service = new UsbBridgeService(
                    logger,
                    runner,
                    adbLocator: _ =>
                    {
                        locatorCalls++;
                        return null;
                    },
                    configPath: Path.Combine(tempDir, "usb-bridge.json"),
                    pollInterval: TimeSpan.FromMinutes(10),
                    utcNowProvider: () => now,
                    missingAdbProbeInterval: TimeSpan.FromSeconds(30));

                var status = await service.SetEnabledAsync(true);
                Assert.Equal(UsbBridgeStatusKind.AdbMissing, status.Kind);
                Assert.Equal(1, locatorCalls);

                // Before 30s elapses, SyncOnceAsync does not re-probe disk.
                now = now.AddSeconds(3);
                await service.SyncOnceAsync();
                now = now.AddSeconds(26);
                await service.SyncOnceAsync();
                Assert.Equal(1, locatorCalls);

                // At 30s elapsed, SyncOnceAsync re-probes.
                now = now.AddSeconds(1);
                await service.SyncOnceAsync();
                Assert.Equal(2, locatorCalls);

                // Immediately after, throttled again.
                now = now.AddSeconds(3);
                await service.SyncOnceAsync();
                Assert.Equal(2, locatorCalls);

                // Explicit user action bypasses throttle immediately.
                await service.SetCustomAdbPathAsync("/missing/adb");
                Assert.Equal(3, locatorCalls);

                await service.StopAsync(CancellationToken.None);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public async Task UsbBridgeService_PeriodicVerify_RestoresMissingReverseRule_AndSkipsIntactRule()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-verify-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var runner = new FakeAdbRunner();
            var logger = new CapturingLogger<UsbBridgeService>();
            var now = new DateTimeOffset(2026, 12, 25, 12, 0, 0, TimeSpan.Zero);

            const string serialIntact = "INTACT01";
            const string serialDropped = "DROPPED02";
            var deviceListOutput = $"List of devices attached\n{serialIntact}\tdevice\n{serialDropped}\tdevice\n";

            runner.Handler = args =>
            {
                if (args.Length == 1 && args[0] == "devices")
                {
                    return new AdbProcessResult(0, deviceListOutput, string.Empty);
                }

                if (args.Length == 4 && args[2] == "reverse" && args[3] == "--list")
                {
                    return args[1] == serialIntact
                        ? new AdbProcessResult(0, "UsbFfs tcp:4789 tcp:4789\n", string.Empty)
                        : new AdbProcessResult(0, string.Empty, string.Empty);
                }

                return new AdbProcessResult(0, string.Empty, string.Empty);
            };

            try
            {
                using var service = new UsbBridgeService(
                    logger,
                    runner,
                    adbLocator: _ => "/fake/adb",
                    configPath: Path.Combine(tempDir, "usb-bridge.json"),
                    pollInterval: TimeSpan.FromMinutes(10),
                    utcNowProvider: () => now,
                    reverseVerifyInterval: TimeSpan.FromSeconds(30));

                await service.SetEnabledAsync(true);
                runner.Invocations.Clear();

                // Before 30s: no verify and no reverse calls.
                now = now.AddSeconds(15);
                await service.SyncOnceAsync();
                Assert.DoesNotContain(runner.Invocations, inv => inv.Args.Contains("reverse"));

                // At 30s: verify runs for both, but reverse is re-applied ONLY for serialDropped.
                runner.Invocations.Clear();
                now = now.AddSeconds(15);
                await service.SyncOnceAsync();

                Assert.Contains(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", serialIntact, "reverse", "--list" }));
                Assert.Contains(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", serialDropped, "reverse", "--list" }));
                Assert.DoesNotContain(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", serialIntact, "reverse", "tcp:4789", "tcp:4789" }));
                Assert.Contains(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", serialDropped, "reverse", "tcp:4789", "tcp:4789" }));

                await service.StopAsync(CancellationToken.None);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public async Task UsbBridgeService_DaemonRestart_TriggersVerificationAndRestoresReverseRule()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-daemon-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var runner = new FakeAdbRunner();
            var logger = new CapturingLogger<UsbBridgeService>();
            var now = new DateTimeOffset(2026, 12, 25, 12, 0, 0, TimeSpan.Zero);

            const string serial = "DAEMON01";
            var deviceListOutput = $"List of devices attached\n{serial}\tdevice\n";

            runner.Handler = args =>
            {
                if (args.Length == 1 && args[0] == "devices")
                {
                    return new AdbProcessResult(0, deviceListOutput, string.Empty);
                }

                if (args.Length == 4 && args[2] == "reverse" && args[3] == "--list")
                {
                    // After daemon restart, reverse rules are gone.
                    return new AdbProcessResult(0, string.Empty, string.Empty);
                }

                return new AdbProcessResult(0, string.Empty, string.Empty);
            };

            try
            {
                using var service = new UsbBridgeService(
                    logger,
                    runner,
                    adbLocator: _ => "/fake/adb",
                    configPath: Path.Combine(tempDir, "usb-bridge.json"),
                    pollInterval: TimeSpan.FromMinutes(10),
                    utcNowProvider: () => now,
                    reverseVerifyInterval: TimeSpan.FromSeconds(30));

                await service.SetEnabledAsync(true);
                runner.Invocations.Clear();

                // Simulate ADB daemon restart just 3 seconds later (well before 30s cadence).
                now = now.AddSeconds(3);
                deviceListOutput =
                    $"* daemon not running; starting now at tcp:5037\n* daemon started successfully\nList of devices attached\n{serial}\tdevice\n";
                await service.SyncOnceAsync();

                Assert.Contains(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", serial, "reverse", "--list" }));
                Assert.Contains(runner.Invocations, inv =>
                    inv.Args.SequenceEqual(new[] { "-s", serial, "reverse", "tcp:4789", "tcp:4789" }));
                Assert.Equal(UsbBridgeStatusKind.Connected, service.GetStatus().Kind);

                await service.StopAsync(CancellationToken.None);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public async Task UsbBridgeService_SetEnabledFalse_StopAsync_AndSetCustomPath_CancelInFlightAdbImmediately()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-cancel-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var logger = new CapturingLogger<UsbBridgeService>();

            try
            {
                // 1. SetEnabledAsync(false) cancels blocked SyncOnceAsync immediately.
                {
                    var runner = new AsyncFakeAdbRunner();
                    var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    var blockDevices = false;

                    runner.Handler = async (_, args, ct) =>
                    {
                        if (blockDevices && args.Length == 1 && args[0] == "devices")
                        {
                            entered.TrySetResult();
                            try
                            {
                                await Task.Delay(TimeSpan.FromSeconds(10), ct);
                            }
                            catch (OperationCanceledException)
                            {
                                cancelled.TrySetResult();
                                throw;
                            }
                        }

                        return new AdbProcessResult(0, "List of devices attached\n", string.Empty);
                    };

                    using var service = new UsbBridgeService(
                        logger,
                        runner,
                        adbLocator: _ => "/fake/adb",
                        configPath: Path.Combine(tempDir, "usb-bridge-1.json"),
                        pollInterval: TimeSpan.FromMinutes(10));

                    await service.SetEnabledAsync(true);
                    blockDevices = true;

                    var inFlightSync = service.SyncOnceAsync();
                    await entered.Task.WaitAsync(TimeSpan.FromSeconds(2));

                    var sw = Stopwatch.StartNew();
                    var disabledStatus = await service.SetEnabledAsync(false);
                    sw.Stop();

                    await cancelled.Task.WaitAsync(TimeSpan.FromSeconds(2));
                    await inFlightSync.WaitAsync(TimeSpan.FromSeconds(2));

                    Assert.Equal(UsbBridgeStatusKind.Disabled, disabledStatus.Kind);
                    Assert.True(sw.Elapsed < TimeSpan.FromSeconds(1),
                        $"SetEnabledAsync(false) took {sw.Elapsed.TotalMilliseconds:F0}ms instead of cancelling immediately.");
                }

                // 2. StopAsync cancels blocked SyncOnceAsync immediately.
                {
                    var runner = new AsyncFakeAdbRunner();
                    var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    var blockDevices = false;

                    runner.Handler = async (_, args, ct) =>
                    {
                        if (blockDevices && args.Length == 1 && args[0] == "devices")
                        {
                            entered.TrySetResult();
                            try
                            {
                                await Task.Delay(TimeSpan.FromSeconds(10), ct);
                            }
                            catch (OperationCanceledException)
                            {
                                cancelled.TrySetResult();
                                throw;
                            }
                        }

                        return new AdbProcessResult(0, "List of devices attached\n", string.Empty);
                    };

                    using var service = new UsbBridgeService(
                        logger,
                        runner,
                        adbLocator: _ => "/fake/adb",
                        configPath: Path.Combine(tempDir, "usb-bridge-2.json"),
                        pollInterval: TimeSpan.FromMinutes(10));

                    await service.SetEnabledAsync(true);
                    blockDevices = true;

                    var inFlightSync = service.SyncOnceAsync();
                    await entered.Task.WaitAsync(TimeSpan.FromSeconds(2));

                    var sw = Stopwatch.StartNew();
                    await service.StopAsync(CancellationToken.None);
                    sw.Stop();

                    await cancelled.Task.WaitAsync(TimeSpan.FromSeconds(2));
                    await inFlightSync.WaitAsync(TimeSpan.FromSeconds(2));

                    Assert.True(sw.Elapsed < TimeSpan.FromSeconds(1),
                        $"StopAsync took {sw.Elapsed.TotalMilliseconds:F0}ms instead of cancelling immediately.");
                }

                // 3. SetCustomAdbPathAsync cancels blocked SyncOnceAsync immediately and resolves new path.
                {
                    var runner = new AsyncFakeAdbRunner();
                    var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

                    runner.Handler = async (adbPath, args, ct) =>
                    {
                        if (adbPath == "/slow/adb" && args.Length == 1 && args[0] == "devices")
                        {
                            entered.TrySetResult();
                            try
                            {
                                await Task.Delay(TimeSpan.FromSeconds(10), ct);
                            }
                            catch (OperationCanceledException)
                            {
                                cancelled.TrySetResult();
                                throw;
                            }
                        }

                        return new AdbProcessResult(0, "List of devices attached\n", string.Empty);
                    };

                    using var service = new UsbBridgeService(
                        logger,
                        runner,
                        adbLocator: custom => custom ?? "/fast/adb",
                        configPath: Path.Combine(tempDir, "usb-bridge-3.json"),
                        pollInterval: TimeSpan.FromMinutes(10));

                    await service.SetEnabledAsync(true);
                    var slowTask = service.SetCustomAdbPathAsync("/slow/adb");
                    await entered.Task.WaitAsync(TimeSpan.FromSeconds(2));

                    var sw = Stopwatch.StartNew();
                    var updated = await service.SetCustomAdbPathAsync("/new/adb");
                    sw.Stop();

                    await cancelled.Task.WaitAsync(TimeSpan.FromSeconds(2));
                    await slowTask.WaitAsync(TimeSpan.FromSeconds(2));

                    Assert.Equal("/new/adb", updated.AdbPath);
                    Assert.Equal("/new/adb", service.GetStatus().AdbPath);
                    Assert.True(sw.Elapsed < TimeSpan.FromSeconds(1),
                        $"SetCustomAdbPathAsync took {sw.Elapsed.TotalMilliseconds:F0}ms instead of cancelling immediately.");

                    await service.StopAsync(CancellationToken.None);
                }
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }

        [Fact]
        public async Task UsbBridgeService_SkipsOverlappingBackgroundPollCycles()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"cmd-usb-overlap-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tempDir);
            var runner = new AsyncFakeAdbRunner();
            var logger = new CapturingLogger<UsbBridgeService>();
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var blockNext = false;

            runner.Handler = async (_, args, ct) =>
            {
                if (blockNext && args.Length == 1 && args[0] == "devices")
                {
                    entered.TrySetResult();
                    await release.Task.WaitAsync(ct);
                }

                return new AdbProcessResult(0, "List of devices attached\n", string.Empty);
            };

            try
            {
                using var service = new UsbBridgeService(
                    logger,
                    runner,
                    adbLocator: _ => "/fake/adb",
                    configPath: Path.Combine(tempDir, "usb-bridge.json"),
                    pollInterval: TimeSpan.FromMinutes(10));

                await service.SetEnabledAsync(true);
                runner.Invocations.Clear();
                blockNext = true;

                var firstBgPoll = service.SyncOnceAsync(CancellationToken.None, isBackgroundPoll: true, forceAdbProbe: false);
                await entered.Task.WaitAsync(TimeSpan.FromSeconds(2));

                // Second overlapping background poll should return immediately without spawning adb.
                await service.SyncOnceAsync(CancellationToken.None, isBackgroundPoll: true, forceAdbProbe: false);
                Assert.Single(runner.Invocations);

                release.TrySetResult();
                await firstBgPoll.WaitAsync(TimeSpan.FromSeconds(2));
                await service.StopAsync(CancellationToken.None);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }
    }
}
