using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class MediaSessionGateTests
    {
        private sealed class FakeManager
        {
            public int Id { get; init; }
        }

        [Fact]
        public async Task RunAsync_SerializesConcurrentCalls_AndReusesCachedManager()
        {
            int factoryCalls = 0;
            int activeOps = 0;
            int maxConcurrent = 0;

            var gate = new MediaSessionGate<FakeManager>(
                NullLogger.Instance,
                () => Task.FromResult(new FakeManager { Id = Interlocked.Increment(ref factoryCalls) }),
                backgroundGateWait: TimeSpan.FromSeconds(2),
                interactiveGateWait: TimeSpan.FromSeconds(2),
                defaultTimeout: TimeSpan.FromSeconds(2));

            var t1 = gate.RunAsync(async m =>
            {
                int current = Interlocked.Increment(ref activeOps);
                if (current > maxConcurrent) maxConcurrent = current;
                await Task.Delay(50);
                Interlocked.Decrement(ref activeOps);
                return m.Id;
            }, -1, "op1", MediaGateOrigin.Interactive);

            var t2 = gate.RunAsync(async m =>
            {
                int current = Interlocked.Increment(ref activeOps);
                if (current > maxConcurrent) maxConcurrent = current;
                await Task.Delay(20);
                Interlocked.Decrement(ref activeOps);
                return m.Id;
            }, -1, "op2", MediaGateOrigin.Interactive);

            var results = await Task.WhenAll(t1, t2);
            Assert.Equal(1, maxConcurrent);
            Assert.Equal(1, factoryCalls);
            Assert.Equal(new[] { 1, 1 }, results);
            Assert.True(gate.HasCachedManager);
        }

        [Fact]
        public async Task RunAsync_BackgroundDropsQuicklyWhenBusy_WhileInteractiveWaits()
        {
            var opEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseOp = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var gate = new MediaSessionGate<FakeManager>(
                NullLogger.Instance,
                () => Task.FromResult(new FakeManager { Id = 1 }),
                backgroundGateWait: TimeSpan.FromMilliseconds(30),
                interactiveGateWait: TimeSpan.FromSeconds(2),
                defaultTimeout: TimeSpan.FromSeconds(2));

            var holder = gate.RunAsync(async _ =>
            {
                opEntered.TrySetResult();
                await releaseOp.Task;
                return "held";
            }, "fallback", "holder", MediaGateOrigin.Interactive);

            await opEntered.Task.WaitAsync(TimeSpan.FromSeconds(2));

            var backgroundResult = await gate.RunAsync(
                _ => Task.FromResult("bg"),
                "bg-fallback",
                "bg-poll",
                MediaGateOrigin.Background);
            Assert.Equal("bg-fallback", backgroundResult);

            var interactiveTask = gate.RunAsync(
                _ => Task.FromResult("interactive-ok"),
                "interactive-fallback",
                "user-cmd",
                MediaGateOrigin.Interactive);

            await Task.Delay(40);
            Assert.False(interactiveTask.IsCompleted);

            releaseOp.TrySetResult();
            Assert.Equal("held", await holder);
            Assert.Equal("interactive-ok", await interactiveTask);
        }

        [Fact]
        public async Task RunAsync_OperationTimeout_PreservesCachedManager()
        {
            int factoryCalls = 0;
            var hungTask = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);

            var gate = new MediaSessionGate<FakeManager>(
                NullLogger.Instance,
                () => Task.FromResult(new FakeManager { Id = Interlocked.Increment(ref factoryCalls) }),
                defaultTimeout: TimeSpan.FromMilliseconds(40),
                failuresToOpen: 5);

            var timedOut = await gate.RunAsync(
                _ => hungTask.Task,
                "fallback",
                "slow-op",
                MediaGateOrigin.Interactive);

            Assert.Equal("fallback", timedOut);
            Assert.True(gate.HasCachedManager);

            var next = await gate.RunAsync(
                m => Task.FromResult(m.Id),
                -1,
                "fast-op",
                MediaGateOrigin.Interactive);

            Assert.Equal(1, next);
            Assert.Equal(1, factoryCalls);
        }

        [Fact]
        public async Task RunAsync_ExceptionAndWrongThread_ResetsCachedManagerProxy()
        {
            int factoryCalls = 0;
            var gate = new MediaSessionGate<FakeManager>(
                NullLogger.Instance,
                () => Task.FromResult(new FakeManager { Id = Interlocked.Increment(ref factoryCalls) }),
                failuresToOpen: 5);

            var firstId = await gate.RunAsync(m => Task.FromResult(m.Id), -1, "ok", MediaGateOrigin.Interactive);
            Assert.Equal(1, firstId);

            var failed = await gate.RunAsync<int>(
                _ => throw new COMException("wrong thread", unchecked((int)0x8001010E)),
                -1,
                "broken",
                MediaGateOrigin.Interactive);

            Assert.Equal(-1, failed);
            Assert.False(gate.HasCachedManager);

            var recreatedId = await gate.RunAsync(m => Task.FromResult(m.Id), -1, "ok-2", MediaGateOrigin.Interactive);
            Assert.Equal(2, recreatedId);
            Assert.Equal(2, factoryCalls);
        }

        [Fact]
        public async Task RunAsync_CircuitBreakerOpensAfterConsecutiveFailures_AndInteractiveRecovers()
        {
            var now = new DateTime(2026, 10, 17, 12, 0, 0, DateTimeKind.Utc);
            int opCalls = 0;

            var gate = new MediaSessionGate<FakeManager>(
                NullLogger.Instance,
                () => Task.FromResult(new FakeManager { Id = 1 }),
                utcNow: () => now,
                failuresToOpen: 3,
                circuitCooldown: TimeSpan.FromSeconds(60));

            for (int i = 0; i < 3; i++)
            {
                var r = await gate.RunAsync<string>(
                    _ =>
                    {
                        opCalls++;
                        throw new InvalidOperationException("broker down");
                    },
                    "fallback",
                    "poll",
                    MediaGateOrigin.Background);
                Assert.Equal("fallback", r);
            }

            Assert.True(gate.IsCircuitOpen);
            Assert.Equal(3, opCalls);

            // Background poll is short-circuited without invoking op
            var skipped = await gate.RunAsync(
                _ =>
                {
                    opCalls++;
                    return Task.FromResult("ok");
                },
                "short-circuit",
                "poll",
                MediaGateOrigin.Background);
            Assert.Equal("short-circuit", skipped);
            Assert.Equal(3, opCalls);

            // Interactive call still probes and closes circuit on success
            var recovered = await gate.RunAsync(
                _ =>
                {
                    opCalls++;
                    return Task.FromResult("recovered");
                },
                "fallback",
                "playpause",
                MediaGateOrigin.Interactive);
            Assert.Equal("recovered", recovered);
            Assert.Equal(4, opCalls);
            Assert.False(gate.IsCircuitOpen);

            // Subsequent background poll runs normally again
            var afterRecovery = await gate.RunAsync(
                _ =>
                {
                    opCalls++;
                    return Task.FromResult("bg-ok");
                },
                "fallback",
                "poll",
                MediaGateOrigin.Background);
            Assert.Equal("bg-ok", afterRecovery);
            Assert.Equal(5, opCalls);
        }
    }
}
