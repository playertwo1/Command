using System;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public sealed class NotebookTelemetryU5Tests
    {
        [Fact]
        public async Task TransientFailure_PreservesLastValidBatteryAsStale_NeverZeroes()
        {
            var shouldFail = false;
            var runner = new IsolatedCollectorRunner();
            var service = new NotebookTelemetryService(runner, ct =>
            {
                if (shouldFail) throw new InvalidOperationException("sensor_busy");
                return Task.FromResult(new BatteryTelemetryDto(
                    78, true, true, 120, SensorAvailability.Available, "fake.battery", DateTimeOffset.UtcNow));
            });

            var first = await service.CaptureSnapshotAsync();
            Assert.Equal(SensorAvailability.Available, first.Battery.Availability);
            Assert.Equal(78, first.Battery.ChargePercent);

            shouldFail = true;
            var second = await service.CaptureSnapshotAsync();
            Assert.Equal(SensorAvailability.Stale, second.Battery.Availability);
            Assert.Equal(78, second.Battery.ChargePercent);
            Assert.NotNull(second.Battery.Reason);
        }

        [Fact]
        public async Task DesktopWithoutBattery_ReportsUnsupportedInsteadOfFakeZero()
        {
            var runner = new IsolatedCollectorRunner();
            var service = new NotebookTelemetryService(runner, _ =>
                Task.FromResult(new BatteryTelemetryDto(
                    null, true, false, null, SensorAvailability.Unsupported, "fake.desktop", DateTimeOffset.UtcNow, "NO_SYSTEM_BATTERY")));

            var snapshot = await service.CaptureSnapshotAsync();
            Assert.Equal(SensorAvailability.Unsupported, snapshot.Battery.Availability);
            Assert.Null(snapshot.Battery.ChargePercent);
            Assert.Equal("NO_SYSTEM_BATTERY", snapshot.Battery.Reason);
        }
    }
}
