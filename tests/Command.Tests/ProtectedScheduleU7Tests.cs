using System;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public sealed class ProtectedScheduleU7Tests
    {
        private sealed class FakeTimeProvider : TimeProvider
        {
            private DateTimeOffset _now;
            public FakeTimeProvider(DateTimeOffset start) => _now = start;
            public void Advance(TimeSpan delta) => _now = _now.Add(delta);
            public override DateTimeOffset GetUtcNow() => _now;
        }

        [Fact]
        public void Evaluate_SuppressesDuplicateWithinCooldown_AllowsAfterCooldown()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var scheduler = new ProtectedScheduleService(clock);
            var rule = new ProtectedScheduleRule("r-1", "routine.backup", TimeSpan.FromMinutes(10), TimeSpan.FromMinutes(5));

            Assert.Equal(ScheduleDecisionKind.Execute, scheduler.Evaluate(rule, clock.GetUtcNow()).Kind);
            clock.Advance(TimeSpan.FromMinutes(2));
            Assert.Equal(ScheduleDecisionKind.SuppressedDuplicate, scheduler.Evaluate(rule, clock.GetUtcNow()).Kind);

            clock.Advance(TimeSpan.FromMinutes(9));
            Assert.Equal(ScheduleDecisionKind.Execute, scheduler.Evaluate(rule, clock.GetUtcNow()).Kind);
        }

        [Fact]
        public void Evaluate_ExpiresStaleScheduleAndDefersWhenUserActive()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var scheduler = new ProtectedScheduleService(clock);
            var rule = new ProtectedScheduleRule("r-2", "power.sleep", TimeSpan.FromMinutes(1), TimeSpan.FromMinutes(5));

            Assert.Equal(ScheduleDecisionKind.Expired, scheduler.Evaluate(rule, clock.GetUtcNow().AddMinutes(-10)).Kind);
            Assert.Equal(ScheduleDecisionKind.DeferredUserActive, scheduler.Evaluate(rule, clock.GetUtcNow(), isUserActive: true).Kind);
        }

        [Fact]
        public void Evaluate_EnforcesBoundedRecoveryAttempts()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var scheduler = new ProtectedScheduleService(clock);
            var rule = new ProtectedScheduleRule("app-guard", "apps.restart", TimeSpan.Zero, TimeSpan.FromMinutes(5), DeferWhenUserActive: false, MaxRecoveryAttempts: 2);

            Assert.Equal(ScheduleDecisionKind.Execute, scheduler.Evaluate(rule, clock.GetUtcNow(), isRecoveryAttempt: true).Kind);
            Assert.Equal(ScheduleDecisionKind.Execute, scheduler.Evaluate(rule, clock.GetUtcNow(), isRecoveryAttempt: true).Kind);
            Assert.Equal(ScheduleDecisionKind.RecoveryCapReached, scheduler.Evaluate(rule, clock.GetUtcNow(), isRecoveryAttempt: true).Kind);

            scheduler.ResetRecoveryCounter("app-guard");
            Assert.Equal(ScheduleDecisionKind.Execute, scheduler.Evaluate(rule, clock.GetUtcNow(), isRecoveryAttempt: true).Kind);
        }
    }
}
