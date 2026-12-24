using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public sealed class TriggerServiceTests : IDisposable
    {
        private readonly string _tempDir;

        public TriggerServiceTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "command-trigger-tests-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
        }

        public void Dispose()
        {
            try
            {
                if (Directory.Exists(_tempDir))
                {
                    Directory.Delete(_tempDir, recursive: true);
                }
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
        }

        private sealed class FakeTimeProvider : TimeProvider
        {
            private DateTimeOffset _now;
            public FakeTimeProvider(DateTimeOffset start) => _now = start;
            public void Advance(TimeSpan delta) => _now = _now.Add(delta);
            public void Set(DateTimeOffset value) => _now = value;
            public override DateTimeOffset GetUtcNow() => _now;
        }

        private sealed class RecordingProvider : IActionProvider
        {
            public string Type { get; }
            public List<(DeckAction Action, string? ButtonId, bool Confirmed)> Calls { get; } = new();
            public ActionExecutionResult? FailureToReport { get; set; }

            public RecordingProvider(string type = "fake")
            {
                Type = type;
            }

            public ActionSchema Describe() => new() { Type = Type, Title = Type };

            public Task ExecuteAsync(Command.Actions.ActionContext context)
            {
                Calls.Add((context.Action, context.ButtonId, context.Confirmed));
                if (FailureToReport != null)
                {
                    context.ReportFailure(FailureToReport);
                }
                return Task.CompletedTask;
            }
        }

        private (
            TriggerService Service,
            StreamDeckConfigService Config,
            ButtonToggleService Toggles,
            RecordingProvider Provider,
            FakeTimeProvider Clock) CreateHarness(
                Func<IReadOnlySet<string>>? processProvider = null,
                DateTimeOffset? startUtc = null,
                Func<DateTime>? localNow = null,
                StepConditionEvaluator? conditionEvaluator = null,
                DeckProfile? seedProfile = null)
        {
            var clock = new FakeTimeProvider(startUtc ?? new DateTimeOffset(2026, 12, 21, 9, 0, 0, TimeSpan.Zero));
            var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance, _tempDir);
            if (seedProfile != null)
            {
                config.SaveProfile(seedProfile);
            }

            var toggles = new ButtonToggleService(NullLogger<ButtonToggleService>.Instance);
            var provider = new RecordingProvider("fake");
            var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { provider });
            var conditions = conditionEvaluator ?? new StepConditionEvaluator(
                toggles: toggles,
                localNow: localNow ?? (() => clock.GetUtcNow().DateTime));
            var scheduleGuard = new ProtectedScheduleService(clock);

            var service = new TriggerService(
                config,
                toggles,
                executor,
                conditions,
                scheduleGuard,
                NullLogger<TriggerService>.Instance,
                baseDir: _tempDir,
                processProvider: processProvider ?? (() => new HashSet<string>(StringComparer.OrdinalIgnoreCase)),
                timeProvider: clock,
                localNow: localNow ?? (() => clock.GetUtcNow().DateTime),
                pollInterval: TimeSpan.FromMilliseconds(50),
                subscribeToPowerEvents: false);

            return (service, config, toggles, provider, clock);
        }

        private static DeckProfile MakeProfile(string profileId, string buttonId, DeckAction? action = null, bool toggle = false, DeckAction? activeAction = null) =>
            new()
            {
                Id = profileId,
                Name = "Main",
                Buttons =
                {
                    new DeckButton
                    {
                        Id = buttonId,
                        Label = "Target",
                        Toggle = toggle,
                        Action = action ?? new DeckAction { Type = "fake", Parameters = new() { ["cmd"] = "run" } },
                        ActiveAction = activeAction
                    }
                }
            };

        [Fact]
        public void Save_PersistsToTriggersJson_AndSurvivesRestart()
        {
            var profile = MakeProfile("p1", "b1");
            var (service1, config, toggles, _, clock) = CreateHarness(seedProfile: profile);

            var saved = service1.Save(new DeckTrigger
            {
                Name = "Launch OBS helper",
                Enabled = true,
                Event = TriggerEventTypes.AppStart,
                Parameters = new() { ["process"] = "obs64.exe" },
                Condition = new StepCondition { Type = "weekday", Value = "mon,tue,wed,thu,fri", Negate = false },
                CooldownSeconds = 30,
                ProfileId = "p1",
                ButtonId = "b1",
                Gesture = "tap"
            });

            Assert.False(string.IsNullOrWhiteSpace(saved.Id));
            Assert.Equal("obs64", saved.Parameters["process"]);
            Assert.True(File.Exists(Path.Combine(_tempDir, "triggers.json")));

            // Recreate TriggerService to simulate host restart
            var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, Array.Empty<IActionProvider>());
            using var service2 = new TriggerService(
                config,
                toggles,
                executor,
                new StepConditionEvaluator(),
                new ProtectedScheduleService(clock),
                NullLogger<TriggerService>.Instance,
                baseDir: _tempDir,
                subscribeToPowerEvents: false);

            var reloaded = Assert.Single(service2.GetAll());
            Assert.Equal(saved.Id, reloaded.Id);
            Assert.Equal("Launch OBS helper", reloaded.Name);
            Assert.Equal("app_start", reloaded.Event);
            Assert.Equal("obs64", reloaded.Parameters["process"]);
            Assert.Equal("weekday", reloaded.Condition?.Type);
            Assert.Equal(30, reloaded.CooldownSeconds);
            Assert.Equal("p1", reloaded.ProfileId);
            Assert.Equal("b1", reloaded.ButtonId);
        }

        [Fact]
        public async Task PollOnce_AppStartAndAppExit_FireWithinOneCycle_WhenNoPhoneConnected()
        {
            // TriggerService has no DeckHub dependency and polls independently of mobile clients.
            var running = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "explorer" };
            var profile = new DeckProfile
            {
                Id = "p1",
                Name = "Stream",
                Buttons =
                {
                    new DeckButton { Id = "b-start", Label = "On Start", Action = new DeckAction { Type = "fake", Parameters = new() { ["tag"] = "started" } } },
                    new DeckButton { Id = "b-exit", Label = "On Exit", Action = new DeckAction { Type = "fake", Parameters = new() { ["tag"] = "exited" } } },
                }
            };

            var (service, _, _, provider, _) = CreateHarness(
                processProvider: () => new HashSet<string>(running, StringComparer.OrdinalIgnoreCase),
                seedProfile: profile);
            using var _ = service;

            service.Save(new DeckTrigger
            {
                Name = "OBS started",
                Event = TriggerEventTypes.AppStart,
                Parameters = new() { ["process"] = "obs64.exe" },
                ProfileId = "p1",
                ButtonId = "b-start"
            });
            service.Save(new DeckTrigger
            {
                Name = "OBS exited",
                Event = TriggerEventTypes.AppExit,
                Parameters = new() { ["process"] = "obs64" },
                ProfileId = "p1",
                ButtonId = "b-exit"
            });

            // Seed initial snapshot with only explorer running
            service.InitializeProcessSnapshot();
            Assert.Empty(provider.Calls);

            // OBS starts -> fires within 1 polling cycle
            running.Add("obs64");
            await service.PollOnceAsync();
            Assert.Single(provider.Calls);
            Assert.Equal("started", provider.Calls[0].Action.Parameters["tag"]);

            // Next poll with OBS still running -> does not refire
            await service.PollOnceAsync();
            Assert.Single(provider.Calls);

            // OBS exits -> fires exit trigger within 1 polling cycle
            running.Remove("obs64");
            await service.PollOnceAsync();
            Assert.Equal(2, provider.Calls.Count);
            Assert.Equal("exited", provider.Calls[1].Action.Parameters["tag"]);
        }

        [Fact]
        public async Task FireStartup_AndHandleResume_ExecuteTargetButtons()
        {
            var profile = new DeckProfile
            {
                Id = "p1",
                Buttons =
                {
                    new DeckButton { Id = "b-startup", Action = new DeckAction { Type = "fake", Parameters = new() { ["ev"] = "startup" } } },
                    new DeckButton { Id = "b-resume", Action = new DeckAction { Type = "fake", Parameters = new() { ["ev"] = "resume" } } },
                }
            };

            var (service, _, _, provider, _) = CreateHarness(seedProfile: profile);
            using var _ = service;

            service.Save(new DeckTrigger { Name = "Boot", Event = TriggerEventTypes.Startup, ProfileId = "p1", ButtonId = "b-startup" });
            service.Save(new DeckTrigger { Name = "Wake", Event = TriggerEventTypes.Resume, ProfileId = "p1", ButtonId = "b-resume" });

            await service.FireStartupAsync();
            Assert.Single(provider.Calls);
            Assert.Equal("startup", provider.Calls[0].Action.Parameters["ev"]);

            await service.HandleResumeAsync();
            Assert.Equal(2, provider.Calls.Count);
            Assert.Equal("resume", provider.Calls[1].Action.Parameters["ev"]);
        }

        [Fact]
        public async Task PollOnce_Schedule_FiresAtMinute_SkipsExpiredAndDuplicate()
        {
            // Monday 2026-12-21 08:29:00
            var localTime = new DateTime(2026, 12, 21, 8, 29, 0, DateTimeKind.Unspecified);
            var startUtc = new DateTimeOffset(2026, 12, 21, 8, 29, 0, TimeSpan.Zero);
            var profile = MakeProfile("p1", "b1");

            var (service, _, _, provider, clock) = CreateHarness(
                startUtc: startUtc,
                localNow: () => localTime,
                seedProfile: profile);
            using var _ = service;

            var trigger = service.Save(new DeckTrigger
            {
                Name = "Morning routine",
                Event = TriggerEventTypes.Schedule,
                Parameters = new() { ["time"] = "08:30", ["days"] = "mon,tue,wed,thu,fri" },
                CooldownSeconds = 120,
                ProfileId = "p1",
                ButtonId = "b1"
            });

            // 08:29 -> not due yet
            await service.PollOnceAsync();
            Assert.Empty(provider.Calls);

            // 08:30 -> fires once
            localTime = localTime.AddMinutes(1);
            clock.Advance(TimeSpan.FromMinutes(1));
            await service.PollOnceAsync();
            Assert.Single(provider.Calls);

            // Duplicate direct evaluation within cooldown -> suppressed
            var dupResult = await service.ExecuteTriggerAsync(trigger, isManualTest: false, scheduledForUtc: clock.GetUtcNow());
            Assert.False(dupResult.Executed);
            Assert.Equal("DUPLICATE_WITHIN_COOLDOWN", dupResult.ErrorCode);
            Assert.Single(provider.Calls);

            // Next day post-sleep wake-up 10 minutes late (08:40 for 08:30 schedule) -> expired
            localTime = new DateTime(2026, 12, 22, 8, 40, 0, DateTimeKind.Unspecified);
            clock.Set(new DateTimeOffset(2026, 12, 22, 8, 40, 0, TimeSpan.Zero));
            await service.PollOnceAsync();
            Assert.Single(provider.Calls);
            Assert.Equal("skipped_expired", service.Get(trigger.Id)?.LastStatus);
        }

        [Fact]
        public async Task ExecuteTrigger_EnforcesStepConditionFailClosed_AndNegation()
        {
            // Sunday 2026-12-20
            var sunday = new DateTime(2026, 12, 20, 10, 0, 0, DateTimeKind.Unspecified);
            var profile = MakeProfile("p1", "b1");
            var evaluator = new StepConditionEvaluator(obs: null, localNow: () => sunday);

            var (service, _, _, provider, clock) = CreateHarness(
                localNow: () => sunday,
                conditionEvaluator: evaluator,
                seedProfile: profile);
            using var _ = service;

            // 1. Weekday condition on Sunday -> false -> skipped
            var weekdayTrigger = service.Save(new DeckTrigger
            {
                Name = "Weekday only",
                Event = TriggerEventTypes.Resume,
                Condition = new StepCondition { Type = "weekday", Value = "mon,tue,wed,thu,fri" },
                ProfileId = "p1",
                ButtonId = "b1"
            });
            var r1 = await service.ExecuteTriggerAsync(weekdayTrigger, isManualTest: false, clock.GetUtcNow());
            Assert.False(r1.Executed);
            Assert.Equal("skipped_condition", r1.Status);
            Assert.Empty(provider.Calls);

            // 2. Negated obs_streaming when OBS is unavailable -> fail-closed (still false!)
            var obsTrigger = service.Save(new DeckTrigger
            {
                Name = "Not streaming",
                Event = TriggerEventTypes.Resume,
                Condition = new StepCondition { Type = "obs_streaming", Negate = true },
                ProfileId = "p1",
                ButtonId = "b1"
            });
            var r2 = await service.ExecuteTriggerAsync(obsTrigger, isManualTest: false, clock.GetUtcNow());
            Assert.False(r2.Executed);
            Assert.Equal("skipped_condition", r2.Status);
            Assert.Empty(provider.Calls);

            // 3. Negated weekday on Sunday -> true -> executes!
            var weekendTrigger = service.Save(new DeckTrigger
            {
                Name = "Weekend only",
                Event = TriggerEventTypes.Resume,
                Condition = new StepCondition { Type = "weekday", Value = "mon,tue,wed,thu,fri", Negate = true },
                ProfileId = "p1",
                ButtonId = "b1"
            });
            var r3 = await service.ExecuteTriggerAsync(weekendTrigger, isManualTest: false, clock.GetUtcNow());
            Assert.True(r3.Executed);
            Assert.True(r3.Success);
            Assert.Single(provider.Calls);
        }

        [Fact]
        public async Task ExecuteTrigger_BlocksNeedsConfirmation_WithoutMutatingToggle()
        {
            var shutdownAction = new DeckAction
            {
                Type = "windows",
                Parameters = new() { ["operation"] = "shutdown" }
            };
            var profile = MakeProfile("p1", "b-shutdown", action: shutdownAction, toggle: true);
            var (service, _, toggles, provider, clock) = CreateHarness(seedProfile: profile);
            using var _ = service;

            var trigger = service.Save(new DeckTrigger
            {
                Name = "Dangerous shutdown",
                Event = TriggerEventTypes.Startup,
                ProfileId = "p1",
                ButtonId = "b-shutdown"
            });

            var autoResult = await service.ExecuteTriggerAsync(trigger, isManualTest: false, clock.GetUtcNow());
            Assert.False(autoResult.Executed);
            Assert.Equal("CONFIRMATION_REQUIRED", autoResult.ErrorCode);
            Assert.False(toggles.IsOn("b-shutdown"));
            Assert.Empty(provider.Calls);

            var testResult = await service.TestAsync(trigger.Id);
            Assert.NotNull(testResult);
            Assert.False(testResult!.Success);
            Assert.Equal("CONFIRMATION_REQUIRED", testResult.ErrorCode);
            Assert.False(toggles.IsOn("b-shutdown"));
        }

        [Fact]
        public async Task ExecuteTrigger_ToggleButton_UsesButtonToggleServicePress()
        {
            var profile = MakeProfile(
                "p1",
                "b-toggle",
                action: new DeckAction { Type = "fake", Parameters = new() { ["state"] = "on" } },
                toggle: true,
                activeAction: new DeckAction { Type = "fake", Parameters = new() { ["state"] = "off" } });

            var (service, _, toggles, provider, clock) = CreateHarness(seedProfile: profile);
            using var _ = service;

            var trigger = service.Save(new DeckTrigger
            {
                Name = "Toggle button",
                Event = TriggerEventTypes.Resume,
                ProfileId = "p1",
                ButtonId = "b-toggle"
            });

            var first = await service.ExecuteTriggerAsync(trigger, isManualTest: false, clock.GetUtcNow());
            Assert.True(first.Success);
            Assert.True(toggles.IsOn("b-toggle"));
            Assert.Equal("on", provider.Calls[0].Action.Parameters["state"]);

            var second = await service.ExecuteTriggerAsync(trigger, isManualTest: false, clock.GetUtcNow());
            Assert.True(second.Success);
            Assert.False(toggles.IsOn("b-toggle"));
            Assert.Equal("off", provider.Calls[1].Action.Parameters["state"]);
        }

        [Fact]
        public async Task Controller_EnforcesViewerForbidden_AndReturnsStructuredTestFeedback()
        {
            var profile = MakeProfile("p1", "b1");
            var (service, _, _, provider, _) = CreateHarness(seedProfile: profile);
            using var _ = service;

            static TriggersController MakeController(TriggerService svc, ClaimsPrincipal user) =>
                new(svc)
                {
                    ControllerContext = new ControllerContext
                    {
                        HttpContext = new DefaultHttpContext { User = user }
                    }
                };

            var viewerPrincipal = new ClaimsPrincipal(new ClaimsIdentity(new[]
            {
                new Claim("device_id", "phone-viewer"),
                new Claim("device_role", "Viewer")
            }, "PairedDevice"));

            var fullControlPrincipal = new ClaimsPrincipal(new ClaimsIdentity(new[]
            {
                new Claim("device_id", "phone-admin"),
                new Claim("device_role", "FullControl")
            }, "PairedDevice"));

            var viewerController = MakeController(service, viewerPrincipal);
            var adminController = MakeController(service, fullControlPrincipal);

            // Viewer cannot save
            var forbiddenSave = viewerController.SaveTrigger(new DeckTrigger
            {
                Name = "Nope",
                Event = TriggerEventTypes.Startup,
                ProfileId = "p1",
                ButtonId = "b1"
            });
            var forbiddenObj = Assert.IsType<ObjectResult>(forbiddenSave.Result);
            Assert.Equal(403, forbiddenObj.StatusCode);

            // FullControl can save
            var saveRes = adminController.SaveTrigger(new DeckTrigger
            {
                Name = "Valid",
                Event = TriggerEventTypes.Startup,
                ProfileId = "p1",
                ButtonId = "b1"
            });
            var okSave = Assert.IsType<OkObjectResult>(saveRes.Result);
            var saved = Assert.IsType<DeckTrigger>(okSave.Value);

            // Viewer can GET, cannot DELETE or TEST
            var getRes = Assert.IsType<OkObjectResult>(viewerController.GetTriggers().Result);
            Assert.Single(Assert.IsAssignableFrom<IReadOnlyList<DeckTrigger>>(getRes.Value));
            Assert.Equal(403, Assert.IsType<ObjectResult>(viewerController.DeleteTrigger(saved.Id)).StatusCode);
            Assert.Equal(403, Assert.IsType<ObjectResult>((await viewerController.TestTrigger(saved.Id, CancellationToken.None)).Result).StatusCode);

            // FullControl test succeeds
            var testOk = await adminController.TestTrigger(saved.Id, CancellationToken.None);
            var testOkObj = Assert.IsType<OkObjectResult>(testOk.Result);
            var testPayload = Assert.IsType<TriggerExecutionResult>(testOkObj.Value);
            Assert.True(testPayload.Success);
            Assert.Single(provider.Calls);

            // Test returns structured error when action fails
            provider.FailureToReport = ActionExecutionResult.Fail("CUSTOM_FAIL", "Simulated action error");
            var testFail = await adminController.TestTrigger(saved.Id, CancellationToken.None);
            var failObj = Assert.IsType<ObjectResult>(testFail.Result);
            Assert.Equal(500, failObj.StatusCode);

            // FullControl can delete
            Assert.IsType<NoContentResult>(adminController.DeleteTrigger(saved.Id));
            Assert.IsType<NotFoundObjectResult>(adminController.DeleteTrigger(saved.Id));
        }
    }
}
