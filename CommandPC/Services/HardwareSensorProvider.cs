using System;
using System.Runtime.InteropServices;
using System.Management;
using LibreHardwareMonitor.Hardware;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public interface IHardwareSensorProvider : IDisposable
    {
        /// <summary>
        /// Retorna as temperaturas mais recentes de CPU e GPU (em graus Celsius), ou null se indisponíveis.
        /// </summary>
        (float? CpuTempC, float? GpuTempC) GetTemperatures();

        /// <summary>
        /// Retorna o status de energia e bateria do sistema (porcentagem 0-100, se está carregando e se possui bateria).
        /// </summary>
        (int? BatteryPercent, bool? IsCharging, bool HasBattery) GetPowerStatus();

        /// <summary>
        /// Atualiza as leituras dos sensores de hardware respeitando intervalo mínimo de atualização.
        /// </summary>
        void UpdateSensors();
    }

    public partial class HardwareSensorProvider : IHardwareSensorProvider
    {
        private static readonly TimeSpan DefaultWmiProbeCooldown = TimeSpan.FromSeconds(60);

        private readonly ILogger<HardwareSensorProvider>? _logger;
        private readonly Computer? _computer;
        private readonly object _lock = new();
        private readonly Func<DateTime> _utcNow;
        private readonly Func<float?> _readPerfThermalZone;
        private readonly Func<float?> _readMsAcpiThermalZone;
        private readonly Action _shutdownGpuDrivers;
        private readonly TimeSpan _wmiProbeCooldown;
        private readonly WmiProbeState _perfThermalProbeState = new();
        private readonly WmiProbeState _acpiThermalProbeState = new();
        private bool _disposed;

        private float? _cachedCpuTemp;
        private float? _cachedGpuTemp;
        private DateTime _lastUpdateUtc = DateTime.MinValue;
        private readonly TimeSpan _minUpdateInterval = TimeSpan.FromSeconds(3);
        private bool _loggedAcpi;
        private bool _loggedGpu;

        public HardwareSensorProvider(ILogger<HardwareSensorProvider>? logger = null)
            : this(
                readPerfThermalZone: ReadPerfThermalZoneWmi,
                readMsAcpiThermalZone: ReadMsAcpiThermalZoneWmi,
                utcNow: () => DateTime.UtcNow,
                wmiProbeCooldown: DefaultWmiProbeCooldown,
                shutdownGpuDrivers: GpuThermalReader.Shutdown,
                logger: logger,
                initializeComputer: true)
        {
        }

        internal HardwareSensorProvider(
            Func<float?>? readPerfThermalZone,
            Func<float?>? readMsAcpiThermalZone,
            Func<DateTime>? utcNow = null,
            TimeSpan? wmiProbeCooldown = null,
            Action? shutdownGpuDrivers = null,
            ILogger<HardwareSensorProvider>? logger = null,
            bool initializeComputer = false)
        {
            _logger = logger;
            _readPerfThermalZone = readPerfThermalZone ?? ReadPerfThermalZoneWmi;
            _readMsAcpiThermalZone = readMsAcpiThermalZone ?? ReadMsAcpiThermalZoneWmi;
            _utcNow = utcNow ?? (() => DateTime.UtcNow);
            _wmiProbeCooldown = wmiProbeCooldown ?? DefaultWmiProbeCooldown;
            _shutdownGpuDrivers = shutdownGpuDrivers ?? GpuThermalReader.Shutdown;

            if (initializeComputer && OperatingSystem.IsWindows())
            {
                try
                {
                    _computer = new Computer
                    {
                        IsCpuEnabled = true,
                        IsGpuEnabled = true,
                        IsMotherboardEnabled = false,
                        IsMemoryEnabled = false,
                        IsControllerEnabled = false,
                        IsStorageEnabled = false,
                        IsNetworkEnabled = false
                    };
                    _computer.Open();
                    _logger?.LogInformation("[HardwareSensors] LibreHardwareMonitor inicializado com sucesso.");
                }
#pragma warning disable CA1031 // LibreHardwareMonitor initialization is optional; fall back gracefully
                catch (Exception ex)
                {
                    _logger?.LogWarning(ex, "[HardwareSensors] Falha ao inicializar LibreHardwareMonitor. Operando em modo fallback.");
                    _computer = null;
                }
#pragma warning restore CA1031
            }
        }

        public (float? CpuTempC, float? GpuTempC) GetTemperatures()
        {
            lock (_lock)
            {
                return (_cachedCpuTemp, _cachedGpuTemp);
            }
        }

        public (int? BatteryPercent, bool? IsCharging, bool HasBattery) GetPowerStatus()
        {
            if (!OperatingSystem.IsWindows())
            {
                return (null, null, false);
            }

            try
            {
                if (GetSystemPowerStatus(out SYSTEM_POWER_STATUS status))
                {
                    // BatteryFlag & 128 = NoSystemBattery
                    bool hasBattery = (status.BatteryFlag & 128) == 0 && status.BatteryLifePercent != 255;
                    int? batteryPercent = hasBattery ? (int?)status.BatteryLifePercent : null;

                    bool? isCharging = null;
                    if (hasBattery)
                    {
                        // BatteryFlag & 8 = Charging, ou ACLineStatus == 1 (Online / Na tomada)
                        isCharging = (status.BatteryFlag & 8) != 0 || status.ACLineStatus == 1;
                    }

                    return (batteryPercent, isCharging, hasBattery);
                }
            }
#pragma warning disable CA1031 // Best-effort Win32 battery status probe
            catch (Exception ex)
            {
                _logger?.LogDebug(ex, "[HardwareSensors] Erro ao obter PowerStatus via Win32.");
            }
#pragma warning restore CA1031

            return (null, null, false);
        }

        public void UpdateSensors()
        {
            if (!OperatingSystem.IsWindows())
                return;

            lock (_lock)
            {
                if (_disposed)
                    return;

                var nowUtc = _utcNow();
                if (nowUtc - _lastUpdateUtc < _minUpdateInterval)
                    return;

                _lastUpdateUtc = nowUtc;

                float? libreCpu = null;
                float? libreGpu = null;
                try
                {
                    ReadLibreHardwareMonitor(ref libreCpu, ref libreGpu);
                }
#pragma warning disable CA1031 // Best-effort LibreHardwareMonitor update
                catch (Exception ex)
                {
                    _logger?.LogDebug(ex, "[HardwareSensors] Erro ao atualizar o LibreHardwareMonitor.");
                }
#pragma warning restore CA1031

                float? acpi = null;
                float? nvidia = null;
                float? amd = null;
                if (libreCpu == null)
                {
                    acpi = ReadAcpiThermalZone(nowUtc);
                    if (acpi != null && !_loggedAcpi)
                    {
                        _loggedAcpi = true;
                        _logger?.LogInformation("[HardwareSensors] CPU lida pela zona térmica ACPI.");
                    }
                }
                if (libreGpu == null)
                {
                    nvidia = GpuThermalReader.ReadNvidia();
                    amd = nvidia == null ? GpuThermalReader.ReadAmd() : null;
                    if ((nvidia != null || amd != null) && !_loggedGpu)
                    {
                        _loggedGpu = true;
                        _logger?.LogInformation("[HardwareSensors] GPU lida pelo driver, sem elevação.");
                    }
                }

                var chosen = ThermalScale.Choose(libreCpu, libreGpu, acpi, nvidia, amd);
                var hw = chosen.Cpu == null || chosen.Gpu == null ? HwInfoReader.Read() : (null, null);
                _cachedCpuTemp = chosen.Cpu ?? hw.Item1;
                _cachedGpuTemp = chosen.Gpu ?? hw.Item2;
            }
        }

        private void ReadLibreHardwareMonitor(ref float? cpuTemp, ref float? gpuTemp)
        {
            if (_computer == null) return;
            foreach (var hardware in _computer.Hardware)
            {
                try
                {
                    hardware.Update();
                    ExtractTemperatures(hardware, ref cpuTemp, ref gpuTemp);
                    foreach (var sub in hardware.SubHardware)
                    {
                        sub.Update();
                        ExtractTemperatures(sub, ref cpuTemp, ref gpuTemp);
                    }
                }
#pragma warning disable CA1031 // Isolate individual hardware sensor failures
                catch (Exception ex)
                {
                    // Um componente quebrado não impede os outros.
                    Lib.Log.Debug(ex, "[HardwareSensors] Falha ao atualizar componente {Name}", hardware.Name);
                }
#pragma warning restore CA1031
            }
        }

        internal float? ReadAcpiThermalZone()
        {
            lock (_lock)
            {
                return ReadAcpiThermalZone(_utcNow());
            }
        }

        private float? ReadAcpiThermalZone(DateTime nowUtc)
        {
            // MSAcpi_* exige admin; o contador de desempenho da zona térmica não.
            var perfTemp = TryRunWmiProbe(
                _perfThermalProbeState,
                _readPerfThermalZone,
                nowUtc,
                "Contador de zona térmica");
            if (perfTemp != null) return perfTemp;

            return TryRunWmiProbe(
                _acpiThermalProbeState,
                _readMsAcpiThermalZone,
                nowUtc,
                "Zona ACPI");
        }

        private float? TryRunWmiProbe(
            WmiProbeState state,
            Func<float?> probe,
            DateTime nowUtc,
            string probeName)
        {
            if (state.Disabled || nowUtc < state.NextRetryUtc)
            {
                return null;
            }

            try
            {
                var reading = probe();
                if (reading != null)
                {
                    state.NextRetryUtc = DateTime.MinValue;
                    return reading;
                }

                state.NextRetryUtc = nowUtc + _wmiProbeCooldown;
                return null;
            }
#pragma warning disable CA1031 // Best-effort WMI thermal zone probe
            catch (Exception ex)
            {
                if (IsPermanentWmiProbeFailure(ex))
                {
                    state.Disabled = true;
                    _logger?.LogDebug(ex, "[HardwareSensors] {ProbeName} indisponível para a sessão.", probeName);
                }
                else
                {
                    state.NextRetryUtc = nowUtc + _wmiProbeCooldown;
                    _logger?.LogDebug(ex, "[HardwareSensors] {ProbeName} indisponível temporariamente.", probeName);
                }

                return null;
            }
#pragma warning restore CA1031
        }

        internal static bool IsPermanentWmiProbeFailure(Exception ex)
        {
            if (ex is UnauthorizedAccessException or NotSupportedException or PlatformNotSupportedException)
            {
                return true;
            }

            if (ex is ManagementException mgmtEx)
            {
                return mgmtEx.ErrorCode is ManagementStatus.AccessDenied
                    or ManagementStatus.InvalidClass
                    or ManagementStatus.InvalidNamespace
                    or ManagementStatus.NotSupported
                    or ManagementStatus.NotFound;
            }

            if (ex is COMException comEx)
            {
                return unchecked((uint)comEx.HResult) is
                    0x80070005u // E_ACCESSDENIED
                    or 0x80041003u // WBEM_E_ACCESS_DENIED
                    or 0x80041010u // WBEM_E_INVALID_CLASS
                    or 0x8004100Eu // WBEM_E_INVALID_NAMESPACE
                    or 0x8004100Cu // WBEM_E_NOT_SUPPORTED
                    or 0x80041002u; // WBEM_E_NOT_FOUND
            }

            return false;
        }

        private static float? ReadPerfThermalZoneWmi()
        {
            using var perf = new ManagementObjectSearcher(
                @"root\cimv2",
                "SELECT HighPrecisionTemperature FROM Win32_PerfFormattedData_Counters_ThermalZoneInformation");
            float? hottest = null;
            foreach (var entry in perf.Get())
            {
                using var zone = (ManagementObject)entry;
                if (zone["HighPrecisionTemperature"] == null) continue;
                var celsius = ThermalScale.FromTenthsOfKelvin(Convert.ToUInt32(zone["HighPrecisionTemperature"]));
                if (celsius != null && (hottest == null || celsius > hottest)) hottest = celsius;
            }
            return hottest;
        }

        private static float? ReadMsAcpiThermalZoneWmi()
        {
            using var searcher = new ManagementObjectSearcher(
                @"root\wmi",
                "SELECT CurrentTemperature FROM MSAcpi_ThermalZoneTemperature");
            float? hottest = null;
            foreach (var entry in searcher.Get())
            {
                using var zone = (ManagementObject)entry;
                if (zone["CurrentTemperature"] == null) continue;
                var raw = Convert.ToUInt32(zone["CurrentTemperature"]);
                var celsius = ThermalScale.FromTenthsOfKelvin(raw);
                if (celsius == null) continue;
                if (hottest == null || celsius > hottest) hottest = celsius;
            }
            return hottest;
        }

        private sealed class WmiProbeState
        {
            public bool Disabled { get; set; }
            public DateTime NextRetryUtc { get; set; } = DateTime.MinValue;
        }

        private static void ExtractTemperatures(IHardware hardware, ref float? cpuTemp, ref float? gpuTemp)
        {
            foreach (var sensor in hardware.Sensors)
            {
                if (sensor.SensorType == SensorType.Temperature && sensor.Value.HasValue)
                {
                    float val = (float)Math.Round(sensor.Value.Value, 1);
                    if (hardware.HardwareType == HardwareType.Cpu && cpuTemp == null)
                    {
                        cpuTemp = val;
                    }
                    else if ((hardware.HardwareType == HardwareType.GpuNvidia ||
                              hardware.HardwareType == HardwareType.GpuAmd ||
                              hardware.HardwareType == HardwareType.GpuIntel) && gpuTemp == null)
                    {
                        gpuTemp = val;
                    }
                }
            }
        }

        public void Dispose()
        {
            lock (_lock)
            {
                if (_disposed) return;
                _disposed = true;

                try
                {
                    _computer?.Close();
                }
#pragma warning disable CA1031 // Hardware monitor teardown must remain non-throwing
                catch { }
#pragma warning restore CA1031

                try
                {
                    _shutdownGpuDrivers();
                }
#pragma warning disable CA1031 // Native GPU driver teardown must remain non-throwing
                catch { }
#pragma warning restore CA1031
            }
        }

        [LibraryImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS lpSystemPowerStatus);

        [StructLayout(LayoutKind.Sequential)]
        private struct SYSTEM_POWER_STATUS
        {
            public byte ACLineStatus;
            public byte BatteryFlag;
            public byte BatteryLifePercent;
            public byte SystemStatusFlag;
            public int BatteryLifeTime;
            public int BatteryFullLifeTime;
        }
    }
}
