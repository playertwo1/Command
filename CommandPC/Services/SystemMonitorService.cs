using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services
{
    public class SystemMonitorService : BackgroundService
    {
        private readonly ILogger<SystemMonitorService> _logger;
        private readonly IHubContext<DeckHub> _hubContext;
        private readonly MediaControlService _media;
        private readonly IHardwareSensorProvider? _sensorProvider;
        private PerformanceCounter? _cpuCounter;

        // Estado para throughput de rede (deltas por segundo).
        private long _lastSent;
        private long _lastRecv;
        private DateTime _lastNetTime = DateTime.UtcNow;

        // Counters de GPU (uso) por instância de engine 3D; cacheados entre ticks.
        private readonly Dictionary<string, PerformanceCounter> _gpuCounters = new();
        // A enumeração de instâncias ("GetInstanceNames") é cara e aloca uma string por
        // engine de GPU a cada chamada. Só rescaneia a cada N ticks; entre eles, só lê os
        // counters já cacheados (evita pressão de GC constante no loop de 1s).
        private int _gpuTick = 0;
        private const int GpuRescanEveryTicks = 30;

        // Snapshot de discos cacheado e atualizado em background a cada 30s para não travar o loop de 1 Hz.
        internal static readonly TimeSpan DiskRefreshInterval = TimeSpan.FromSeconds(30);
        private readonly Func<List<DiskVolumeDto>> _diskSampler;
        private readonly Func<DateTime> _utcNow;
        private volatile List<DiskVolumeDto> _cachedDisks = new();
        private long _lastDiskRefreshTicks = long.MinValue;
        private int _diskRefreshInFlight;
        private Task? _activeDiskRefreshTask;
        private CancellationToken _hostStoppingToken;

        public const string StatsEvent = "ReceiveSystemStats";
        public const string HistoryEvent = "ReceiveSystemStatsHistory";

        // Buffer circular para os últimos 60 segundos de telemetria
        private readonly object _historyLock = new();
        private readonly Queue<MetricSampleDto> _history = new(60);

        /// <summary>Última amostra de telemetria coletada pelo monitor de sistema.</summary>
        public SystemStats LastStats { get; private set; } = new();

        public void RecordSample(MetricSampleDto sample)
        {
            lock (_historyLock)
            {
                while (_history.Count >= 60)
                {
                    _history.Dequeue();
                }
                _history.Enqueue(sample);
            }
        }

        public List<MetricSampleDto> GetHistorySnapshot()
        {
            lock (_historyLock)
            {
                return _history.ToList();
            }
        }

        public SystemMonitorService(
            ILogger<SystemMonitorService> logger,
            IHubContext<DeckHub> hubContext,
            MediaControlService media,
            IHardwareSensorProvider? sensorProvider = null)
            : this(logger, hubContext, media, sensorProvider, diskSampler: null, utcNow: null)
        {
        }

        internal SystemMonitorService(
            ILogger<SystemMonitorService> logger,
            IHubContext<DeckHub> hubContext,
            MediaControlService media,
            IHardwareSensorProvider? sensorProvider,
            Func<List<DiskVolumeDto>>? diskSampler,
            Func<DateTime>? utcNow)
        {
            _logger = logger;
            _hubContext = hubContext;
            _media = media;
            _sensorProvider = sensorProvider;
            _diskSampler = diskSampler ?? (() => SampleDisks(_logger));
            _utcNow = utcNow ?? (() => DateTime.UtcNow);
        }

        internal Task? ActiveDiskRefreshTask => Volatile.Read(ref _activeDiskRefreshTask);

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            _hostStoppingToken = stoppingToken;
            if (!OperatingSystem.IsWindows())
            {
                _logger.LogWarning("SystemMonitorService is only supported on Windows.");
                return;
            }

            try
            {
                try
                {
                    _cpuCounter = new PerformanceCounter("Processor", "% Processor Time", "_Total");
                }
#pragma warning disable CA1031 // Inicializacao de PerformanceCounter pode falhar por idioma/registro; tenta fallback PT-BR
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Contador de CPU em ingles indisponivel; tentando fallback PT-BR");
                    // Fallback for PT-BR
                    try { _cpuCounter = new PerformanceCounter("Processador", "% tempo de processador", "_Total"); }
                    catch (Exception ptEx) { _logger.LogError(ptEx, "Failed to init CPU Counter"); }
                }
#pragma warning restore CA1031

                if (_cpuCounter != null) _cpuCounter.NextValue();
            }
#pragma warning disable CA1031 // Falha na inicializacao dos monitores e registrada sem derrubar o host
            catch (Exception ex)
            {
                _logger.LogError(ex, "Fatal Error initializing Monitors");
                return;
            }
#pragma warning restore CA1031

            // Amostragem inicial para que endpoints REST tenham dados imediatos
            try
            {
                SampleStats();
            }
#pragma warning disable CA1031 // Amostragem inicial e best-effort para aquecer cache de telemetria
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Erro na amostragem inicial de telemetria");
            }
#pragma warning restore CA1031

            int tick = 0;
            while (!stoppingToken.IsCancellationRequested)
            {
                try
                {
                    // Sem clientes ouvindo, não computa nem transmite nada — evita o poll
                    // de mídia WinRT (caro) e as alocações de rede/GPU 24/7 com o app ocioso.
                    if (DeckHub.ConnectedCount <= 0)
                    {
                        await Task.Delay(1000, stoppingToken);
                        continue;
                    }

                    // Broadcast to clients listening on "ReceiveSystemStats" (single-sample delta)
                    await SampleAndBroadcastAsync(stoppingToken);

                    // Estado de reprodução de mídia (pra botões play/pause refletirem).
                    // A cada 3s: o acesso WinRT (RequestAsync) é caro; 1s era exagero.
                    if (tick % 3 == 0)
                    {
                        try
                        {
                            var playing = await _media.IsAnythingPlayingAsync();
                            await _hubContext.Clients.All.SendAsync("ReceiveMediaStatus",
                                new { playing }, cancellationToken: stoppingToken);
                        }
                        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                        {
                            // Encerramento normal do servico durante poll de midia.
                        }
#pragma warning disable CA1031 // Poll de midia e broadcast periodico de telemetria sao best-effort no loop do servico
                        catch (Exception ex)
                        {
                            _logger.LogDebug(ex, "Falha ao consultar ou transmitir status de midia (ReceiveMediaStatus)");
                        }
                    }
                }
                catch (Exception ex)
                {
                    _logger.LogError(ex, "Error broadcasting system stats");
                }
#pragma warning restore CA1031

                tick++;
                await Task.Delay(1000, stoppingToken);
            }

            // Libera os PerformanceCounter ao encerrar o serviço.
#pragma warning disable CA1031 // Descarte de PerformanceCounters ao encerrar servico e limpeza best-effort
            try { _cpuCounter?.Dispose(); }
            catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar contador de CPU ao encerrar servico"); }
            foreach (var c in _gpuCounters.Values)
            {
                try { c.Dispose(); }
                catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar contador de GPU ao encerrar servico"); }
            }
#pragma warning restore CA1031
            _gpuCounters.Clear();
        }

        public SystemStats SampleStats() => SampleStatsCore(includeFullHistory: true);

        internal SystemStats SampleBroadcastStats() => SampleStatsCore(includeFullHistory: false);

        internal async Task<SystemStats> SampleAndBroadcastAsync(CancellationToken cancellationToken = default)
        {
            var stats = SampleBroadcastStats();
            await _hubContext.Clients.All.SendAsync(StatsEvent, stats, cancellationToken: cancellationToken);
            return stats;
        }

        /// <summary>
        /// Retorna o snapshot completo de telemetria (incluindo até 60 amostras em <see cref="SystemStats.History"/>)
        /// para endpoints REST (/api/metrics e /api/v1/metrics), sem alocar cópia do histórico a cada tick SignalR.
        /// </summary>
        public SystemStats GetMetricsSnapshot()
        {
            var current = LastStats;
            if (current.UptimeSeconds <= 0)
            {
                return SampleStats();
            }

            return CloneWithHistory(current, GetHistorySnapshot());
        }

        private static SystemStats CloneWithHistory(SystemStats source, List<MetricSampleDto> history)
        {
            return new SystemStats
            {
                CpuUsage = source.CpuUsage,
                RamTotal = source.RamTotal,
                RamAvailable = source.RamAvailable,
                RamUsage = source.RamUsage,
                NetUpKBps = source.NetUpKBps,
                NetDownKBps = source.NetDownKBps,
                GpuUsage = source.GpuUsage,
                DiskUsage = source.DiskUsage,
                DiskTotalGB = source.DiskTotalGB,
                DiskAvailableGB = source.DiskAvailableGB,
                UptimeSeconds = source.UptimeSeconds,
                CpuTempC = source.CpuTempC,
                GpuTempC = source.GpuTempC,
                BatteryPercent = source.BatteryPercent,
                IsCharging = source.IsCharging,
                HasBattery = source.HasBattery,
                History = history,
                Disks = source.Disks
            };
        }

        private SystemStats SampleStatsCore(bool includeFullHistory)
        {
            var cpu = _cpuCounter?.NextValue() ?? 0;

            // RAM via GlobalMemoryStatusEx: total, disponível e % de uso de uma vez.
            var mem = new MEMORYSTATUSEX();
            float ramTotal = 0, ramAvailable = 0, ramLoad = 0;
            if (GlobalMemoryStatusEx(mem))
            {
                ramTotal = mem.ullTotalPhys / (1024f * 1024f); // MB
                ramAvailable = mem.ullAvailPhys / (1024f * 1024f); // MB
                ramLoad = mem.dwMemoryLoad; // % usada (0-100)
            }

            var (netUp, netDown) = SampleNetwork();
            var disks = GetCachedDisksAndTriggerRefresh();
            var (diskUsage, diskTotal, diskFree) = SampleDisk(disks, _logger);
            long uptime = Environment.TickCount64 / 1000;

            // Telemetria estendida de sensores e energia (v0.2)
            _sensorProvider?.UpdateSensors();
            var (cpuTemp, gpuTemp) = _sensorProvider?.GetTemperatures() ?? (null, null);
            var (batteryPercent, isCharging, hasBattery) = _sensorProvider?.GetPowerStatus() ?? (null, null, false);

            float roundedCpu = (float)Math.Round(cpu, 1);
            float roundedRam = (float)Math.Round(ramLoad, 1);
            float gpuUsage = SampleGpu();

            var sample = new MetricSampleDto
            {
                TimestampUtc = DateTime.UtcNow,
                Cpu = roundedCpu,
                Ram = roundedRam,
                Gpu = gpuUsage,
                CpuTempC = cpuTemp,
                GpuTempC = gpuTemp
            };
            RecordSample(sample);

            var stats = new SystemStats
            {
                CpuUsage = roundedCpu,
                RamTotal = ramTotal,
                RamAvailable = ramAvailable,
                RamUsage = roundedRam,
                NetUpKBps = netUp,
                NetDownKBps = netDown,
                GpuUsage = gpuUsage,
                DiskUsage = diskUsage,
                DiskTotalGB = diskTotal,
                DiskAvailableGB = diskFree,
                UptimeSeconds = uptime,
                CpuTempC = cpuTemp,
                GpuTempC = gpuTemp,
                BatteryPercent = batteryPercent,
                IsCharging = isCharging,
                HasBattery = hasBattery,
                History = includeFullHistory ? GetHistorySnapshot() : new List<MetricSampleDto>(1) { sample },
                Disks = disks
            };
            LastStats = stats;
            return stats;
        }

        private (float up, float down) SampleNetwork()
        {
            long sent = 0, recv = 0;
            try
            {
                foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (ni.OperationalStatus != OperationalStatus.Up) continue;
                    if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                    var s = ni.GetIPv4Statistics();
                    sent += s.BytesSent;
                    recv += s.BytesReceived;
                }
            }
            catch (NetworkInformationException ex)
            {
                _logger.LogDebug(ex, "Falha ao consultar interfaces de rede em SampleNetwork");
            }
#pragma warning disable CA1031 // Coleta de rede e sonda best-effort de telemetria
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "Erro inesperado ao coletar metricas de rede em SampleNetwork");
            }
#pragma warning restore CA1031

            var now = DateTime.UtcNow;
            var elapsed = (now - _lastNetTime).TotalSeconds;
            float up = 0, down = 0;
            if (_lastSent > 0 && elapsed > 0.1)
            {
                up = (float)Math.Max(0, (sent - _lastSent) / elapsed / 1024.0);   // KB/s
                down = (float)Math.Max(0, (recv - _lastRecv) / elapsed / 1024.0); // KB/s
            }
            _lastSent = sent;
            _lastRecv = recv;
            _lastNetTime = now;
            return (up, down);
        }

        internal List<DiskVolumeDto> GetCachedDisksAndTriggerRefresh()
        {
            var now = _utcNow();
            var lastTicks = Interlocked.Read(ref _lastDiskRefreshTicks);
            var isExpired = lastTicks == long.MinValue || (now - new DateTime(lastTicks, DateTimeKind.Utc)) >= DiskRefreshInterval;

            if (isExpired &&
                !_hostStoppingToken.IsCancellationRequested &&
                Interlocked.CompareExchange(ref _diskRefreshInFlight, 1, 0) == 0)
            {
                var refreshTask = Task.Run(() =>
                {
                    try
                    {
                        var sampled = _diskSampler();
                        if (sampled != null)
                        {
                            _cachedDisks = sampled;
                        }
                    }
#pragma warning disable CA1031 // Sonda de discos em background e best-effort; mantem ultimo snapshot em caso de falha
                    catch (Exception ex)
                    {
                        _logger.LogDebug(ex, "Falha ao atualizar snapshot de discos em background");
                    }
#pragma warning restore CA1031
                    finally
                    {
                        Interlocked.Exchange(ref _lastDiskRefreshTicks, _utcNow().Ticks);
                        Interlocked.Exchange(ref _diskRefreshInFlight, 0);
                    }
                });
                Volatile.Write(ref _activeDiskRefreshTask, refreshTask);
            }

            return _cachedDisks;
        }

        public static List<DiskVolumeDto> SampleDisks(ILogger? logger = null)
        {
            var disks = new List<DiskVolumeDto>();
            try
            {
                foreach (var drive in DriveInfo.GetDrives())
                {
                    if (drive.DriveType == DriveType.Fixed && drive.IsReady)
                    {
                        float total = drive.TotalSize / (1024f * 1024f * 1024f);
                        float free = drive.AvailableFreeSpace / (1024f * 1024f * 1024f);
                        float used = total - free;
                        float usage = total > 0 ? (used / total) * 100f : 0f;
                        string label = string.Empty;
                        try { label = drive.VolumeLabel; }
                        catch (IOException ex)
                        {
                            logger?.LogDebug(ex, "Falha de I/O ao ler rotulo do volume {Drive}", drive.Name);
                        }
                        catch (UnauthorizedAccessException ex)
                        {
                            logger?.LogDebug(ex, "Sem permissao para ler rotulo do volume {Drive}", drive.Name);
                        }
#pragma warning disable CA1031 // Leitura de rotulo de volume e sonda best-effort
                        catch (Exception ex)
                        {
                            logger?.LogDebug(ex, "Erro inesperado ao ler rotulo do volume {Drive}", drive.Name);
                        }
#pragma warning restore CA1031
                        if (string.IsNullOrWhiteSpace(label))
                        {
                            label = drive.Name.TrimEnd('\\');
                        }

                        disks.Add(new DiskVolumeDto
                        {
                            Name = drive.Name.TrimEnd('\\'),
                            Label = label,
                            TotalGB = (float)Math.Round(total, 1),
                            AvailableGB = (float)Math.Round(free, 1),
                            UsagePercent = (float)Math.Round(usage, 1)
                        });
                    }
                }
            }
#pragma warning disable CA1031 // Enumeracao de discos e sonda best-effort de telemetria
            catch (Exception ex)
            {
                logger?.LogDebug(ex, "Falha ao enumerar discos fixos em SampleDisks");
            }
#pragma warning restore CA1031
            return disks;
        }

        private static (float usage, float totalGb, float freeGb) SampleDisk(List<DiskVolumeDto> disks, ILogger? logger = null)
        {
            try
            {
                string sysDrive = (Path.GetPathRoot(Environment.SystemDirectory) ?? "C:").TrimEnd('\\');
                var primary = disks.FirstOrDefault(d => string.Equals(d.Name, sysDrive, StringComparison.OrdinalIgnoreCase))
                              ?? disks.FirstOrDefault();
                if (primary != null)
                {
                    return (primary.UsagePercent, primary.TotalGB, primary.AvailableGB);
                }
            }
#pragma warning disable CA1031 // Selecao de disco principal e sonda best-effort de telemetria
            catch (Exception ex)
            {
                logger?.LogDebug(ex, "Falha ao selecionar disco principal em SampleDisk");
            }
#pragma warning restore CA1031
            return (0, 0, 0);
        }

        private float SampleGpu()
        {
            try
            {
                // Rescan das instâncias só de tempos em tempos (caro). No 1º tick e a cada N.
                if (_gpuTick++ % GpuRescanEveryTicks == 0)
                {
                    var cat = new PerformanceCounterCategory("GPU Engine");
                    var names = cat.GetInstanceNames()
                        .Where(n => n.EndsWith("engtype_3D", StringComparison.Ordinal))
                        .ToHashSet();

                    foreach (var n in names)
                    {
                        if (!_gpuCounters.ContainsKey(n))
                        {
                            var c = new PerformanceCounter("GPU Engine", "Utilization Percentage", n, true);
                            try { c.NextValue(); } // prime: 1ª leitura é 0
                            catch (InvalidOperationException ex)
                            {
                                _logger.LogDebug(ex, "Instancia de GPU {Instance} encerrada durante inicializacao do contador", n);
                            }
#pragma warning disable CA1031 // Contadores GPU Engine sao sondas best-effort e podem desaparecer dinamicamente
                            catch (Exception ex)
                            {
                                _logger.LogDebug(ex, "Falha ao inicializar contador de GPU {Instance}", n);
                            }
                            _gpuCounters[n] = c;
                        }
                    }
                    foreach (var key in _gpuCounters.Keys.Where(k => !names.Contains(k)).ToList())
                    {
                        try { _gpuCounters[key].Dispose(); }
                        catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar contador de GPU obsoleto {Instance}", key); }
                        _gpuCounters.Remove(key);
                    }
                }

                float sum = 0;
                foreach (var c in _gpuCounters.Values)
                {
                    try { sum += c.NextValue(); }
                    catch (InvalidOperationException ex)
                    {
                        _logger.LogDebug(ex, "Instancia de GPU encerrada durante leitura do contador");
                    }
                    catch (Exception ex)
                    {
                        _logger.LogDebug(ex, "Falha ao ler contador de GPU");
                    }
                }
                return Math.Min(sum, 100f);
            }
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "GPU Engine indisponivel neste sistema");
                return 0; // GPU Engine indisponível neste sistema
            }
#pragma warning restore CA1031
        }

        [StructLayout(LayoutKind.Sequential)]
        private class MEMORYSTATUSEX
        {
            public uint dwLength;
            public uint dwMemoryLoad;
            public ulong ullTotalPhys;
            public ulong ullAvailPhys;
            public ulong ullTotalPageFile;
            public ulong ullAvailPageFile;
            public ulong ullTotalVirtual;
            public ulong ullAvailVirtual;
            public ulong ullAvailExtendedVirtual;

            public MEMORYSTATUSEX()
            {
                dwLength = (uint)Marshal.SizeOf<MEMORYSTATUSEX>();
            }
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GlobalMemoryStatusEx([In, Out] MEMORYSTATUSEX lpBuffer);
    }
}
