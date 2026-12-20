using System;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;

namespace Command.Services
{
    /// <summary>
    /// Agregador isolado de telemetria de notebook (U5 / reconciliado de N3).
    /// Nunca zera valores anteriores em falha transitória (marca como Stale) e
    /// nunca inventa leituras para sensores ausentes ou desktops sem bateria.
    /// </summary>
    public sealed class NotebookTelemetryService
    {
        private readonly IsolatedCollectorRunner _runner;
        private readonly Func<CancellationToken, Task<BatteryTelemetryDto>> _batteryProbe;
        private readonly TimeProvider _time;
        private BatteryTelemetryDto? _lastValidBattery;
        private readonly object _lock = new();

        public NotebookTelemetryService(
            IsolatedCollectorRunner runner,
            Func<CancellationToken, Task<BatteryTelemetryDto>>? batteryProbe = null,
            TimeProvider? time = null)
        {
            _runner = runner ?? throw new ArgumentNullException(nameof(runner));
            _time = time ?? TimeProvider.System;
            _batteryProbe = batteryProbe ?? ReadWindowsBatteryAsync;
        }

        public async Task<NotebookTelemetrySnapshot> CaptureSnapshotAsync(
            TimeSpan? perCollectorTimeout = null,
            CancellationToken cancellationToken = default)
        {
            var timeout = perCollectorTimeout ?? TimeSpan.FromSeconds(2);
            var now = _time.GetUtcNow();

            var batteryRes = await _runner.RunAsync(
                "notebook.battery",
                _batteryProbe,
                timeout,
                cancellationToken).ConfigureAwait(false);

            BatteryTelemetryDto battery;
            if (batteryRes.Status == CollectorStatus.Ok && batteryRes.Value is not null)
            {
                battery = batteryRes.Value;
                if (battery.Availability == SensorAvailability.Available)
                {
                    lock (_lock) _lastValidBattery = battery;
                }
            }
            else
            {
                lock (_lock)
                {
                    battery = _lastValidBattery is not null
                        ? _lastValidBattery with
                        {
                            Availability = SensorAvailability.Stale,
                            Reason = batteryRes.ErrorCode ?? batteryRes.Status.ToString()
                        }
                        : new BatteryTelemetryDto(
                            ChargePercent: null,
                            OnAcPower: null,
                            IsCharging: null,
                            EstimatedMinutesRemaining: null,
                            Availability: SensorAvailability.Unavailable,
                            Source: "windows.power_status",
                            SampledAtUtc: now,
                            Reason: batteryRes.ErrorCode ?? batteryRes.Status.ToString());
                }
            }

            return new NotebookTelemetrySnapshot(
                HostName: Environment.MachineName,
                GeneratedAtUtc: now,
                Battery: battery,
                CpuTempCelsius: new SensorReading<double?>(
                    "cpu.temp", null, "C", "hardware_sensor_provider", now, SensorAvailability.Unavailable, "NOT_CONFIGURED"),
                GpuTempCelsius: new SensorReading<double?>(
                    "gpu.temp", null, "C", "hardware_sensor_provider", now, SensorAvailability.Unavailable, "NOT_CONFIGURED"),
                LidState: new SensorReading<string>(
                    "chassis.lid", null, "state", "windows.lid_sensor", now, SensorAvailability.Unsupported, "SENSOR_NOT_EXPOSED"));
        }

        private Task<BatteryTelemetryDto> ReadWindowsBatteryAsync(CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            var now = _time.GetUtcNow();
            var ps = System.Windows.Forms.SystemInformation.PowerStatus;
            var noBattery = ps.BatteryChargeStatus.HasFlag(System.Windows.Forms.BatteryChargeStatus.NoSystemBattery);
            if (noBattery)
            {
                return Task.FromResult(new BatteryTelemetryDto(
                    ChargePercent: null,
                    OnAcPower: ps.PowerLineStatus == System.Windows.Forms.PowerLineStatus.Online,
                    IsCharging: false,
                    EstimatedMinutesRemaining: null,
                    Availability: SensorAvailability.Unsupported,
                    Source: "windows.power_status",
                    SampledAtUtc: now,
                    Reason: "NO_SYSTEM_BATTERY"));
            }

            var percent = ps.BatteryLifePercent is >= 0 and <= 1
                ? (int)Math.Round(ps.BatteryLifePercent * 100)
                : (int?)null;
            var minutes = ps.BatteryLifeRemaining > 0 ? ps.BatteryLifeRemaining / 60 : (int?)null;
            var charging = ps.BatteryChargeStatus.HasFlag(System.Windows.Forms.BatteryChargeStatus.Charging);

            return Task.FromResult(new BatteryTelemetryDto(
                ChargePercent: percent,
                OnAcPower: ps.PowerLineStatus == System.Windows.Forms.PowerLineStatus.Online,
                IsCharging: charging,
                EstimatedMinutesRemaining: minutes,
                Availability: percent.HasValue ? SensorAvailability.Available : SensorAvailability.Unavailable,
                Source: "windows.power_status",
                SampledAtUtc: now));
        }
    }
}
