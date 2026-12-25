using System;
using System.Collections.Generic;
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
            public int GetDisplaysCalls { get; private set; }
            public int GetProjectionModeCalls { get; private set; }

            public bool HasValidInteractiveSession() => InteractiveSession;

            public IReadOnlyList<DisplayMonitorStateDto> GetDisplays()
            {
                GetDisplaysCalls++;
                return Displays.ToList();
            }

            public string GetProjectionMode()
            {
                GetProjectionModeCalls++;
                return ProjectionMode;
            }

            public bool TrySetBrightness(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
            {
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

        private sealed class ManualTimeProvider : TimeProvider
        {
            private long _ticks = TimeSpan.TicksPerSecond * 1000;
            private DateTimeOffset _utcNow = new(2026, 1, 1, 12, 0, 0, TimeSpan.Zero);

            public void Advance(TimeSpan delta)
            {
                _ticks += delta.Ticks;
                _utcNow = _utcNow.Add(delta);
            }

            public override long TimestampFrequency => TimeSpan.TicksPerSecond;
            public override long GetTimestamp() => _ticks;
            public override DateTimeOffset GetUtcNow() => _utcNow;
        }

        [Fact]
        public async Task SetBrightness_OnWarmCache_AvoidsRedundantEnumerationsAndProjectionQueries()
        {
            var adapter = new FakeDisplayAdapter();
            var time = new ManualTimeProvider();
            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: time,
                cacheTtl: TimeSpan.FromSeconds(10));

            // Warm cache via GetState
            var initial = service.GetState();
            Assert.Equal(1, adapter.GetDisplaysCalls);
            Assert.Equal(1, adapter.GetProjectionModeCalls);
            Assert.Equal(DisplayProjectionModes.Extend, initial.ProjectionMode);

            var r1 = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 40
            });
            var r2 = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY2",
                Brightness = 65
            });

            Assert.True(r1.Success);
            Assert.True(r2.Success);
            Assert.Equal(1, adapter.GetDisplaysCalls);
            Assert.Equal(1, adapter.GetProjectionModeCalls);
            Assert.Equal(65, r2.DisplayState!.Displays.Single(d => d.MonitorId == "ddcci:DISPLAY2").Brightness);
            Assert.Equal(DisplayProjectionModes.Extend, r2.DisplayState.ProjectionMode);
        }

        [Fact]
        public async Task SetBrightness_OnColdCache_EnumeratesOnceAndNeverQueriesProjectionMode()
        {
            var adapter = new FakeDisplayAdapter();
            var time = new ManualTimeProvider();
            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: time,
                cacheTtl: TimeSpan.FromSeconds(10));

            var r1 = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "wmi:laptop-panel",
                Brightness = 55
            });
            var r2 = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "wmi:laptop-panel",
                Brightness = 85
            });

            Assert.True(r1.Success);
            Assert.True(r2.Success);
            Assert.Equal(1, adapter.GetDisplaysCalls);
            Assert.Equal(0, adapter.GetProjectionModeCalls);
            Assert.Equal(85, r2.DisplayState!.Displays.Single(d => d.MonitorId == "wmi:laptop-panel").Brightness);
        }

        [Fact]
        public async Task SetDisplayMode_InvalidatesCacheAndRefreshesDisplaysAndProjectionOnce()
        {
            var adapter = new FakeDisplayAdapter();
            var time = new ManualTimeProvider();
            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: time,
                cacheTtl: TimeSpan.FromSeconds(10));

            _ = service.GetState();
            Assert.Equal(1, adapter.GetDisplaysCalls);
            Assert.Equal(1, adapter.GetProjectionModeCalls);

            var modeRes = await service.SetDisplayModeAsync(new SetDisplayModeRequest { Mode = "clone" });
            Assert.True(modeRes.Success);
            Assert.Equal("clone", modeRes.DisplayState!.ProjectionMode);
            Assert.Equal(2, adapter.GetDisplaysCalls);
            Assert.Equal(2, adapter.GetProjectionModeCalls);
        }

        [Fact]
        public async Task SetBrightness_UnknownMonitorOnWarmCache_InvalidatesAndDetectsNewDisplay()
        {
            var adapter = new FakeDisplayAdapter();
            var time = new ManualTimeProvider();
            using var service = new DisplayControlService(
                adapter: adapter,
                timeProvider: time,
                cacheTtl: TimeSpan.FromSeconds(10));

            _ = service.GetState();
            Assert.Equal(1, adapter.GetDisplaysCalls);

            // Simulate newly plugged monitor after cache warmed
            adapter.Displays.Add(new DisplayMonitorStateDto
            {
                MonitorId = "ddcci:DISPLAY4",
                FriendlyName = "LG UltraFine",
                IsPrimary = false,
                IsInternal = false,
                ControlMethod = DisplayControlMethods.Ddcci,
                SupportsBrightness = true,
                Brightness = 50
            });

            var res = await service.SetBrightnessAsync(new SetDisplayBrightnessRequest
            {
                MonitorId = "ddcci:DISPLAY4",
                Brightness = 90
            });
            Assert.True(res.Success);
            Assert.Equal(2, adapter.GetDisplaysCalls);
            Assert.Equal(90, res.DisplayState!.Displays.Single(d => d.MonitorId == "ddcci:DISPLAY4").Brightness);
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

            var hMonitors = new List<WindowsDisplayControlAdapter.EnumeratedMonitorInfo>
            {
                new("DISPLAY1", null, IsPrimary: false, DdcciProbed: false, DdcciSupported: false, DdcciBrightness: 0),
                new("DISPLAY2", "Monitor HDMI", IsPrimary: true, DdcciProbed: true, DdcciSupported: false, DdcciBrightness: 0)
            };

            var deviceInternalMap = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase)
            {
                ["DISPLAY1"] = true,
                ["DISPLAY2"] = false
            };

            var reconciled = WindowsDisplayControlAdapter.ReconcileDisplays(wmiDisplays, hMonitors, deviceInternalMap);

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
                WindowsDisplayControlAdapter.InferProjectionModeFromActivePaths(Array.Empty<WindowsDisplayControlAdapter.ActiveDisplayPathSummary>()));

            Assert.Equal(
                DisplayProjectionModes.Internal,
                WindowsDisplayControlAdapter.InferProjectionModeFromActivePaths(new[]
                {
                    new WindowsDisplayControlAdapter.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 10, OutputTechnology: outputInternal)
                }));

            Assert.Equal(
                DisplayProjectionModes.External,
                WindowsDisplayControlAdapter.InferProjectionModeFromActivePaths(new[]
                {
                    new WindowsDisplayControlAdapter.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 20, OutputTechnology: outputHdmi)
                }));

            Assert.Equal(
                DisplayProjectionModes.Extend,
                WindowsDisplayControlAdapter.InferProjectionModeFromActivePaths(new[]
                {
                    new WindowsDisplayControlAdapter.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 10, OutputTechnology: outputInternal),
                    new WindowsDisplayControlAdapter.ActiveDisplayPathSummary(1, 0, SourceId: 1, TargetId: 20, OutputTechnology: outputHdmi)
                }));

            Assert.Equal(
                DisplayProjectionModes.Clone,
                WindowsDisplayControlAdapter.InferProjectionModeFromActivePaths(new[]
                {
                    new WindowsDisplayControlAdapter.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 10, OutputTechnology: outputInternal),
                    new WindowsDisplayControlAdapter.ActiveDisplayPathSummary(1, 0, SourceId: 0, TargetId: 20, OutputTechnology: outputHdmi)
                }));
        }

        [Fact]
        public void TryRunDdcciOperationForHandle_BlocksConcurrentCallAfterTimeoutUntilInFlightExits()
        {
            using var adapter = new WindowsDisplayControlAdapter(ddcciTimeout: TimeSpan.FromMilliseconds(40));
            using var releaseGate = new ManualResetEventSlim(false);
            var handle = new IntPtr(12345);

            bool firstOk = adapter.TryRunDdcciOperationForHandle(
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
            bool secondOk = adapter.TryRunDdcciOperationForHandle(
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
                if (adapter.TryRunDdcciOperationForHandle(handle, () => 77, out thirdResult, out _, out bool busy))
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
