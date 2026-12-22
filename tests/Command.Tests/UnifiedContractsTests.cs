using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Mvc;
using Xunit;

namespace Command.Tests
{
    public sealed class UnifiedContractsTests
    {
        private sealed class FakeTimeProvider : TimeProvider
        {
            private DateTimeOffset _now;
            public FakeTimeProvider(DateTimeOffset start) => _now = start;
            public void Advance(TimeSpan delta) => _now = _now.Add(delta);
            public override DateTimeOffset GetUtcNow() => _now;
        }

        [Fact]
        public void IdempotencyStore_FirstRequestProceeds_DuplicateReplaysWithoutConflict()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var store = new OperationIdempotencyStore(clock);
            var env = new OperationEnvelope("req-1", "pc-a", "dev-1", "hash-abc", clock.GetUtcNow(), clock.GetUtcNow().AddMinutes(2));

            var first = store.Evaluate(env);
            Assert.Equal(IdempotencyDecisionKind.Proceed, first.Kind);

            store.RecordOutcome(env, "power.volume", OperationOutcomeState.Completed, summaryCode: "OK");

            var replay = store.Evaluate(env);
            Assert.Equal(IdempotencyDecisionKind.Replay, replay.Kind);
            Assert.Equal(OperationOutcomeState.Completed, replay.ExistingRecord?.State);
            Assert.Equal("OK", replay.ExistingRecord?.SummaryCode);
        }

        [Fact]
        public void IdempotencyStore_SameRequestIdDifferentPayload_ReturnsConflict()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var store = new OperationIdempotencyStore(clock);
            var env1 = new OperationEnvelope("req-2", "pc-a", "dev-1", "hash-1", clock.GetUtcNow(), clock.GetUtcNow().AddMinutes(2));
            var env2 = env1 with { PayloadHash = "hash-2" };

            store.RecordOutcome(env1, "actions.execute", OperationOutcomeState.Completed);

            var decision = store.Evaluate(env2);
            Assert.Equal(IdempotencyDecisionKind.Conflict, decision.Kind);
            Assert.Equal(CommandErrorCodes.IdempotencyConflict, decision.ErrorCode);
        }

        [Fact]
        public void IdempotencyStore_ExpiredEnvelope_IsRejected()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var store = new OperationIdempotencyStore(clock);
            var env = new OperationEnvelope("req-3", "pc-a", "dev-1", "hash-xyz", clock.GetUtcNow().AddMinutes(-5), clock.GetUtcNow().AddSeconds(-1));

            var decision = store.Evaluate(env);
            Assert.Equal(IdempotencyDecisionKind.Expired, decision.Kind);
            Assert.Equal(CommandErrorCodes.OperationExpired, decision.ErrorCode);
        }

        [Fact]
        public void IdempotencyStore_PruneExpiredRemovesStaleRecords()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var store = new OperationIdempotencyStore(clock, defaultTtl: TimeSpan.FromSeconds(30));
            var env = new OperationEnvelope("req-4", "pc-a", "dev-1", "hash-4", clock.GetUtcNow(), clock.GetUtcNow().AddMinutes(1));

            store.RecordOutcome(env, "test", OperationOutcomeState.Accepted);
            Assert.True(store.TryGet("pc-a", "dev-1", "req-4", out _));

            clock.Advance(TimeSpan.FromSeconds(31));
            var pruned = store.PruneExpired();
            Assert.Equal(1, pruned);
            Assert.False(store.TryGet("pc-a", "dev-1", "req-4", out _));
        }

        [Fact]
        public async Task IsolatedCollectorRunner_HappyPath_ReturnsOk()
        {
            var runner = new IsolatedCollectorRunner();
            var result = await runner.RunAsync("cpu", _ => Task.FromResult(42.5), TimeSpan.FromSeconds(2));

            Assert.Equal(CollectorStatus.Ok, result.Status);
            Assert.Equal(42.5, result.Value);
            Assert.Null(result.ErrorCode);
            Assert.False(runner.IsRunning("cpu"));
        }

        [Fact]
        public async Task IsolatedCollectorRunner_Timeout_CancelsAndReleasesSlot()
        {
            var runner = new IsolatedCollectorRunner();
            var result = await runner.RunAsync(
                "slow-sensor",
                async ct =>
                {
                    await Task.Delay(TimeSpan.FromSeconds(10), ct);
                    return 1;
                },
                TimeSpan.FromMilliseconds(80));

            Assert.Equal(CollectorStatus.TimedOut, result.Status);
            Assert.Equal("COLLECTOR_TIMEOUT", result.ErrorCode);

            await WaitUntilNotRunningAsync(runner, "slow-sensor");
            Assert.False(runner.IsRunning("slow-sensor"));
        }

        [Fact]
        public async Task IsolatedCollectorRunner_NonCooperativeTimeout_KeepsSlotClaimedUntilProbeExits()
        {
            var runner = new IsolatedCollectorRunner();
            using var entered = new ManualResetEventSlim(false);
            using var release = new ManualResetEventSlim(false);
            var secondProbeInvoked = false;

            try
            {
                var first = await runner.RunAsync(
                    "hung-sensor",
                    _ =>
                    {
                        entered.Set();
                        release.Wait(TimeSpan.FromSeconds(5));
                        return Task.FromResult(1);
                    },
                    TimeSpan.FromMilliseconds(100));

                Assert.True(entered.Wait(TimeSpan.FromSeconds(1)));
                Assert.Equal(CollectorStatus.TimedOut, first.Status);
                Assert.Equal("COLLECTOR_TIMEOUT", first.ErrorCode);
                Assert.True(runner.IsRunning("hung-sensor"));

                var overlap = await runner.RunAsync(
                    "hung-sensor",
                    _ =>
                    {
                        secondProbeInvoked = true;
                        return Task.FromResult(2);
                    },
                    TimeSpan.FromSeconds(1));

                Assert.Equal(CollectorStatus.Busy, overlap.Status);
                Assert.Equal("COLLECTOR_BUSY", overlap.ErrorCode);
                Assert.False(secondProbeInvoked);
                Assert.True(runner.IsRunning("hung-sensor"));

                release.Set();

                await WaitUntilNotRunningAsync(runner, "hung-sensor");
                Assert.False(runner.IsRunning("hung-sensor"));

                var afterExit = await runner.RunAsync(
                    "hung-sensor",
                    _ => Task.FromResult(3),
                    TimeSpan.FromSeconds(1));

                Assert.Equal(CollectorStatus.Ok, afterExit.Status);
                Assert.Equal(3, afterExit.Value);
            }
            finally
            {
                release.Set();
            }
        }

        [Fact]
        public async Task IsolatedCollectorRunner_TimedOutProbeFaultsLater_ReleasesSlotWithoutUnobservedException()
        {
            var runner = new IsolatedCollectorRunner();
            var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var lateException = new InvalidOperationException("late-probe-fault");
            var unobserved = new List<Exception>();

            void OnUnobserved(object? sender, UnobservedTaskExceptionEventArgs e)
            {
                if (e.Exception.Flatten().InnerExceptions.Contains(lateException))
                {
                    unobserved.Add(e.Exception);
                    e.SetObserved();
                }
            }

            TaskScheduler.UnobservedTaskException += OnUnobserved;
            try
            {
                var result = await runner.RunAsync<int>(
                    "faulting-sensor",
                    async _ =>
                    {
                        started.TrySetResult();
                        await release.Task;
                        throw lateException;
                    },
                    TimeSpan.FromMilliseconds(100));

                Assert.True(started.Task.IsCompleted);
                Assert.Equal(CollectorStatus.TimedOut, result.Status);
                Assert.Equal("COLLECTOR_TIMEOUT", result.ErrorCode);
                Assert.True(runner.IsRunning("faulting-sensor"));

                release.SetResult();

                await WaitUntilNotRunningAsync(runner, "faulting-sensor");
                Assert.False(runner.IsRunning("faulting-sensor"));

                for (var i = 0; i < 3; i++)
                {
                    GC.Collect();
                    GC.WaitForPendingFinalizers();
                    GC.Collect();
                    await Task.Yield();
                }

                Assert.Empty(unobserved);
            }
            finally
            {
                release.TrySetResult();
                TaskScheduler.UnobservedTaskException -= OnUnobserved;
            }
        }

        [Fact]
        public async Task IsolatedCollectorRunner_ConcurrentRunSameId_ReturnsBusyWithoutStacking()
        {
            var runner = new IsolatedCollectorRunner();
            var gate = new TaskCompletionSource();
            var firstTask = runner.RunAsync(
                "battery",
                async _ =>
                {
                    await gate.Task;
                    return 90;
                },
                TimeSpan.FromSeconds(5));

            await Task.Delay(30);
            var second = await runner.RunAsync("battery", _ => Task.FromResult(50), TimeSpan.FromSeconds(1));
            Assert.Equal(CollectorStatus.Busy, second.Status);
            Assert.Equal("COLLECTOR_BUSY", second.ErrorCode);

            gate.SetResult();
            var first = await firstTask;
            Assert.Equal(CollectorStatus.Ok, first.Status);
            Assert.Equal(90, first.Value);
        }

        [Fact]
        public void TaskPlanProposal_DictationMode_IsNeverValidForExecution()
        {
            var now = DateTimeOffset.UtcNow;
            var proposal = new TaskPlanProposal(
                PlanId: "p-1",
                PcId: "pc-a",
                Mode: AssistantInputMode.Dictation,
                SessionGeneration: "g-1",
                ExpiresAtUtc: now.AddMinutes(2),
                Steps: new[]
                {
                    new TaskPlanStep("s-1", "system.shutdown", new Dictionary<string, string>(), true, "pc_off")
                });

            Assert.False(proposal.IsValidForExecution(now));
        }

        [Fact]
        public void CapabilitiesController_ViewerOnlyVsFullControl_RespectsEffectiveRole()
        {
            var viewerController = BuildCapabilitiesController("ViewerOnly");
            var viewerResult = Assert.IsType<OkObjectResult>(viewerController.Get().Result);
            var viewerManifest = Assert.IsType<CapabilitiesManifest>(viewerResult.Value);

            Assert.True(viewerManifest.Capabilities["screen.view"].Authorized);
            Assert.True(viewerManifest.Capabilities["sensors.read"].Authorized);
            Assert.False(viewerManifest.Capabilities["input.control"].Authorized);
            Assert.Equal(CommandErrorCodes.PermissionDenied, viewerManifest.Capabilities["input.control"].Reason);
            Assert.False(viewerManifest.Capabilities["power.control"].Authorized);

            var fullController = BuildCapabilitiesController("FullControl");
            var fullResult = Assert.IsType<OkObjectResult>(fullController.Get().Result);
            var fullManifest = Assert.IsType<CapabilitiesManifest>(fullResult.Value);

            Assert.True(fullManifest.Capabilities["input.control"].Authorized);
            Assert.True(fullManifest.Capabilities["power.control"].Authorized);
            Assert.True(fullManifest.Capabilities["actions.execute"].Authorized);
            Assert.Equal(CapabilitiesController.ProtocolVersion, fullManifest.ProtocolVersion);
        }

        private static async Task WaitUntilNotRunningAsync(
            IsolatedCollectorRunner runner,
            string collectorId,
            TimeSpan? timeout = null)
        {
            var deadline = DateTimeOffset.UtcNow + (timeout ?? TimeSpan.FromSeconds(2));
            while (runner.IsRunning(collectorId) && DateTimeOffset.UtcNow < deadline)
            {
                await Task.Delay(10);
            }
        }

        private static CapabilitiesController BuildCapabilitiesController(string role)
        {
            var identity = new ClaimsIdentity(
                new[]
                {
                    new Claim("device_id", "dev-test"),
                    new Claim("device_role", role)
                },
                authenticationType: "PairedDevice");
            return new CapabilitiesController
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new Microsoft.AspNetCore.Http.DefaultHttpContext
                    {
                        User = new ClaimsPrincipal(identity)
                    }
                }
            };
        }
    }
}
