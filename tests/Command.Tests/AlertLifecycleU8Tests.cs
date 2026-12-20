using System;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public sealed class AlertLifecycleU8Tests
    {
        private sealed class FakeTimeProvider : TimeProvider
        {
            private DateTimeOffset _now;
            public FakeTimeProvider(DateTimeOffset start) => _now = start;
            public void Advance(TimeSpan delta) => _now = _now.Add(delta);
            public override DateTimeOffset GetUtcNow() => _now;
        }

        [Fact]
        public void Raise_DeduplicatesActiveAlerts_AndUpdatesLifecycle()
        {
            var clock = new FakeTimeProvider(new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero));
            var service = new AlertLifecycleService(clock);

            var a1 = service.Raise("bat-low", "battery", AlertSeverity.Warning, "BATTERY_LOW");
            clock.Advance(TimeSpan.FromMinutes(1));
            var a2 = service.Raise("bat-low", "battery", AlertSeverity.Critical, "BATTERY_LOW");

            Assert.Equal(a1.Id, a2.Id);
            Assert.Equal(2, a2.OccurrenceCount);
            Assert.Equal(AlertSeverity.Critical, a2.Severity);
            Assert.Single(service.List());

            Assert.True(service.Acknowledge(a1.Id));
            Assert.True(service.Resolve(a1.Id));
            Assert.False(service.Acknowledge(a1.Id));

            clock.Advance(TimeSpan.FromDays(31));
            Assert.Equal(1, service.PruneResolvedOlderThan(TimeSpan.FromDays(30)));
            Assert.Empty(service.List());
        }

        [Fact]
        public void ExportCsv_NeutralizesFormulaInjection()
        {
            var service = new AlertLifecycleService();
            service.Raise("inj", "test", AlertSeverity.Info, "=cmd|' /C calc'!A0");
            var csv = service.ExportCsv();
            Assert.Contains("\"'=cmd|' /C calc'!A0\"", csv);
        }
    }
}
