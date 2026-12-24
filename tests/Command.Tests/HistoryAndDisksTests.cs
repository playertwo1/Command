using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class HistoryAndDisksTests
    {
        [Fact]
        public void MetricSampleDto_DefaultAndAssignment()
        {
            var now = DateTime.UtcNow;
            var sample = new MetricSampleDto
            {
                TimestampUtc = now,
                Cpu = 42.5f,
                Ram = 68.2f,
                Gpu = 15.0f,
                CpuTempC = 55.0f,
                GpuTempC = 50.0f
            };

            Assert.Equal(now, sample.TimestampUtc);
            Assert.Equal(42.5f, sample.Cpu);
            Assert.Equal(68.2f, sample.Ram);
            Assert.Equal(15.0f, sample.Gpu);
            Assert.Equal(55.0f, sample.CpuTempC);
            Assert.Equal(50.0f, sample.GpuTempC);
        }

        [Fact]
        public void DiskVolumeDto_DefaultAndAssignment()
        {
            var disk = new DiskVolumeDto
            {
                Name = "C:",
                Label = "Windows SSD",
                TotalGB = 512.0f,
                AvailableGB = 256.0f,
                UsagePercent = 50.0f
            };

            Assert.Equal("C:", disk.Name);
            Assert.Equal("Windows SSD", disk.Label);
            Assert.Equal(512.0f, disk.TotalGB);
            Assert.Equal(256.0f, disk.AvailableGB);
            Assert.Equal(50.0f, disk.UsagePercent);
        }

        [Fact]
        public void SystemStats_Serialization_IncludesHistoryAndDisksCamelCase()
        {
            var stats = new SystemStats
            {
                CpuUsage = 15.0f,
                RamUsage = 50.0f,
                History =
                {
                    new MetricSampleDto
                    {
                        TimestampUtc = new DateTime(2026, 10, 17, 19, 0, 0, DateTimeKind.Utc),
                        Cpu = 15.0f,
                        Ram = 50.0f,
                        Gpu = 5.0f,
                        CpuTempC = 45.0f,
                        GpuTempC = null
                    }
                },
                Disks =
                {
                    new DiskVolumeDto
                    {
                        Name = "C:",
                        Label = "System",
                        TotalGB = 476.0f,
                        AvailableGB = 120.0f,
                        UsagePercent = 74.8f
                    }
                }
            };

            var options = new JsonSerializerOptions
            {
                PropertyNamingPolicy = JsonNamingPolicy.CamelCase
            };
            string json = JsonSerializer.Serialize(stats, options);

            Assert.Contains("\"history\":[", json);
            Assert.Contains("\"timestampUtc\":", json);
            Assert.Contains("\"cpu\":15", json);
            Assert.Contains("\"cpuTempC\":45", json);
            Assert.Contains("\"disks\":[", json);
            Assert.Contains("\"name\":\"C:\"", json);
            Assert.Contains("\"label\":\"System\"", json);
            Assert.Contains("\"usagePercent\":74.8", json);
        }

        [Fact]
        public void SystemMonitorService_HistoryBuffer_CapsAt60AndMaintainsFifoOrder()
        {
            var monitor = new SystemMonitorService(
                NullLogger<SystemMonitorService>.Instance,
                new FakeHubContext(),
                new MediaControlService(NullLogger<MediaControlService>.Instance)
            );

            // Adiciona 75 amostras sequenciais (1 a 75)
            for (int i = 1; i <= 75; i++)
            {
                monitor.RecordSample(new MetricSampleDto
                {
                    TimestampUtc = DateTime.UtcNow,
                    Cpu = i,
                    Ram = 50.0f,
                    Gpu = 10.0f
                });
            }

            var snapshot = monitor.GetHistorySnapshot();

            // Capacidade máxima é exatamente 60
            Assert.Equal(60, snapshot.Count);

            // FIFO: As primeiras 15 foram descartadas. O buffer deve conter de 16 a 75.
            Assert.Equal(16f, snapshot.First().Cpu);
            Assert.Equal(75f, snapshot.Last().Cpu);
        }

        [Fact]
        public void SystemMonitorService_SampleDisks_OnWindows_ReturnsValidFixedVolumes()
        {
            if (!OperatingSystem.IsWindows()) return;

            var disks = SystemMonitorService.SampleDisks();

            Assert.NotEmpty(disks);
            foreach (var disk in disks)
            {
                Assert.False(string.IsNullOrWhiteSpace(disk.Name));
                Assert.True(disk.TotalGB > 0, $"Drive {disk.Name} TotalGB should be > 0");
                Assert.True(disk.AvailableGB >= 0, $"Drive {disk.Name} AvailableGB should be >= 0");
                Assert.InRange(disk.UsagePercent, 0f, 100f);
            }

            // O volume de sistema (ex.: C:) deve estar presente na lista
            var sysDrive = (System.IO.Path.GetPathRoot(Environment.SystemDirectory) ?? "C:").TrimEnd('\\');
            Assert.Contains(disks, d => string.Equals(d.Name, sysDrive, StringComparison.OrdinalIgnoreCase));
        }

        [Fact]
        public async Task SystemMonitorService_BroadcastsSingleSampleDelta_WhileRestSnapshotKeepsFullHistory()
        {
            var recordingProxy = new RecordingClientProxy();
            var monitor = new SystemMonitorService(
                NullLogger<SystemMonitorService>.Instance,
                new FakeHubContext(recordingProxy),
                new MediaControlService(NullLogger<MediaControlService>.Instance)
            );

            var baseTime = new DateTime(2026, 10, 17, 19, 0, 0, DateTimeKind.Utc);
            for (int i = 1; i <= 60; i++)
            {
                monitor.RecordSample(new MetricSampleDto
                {
                    TimestampUtc = baseTime.AddSeconds(i),
                    Cpu = i,
                    Ram = 50.0f,
                    Gpu = 10.0f
                });
            }

            if (!OperatingSystem.IsWindows())
            {
                // Em ambientes não-Windows (ex.: Linux), GlobalMemoryStatusEx não está disponível;
                // valida pelo menos o snapshot de histórico FIFO.
                Assert.Equal(60, monitor.GetHistorySnapshot().Count);
                return;
            }

            var broadcastStats = await monitor.SampleAndBroadcastAsync();

            var sent = Assert.Single(recordingProxy.SentCalls, c => c.Method == SystemMonitorService.StatsEvent);
            var sentStats = Assert.IsType<SystemStats>(Assert.Single(sent.Args));
            Assert.Same(broadcastStats, sentStats);

            // Broadcast SignalR de 1 Hz contém no máximo 1 amostra (delta)
            Assert.Single(sentStats.History);

            // REST (/api/metrics e /api/v1/metrics) continua retornando as 60 amostras em ordem FIFO
            var restSnapshot = monitor.GetMetricsSnapshot();
            Assert.Equal(60, restSnapshot.History.Count);
            Assert.Equal(2f, restSnapshot.History.First().Cpu);
            Assert.Equal(60f, restSnapshot.History[^2].Cpu);
            Assert.Equal(sentStats.History[0].TimestampUtc, restSnapshot.History.Last().TimestampUtc);
        }

        [Fact]
        public async Task DeckHub_OnConnectedAsync_SendsInitial60SampleHistorySnapshotToCaller()
        {
            var monitor = new SystemMonitorService(
                NullLogger<SystemMonitorService>.Instance,
                new FakeHubContext(),
                new MediaControlService(NullLogger<MediaControlService>.Instance)
            );

            var baseTime = new DateTime(2026, 10, 17, 19, 0, 0, DateTimeKind.Utc);
            for (int i = 1; i <= 60; i++)
            {
                monitor.RecordSample(new MetricSampleDto
                {
                    TimestampUtc = baseTime.AddSeconds(i),
                    Cpu = i,
                    Ram = 45.0f,
                    Gpu = 15.0f,
                    CpuTempC = 55.0f,
                    GpuTempC = 48.0f
                });
            }

            var callerProxy = new RecordingClientProxy();
            var clientsMock = new Mock<IHubCallerClients>();
            clientsMock.SetupGet(c => c.Caller).Returns(callerProxy);

            var contextMock = new Mock<HubCallerContext>();
            contextMock.SetupGet(c => c.ConnectionId).Returns("conn-telemetry-test");

            var servicesMock = new Mock<IServiceProvider>();
            servicesMock.Setup(sp => sp.GetService(typeof(SystemMonitorService))).Returns(monitor);

            var hub = new DeckHub(servicesMock.Object, NullLogger<DeckHub>.Instance)
            {
                Clients = clientsMock.Object,
                Context = contextMock.Object
            };

            try
            {
                await hub.OnConnectedAsync();

                var historyCall = Assert.Single(
                    callerProxy.SentCalls,
                    c => c.Method == SystemMonitorService.HistoryEvent);
                var history = Assert.IsType<List<MetricSampleDto>>(Assert.Single(historyCall.Args));
                Assert.Equal(60, history.Count);
                Assert.Equal(1f, history.First().Cpu);
                Assert.Equal(60f, history.Last().Cpu);
            }
            finally
            {
                await hub.OnDisconnectedAsync(null);
            }
        }

        [Fact]
        public void SignalR_SingleSampleReceiveSystemStatsFrame_DropsBelow580BytesWithAtLeast92PercentReduction()
        {
            var baseTime = new DateTime(2026, 10, 17, 19, 0, 0, DateTimeKind.Utc).AddTicks(1234567);
            var fullHistory = Enumerable.Range(1, 60)
                .Select(i => new MetricSampleDto
                {
                    TimestampUtc = baseTime.AddSeconds(i),
                    Cpu = 24.5f,
                    Ram = 61.2f,
                    Gpu = 18.4f,
                    CpuTempC = 58.5f,
                    GpuTempC = 51.3f
                })
                .ToList();

            var disks = new List<DiskVolumeDto>
            {
                new DiskVolumeDto
                {
                    Name = "C:",
                    Label = "System",
                    TotalGB = 476.0f,
                    AvailableGB = 120.5f,
                    UsagePercent = 74.7f
                }
            };

            SystemStats BuildStats(List<MetricSampleDto> history) => new()
            {
                CpuUsage = 24.5f,
                RamUsage = 61.2f,
                RamTotal = 16384.0f,
                RamAvailable = 6357.0f,
                NetUpKBps = 12.4f,
                NetDownKBps = 148.9f,
                GpuUsage = 18.4f,
                DiskUsage = 74.7f,
                DiskTotalGB = 476.0f,
                DiskAvailableGB = 120.5f,
                UptimeSeconds = 86400,
                CpuTempC = 58.5f,
                GpuTempC = 51.0f,
                BatteryPercent = null,
                IsCharging = null,
                HasBattery = false,
                History = history,
                Disks = disks
            };

            var options = new JsonSerializerOptions
            {
                PropertyNamingPolicy = JsonNamingPolicy.CamelCase
            };

            string WrapSignalRInvocation(SystemStats payload) =>
                JsonSerializer.Serialize(new
                {
                    type = 1,
                    target = SystemMonitorService.StatsEvent,
                    arguments = new object[] { payload }
                }, options) + "\u001e";

            int fullFrameBytes = Encoding.UTF8.GetByteCount(WrapSignalRInvocation(BuildStats(fullHistory)));
            int deltaFrameBytes = Encoding.UTF8.GetByteCount(WrapSignalRInvocation(BuildStats(new List<MetricSampleDto>(1) { fullHistory[^1] })));

            double reductionPercent = (1.0 - ((double)deltaFrameBytes / fullFrameBytes)) * 100.0;

            Assert.True(deltaFrameBytes <= 580, $"Expected delta SignalR frame <= 580 bytes, got {deltaFrameBytes} bytes.");
            Assert.True(reductionPercent >= 92.0, $"Expected >= 92.0% reduction, got {reductionPercent:F2}% ({fullFrameBytes} -> {deltaFrameBytes} bytes).");
        }

        [Fact]
        public async Task SystemMonitorService_DiskCache_ThrottlesTo30SecondsAcross60Ticks()
        {
            var now = new DateTime(2026, 10, 17, 19, 0, 0, DateTimeKind.Utc);
            int probeCalls = 0;

            var monitor = new SystemMonitorService(
                NullLogger<SystemMonitorService>.Instance,
                new FakeHubContext(),
                new MediaControlService(NullLogger<MediaControlService>.Instance),
                sensorProvider: null,
                diskSampler: () =>
                {
                    int call = Interlocked.Increment(ref probeCalls);
                    return new List<DiskVolumeDto>
                    {
                        new() { Name = "C:", Label = $"Pass-{call}", TotalGB = 500, AvailableGB = 200, UsagePercent = 60 }
                    };
                },
                utcNow: () => now);

            for (int tick = 0; tick < 60; tick++)
            {
                _ = monitor.GetCachedDisksAndTriggerRefresh();
                var pending = monitor.ActiveDiskRefreshTask;
                if (pending != null)
                {
                    await pending.WaitAsync(TimeSpan.FromSeconds(2));
                }
                now = now.AddSeconds(1);
            }

            Assert.Equal(2, probeCalls);
            var latest = monitor.GetCachedDisksAndTriggerRefresh();
            Assert.Single(latest);
            Assert.Equal("Pass-2", latest[0].Label);
        }

        [Fact]
        public async Task SystemMonitorService_DiskCache_DoesNotBlockWhenProbeStallsAndPreventsOverlap()
        {
            var now = new DateTime(2026, 10, 17, 19, 0, 0, DateTimeKind.Utc);
            var probeEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var releaseProbe = new ManualResetEventSlim(false);
            int probeCalls = 0;

            var monitor = new SystemMonitorService(
                NullLogger<SystemMonitorService>.Instance,
                new FakeHubContext(),
                new MediaControlService(NullLogger<MediaControlService>.Instance),
                sensorProvider: null,
                diskSampler: () =>
                {
                    Interlocked.Increment(ref probeCalls);
                    probeEntered.TrySetResult();
                    releaseProbe.Wait(TimeSpan.FromSeconds(5));
                    return new List<DiskVolumeDto>
                    {
                        new() { Name = "C:", Label = "Ready", TotalGB = 512, AvailableGB = 256, UsagePercent = 50 }
                    };
                },
                utcNow: () => now);

            // First call starts background refresh and returns immediately without blocking.
            var initial = monitor.GetCachedDisksAndTriggerRefresh();
            Assert.Empty(initial);
            await probeEntered.Task.WaitAsync(TimeSpan.FromSeconds(2));

            // Even if clock advances past interval while probe is in flight, no overlapping probe starts.
            now = now.AddMinutes(2);
            var whileStalled = monitor.GetCachedDisksAndTriggerRefresh();
            Assert.Empty(whileStalled);
            Assert.Equal(1, probeCalls);

            releaseProbe.Set();
            var pending = monitor.ActiveDiskRefreshTask;
            if (pending != null)
            {
                await pending.WaitAsync(TimeSpan.FromSeconds(2));
            }

            var populated = monitor.GetCachedDisksAndTriggerRefresh();
            Assert.Single(populated);
            Assert.Equal("Ready", populated[0].Label);
        }

        [Fact]
        public async Task SystemMonitorService_DiskCache_RetainsLastGoodSnapshotOnError()
        {
            var now = new DateTime(2026, 10, 17, 19, 0, 0, DateTimeKind.Utc);
            int probeCalls = 0;

            var monitor = new SystemMonitorService(
                NullLogger<SystemMonitorService>.Instance,
                new FakeHubContext(),
                new MediaControlService(NullLogger<MediaControlService>.Instance),
                sensorProvider: null,
                diskSampler: () =>
                {
                    int call = Interlocked.Increment(ref probeCalls);
                    if (call == 1)
                    {
                        return new List<DiskVolumeDto>
                        {
                            new() { Name = "C:", Label = "Healthy", TotalGB = 1000, AvailableGB = 500, UsagePercent = 50 }
                        };
                    }
                    throw new InvalidOperationException("Simulated I/O failure");
                },
                utcNow: () => now);

            _ = monitor.GetCachedDisksAndTriggerRefresh();
            if (monitor.ActiveDiskRefreshTask is { } firstTask)
            {
                await firstTask.WaitAsync(TimeSpan.FromSeconds(2));
            }

            now = now.AddSeconds(35);
            _ = monitor.GetCachedDisksAndTriggerRefresh();
            if (monitor.ActiveDiskRefreshTask is { } secondTask)
            {
                await secondTask.WaitAsync(TimeSpan.FromSeconds(2));
            }

            Assert.Equal(2, probeCalls);
            var retained = monitor.GetCachedDisksAndTriggerRefresh();
            Assert.Single(retained);
            Assert.Equal("Healthy", retained[0].Label);
        }

        private class FakeHubContext : IHubContext<DeckHub>
        {
            private readonly IClientProxy _allProxy;

            public FakeHubContext(IClientProxy? allProxy = null)
            {
                _allProxy = allProxy ?? new FakeClientProxy();
            }

            public IHubClients Clients => new FakeHubClients(_allProxy);
            public IGroupManager Groups => throw new NotImplementedException();
        }

        private class FakeHubClients : IHubClients
        {
            private readonly IClientProxy _allProxy;

            public FakeHubClients(IClientProxy allProxy)
            {
                _allProxy = allProxy;
            }

            public IClientProxy All => _allProxy;
            public IClientProxy AllExcept(IReadOnlyList<string> excludedConnectionIds) => new FakeClientProxy();
            public IClientProxy Client(string connectionId) => new FakeClientProxy();
            public IClientProxy Clients(IReadOnlyList<string> connectionIds) => new FakeClientProxy();
            public IClientProxy Group(string groupName) => new FakeClientProxy();
            public IClientProxy GroupExcept(string groupName, IReadOnlyList<string> excludedConnectionIds) => new FakeClientProxy();
            public IClientProxy Groups(IReadOnlyList<string> groupNames) => new FakeClientProxy();
            public IClientProxy User(string userId) => new FakeClientProxy();
            public IClientProxy Users(IReadOnlyList<string> userIds) => new FakeClientProxy();
        }

        private class FakeClientProxy : IClientProxy
        {
            public Task SendCoreAsync(string method, object?[] args, CancellationToken cancellationToken = default)
            {
                return Task.CompletedTask;
            }
        }

        private class RecordingClientProxy : ISingleClientProxy
        {
            public List<(string Method, object?[] Args)> SentCalls { get; } = new();

            public Task SendCoreAsync(string method, object?[] args, CancellationToken cancellationToken = default)
            {
                SentCalls.Add((method, args));
                return Task.CompletedTask;
            }

            public Task<T> InvokeCoreAsync<T>(string method, object?[] args, CancellationToken cancellationToken = default)
            {
                throw new NotImplementedException();
            }
        }
    }
}
