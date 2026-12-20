using System;
using Command.Models;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public sealed class PowerPolicyGuardU6Tests
    {
        private sealed class FakeTimeProvider : TimeProvider
        {
            private DateTimeOffset _now;
            public FakeTimeProvider(DateTimeOffset start) => _now = start;
            public void Advance(TimeSpan delta) => _now = _now.Add(delta);
            public override DateTimeOffset GetUtcNow() => _now;
        }

        [Fact]
        public void AutonomousMode_RestoresOriginalPolicyWhenUntouched()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var guard = new PowerPolicyGuardService(clock);
            var original = new PowerPolicySnapshot(LidCloseAction.Sleep, LidCloseAction.Sleep, clock.GetUtcNow());
            var autonomous = new PowerPolicySnapshot(LidCloseAction.DoNothing, LidCloseAction.Sleep, clock.GetUtcNow());

            guard.BeginAutonomousMode(original, autonomous, TimeSpan.FromHours(2), 25);
            Assert.False(guard.IsLeaseExpired());

            clock.Advance(TimeSpan.FromHours(2));
            Assert.True(guard.IsLeaseExpired());

            var restored = guard.EvaluateRestore(autonomous);
            Assert.True(restored.Restored);
            Assert.False(restored.ManualOverrideDetected);
            Assert.Equal(original, restored.ResultingPolicy);
        }

        [Fact]
        public void AutonomousMode_PreservesManualOverrideInsteadOfOverwriting()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var guard = new PowerPolicyGuardService(clock);
            var original = new PowerPolicySnapshot(LidCloseAction.Sleep, LidCloseAction.Sleep, clock.GetUtcNow());
            var autonomous = new PowerPolicySnapshot(LidCloseAction.DoNothing, LidCloseAction.Sleep, clock.GetUtcNow());
            var manualChange = new PowerPolicySnapshot(LidCloseAction.Hibernate, LidCloseAction.Sleep, clock.GetUtcNow());

            guard.BeginAutonomousMode(original, autonomous, TimeSpan.FromHours(1));
            var result = guard.EvaluateRestore(manualChange);

            Assert.False(result.Restored);
            Assert.True(result.ManualOverrideDetected);
            Assert.Equal("MANUAL_OVERRIDE_PRESERVED", result.StatusCode);
            Assert.Equal(manualChange, result.ResultingPolicy);
        }

        [Fact]
        public void LostSuspendConfirmation_ClassifiesAsUnknownWithoutRetry()
        {
            Assert.Equal(OperationOutcomeState.Unknown, PowerPolicyGuardService.ClassifySuspendedTransition(false));
            Assert.Equal(OperationOutcomeState.Completed, PowerPolicyGuardService.ClassifySuspendedTransition(true));
        }
    }
}
