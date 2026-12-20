using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text.Json;
using Command.Models;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class HardwareSensorsTests
    {
        [Fact]
        public void SystemStats_ThermalAndBatteryProperties_DefaultToNull()
        {
            var stats = new SystemStats();

            Assert.Null(stats.CpuTempC);
            Assert.Null(stats.GpuTempC);
            Assert.Null(stats.BatteryPercent);
            Assert.Null(stats.IsCharging);
            Assert.False(stats.HasBattery);
        }

        [Fact]
        public void SystemStats_ThermalAndBatteryProperties_PreserveValues()
        {
            var stats = new SystemStats
            {
                CpuUsage = 25.0f,
                CpuTempC = 58.5f,
                GpuTempC = 62.0f,
                BatteryPercent = 88,
                IsCharging = true,
                HasBattery = true
            };

            Assert.Equal(58.5f, stats.CpuTempC);
            Assert.Equal(62.0f, stats.GpuTempC);
            Assert.Equal(88, stats.BatteryPercent);
            Assert.True(stats.IsCharging);
            Assert.True(stats.HasBattery);
        }

        [Fact]
        public void SystemStats_Serialization_ProducesCamelCaseJson()
        {
            var stats = new SystemStats
            {
                CpuUsage = 20.0f,
                CpuTempC = 65.4f,
                GpuTempC = null,
                BatteryPercent = 95,
                IsCharging = false,
                HasBattery = true
            };

            var options = new JsonSerializerOptions
            {
                PropertyNamingPolicy = JsonNamingPolicy.CamelCase
            };
            string json = JsonSerializer.Serialize(stats, options);

            Assert.Contains("\"cpuTempC\":65.4", json);
            Assert.Contains("\"gpuTempC\":null", json);
            Assert.Contains("\"batteryPercent\":95", json);
            Assert.Contains("\"isCharging\":false", json);
            Assert.Contains("\"hasBattery\":true", json);
        }

        [Fact]
        public void ThermalScale_ConvertsKelvinTenthsAndRejectsGarbage()
        {
            Assert.Equal(50.1f, ThermalScale.FromTenthsOfKelvin(3232));
            Assert.Null(ThermalScale.FromTenthsOfKelvin(0));
            Assert.Null(ThermalScale.FromTenthsOfKelvin(100));
            Assert.Equal(62.5f, ThermalScale.FromMilliCelsius(62500));
            Assert.Null(ThermalScale.FromMilliCelsius(200000));
        }

        [Fact]
        public void ThermalScale_PrefersLibreThenAcpiAndNvidiaThenAmd()
        {
            var both = ThermalScale.Choose(40f, 50f, 70f, 80f, 90f);
            Assert.Equal(40f, both.Cpu);
            Assert.Equal(50f, both.Gpu);

            var fallback = ThermalScale.Choose(null, null, 61.2f, null, 72f);
            Assert.Equal(61.2f, fallback.Cpu);
            Assert.Equal(72f, fallback.Gpu);

            var nvidia = ThermalScale.Choose(null, null, null, 66f, 72f);
            Assert.Equal(66f, nvidia.Gpu);
        }

        [Fact]
        public void MockHardwareSensorProvider_ReturnsConfiguredValues()
        {
            var mock = new FakeHardwareSensorProvider(
                cpuTemp: 52.3f,
                gpuTemp: 48.0f,
                batteryPercent: 80,
                isCharging: true,
                hasBattery: true
            );

            mock.UpdateSensors();
            var (cpuTemp, gpuTemp) = mock.GetTemperatures();
            var (batteryPercent, isCharging, hasBattery) = mock.GetPowerStatus();

            Assert.Equal(52.3f, cpuTemp);
            Assert.Equal(48.0f, gpuTemp);
            Assert.Equal(80, batteryPercent);
            Assert.True(isCharging);
            Assert.True(hasBattery);
            Assert.True(mock.UpdateCalled);

            mock.Dispose();
            Assert.True(mock.Disposed);
        }

        [Fact]
        public void HardwareSensorProvider_LiveInstance_DoesNotThrowOnPowerOrTemperatureRead()
        {
            if (!OperatingSystem.IsWindows()) return;

            using var provider = new HardwareSensorProvider();

            provider.UpdateSensors();
            var (cpuTemp, gpuTemp) = provider.GetTemperatures();
            var (batteryPercent, isCharging, hasBattery) = provider.GetPowerStatus();

            // Em modo não-elevado, cpuTemp pode ser null (fallback seguro), mas não deve estourar exceção.
            if (cpuTemp.HasValue)
            {
                Assert.InRange(cpuTemp.Value, 0f, 130f);
            }

            if (gpuTemp.HasValue)
            {
                Assert.InRange(gpuTemp.Value, 0f, 130f);
            }

            if (hasBattery)
            {
                Assert.NotNull(batteryPercent);
                Assert.InRange(batteryPercent.Value, 0, 100);
            }
            else
            {
                Assert.Null(batteryPercent);
            }
        }

        [Fact]
        public void AmdThermal_InitializesOnce_ZeroAllocationGrowthAcrossReads_AndFreesOnShutdown()
        {
            var createCalls = 0;
            var destroyCalls = 0;
            var countCalls = 0;
            var tempCalls = 0;
            var freeModuleCalls = 0;
            var totalAllocations = 0;
            var liveAllocations = 0;
            var events = new List<string>();

            var amd = new GpuThermalReader.AmdThermal(
                loader: () => new GpuThermalReader.AmdThermal.AmdBindings(
                    Create: (alloc, connectedOnly) =>
                    {
                        createCalls++;
                        Assert.Equal(1, connectedOnly);
                        Assert.NotEqual(IntPtr.Zero, alloc(128));
                        Assert.NotEqual(IntPtr.Zero, alloc(256));
                        return 0;
                    },
                    Destroy: () =>
                    {
                        destroyCalls++;
                        events.Add("destroy");
                        return 0;
                    },
                    AdapterCount: (out int count) =>
                    {
                        countCalls++;
                        count = 1;
                        return 0;
                    },
                    Temperature: (int adapterIndex, int thermalController, ref GpuThermalReader.AmdThermal.AdlTemperature temperature) =>
                    {
                        tempCalls++;
                        temperature.Temperature = 67500;
                        return 0;
                    },
                    FreeModule: () =>
                    {
                        freeModuleCalls++;
                        events.Add("freeModule");
                    }),
                allocMemory: size =>
                {
                    totalAllocations++;
                    liveAllocations++;
                    return Marshal.AllocHGlobal(size);
                },
                freeMemory: ptr =>
                {
                    liveAllocations--;
                    events.Add("free");
                    Marshal.FreeHGlobal(ptr);
                });

            for (var i = 0; i < 100; i++)
            {
                var reading = amd.Read();
                Assert.Equal(67.5f, reading);
            }

            Assert.Equal(1, createCalls);
            Assert.Equal(100, countCalls);
            Assert.Equal(100, tempCalls);
            Assert.Equal(2, totalAllocations);
            Assert.Equal(2, liveAllocations);
            Assert.Equal(0, destroyCalls);

            amd.Shutdown();
            amd.Shutdown();

            Assert.Equal(1, destroyCalls);
            Assert.Equal(0, liveAllocations);
            Assert.Equal(1, freeModuleCalls);
            Assert.Equal(new[] { "destroy", "free", "free", "freeModule" }, events);
        }

        [Fact]
        public void AmdThermal_FailedCreate_FreesAllocationsAndDoesNotRetry()
        {
            var createCalls = 0;
            var countCalls = 0;
            var freeModuleCalls = 0;
            var liveAllocations = 0;

            var amd = new GpuThermalReader.AmdThermal(
                loader: () => new GpuThermalReader.AmdThermal.AmdBindings(
                    Create: (alloc, connectedOnly) =>
                    {
                        createCalls++;
                        _ = alloc(64);
                        return -1;
                    },
                    Destroy: () => 0,
                    AdapterCount: (out int count) =>
                    {
                        countCalls++;
                        count = 1;
                        return 0;
                    },
                    Temperature: (int _, int _, ref GpuThermalReader.AmdThermal.AdlTemperature _) => 0,
                    FreeModule: () => freeModuleCalls++),
                allocMemory: size =>
                {
                    liveAllocations++;
                    return Marshal.AllocHGlobal(size);
                },
                freeMemory: ptr =>
                {
                    liveAllocations--;
                    Marshal.FreeHGlobal(ptr);
                });

            Assert.Null(amd.Read());
            Assert.Null(amd.Read());
            Assert.Null(amd.Read());

            Assert.Equal(1, createCalls);
            Assert.Equal(0, countCalls);
            Assert.Equal(0, liveAllocations);
            Assert.Equal(1, freeModuleCalls);
        }

        [Fact]
        public void AmdThermal_Shutdown_IsNonThrowingAndStillFreesAllocationsWhenDestroyThrows()
        {
            var liveAllocations = 0;
            var freeModuleCalls = 0;

            var amd = new GpuThermalReader.AmdThermal(
                loader: () => new GpuThermalReader.AmdThermal.AmdBindings(
                    Create: (alloc, connectedOnly) =>
                    {
                        _ = alloc(64);
                        return 0;
                    },
                    Destroy: () => throw new InvalidOperationException("simulated destroy failure"),
                    AdapterCount: (out int count) =>
                    {
                        count = 1;
                        return 0;
                    },
                    Temperature: (int _, int _, ref GpuThermalReader.AmdThermal.AdlTemperature temperature) =>
                    {
                        temperature.Temperature = 55000;
                        return 0;
                    },
                    FreeModule: () => freeModuleCalls++),
                allocMemory: size =>
                {
                    liveAllocations++;
                    return Marshal.AllocHGlobal(size);
                },
                freeMemory: ptr =>
                {
                    liveAllocations--;
                    Marshal.FreeHGlobal(ptr);
                });

            Assert.Equal(55.0f, amd.Read());
            Assert.Equal(1, liveAllocations);

            var ex = Record.Exception(() => amd.Shutdown());
            Assert.Null(ex);
            Assert.Equal(0, liveAllocations);
            Assert.Equal(1, freeModuleCalls);
        }

        [Fact]
        public void NvidiaThermal_InitializesOnce_AndUnloadsOnShutdown()
        {
            var initializeCalls = 0;
            var unloadCalls = 0;
            var enumCalls = 0;
            var freeModuleCalls = 0;

            var nvidia = new GpuThermalReader.NvidiaThermal(
                loader: () => new GpuThermalReader.NvidiaThermal.NvidiaBindings(
                    Initialize: () =>
                    {
                        initializeCalls++;
                        return 0;
                    },
                    Unload: () =>
                    {
                        unloadCalls++;
                        return 0;
                    },
                    EnumGpus: (IntPtr[] gpus, out int count) =>
                    {
                        enumCalls++;
                        gpus[0] = new IntPtr(1);
                        count = 1;
                        return 0;
                    },
                    GetThermal: (IntPtr _, int _, ref GpuThermalReader.NvidiaThermal.NvThermalSettings settings) =>
                    {
                        settings.Sensor0.CurrentTemp = 71;
                        return 0;
                    },
                    FreeModule: () => freeModuleCalls++));

            for (var i = 0; i < 5; i++)
            {
                Assert.Equal(71f, nvidia.Read());
            }

            Assert.Equal(1, initializeCalls);
            Assert.Equal(5, enumCalls);
            Assert.Equal(0, unloadCalls);

            nvidia.Shutdown();
            nvidia.Shutdown();

            Assert.Equal(1, unloadCalls);
            Assert.Equal(1, freeModuleCalls);
        }

        [Fact]
        public void NvidiaThermal_FailedInitialize_DoesNotRetry()
        {
            var initializeCalls = 0;
            var enumCalls = 0;
            var freeModuleCalls = 0;

            var nvidia = new GpuThermalReader.NvidiaThermal(
                loader: () => new GpuThermalReader.NvidiaThermal.NvidiaBindings(
                    Initialize: () =>
                    {
                        initializeCalls++;
                        return -1;
                    },
                    Unload: () => 0,
                    EnumGpus: (IntPtr[] _, out int count) =>
                    {
                        enumCalls++;
                        count = 0;
                        return 0;
                    },
                    GetThermal: (IntPtr _, int _, ref GpuThermalReader.NvidiaThermal.NvThermalSettings _) => 0,
                    FreeModule: () => freeModuleCalls++));

            Assert.Null(nvidia.Read());
            Assert.Null(nvidia.Read());
            Assert.Null(nvidia.Read());

            Assert.Equal(1, initializeCalls);
            Assert.Equal(0, enumCalls);
            Assert.Equal(1, freeModuleCalls);
        }

        [Fact]
        public void ReadAcpiThermalZone_DisablesAccessDeniedAndUnsupportedProbesForSession()
        {
            var now = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
            var perfCalls = 0;
            var acpiCalls = 0;

            using var provider = new HardwareSensorProvider(
                readPerfThermalZone: () =>
                {
                    perfCalls++;
                    throw new COMException("Invalid class", unchecked((int)0x80041010));
                },
                readMsAcpiThermalZone: () =>
                {
                    acpiCalls++;
                    throw new UnauthorizedAccessException("Access denied");
                },
                utcNow: () => now,
                wmiProbeCooldown: TimeSpan.FromSeconds(60),
                shutdownGpuDrivers: () => { });

            for (var i = 0; i < 10; i++)
            {
                Assert.Null(provider.ReadAcpiThermalZone());
                now = now.AddSeconds(3);
            }

            now = now.AddHours(2);
            Assert.Null(provider.ReadAcpiThermalZone());

            Assert.Equal(1, perfCalls);
            Assert.Equal(1, acpiCalls);
        }

        [Fact]
        public void ReadAcpiThermalZone_TracksProbesIndependently_FallbackContinuesWhenPerfDisabled()
        {
            var now = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
            var perfCalls = 0;
            var acpiCalls = 0;

            using var provider = new HardwareSensorProvider(
                readPerfThermalZone: () =>
                {
                    perfCalls++;
                    throw new COMException("Invalid class", unchecked((int)0x80041010));
                },
                readMsAcpiThermalZone: () =>
                {
                    acpiCalls++;
                    return 54.2f;
                },
                utcNow: () => now,
                wmiProbeCooldown: TimeSpan.FromSeconds(60),
                shutdownGpuDrivers: () => { });

            for (var i = 0; i < 4; i++)
            {
                Assert.Equal(54.2f, provider.ReadAcpiThermalZone());
                now = now.AddSeconds(3);
            }

            Assert.Equal(1, perfCalls);
            Assert.Equal(4, acpiCalls);
        }

        [Fact]
        public void ReadAcpiThermalZone_AppliesCooldownOnEmptyOrTransientFailure_AndRetriesAfterCooldown()
        {
            var now = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
            var perfCalls = 0;
            var acpiCalls = 0;

            using var provider = new HardwareSensorProvider(
                readPerfThermalZone: () =>
                {
                    perfCalls++;
                    return perfCalls switch
                    {
                        1 => null,
                        2 => throw new TimeoutException("Transient WMI timeout"),
                        _ => 58.0f
                    };
                },
                readMsAcpiThermalZone: () =>
                {
                    acpiCalls++;
                    throw new COMException("WBEM_E_ACCESS_DENIED", unchecked((int)0x80041003));
                },
                utcNow: () => now,
                wmiProbeCooldown: TimeSpan.FromSeconds(60),
                shutdownGpuDrivers: () => { });

            // Tick 0: perf returns null (enters 60s cooldown), acpi fails with access denied (disabled).
            Assert.Null(provider.ReadAcpiThermalZone());
            Assert.Equal(1, perfCalls);
            Assert.Equal(1, acpiCalls);

            // Subsequent 3-second ticks within cooldown: zero WMI probe executions.
            for (var seconds = 3; seconds < 60; seconds += 3)
            {
                now = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(seconds);
                Assert.Null(provider.ReadAcpiThermalZone());
            }
            Assert.Equal(1, perfCalls);
            Assert.Equal(1, acpiCalls);

            // At 60s: perf retries and fails transiently (enters another 60s cooldown); acpi stays disabled.
            now = new DateTime(2026, 1, 1, 0, 1, 0, DateTimeKind.Utc);
            Assert.Null(provider.ReadAcpiThermalZone());
            Assert.Equal(2, perfCalls);
            Assert.Equal(1, acpiCalls);

            // At 90s: still in cooldown.
            now = new DateTime(2026, 1, 1, 0, 1, 30, DateTimeKind.Utc);
            Assert.Null(provider.ReadAcpiThermalZone());
            Assert.Equal(2, perfCalls);
            Assert.Equal(1, acpiCalls);

            // At 120s: perf retries and succeeds.
            now = new DateTime(2026, 1, 1, 0, 2, 0, DateTimeKind.Utc);
            Assert.Equal(58.0f, provider.ReadAcpiThermalZone());
            Assert.Equal(3, perfCalls);
            Assert.Equal(1, acpiCalls);

            // At 123s: healthy perf probe runs normally without cooldown.
            now = new DateTime(2026, 1, 1, 0, 2, 3, DateTimeKind.Utc);
            Assert.Equal(58.0f, provider.ReadAcpiThermalZone());
            Assert.Equal(4, perfCalls);
            Assert.Equal(1, acpiCalls);
        }

        [Fact]
        public void HardwareSensorProvider_Dispose_InvokesGpuShutdownOnce()
        {
            var shutdownCalls = 0;
            var provider = new HardwareSensorProvider(
                readPerfThermalZone: () => null,
                readMsAcpiThermalZone: () => null,
                shutdownGpuDrivers: () => shutdownCalls++);

            provider.Dispose();
            provider.Dispose();

            Assert.Equal(1, shutdownCalls);
        }

        private class FakeHardwareSensorProvider : IHardwareSensorProvider
        {
            private readonly float? _cpuTemp;
            private readonly float? _gpuTemp;
            private readonly int? _batteryPercent;
            private readonly bool? _isCharging;
            private readonly bool _hasBattery;

            public bool UpdateCalled { get; private set; }
            public bool Disposed { get; private set; }

            public FakeHardwareSensorProvider(float? cpuTemp, float? gpuTemp, int? batteryPercent, bool? isCharging, bool hasBattery)
            {
                _cpuTemp = cpuTemp;
                _gpuTemp = gpuTemp;
                _batteryPercent = batteryPercent;
                _isCharging = isCharging;
                _hasBattery = hasBattery;
            }

            public (float? CpuTempC, float? GpuTempC) GetTemperatures() => (_cpuTemp, _gpuTemp);
            public (int? BatteryPercent, bool? IsCharging, bool HasBattery) GetPowerStatus() => (_batteryPercent, _isCharging, _hasBattery);
            public void UpdateSensors() => UpdateCalled = true;
            public void Dispose() => Disposed = true;
        }
    }
}
