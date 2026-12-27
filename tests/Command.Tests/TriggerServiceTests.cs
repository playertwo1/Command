using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public sealed class TriggerServiceTests : IDisposable
    {
        private readonly string _tempDir;
        private readonly string _triggersPath;

        public TriggerServiceTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "command-trigger-tests-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
            _triggersPath = Path.Combine(_tempDir, "triggers.json");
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
                Func<IReadOnlySet<string>>? runningProcesses = null,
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
                executor,
                conditions,
                scheduleGuard,
                NullLogger<TriggerService>.Instance,
                storagePath: _triggersPath,
                utcNow: () => clock.GetUtcNow(),
                localNow: localNow ?? (() => clock.GetUtcNow().DateTime),
                runningProcesses: runningProcesses ?? (() => new HashSet<string>(StringComparer.OrdinalIgnoreCase)),
                pollInterval: TimeSpan.FromMilliseconds(50));

            return (service, config, toggles, provider, clock);
        }

        private static DeckProfile CreateProfileWithButtons(params DeckButton[] buttons) => new()
        {
            Id = "prof-1",
            Name = "Default",
            Buttons = buttons.ToList()
        };

        private static DeckButton CreateButton(string id, string type = "fake", Dictionary<string, string>? parameters = null) => new()
        {
            Id = id,
            Row = 0,
            Column = 0,
            Label = id,
            Action = new DeckAction
            {
                Type = type,
                Parameters = parameters ?? new Dictionary<string, string> { ["cmd"] = id }
            }
        };

        [Fact]
        public void TriggerDefinitions_PersistAcrossServiceRestart()
        {
            var profile = CreateProfileWithButtons(CreateButton("btn-1"));
            var (service1, _, _, _, _) = CreateHarness(seedProfile: profile);

            var saved = service1.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Launch OBS scene",
                Enabled: true,
                EventType: "app_start",
                ButtonId: "btn-1",
                ProfileId: "prof-1",
                TargetApp: "obs64.exe",
                CooldownSeconds: 15,
                Condition: new StepCondition { Type = "toggle_on", Target = "btn-guard" }));

            Assert.False(string.IsNullOrWhiteSpace(saved.Id));
            Assert.Equal("obs64", saved.TargetApp);
            Assert.True(File.Exists(_triggersPath));

            var (service2, _, _, _, _) = CreateHarness();
            var reloaded = service2.List();

            var loaded = Assert.Single(reloaded);
            Assert.Equal(saved.Id, loaded.Id);
            Assert.Equal("Launch OBS scene", loaded.Name);
            Assert.Equal("app_start", loaded.EventType);
            Assert.Equal("obs64", loaded.TargetApp);
            Assert.Equal("prof-1", loaded.ProfileId);
            Assert.Equal("btn-1", loaded.ButtonId);
            Assert.Equal(15, loaded.CooldownSeconds);
            Assert.NotNull(loaded.Condition);
            Assert.Equal("toggle_on", loaded.Condition!.Type);
            Assert.Equal("btn-guard", loaded.Condition.Target);
        }

        [Fact]
        public async Task AppStartAndAppExit_FireOnProcessTransitionsWithoutClients()
        {
            var currentProcesses = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "explorer" };
            var profile = CreateProfileWithButtons(
                CreateButton("btn-start"),
                CreateButton("btn-exit"));

            var (service, _, _, provider, _) = CreateHarness(
                runningProcesses: () => new HashSet<string>(currentProcesses, StringComparer.OrdinalIgnoreCase),
                seedProfile: profile);

            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "On OBS start",
                Enabled: true,
                EventType: "app_start",
                ButtonId: "btn-start",
                ProfileId: "prof-1",
                TargetApp: "obs64"));

            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "On OBS exit",
                Enabled: true,
                EventType: "app_exit",
                ButtonId: "btn-exit",
                ProfileId: "prof-1",
                TargetApp: "obs64"));

            // Initial tick seeds process snapshot without firing app_start for pre-existing processes.
            await service.EvaluateTickAsync();
            Assert.Empty(provider.Calls);

            // Process starts -> app_start fires.
            currentProcesses.Add("obs64");
            await service.EvaluateTickAsync();
            Assert.Single(provider.Calls);
            Assert.Equal("btn-start", provider.Calls[0].ButtonId);
            Assert.False(provider.Calls[0].Confirmed);

            // Steady state -> does not re-fire.
            await service.EvaluateTickAsync();
            Assert.Single(provider.Calls);

            // Process exits -> app_exit fires.
            currentProcesses.Remove("obs64");
            await service.EvaluateTickAsync();
            Assert.Equal(2, provider.Calls.Count);
            Assert.Equal("btn-exit", provider.Calls[1].ButtonId);
        }

        [Fact]
        public async Task StartupAndResumeTriggers_FireEnabledOnly()
        {
            var profile = CreateProfileWithButtons(
                CreateButton("btn-startup"),
                CreateButton("btn-resume"),
                CreateButton("btn-disabled"));

            var (service, _, _, provider, _) = CreateHarness(seedProfile: profile);

            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Startup",
                Enabled: true,
                EventType: "startup",
                ButtonId: "btn-startup",
                ProfileId: "prof-1"));

            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Resume",
                Enabled: true,
                EventType: "resume",
                ButtonId: "btn-resume",
                ProfileId: "prof-1"));

            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Disabled startup",
                Enabled: false,
                EventType: "startup",
                ButtonId: "btn-disabled",
                ProfileId: "prof-1"));

            await service.EvaluateTickAsync();
            Assert.Single(provider.Calls);
            Assert.Equal("btn-startup", provider.Calls[0].ButtonId);

            // Startup fires only once.
            await service.EvaluateTickAsync();
            Assert.Single(provider.Calls);

            await service.NotifyResumeAsync();
            Assert.Equal(2, provider.Calls.Count);
            Assert.Equal("btn-resume", provider.Calls[1].ButtonId);
        }

        [Fact]
        public async Task ScheduleTrigger_FiresWithinWindowAndDeduplicatesViaProtectedSchedule()
        {
            var localTime = new DateTime(2026, 12, 21, 9, 0, 10); // Monday 09:00:10
            var profile = CreateProfileWithButtons(CreateButton("btn-sched"));

            var (service, _, _, provider, clock) = CreateHarness(
                startUtc: new DateTimeOffset(localTime, TimeSpan.Zero),
                localNow: () => localTime,
                seedProfile: profile);

            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Morning routine",
                Enabled: true,
                EventType: "schedule",
                ButtonId: "btn-sched",
                ProfileId: "prof-1",
                ScheduleTime: "09:00",
                Weekdays: "mon",
                CooldownSeconds: 300));

            // Within window -> executes.
            await service.EvaluateTickAsync();
            Assert.Single(provider.Calls);

            // Second tick within cooldown -> suppressed by ProtectedScheduleService.
            localTime = localTime.AddSeconds(20);
            clock.Advance(TimeSpan.FromSeconds(20));
            await service.EvaluateTickAsync();
            Assert.Single(provider.Calls);

            // Beyond 2-minute late window -> skipped.
            localTime = new DateTime(2026, 12, 21, 9, 5, 0);
            clock.Set(new DateTimeOffset(localTime, TimeSpan.Zero));
            await service.EvaluateTickAsync();
            Assert.Single(provider.Calls);
        }

        [Fact]
        public async Task ConditionEvaluator_FailsClosedAndRespectsNegation()
        {
            var toggleButton = new DeckButton
            {
                Id = "btn-cond-toggle",
                Row = 0,
                Column = 1,
                Label = "Toggle",
                Action = new DeckAction { Type = "fake", Parameters = new Dictionary<string, string> { ["cmd"] = "on" } },
                ActiveAction = new DeckAction { Type = "fake", Parameters = new Dictionary<string, string> { ["cmd"] = "off" } }
            };
            var profile = CreateProfileWithButtons(
                CreateButton("btn-cond-unknown"),
                toggleButton);

            var (service, _, toggles, provider, _) = CreateHarness(seedProfile: profile);

            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Unknown condition",
                Enabled: true,
                EventType: "resume",
                ButtonId: "btn-cond-unknown",
                ProfileId: "prof-1",
                Condition: new StepCondition { Type = "non_existent_condition" }));

            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Toggle condition",
                Enabled: true,
                EventType: "resume",
                ButtonId: "btn-cond-toggle",
                ProfileId: "prof-1",
                Condition: new StepCondition { Type = "toggle_on", Target = "btn-cond-toggle" }));

            // Unknown condition fails closed, toggle is false -> neither executes.
            await service.NotifyResumeAsync();
            Assert.Empty(provider.Calls);

            // Turn toggle on -> second trigger executes.
            _ = toggles.Press(toggleButton);
            await service.NotifyResumeAsync();
            Assert.Single(provider.Calls);
            Assert.Equal("btn-cond-toggle", provider.Calls[0].ButtonId);
        }

        [Fact]
        public void DestructiveWindowsActions_AreBlockedAtValidationAndExecution()
        {
            var shutdownButton = CreateButton(
                "btn-shutdown",
                type: "windows",
                parameters: new Dictionary<string, string> { ["operation"] = "shutdown" });
            var profile = CreateProfileWithButtons(shutdownButton);

            var (service, _, _, _, _) = CreateHarness(seedProfile: profile);

            Assert.Throws<ArgumentException>(() => service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Auto shutdown",
                Enabled: true,
                EventType: "startup",
                ButtonId: "btn-shutdown",
                ProfileId: "prof-1")));

            Assert.True(TriggerService.IsDestructiveAction(shutdownButton.Action));
        }

        [Fact]
        public async Task TriggersController_CrudAndTestEndpointsWorkEndToEnd()
        {
            var profile = CreateProfileWithButtons(CreateButton("btn-1"));
            var (service, _, _, provider, _) = CreateHarness(seedProfile: profile);
            var controller = new TriggersController(service);

            var createResult = controller.Create(new DeckTrigger(
                Id: string.Empty,
                Name: "Test trigger",
                Enabled: true,
                EventType: "startup",
                ButtonId: "btn-1",
                ProfileId: "prof-1"));
            var created = Assert.IsType<CreatedResult>(createResult);
            var trigger = Assert.IsType<DeckTrigger>(created.Value);

            var toggleResult = controller.SetEnabled(trigger.Id, new SetTriggerEnabledRequest { Enabled = false });
            var toggledOk = Assert.IsType<OkObjectResult>(toggleResult);
            Assert.False(Assert.IsType<DeckTrigger>(toggledOk.Value).Enabled);

            var testResult = await controller.Test(trigger.Id, CancellationToken.None);
            var testOk = Assert.IsType<OkObjectResult>(testResult);
            var execution = Assert.IsType<TriggerExecutionResult>(testOk.Value);
            Assert.True(execution.Success);
            Assert.Single(provider.Calls);

            var missingTest = await controller.Test("does-not-exist", CancellationToken.None);
            Assert.IsType<NotFoundObjectResult>(missingTest);

            var deleteResult = controller.Delete(trigger.Id);
            Assert.IsType<NoContentResult>(deleteResult);
            Assert.Empty(service.List());
        }

        [Fact]
        public async Task EvaluateTickAsync_DoesNotEnumerateProcesses_WhenNoEnabledProcessTriggersExist()
        {
            var profile = CreateProfileWithButtons(CreateButton("btn-1"));
            var processEnumCalls = 0;
            var localTime = new DateTime(2026, 12, 21, 9, 0, 0);
            var (service, _, _, provider, _) = CreateHarness(
                runningProcesses: () =>
                {
                    Interlocked.Increment(ref processEnumCalls);
                    return new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "obs64" };
                },
                localNow: () => localTime,
                seedProfile: profile);

            // 1. No triggers at all.
            await service.EvaluateTickAsync();
            Assert.Equal(0, processEnumCalls);

            // 2. Disabled process trigger only.
            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Disabled app_start",
                Enabled: false,
                EventType: "app_start",
                ButtonId: "btn-1",
                ProfileId: "prof-1",
                TargetApp: "obs64"));
            await service.EvaluateTickAsync();
            Assert.Equal(0, processEnumCalls);

            // 3. Enabled schedule trigger only -> schedule fires, processes still not enumerated.
            service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Morning schedule",
                Enabled: true,
                EventType: "schedule",
                ButtonId: "btn-1",
                ProfileId: "prof-1",
                ScheduleTime: "09:00"));
            await service.EvaluateTickAsync();
            Assert.Equal(0, processEnumCalls);
            Assert.Single(provider.Calls);
        }

        [Fact]
        public async Task ProcessTriggers_ReseedBaselineAfterDisableAndReEnable()
        {
            var profile = CreateProfileWithButtons(CreateButton("btn-1"));
            var processes = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "notepad" };
            var processEnumCalls = 0;
            var (service, _, _, provider, _) = CreateHarness(
                runningProcesses: () =>
                {
                    Interlocked.Increment(ref processEnumCalls);
                    return new HashSet<string>(processes, StringComparer.OrdinalIgnoreCase);
                },
                seedProfile: profile);

            var trigger = service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "OBS start",
                Enabled: true,
                EventType: "app_start",
                ButtonId: "btn-1",
                ProfileId: "prof-1",
                TargetApp: "obs64"));

            // Seed baseline with notepad only.
            await service.EvaluateTickAsync();
            Assert.Equal(1, processEnumCalls);
            Assert.Empty(provider.Calls);

            // Disable trigger and launch obs64 while disabled; tick should skip enumeration and reset baseline.
            service.SetEnabled(trigger.Id, false);
            processes.Add("obs64");
            await service.EvaluateTickAsync();
            Assert.Equal(1, processEnumCalls);
            Assert.Empty(provider.Calls);

            // Re-enable trigger: first tick re-seeds baseline with obs64 already running (no spurious fire).
            service.SetEnabled(trigger.Id, true);
            await service.EvaluateTickAsync();
            Assert.Equal(2, processEnumCalls);
            Assert.Empty(provider.Calls);

            // Exit and re-launch obs64 -> fires normally.
            processes.Remove("obs64");
            await service.EvaluateTickAsync();
            processes.Add("obs64");
            await service.EvaluateTickAsync();
            Assert.Single(provider.Calls);
        }

        [Fact]
        public async Task ExecuteAsync_PausesWhenIdle_AndWakesOnUpsert()
        {
            var profile = CreateProfileWithButtons(CreateButton("btn-1"));
            var processEnumCalls = 0;
            var woken = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var (service, _, _, _, _) = CreateHarness(
                runningProcesses: () =>
                {
                    if (Interlocked.Increment(ref processEnumCalls) >= 1)
                    {
                        woken.TrySetResult();
                    }

                    return new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                },
                seedProfile: profile);

            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            await service.StartAsync(cts.Token);
            try
            {
                // Idle with zero pollable triggers: should not enumerate processes.
                await Task.Delay(120, cts.Token);
                Assert.Equal(0, Volatile.Read(ref processEnumCalls));

                // Upsert an enabled pollable trigger: background loop should wake immediately.
                service.Upsert(new DeckTrigger(
                    Id: string.Empty,
                    Name: "Wake test",
                    Enabled: true,
                    EventType: "app_start",
                    ButtonId: "btn-1",
                    ProfileId: "prof-1",
                    TargetApp: "obs64"));

                var completed = await Task.WhenAny(woken.Task, Task.Delay(TimeSpan.FromSeconds(3), cts.Token));
                Assert.Same(woken.Task, completed);
                Assert.True(Volatile.Read(ref processEnumCalls) >= 1);
            }
            finally
            {
                await service.StopAsync(CancellationToken.None);
                service.Dispose();
            }
        }
    }
}
