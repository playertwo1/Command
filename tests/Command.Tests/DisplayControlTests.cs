using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Reflection;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Actions.Providers;
using Command.Auth;
using Command.Controllers;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class DisplayControlTests
    {
        private sealed class FakeDisplayAdapter : IDisplayControlAdapter
        {
            public bool InteractiveSession { get; set; } = true;
            public string ProjectionMode { get; set; } = DisplayProjectionModes.Extend;
            public List<DisplayMonitorStateDto> Displays { get; } = new()
            {
                new DisplayMonitorStateDto
                {
                    MonitorId = "wmi:laptop-panel",
                    FriendlyName = "Tela integrada",
                    IsPrimary = true,
                    IsInternal = true,
                    ControlMethod = DisplayControlMethods.Wmi,
                    SupportsBrightness = true,
                    Brightness = 70
                },
                new DisplayMonitorStateDto
                {
                    MonitorId = "ddcci:DISPLAY2",
                    FriendlyName = "Dell U2720Q",
                    IsPrimary = false,
                    IsInternal = false,
                    ControlMethod = DisplayControlMethods.Ddcci,
                    SupportsBrightness = true,
                    Brightness = 50
                },
                new DisplayMonitorStateDto
                {
                    MonitorId = "display:DISPLAY3",
                    FriendlyName = "TV Sala",
                    IsPrimary = false,
                    IsInternal = false,
                    ControlMethod = DisplayControlMethods.Unsupported,
                    SupportsBrightness = false,
                    Brightness = null,
                    UnsupportedReason = "Monitor sem suporte a DDC/CI."
                }
            };

            public List<(string MonitorId, int Brightness)> BrightnessCalls { get; } = new();
            public List<string> ModeCalls { get; } = new();
            public int GetDisplaysCount => Volatile.Read(ref _getDisplaysCount);
            public int GetProjectionModeCount => Volatile.Read(ref _getProjectionModeCount);
            public Func<string, int, (bool Success, int AppliedBrightness, string? ErrorMessage)>? OnTrySetBrightness { get; set; }

            private int _getDisplaysCount;
            private int _getProjectionModeCount;

            public bool HasValidInteractiveSession() => InteractiveSession;

            public IReadOnlyList<DisplayMonitorStateDto> GetDisplays()
            {
                Interlocked.Increment(ref _getDisplaysCount);
                return Displays.ToList();
            }

            public string GetProjectionMode()
            {
                Interlocked.Increment(ref _getProjectionModeCount);
                return ProjectionMode;
            }

            public bool TrySetBrightness(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
            {
                if (OnTrySetBrightness != null)
                {
                    var custom = OnTrySetBrightness(monitorId, brightness);
                    appliedBrightness = custom.AppliedBrightness;
                    errorMessage = custom.ErrorMessage;
                    if (custom.Success)
                    {
                        var customTarget = Displays.FirstOrDefault(d => string.Equals(d.MonitorId, monitorId, StringComparison.OrdinalIgnoreCase));
                        if (customTarget != null)
                        {
                            customTarget.Brightness = appliedBrightness;
                        }

                        BrightnessCalls.Add((monitorId, appliedBrightness));
                    }

                    return custom.Success;
                }

                appliedBrightness = brightness;
                errorMessage = null;
                var target = Displays.FirstOrDefault(d => string.Equals(d.MonitorId, monitorId, StringComparison.OrdinalIgnoreCase));
                if (target == null || !target.SupportsBrightness)
                {
                    errorMessage = "Monitor não suportado.";
                    return false;
                }

                target.Brightness = brightness;
                BrightnessCalls.Add((monitorId, brightness));
                return true;
            }

            public bool TrySetProjectionMode(string mode, out string? errorMessage)
            {
                errorMessage = null;
                ProjectionMode = mode;
                ModeCalls.Add(mode);
                return true;
            }
        }

        private static (Mock<IHubContext<DeckHub>> HubMock, Mock<IClientProxy> AllClientsMock) CreateHubMock()
        {
            var allClients = new Mock<IClientProxy>();
            allClients
                .Setup(c => c.SendCoreAsync(It.IsAny<string>(), It.IsAny<object?[]>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);
            var clients = new Mock<IHubClients>();
            clients.Setup(c => c.All).Returns(allClients.Object);
            var hub = new Mock<IHubContext<DeckHub>>();
            hub.Setup(h => h.Clients).Returns(clients.Object);
            return (hub, allClients);
        }

        private static DisplayController CreateController(IDisplayControlService service, string authType = "PairedDevice", string role = "FullControl")
        {
            var claims = new List<Claim> { new("device_id", "dev-1") };
            if (authType != "ApiKey")
            {
                claims.Add(new Claim("device_role", role));
            }

            var controller = new DisplayController(service)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        User = new ClaimsPrincipal(new ClaimsIdentity(claims, authType))
                    }
                }
            };
            return controller;
        }

        [Fact]
        public void DisplayController_EnforcesAuthSchemesAndFullControlPolicyOnWrites()
        {
            var controllerAttr = typeof(DisplayController).GetCustomAttribute<AuthorizeAttribute>();
            Assert.NotNull(controllerAttr);
            Assert.Equal("PairedDevice,ApiKey", controllerAttr!.AuthenticationSchemes);

            var getStateAttr = typeof(DisplayController).GetMethod(nameof(DisplayController.GetState))!
                .GetCustomAttribute<AuthorizeAttribute>();
            Assert.Null(getStateAttr);

            var setBrightnessAttr = typeof(DisplayController).GetMethod(nameof(DisplayController.SetBrightness))!
                .GetCustomAttribute<AuthorizeAttribute>();
            Assert.NotNull(setBrightnessAttr);
            Assert.Equal(AuthPolicies.FullControl, setBrightnessAttr!.Policy);

            var setModeAttr = typeof(DisplayController).GetMethod(nameof(DisplayController.SetMode))!
                .GetCustomAttribute<AuthorizeAttribute>();
            Assert.NotNull(setModeAttr);
            Assert.Equal(AuthPolicies.FullControl, setModeAttr!.Policy);
        }

        [Fact]
        public void GetState_ReflectsViewerOnlyVsFullControlCanModify()
        {
            var service = new DisplayControlService();

            var viewerController = CreateController(service, role: "ViewerOnly");
            var viewerOk = Assert.IsType<OkObjectResult>(viewerController.GetState().Result);
            var viewerState = Assert.IsType<DisplayStateDto>(viewerOk.Value);
            Assert.False(viewerState.CanModify);
            Assert.NotEmpty(viewerState.Displays);

            var fullController = CreateController(service, role: "FullControl");
            var fullOk = Assert.IsType<OkObjectResult>(fullController.GetState().Result);
            var fullState = Assert.IsType<DisplayStateDto>(fullOk.Value);
            Assert.True(fullState.CanModify);
        }

        [Theory]
        [InlineData(-1)]
        [InlineData(101)]
        [InlineData(999)]
        public async Task SetBrightness_RejectsOutOfRangeValues_WithBadRequest(int brightness)
        {
            var service = new DisplayControlService();
            var controller = CreateController(service);

            var actionResult = await controller.SetBrightness(new SetDisplayBrightnessRequest
            {
                MonitorId = "all",
                Brightness = brightness
            });

            var bad = Assert.IsType<BadRequestObjectResult>(actionResult.Result);
            var dto = Assert.IsType<DisplayControlResultDto>(bad.Value);
            Assert.False(dto.Success);
            Assert.Equal("INVALID_BRIGHTNESS", dto.ErrorCode);
        }

        [Fact]
        public async Task SetBrightness_RejectsUnknownAndUnsupportedMonitors_WithBadRequest()
        {
            var adapter = new FakeDisplayAdapter();
            var service = new DisplayControlService(adapter: adapter);
            var controller = CreateController(service);

            var unknownResult = await controller.SetBrightness(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:NON_EXISTENT",
                Brightness = 50
            });
            var unknownBad = Assert.IsType<BadRequestObjectResult>(unknownResult.Result);
            Assert.Equal("UNKNOWN_MONITOR", Assert.IsType<DisplayControlResultDto>(unknownBad.Value).ErrorCode);

            var unsupportedResult = await controller.SetBrightness(new SetDisplayBrightnessRequest
            {
                MonitorId = "display:DISPLAY3",
                Brightness = 50
            });
            var unsupportedBad = Assert.IsType<BadRequestObjectResult>(unsupportedResult.Result);
            Assert.Equal("BRIGHTNESS_UNSUPPORTED", Assert.IsType<DisplayControlResultDto>(unsupportedBad.Value).ErrorCode);
        }

        [Fact]
        public async Task SetBrightness_UpdatesSingleOrAllControllableDisplays_AndBroadcastsSignalR()
        {
            var adapter = new FakeDisplayAdapter();
            var (hubMock, allClientsMock) = CreateHubMock();
            var service = new DisplayControlService(adapter: adapter, hubContext: hubMock.Object);
            var controller = CreateController(service);

            var singleResult = await controller.SetBrightness(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 35
            });
            var singleOk = Assert.IsType<OkObjectResult>(singleResult.Result);
            var singleDto = Assert.IsType<DisplayControlResultDto>(singleOk.Value);
            Assert.True(singleDto.Success);
            Assert.Equal(35, adapter.Displays[1].Brightness);

            var allResult = await controller.SetBrightness(new SetDisplayBrightnessRequest
            {
                MonitorId = "all",
                Brightness = 80
            });
            Assert.IsType<OkObjectResult>(allResult.Result);
            Assert.Equal(80, adapter.Displays[0].Brightness);
            Assert.Equal(80, adapter.Displays[1].Brightness);
            Assert.Null(adapter.Displays[2].Brightness);

            allClientsMock.Verify(
                c => c.SendCoreAsync(
                    DisplayControlService.StateEvent,
                    It.Is<object?[]>(args => args.Length == 1 && args[0] is DisplayStateDto),
                    It.IsAny<CancellationToken>()),
                Times.Exactly(2));
        }

        [Theory]
        [InlineData("internal")]
        [InlineData("clone")]
        [InlineData("extend")]
        [InlineData("external")]
        public async Task SetMode_AcceptsAllowlistedModes_RecordsJob_InvalidatesCache_AndBroadcasts(string mode)
        {
            var adapter = new FakeDisplayAdapter();
            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);
            var captureMock = new Mock<IDesktopCaptureProvider>();
            var (hubMock, allClientsMock) = CreateHubMock();
            var service = new DisplayControlService(
                adapter: adapter,
                jobHistory: jobHistory,
                captureProvider: captureMock.Object,
                hubContext: hubMock.Object);
            var controller = CreateController(service);

            var actionResult = await controller.SetMode(new SetDisplayModeRequest { Mode = mode });
            var ok = Assert.IsType<OkObjectResult>(actionResult.Result);
            var dto = Assert.IsType<DisplayControlResultDto>(ok.Value);

            Assert.True(dto.Success);
            Assert.Equal(mode, dto.DisplayState?.ProjectionMode);
            Assert.False(string.IsNullOrWhiteSpace(dto.JobId));
            Assert.Single(adapter.ModeCalls, mode);
            captureMock.Verify(c => c.InvalidateDisplayCache(), Times.Once);

            var jobs = jobHistory.GetJobs(limit: 10);
            Assert.Contains(jobs, j => j.Id == dto.JobId && j.ActionType == "display.set_mode" && j.Status == "succeeded");

            allClientsMock.Verify(
                c => c.SendCoreAsync(
                    DisplayControlService.StateEvent,
                    It.Is<object?[]>(args => args.Length == 1 && args[0] is DisplayStateDto),
                    It.IsAny<CancellationToken>()),
                Times.Once);
        }

        [Theory]
        [InlineData("")]
        [InlineData("duplicate")]
        [InlineData("displayswitch.exe /extend")]
        [InlineData("invalid")]
        public async Task SetMode_RejectsNonAllowlistedModes_WithBadRequest(string invalidMode)
        {
            var adapter = new FakeDisplayAdapter();
            var service = new DisplayControlService(adapter: adapter);
            var controller = CreateController(service);

            var actionResult = await controller.SetMode(new SetDisplayModeRequest { Mode = invalidMode });
            var bad = Assert.IsType<BadRequestObjectResult>(actionResult.Result);
            var dto = Assert.IsType<DisplayControlResultDto>(bad.Value);

            Assert.False(dto.Success);
            Assert.Equal("INVALID_DISPLAY_MODE", dto.ErrorCode);
            Assert.Empty(adapter.ModeCalls);
        }

        [Fact]
        public async Task SimulatedMode_WorksSafelyWhenAllowNativeExecutionIsFalse()
        {
            var captureMock = new Mock<IDesktopCaptureProvider>();
            var service = new DisplayControlService(captureProvider: captureMock.Object);
            Assert.False(service.AllowNativeExecution);

            var initial = service.GetState();
            Assert.Equal("ready", initial.State);
            Assert.Equal(2, initial.Displays.Count);

            var bRes = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "wmi:internal-0",
                Brightness = 42
            });
            Assert.True(bRes.Success);
            Assert.Equal("simulated", bRes.Status);
            Assert.Equal(42, bRes.DisplayState!.Displays[0].Brightness);

            var mRes = await service.SetDisplayModeAsync(new SetDisplayModeRequest { Mode = "external" });
            Assert.True(mRes.Success);
            Assert.Equal("simulated", mRes.Status);
            Assert.Equal("external", mRes.DisplayState!.ProjectionMode);
            captureMock.Verify(c => c.InvalidateDisplayCache(), Times.Once);
        }

        [Fact]
        public async Task NativeAdapter_GuardsAgainstMissingInteractiveSession()
        {
            var adapter = new FakeDisplayAdapter { InteractiveSession = false };
            var service = new DisplayControlService(adapter: adapter);

            var state = service.GetState();
            Assert.Equal("no_interactive_session", state.State);
            Assert.False(state.CanModify);

            var bRes = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "all",
                Brightness = 50
            });
            Assert.False(bRes.Success);
            Assert.Equal("NO_INTERACTIVE_SESSION", bRes.ErrorCode);

            var mRes = await service.SetDisplayModeAsync(new SetDisplayModeRequest { Mode = "clone" });
            Assert.False(mRes.Success);
            Assert.Equal("NO_INTERACTIVE_SESSION", mRes.ErrorCode);
        }

        [Fact]
        public void CapabilitiesController_AdvertisesDisplayControl()
        {
            var controller = new CapabilitiesController
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        User = new ClaimsPrincipal(new ClaimsIdentity(
                            new[] { new Claim("device_id", "dev-1"), new Claim("device_role", "FullControl") },
                            "PairedDevice"))
                    }
                }
            };

            var ok = Assert.IsType<OkObjectResult>(controller.Get().Result);
            var manifest = Assert.IsType<CapabilitiesManifest>(ok.Value);
            Assert.True(manifest.Capabilities.TryGetValue("display.control", out var entry));
            Assert.True(entry!.Supported);
            Assert.True(entry.Authorized);
        }

        [Fact]
        public async Task WindowsProvider_ExposesAndExecutesSetDisplayModeAndSetBrightness()
        {
            var (hubMock, _) = CreateHubMock();
            var displayService = new DisplayControlService();
            using var provider = new WindowsProvider(
                hubMock.Object,
                NullLogger<WindowsProvider>.Instance,
                displayService);

            var schema = provider.Describe();
            var opField = schema.Fields.First(f => f.Key == "operation");
            Assert.Contains(opField.Options!, o => o.Value == "setDisplayMode");
            Assert.Contains(opField.Options!, o => o.Value == "setBrightness");

            await provider.ExecuteAsync(new Command.Actions.ActionContext(
                new DeckAction
                {
                    Type = "windows",
                    Parameters = new Dictionary<string, string>
                    {
                        ["operation"] = "setDisplayMode",
                        ["displayMode"] = "internal"
                    }
                },
                null,
                (_, _) => Task.CompletedTask));
            Assert.Equal("internal", displayService.GetState().ProjectionMode);

            await provider.ExecuteAsync(new Command.Actions.ActionContext(
                new DeckAction
                {
                    Type = "windows",
                    Parameters = new Dictionary<string, string>
                    {
                        ["operation"] = "setBrightness",
                        ["monitorId"] = "all",
                        ["brightness"] = "25"
                    }
                },
                null,
                (_, _) => Task.CompletedTask));
            Assert.All(displayService.GetState().Displays, d => Assert.Equal(25, d.Brightness));
        }

        private sealed class FakeTimeProvider : TimeProvider
        {
            private long _ticks;

            public override long TimestampFrequency => TimeSpan.TicksPerSecond;

            public override long GetTimestamp() => Interlocked.Read(ref _ticks);

            public void Advance(TimeSpan delta) => Interlocked.Add(ref _ticks, delta.Ticks);
        }

        private sealed class LatencyInjectingDisplayAdapter : IDisplayControlAdapter
        {
            private readonly TimeSpan _enumerationDelay;
            private readonly TimeSpan _writeDelay;
            private readonly object _lock = new();
            private readonly List<DisplayMonitorStateDto> _displays = new()
            {
                new DisplayMonitorStateDto
                {
                    MonitorId = "wmi:laptop-panel",
                    FriendlyName = "Tela integrada",
                    IsPrimary = true,
                    IsInternal = true,
                    ControlMethod = DisplayControlMethods.Wmi,
                    SupportsBrightness = true,
                    Brightness = 70
                },
                new DisplayMonitorStateDto
                {
                    MonitorId = "ddcci:DISPLAY2",
                    FriendlyName = "Dell U2720Q",
                    IsPrimary = false,
                    IsInternal = false,
                    ControlMethod = DisplayControlMethods.Ddcci,
                    SupportsBrightness = true,
                    Brightness = 50
                }
            };

            private int _getDisplaysCount;
            private int _trySetBrightnessCount;

            public LatencyInjectingDisplayAdapter(TimeSpan enumerationDelay, TimeSpan writeDelay)
            {
                _enumerationDelay = enumerationDelay;
                _writeDelay = writeDelay;
            }

            public int GetDisplaysCount => Volatile.Read(ref _getDisplaysCount);
            public int TrySetBrightnessCount => Volatile.Read(ref _trySetBrightnessCount);

            public bool HasValidInteractiveSession() => true;

            public IReadOnlyList<DisplayMonitorStateDto> GetDisplays()
            {
                Interlocked.Increment(ref _getDisplaysCount);
                Thread.Sleep(_enumerationDelay);
                lock (_lock)
                {
                    return _displays.Select(d => new DisplayMonitorStateDto
                    {
                        MonitorId = d.MonitorId,
                        FriendlyName = d.FriendlyName,
                        IsPrimary = d.IsPrimary,
                        IsInternal = d.IsInternal,
                        ControlMethod = d.ControlMethod,
                        SupportsBrightness = d.SupportsBrightness,
                        Brightness = d.Brightness,
                        UnsupportedReason = d.UnsupportedReason
                    }).ToList();
                }
            }

            public string GetProjectionMode() => DisplayProjectionModes.Extend;

            public bool TrySetBrightness(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
            {
                Interlocked.Increment(ref _trySetBrightnessCount);
                Thread.Sleep(_writeDelay);
                appliedBrightness = brightness;
                errorMessage = null;
                lock (_lock)
                {
                    var target = _displays.FirstOrDefault(d => string.Equals(d.MonitorId, monitorId, StringComparison.OrdinalIgnoreCase));
                    if (target == null)
                    {
                        errorMessage = "Monitor não encontrado.";
                        return false;
                    }

                    target.Brightness = brightness;
                    return true;
                }
            }

            public bool TrySetProjectionMode(string mode, out string? errorMessage)
            {
                errorMessage = null;
                return true;
            }
        }

        [Fact]
        public async Task SetBrightness_UsesCachedTopology_WhenWarmedByGetState_AndAppliesReturnedBrightnessInMemory()
        {
            var clock = new FakeTimeProvider();
            var adapter = new FakeDisplayAdapter
            {
                // Simulate hardware rounding 33 -> 35
                OnTrySetBrightness = (_, requested) => (true, requested == 33 ? 35 : requested, null)
            };
            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: clock,
                topologyCacheTtl: TimeSpan.FromSeconds(10));

            var initial = service.GetState();
            Assert.Equal("ready", initial.State);
            Assert.Equal(1, adapter.GetDisplaysCount);

            var r1 = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 33
            });
            Assert.True(r1.Success);
            Assert.Equal(35, r1.DisplayState!.Displays.First(d => d.MonitorId == "ddcci:DISPLAY2").Brightness);
            Assert.Equal(1, adapter.GetDisplaysCount);

            var r2 = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 80
            });
            Assert.True(r2.Success);
            Assert.Equal(80, r2.DisplayState!.Displays.First(d => d.MonitorId == "ddcci:DISPLAY2").Brightness);
            Assert.Equal(1, adapter.GetDisplaysCount);

            var cachedState = service.GetState();
            Assert.Equal(80, cachedState.Displays.First(d => d.MonitorId == "ddcci:DISPLAY2").Brightness);
            Assert.Equal(1, adapter.GetDisplaysCount);
        }

        [Fact]
        public async Task SetBrightness_ColdCache_PopulatesOnceWithinTtl_AndRefreshesAfterTtlExpires()
        {
            var clock = new FakeTimeProvider();
            var adapter = new FakeDisplayAdapter();
            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: clock,
                topologyCacheTtl: TimeSpan.FromSeconds(5));

            var first = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 40
            });
            Assert.True(first.Success);
            Assert.Equal(1, adapter.GetDisplaysCount);

            clock.Advance(TimeSpan.FromSeconds(4));
            var second = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 60
            });
            Assert.True(second.Success);
            Assert.Equal(1, adapter.GetDisplaysCount);

            clock.Advance(TimeSpan.FromSeconds(2));
            var third = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 75
            });
            Assert.True(third.Success);
            Assert.Equal(2, adapter.GetDisplaysCount);
        }

        [Fact]
        public async Task SetDisplayMode_AndLostInteractiveSession_InvalidateTopologyCache()
        {
            var clock = new FakeTimeProvider();
            var adapter = new FakeDisplayAdapter();
            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: clock,
                topologyCacheTtl: TimeSpan.FromSeconds(30));

            _ = service.GetState();
            Assert.Equal(1, adapter.GetDisplaysCount);

            var modeRes = await service.SetDisplayModeAsync(new SetDisplayModeRequest { Mode = "external" });
            Assert.True(modeRes.Success);
            int countAfterMode = adapter.GetDisplaysCount;

            // Next read must refresh hardware displays because SetDisplayModeAsync invalidated the cache.
            _ = service.GetState();
            Assert.Equal(countAfterMode + 1, adapter.GetDisplaysCount);

            // Losing interactive session must also invalidate the cache.
            adapter.InteractiveSession = false;
            var blocked = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 50
            });
            Assert.False(blocked.Success);
            Assert.Equal("NO_INTERACTIVE_SESSION", blocked.ErrorCode);

            adapter.InteractiveSession = true;
            _ = service.GetState();
            Assert.Equal(countAfterMode + 2, adapter.GetDisplaysCount);
        }

        [Fact]
        public async Task SetBrightness_UnknownMonitorInCache_RefreshesTopologyOnceAndSucceedsForHotPluggedMonitor()
        {
            var clock = new FakeTimeProvider();
            var adapter = new FakeDisplayAdapter();
            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: clock,
                topologyCacheTtl: TimeSpan.FromSeconds(30));

            _ = service.GetState();
            Assert.Equal(1, adapter.GetDisplaysCount);

            // Hot-plug a new external monitor while the topology cache is warm.
            adapter.Displays.Add(new DisplayMonitorStateDto
            {
                MonitorId = "ddcci:DISPLAY4",
                FriendlyName = "LG UltraFine",
                IsPrimary = false,
                IsInternal = false,
                ControlMethod = DisplayControlMethods.Ddcci,
                SupportsBrightness = true,
                Brightness = 45
            });

            var result = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY4",
                Brightness = 90
            });

            Assert.True(result.Success);
            Assert.Equal(2, adapter.GetDisplaysCount);
            Assert.Equal(90, result.DisplayState!.Displays.First(d => d.MonitorId == "ddcci:DISPLAY4").Brightness);
        }

        [Fact]
        public async Task SetBrightness_FailureOnCachedMonitor_RefreshesOnceAndRetriesBeforeFailing()
        {
            var clock = new FakeTimeProvider();
            int attempts = 0;
            var adapter = new FakeDisplayAdapter
            {
                OnTrySetBrightness = (_, brightness) =>
                {
                    int attempt = Interlocked.Increment(ref attempts);
                    if (attempt == 1)
                    {
                        return (false, brightness, "Handle obsoleto");
                    }

                    return (true, brightness, null);
                }
            };

            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: clock,
                topologyCacheTtl: TimeSpan.FromSeconds(30));

            _ = service.GetState();
            Assert.Equal(1, adapter.GetDisplaysCount);

            var result = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 62
            });

            Assert.True(result.Success);
            Assert.Equal(2, attempts);
            Assert.Equal(2, adapter.GetDisplaysCount);
            Assert.Equal(62, result.DisplayState!.Displays.First(d => d.MonitorId == "ddcci:DISPLAY2").Brightness);
        }

        [Fact]
        public async Task SetBrightness_DoesNotHoldSyncLockDuringAdapterIO_AndCoalescesOverlappingBurstWrites()
        {
            var clock = new FakeTimeProvider();
            using var firstWriteEntered = new ManualResetEventSlim(false);
            using var releaseFirstWrite = new ManualResetEventSlim(false);
            int writeIndex = 0;

            var adapter = new FakeDisplayAdapter
            {
                OnTrySetBrightness = (_, brightness) =>
                {
                    if (Interlocked.Increment(ref writeIndex) == 1)
                    {
                        firstWriteEntered.Set();
                        releaseFirstWrite.Wait(TimeSpan.FromSeconds(5));
                    }

                    return (true, brightness, null);
                }
            };

            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: clock,
                topologyCacheTtl: TimeSpan.FromSeconds(30));

            // Warm cache so GetState() hits in-memory state.
            _ = service.GetState();
            Assert.Equal(1, adapter.GetDisplaysCount);

            var firstTask = service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 10
            });

            Assert.True(firstWriteEntered.Wait(TimeSpan.FromSeconds(5)));

            // Verify _syncLock is NOT held during adapter I/O: GetState() must return immediately.
            var stateDuringWrite = service.GetState();
            Assert.Equal("ready", stateDuringWrite.State);

            // Enqueue 9 rapid overlapping updates while the first hardware write is in flight.
            var burstTasks = new List<Task<DisplayControlResultDto>> { firstTask };
            for (int brightness = 20; brightness <= 100; brightness += 10)
            {
                burstTasks.Add(service.SetBrightnessAsync(new SetDisplayBrightnessRequest
                {
                    MonitorId = "ddcci:DISPLAY2",
                    Brightness = brightness
                }));
            }

            releaseFirstWrite.Set();
            var results = await Task.WhenAll(burstTasks);

            Assert.All(results, r => Assert.True(r.Success));
            Assert.Equal(1, adapter.GetDisplaysCount);
            // Only the initial write (10) and the latest coalesced value (100) should hit hardware.
            Assert.Equal(2, adapter.BrightnessCalls.Count);
            Assert.Equal(10, adapter.BrightnessCalls[0].Brightness);
            Assert.Equal(100, adapter.BrightnessCalls[1].Brightness);
            Assert.Equal(100, service.GetState().Displays.First(d => d.MonitorId == "ddcci:DISPLAY2").Brightness);
        }

        [Fact]
        public async Task WaitWithTimeoutAsync_CompletesNonBlocking_OnSuccessTimeoutAndFault()
        {
            var fastTask = Task.Run(async () =>
            {
                await Task.Delay(10);
                return 42;
            });
            var (fastCompleted, fastValue) = await DdcciBrightnessController.WaitWithTimeoutAsync(
                fastTask,
                TimeSpan.FromSeconds(2));
            Assert.True(fastCompleted);
            Assert.Equal(42, fastValue);

            var slowTcs = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            var sw = Stopwatch.StartNew();
            var (slowCompleted, slowValue) = await DdcciBrightnessController.WaitWithTimeoutAsync(
                slowTcs.Task,
                TimeSpan.FromMilliseconds(40));
            sw.Stop();

            Assert.False(slowCompleted);
            Assert.Equal(0, slowValue);
            Assert.True(sw.Elapsed < TimeSpan.FromSeconds(1));

            // Faulting the timed-out task later must be observed without throwing.
            slowTcs.TrySetException(new InvalidOperationException("Simulated late DDC/CI failure"));
        }

        [Fact]
        public async Task Benchmark_CachedAsyncBrightnessDrag_ReducesGetDisplaysAndP95LatencyByOver80Percent()
        {
            // Simulated two-monitor host: GetDisplays() probes 2 monitors + WMI (450ms),
            // while a single DDC/CI write takes 200ms (baseline per write: 450 + 200 + 450 = 1100ms).
            var enumDelay = TimeSpan.FromMilliseconds(180);
            var writeDelay = TimeSpan.FromMilliseconds(20);
            const int dragUpdates = 10;

            // Measure baseline (unoptimized pattern: GetDisplays -> TrySetBrightness -> GetDisplays per update).
            var baselineAdapter = new LatencyInjectingDisplayAdapter(enumDelay, writeDelay);
            var baselineLatenciesMs = new List<double>(dragUpdates);
            for (int i = 0; i < dragUpdates; i++)
            {
                var sw = Stopwatch.StartNew();
                _ = baselineAdapter.GetDisplays();
                _ = baselineAdapter.TrySetBrightness("ddcci:DISPLAY2", 10 + (i * 5), out _, out _);
                _ = baselineAdapter.GetDisplays();
                sw.Stop();
                baselineLatenciesMs.Add(sw.Elapsed.TotalMilliseconds);
            }

            // Measure optimized DisplayControlService with warmed cache across N drag updates.
            var optimizedAdapter = new LatencyInjectingDisplayAdapter(enumDelay, writeDelay);
            using var service = new DisplayControlService(
                adapter: optimizedAdapter,
                topologyCacheTtl: TimeSpan.FromSeconds(30));

            _ = service.GetState();
            Assert.Equal(1, optimizedAdapter.GetDisplaysCount);

            var optimizedLatenciesMs = new List<double>(dragUpdates);
            for (int i = 0; i < dragUpdates; i++)
            {
                var sw = Stopwatch.StartNew();
                var res = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
                {
                    MonitorId = "ddcci:DISPLAY2",
                    Brightness = 10 + (i * 5)
                });
                sw.Stop();
                Assert.True(res.Success);
                optimizedLatenciesMs.Add(sw.Elapsed.TotalMilliseconds);
            }

            Assert.Equal(2 * dragUpdates, baselineAdapter.GetDisplaysCount);
            Assert.Equal(1, optimizedAdapter.GetDisplaysCount);

            double baselineP50 = Percentile(baselineLatenciesMs, 0.50);
            double baselineP95 = Percentile(baselineLatenciesMs, 0.95);
            double optimizedP50 = Percentile(optimizedLatenciesMs, 0.50);
            double optimizedP95 = Percentile(optimizedLatenciesMs, 0.95);

            Assert.True(
                optimizedP50 < baselineP50 * 0.20,
                $"Expected >80% p50 latency drop. Baseline p50={baselineP50:F1}ms, Optimized p50={optimizedP50:F1}ms");
            Assert.True(
                optimizedP95 < baselineP95 * 0.20,
                $"Expected >80% p95 latency drop. Baseline p95={baselineP95:F1}ms, Optimized p95={optimizedP95:F1}ms");
        }

        private static double Percentile(List<double> values, double percentile)
        {
            var sorted = values.OrderBy(v => v).ToArray();
            int index = (int)Math.Ceiling(percentile * sorted.Length) - 1;
            return sorted[Math.Clamp(index, 0, sorted.Length - 1)];
        }

        [Fact]
        public void ReconcileDisplays_ExternalPrimaryNonDdcci_DeduplicatesInternalPanelAndPreservesExternalPrimary()
        {
            var wmiDisplays = new List<DisplayMonitorStateDto>
            {
                new()
                {
                    MonitorId = "wmi:ACPI\\PANEL0",
                    FriendlyName = "Tela integrada",
                    IsPrimary = true,
                    IsInternal = true,
                    ControlMethod = DisplayControlMethods.Wmi,
                    SupportsBrightness = true,
                    Brightness = 70
                }
            };

            var hMonitors = new List<DisplayReconciler.EnumeratedMonitorInfo>
            {
                new("DISPLAY1", null, IsPrimary: false, DdcciProbed: false, DdcciSupported: false, DdcciBrightness: 0),
                new("DISPLAY2", "Monitor HDMI", IsPrimary: true, DdcciProbed: true, DdcciSupported: false, DdcciBrightness: 0)
            };

            var deviceInternalMap = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase)
            {
                ["DISPLAY1"] = true,
                ["DISPLAY2"] = false
            };

            var reconciled = DisplayReconciler.ReconcileDisplays(wmiDisplays, hMonitors, deviceInternalMap);

            Assert.Equal(2, reconciled.Count);
            var internalPanel = Assert.Single(reconciled, d => d.MonitorId == "wmi:ACPI\\PANEL0");
            Assert.False(internalPanel.IsPrimary);
            Assert.True(internalPanel.IsInternal);

            var externalPrimary = Assert.Single(reconciled, d => d.MonitorId == "display:DISPLAY2");
            Assert.True(externalPrimary.IsPrimary);
            Assert.False(externalPrimary.IsInternal);
            Assert.Equal(DisplayControlMethods.Unsupported, externalPrimary.ControlMethod);
        }

        [Fact]
        public void InferProjectionModeFromActivePaths_MapsInternalExternalExtendCloneAndEmpty()
        {
            const uint outputInternal = 0x80000000u;
            const uint outputHdmi = 5u;

            Assert.Equal(
                DisplayProjectionModes.Unknown,
                DisplayTopologyController.InferProjectionModeFromActivePaths(Array.Empty<DisplayTopologyController.ActiveDisplayPathSummary>()));

            Assert.Equal(
                DisplayProjectionModes.Internal,
                DisplayTopologyController.InferProjectionModeFromActivePaths(new[]
                {
                    new DisplayTopologyController.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 10, OutputTechnology: outputInternal)
                }));

            Assert.Equal(
                DisplayProjectionModes.External,
                DisplayTopologyController.InferProjectionModeFromActivePaths(new[]
                {
                    new DisplayTopologyController.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 20, OutputTechnology: outputHdmi)
                }));

            Assert.Equal(
                DisplayProjectionModes.Extend,
                DisplayTopologyController.InferProjectionModeFromActivePaths(new[]
                {
                    new DisplayTopologyController.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 10, OutputTechnology: outputInternal),
                    new DisplayTopologyController.ActiveDisplayPathSummary(1, 0, SourceId: 1, TargetId: 20, OutputTechnology: outputHdmi)
                }));

            Assert.Equal(
                DisplayProjectionModes.Clone,
                DisplayTopologyController.InferProjectionModeFromActivePaths(new[]
                {
                    new DisplayTopologyController.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 10, OutputTechnology: outputInternal),
                    new DisplayTopologyController.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 20, OutputTechnology: outputHdmi)
                }));
        }

        [Fact]
        public void TryRunDdcciOperationForHandle_BlocksConcurrentCallAfterTimeoutUntilInFlightExits()
        {
            var ddcci = new DdcciBrightnessController(ddcciTimeout: TimeSpan.FromMilliseconds(40));
            using var releaseGate = new ManualResetEventSlim(false);
            var handle = new IntPtr(12345);

            bool firstOk = ddcci.TryRunDdcciOperationForHandle(
                handle,
                () =>
                {
                    releaseGate.Wait(TimeSpan.FromSeconds(5));
                    return 42;
                },
                out _,
                out bool firstTimedOut,
                out bool firstBusy);

            Assert.False(firstOk);
            Assert.True(firstTimedOut);
            Assert.False(firstBusy);

            // Second call on same handle while first is still running must be rejected as busy
            bool secondExecuted = false;
            bool secondOk = ddcci.TryRunDdcciOperationForHandle(
                handle,
                () =>
                {
                    secondExecuted = true;
                    return 99;
                },
                out _,
                out bool secondTimedOut,
                out bool secondBusy);

            Assert.False(secondOk);
            Assert.False(secondTimedOut);
            Assert.True(secondBusy);
            Assert.False(secondExecuted);

            // Release the pending call and verify the handle becomes available again
            releaseGate.Set();
            bool thirdOk = false;
            int thirdResult = 0;
            for (int attempt = 0; attempt < 25; attempt++)
            {
                if (ddcci.TryRunDdcciOperationForHandle(handle, () => 77, out thirdResult, out _, out bool busy))
                {
                    thirdOk = true;
                    break;
                }
                if (busy)
                {
                    Thread.Sleep(20);
                }
            }

            Assert.True(thirdOk);
            Assert.Equal(77, thirdResult);
        }

        [Fact]
        public async Task ProbeAndReconcileAsync_ProbesSlowExternalMonitorsInParallel()
        {
            var monitors = new List<(IntPtr Handle, string DeviceName, bool IsPrimary)>
            {
                (new IntPtr(1), @"\\.\DISPLAY1", true),
                (new IntPtr(2), @"\\.\DISPLAY2", false),
                (new IntPtr(3), @"\\.\DISPLAY3", false)
            };
            var deviceInternalMap = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase)
            {
                ["DISPLAY1"] = false,
                ["DISPLAY2"] = false,
                ["DISPLAY3"] = false
            };

            var sw = Stopwatch.StartNew();
            var displays = await DisplayReconciler.ProbeAndReconcileAsync(
                Array.Empty<DisplayMonitorStateDto>(),
                monitors,
                deviceInternalMap,
                async (handle, ct) =>
                {
                    await Task.Delay(100, ct);
                    return (true, true, (int)handle * 20, $"Monitor {handle}");
                });
            sw.Stop();

            Assert.Equal(3, displays.Count);
            Assert.Equal("ddcci:DISPLAY1", displays[0].MonitorId);
            Assert.Equal("ddcci:DISPLAY2", displays[1].MonitorId);
            Assert.Equal("ddcci:DISPLAY3", displays[2].MonitorId);
            Assert.True(sw.ElapsedMilliseconds < 250, $"Expected parallel probes < 250ms, took {sw.ElapsedMilliseconds}ms");
        }

        [Fact]
        public async Task DdcciBrightnessController_AllowsMonitorBWriteWhileMonitorAProbes_AndRejectsConcurrentMonitorAAsBusy()
        {
            var ddcci = new DdcciBrightnessController(ddcciTimeout: TimeSpan.FromSeconds(2));
            var handleA = new IntPtr(1001);
            var handleB = new IntPtr(1002);
            using var monitorAStarted = new ManualResetEventSlim(false);
            using var releaseMonitorA = new ManualResetEventSlim(false);

            var probeATask = ddcci.TryRunDdcciOperationForHandleAsync(
                handleA,
                () =>
                {
                    monitorAStarted.Set();
                    releaseMonitorA.Wait(TimeSpan.FromSeconds(5));
                    return 55;
                },
                CancellationToken.None);

            Assert.True(monitorAStarted.Wait(TimeSpan.FromSeconds(2)));

            // Concurrent write on monitor B must complete immediately without waiting for monitor A.
            var writeB = await ddcci.TryRunDdcciOperationForHandleAsync(
                handleB,
                () => 80,
                CancellationToken.None);
            Assert.True(writeB.Completed);
            Assert.False(writeB.Busy);
            Assert.Equal(80, writeB.Result);

            // Concurrent call on monitor A must be rejected atomically as busy.
            var concurrentA = await ddcci.TryRunDdcciOperationForHandleAsync(
                handleA,
                () => 99,
                CancellationToken.None);
            Assert.False(concurrentA.Completed);
            Assert.True(concurrentA.Busy);

            releaseMonitorA.Set();
            var resultA = await probeATask;
            Assert.True(resultA.Completed);
            Assert.Equal(55, resultA.Result);
        }

        [Fact]
        public async Task ProbeAndReconcileAsync_SkipsDdcciProbeForInternalPanelWhenWmiExists()
        {
            var wmiDisplays = new List<DisplayMonitorStateDto>
            {
                new()
                {
                    MonitorId = "wmi:ACPI\\PANEL0",
                    FriendlyName = "Tela integrada",
                    IsPrimary = true,
                    IsInternal = true,
                    ControlMethod = DisplayControlMethods.Wmi,
                    SupportsBrightness = true,
                    Brightness = 75
                }
            };
            var monitors = new List<(IntPtr Handle, string DeviceName, bool IsPrimary)>
            {
                (new IntPtr(10), @"\\.\DISPLAY1", false),
                (new IntPtr(20), @"\\.\DISPLAY2", true)
            };
            var deviceInternalMap = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase)
            {
                ["DISPLAY1"] = true,
                ["DISPLAY2"] = false
            };

            var probedHandles = new List<IntPtr>();
            var displays = await DisplayReconciler.ProbeAndReconcileAsync(
                wmiDisplays,
                monitors,
                deviceInternalMap,
                (handle, _) =>
                {
                    lock (probedHandles)
                    {
                        probedHandles.Add(handle);
                    }
                    return Task.FromResult((true, true, 65, (string?)"Dell U2720Q"));
                });

            Assert.Single(probedHandles, new IntPtr(20));
            Assert.Equal(2, displays.Count);
            Assert.Equal("wmi:ACPI\\PANEL0", displays[0].MonitorId);
            Assert.False(displays[0].IsPrimary);
            Assert.Equal("ddcci:DISPLAY2", displays[1].MonitorId);
            Assert.True(displays[1].IsPrimary);
            Assert.Equal(65, displays[1].Brightness);
        }

        private sealed class SnapshotTrackingAsyncAdapter : IAsyncDisplayControlAdapter
        {
            private readonly List<DisplayMonitorStateDto> _displays = new()
            {
                new DisplayMonitorStateDto
                {
                    MonitorId = "ddcci:DISPLAY2",
                    FriendlyName = "Dell U2720Q",
                    IsPrimary = true,
                    IsInternal = false,
                    ControlMethod = DisplayControlMethods.Ddcci,
                    SupportsBrightness = true,
                    Brightness = 50
                }
            };

            public string ProjectionMode { get; set; } = DisplayProjectionModes.Extend;
            public int GetDisplaysCalls;
            public int GetProjectionModeCalls;
            public int GetTopologySnapshotCalls;
            public int GetTopologySnapshotAsyncCalls;

            public bool HasValidInteractiveSession() => true;

            public IReadOnlyList<DisplayMonitorStateDto> GetDisplays()
            {
                Interlocked.Increment(ref GetDisplaysCalls);
                return _displays.ToList();
            }

            public Task<IReadOnlyList<DisplayMonitorStateDto>> GetDisplaysAsync(CancellationToken cancellationToken = default) =>
                Task.FromResult(GetDisplays());

            public string GetProjectionMode()
            {
                Interlocked.Increment(ref GetProjectionModeCalls);
                return ProjectionMode;
            }

            public Task<string> GetProjectionModeAsync(CancellationToken cancellationToken = default) =>
                Task.FromResult(GetProjectionMode());

            public (IReadOnlyList<DisplayMonitorStateDto> Displays, string ProjectionMode) GetTopologySnapshot()
            {
                Interlocked.Increment(ref GetTopologySnapshotCalls);
                return (_displays.ToList(), ProjectionMode);
            }

            public Task<(IReadOnlyList<DisplayMonitorStateDto> Displays, string ProjectionMode)> GetTopologySnapshotAsync(CancellationToken cancellationToken = default)
            {
                Interlocked.Increment(ref GetTopologySnapshotAsyncCalls);
                return Task.FromResult<(IReadOnlyList<DisplayMonitorStateDto>, string)>((_displays.ToList(), ProjectionMode));
            }

            public bool TrySetBrightness(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
            {
                appliedBrightness = brightness;
                errorMessage = null;
                _displays[0].Brightness = brightness;
                return true;
            }

            public Task<(bool Success, int AppliedBrightness, string? ErrorMessage)> TrySetBrightnessAsync(string monitorId, int brightness, CancellationToken cancellationToken = default)
            {
                _displays[0].Brightness = brightness;
                return Task.FromResult<(bool, int, string?)>((true, brightness, null));
            }

            public bool TrySetProjectionMode(string mode, out string? errorMessage)
            {
                errorMessage = null;
                ProjectionMode = mode;
                return true;
            }

            public Task<(bool Success, string? ErrorMessage)> TrySetProjectionModeAsync(string mode, CancellationToken cancellationToken = default)
            {
                ProjectionMode = mode;
                return Task.FromResult<(bool, string?)>((true, null));
            }
        }

        [Fact]
        public async Task DisplayControlService_UsesCombinedTopologySnapshot_InsteadOfSequentialGetDisplaysAndGetProjectionMode()
        {
            var adapter = new SnapshotTrackingAsyncAdapter();
            using var service = new DisplayControlService(adapter: adapter);

            var brightnessRes = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 65
            });
            Assert.True(brightnessRes.Success);
            Assert.Equal(1, adapter.GetTopologySnapshotAsyncCalls);
            Assert.Equal(0, adapter.GetDisplaysCalls);
            Assert.Equal(0, adapter.GetProjectionModeCalls);

            var modeRes = await service.SetDisplayModeAsync(new SetDisplayModeRequest { Mode = "external" });
            Assert.True(modeRes.Success);
            Assert.Equal(2, adapter.GetTopologySnapshotAsyncCalls);
            Assert.Equal(0, adapter.GetDisplaysCalls);
            Assert.Equal(0, adapter.GetProjectionModeCalls);
        }

        [Fact]
        public async Task Benchmark_ParallelExternalDdcciProbes_OutperformsSequentialBaseline()
        {
            const int perMonitorDelayMs = 80;
            var monitors = new List<(IntPtr Handle, string DeviceName, bool IsPrimary)>
            {
                (new IntPtr(1), @"\\.\DISPLAY1", true),
                (new IntPtr(2), @"\\.\DISPLAY2", false),
                (new IntPtr(3), @"\\.\DISPLAY3", false)
            };
            var deviceInternalMap = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase)
            {
                ["DISPLAY1"] = false,
                ["DISPLAY2"] = false,
                ["DISPLAY3"] = false
            };

            // Sequential baseline
            var seqSw = Stopwatch.StartNew();
            foreach (var mon in monitors)
            {
                await Task.Delay(perMonitorDelayMs);
            }
            seqSw.Stop();

            // Parallel post-fix
            var parSw = Stopwatch.StartNew();
            var displays = await DisplayReconciler.ProbeAndReconcileAsync(
                Array.Empty<DisplayMonitorStateDto>(),
                monitors,
                deviceInternalMap,
                async (handle, ct) =>
                {
                    await Task.Delay(perMonitorDelayMs, ct);
                    return (true, true, 50, $"External {handle}");
                });
            parSw.Stop();

            Assert.Equal(3, displays.Count);
            Assert.True(
                parSw.ElapsedMilliseconds < seqSw.ElapsedMilliseconds * 0.75,
                $"Expected parallel ({parSw.ElapsedMilliseconds}ms) to beat sequential ({seqSw.ElapsedMilliseconds}ms)");
        }

        [Fact]
        public void TriggerService_ValidateAndNormalize_RejectsInvalidWeekdaysAndAcceptsValidTokens()
        {
            var tempDir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"cmd-trig-{Guid.NewGuid():N}");
            System.IO.Directory.CreateDirectory(tempDir);
            try
            {
                var configService = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance, tempDir);
                var profile = configService.GetProfiles().First();
                var safeButton = new DeckButton
                {
                    Id = "btn-safe-weekday",
                    Label = "Teste",
                    Row = 0,
                    Column = 0,
                    Action = new DeckAction
                    {
                        Type = "media",
                        Parameters = new Dictionary<string, string> { ["command"] = "play_pause" }
                    }
                };
                profile.Buttons.Add(safeButton);
                configService.SaveProfile(profile);

                using var triggerService = new TriggerService(
                    configService,
                    new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, Array.Empty<IActionProvider>()),
                    new StepConditionEvaluator(),
                    new ProtectedScheduleService(),
                    logger: NullLogger<TriggerService>.Instance,
                    storagePath: System.IO.Path.Combine(tempDir, "triggers.json"));

                Assert.Throws<ArgumentException>(() => triggerService.Upsert(new DeckTrigger(
                    Id: "",
                    Name: "Dia inválido",
                    Enabled: true,
                    EventType: "schedule",
                    ButtonId: safeButton.Id,
                    ProfileId: profile.Id,
                    TargetApp: null,
                    ScheduleTime: "09:00",
                    Weekdays: "seg,funday")));

                var created = triggerService.Upsert(new DeckTrigger(
                    Id: "",
                    Name: "Dias válidos",
                    Enabled: true,
                    EventType: "schedule",
                    ButtonId: safeButton.Id,
                    ProfileId: profile.Id,
                    TargetApp: null,
                    ScheduleTime: "09:00",
                    Weekdays: "seg,ter,qua"));

                Assert.Equal("seg,ter,qua", created.Weekdays);
            }
            finally
            {
                if (System.IO.Directory.Exists(tempDir))
                {
                    System.IO.Directory.Delete(tempDir, recursive: true);
                }
            }
        }
    }
}
