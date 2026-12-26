using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public interface ITopProcessesService
    {
        TopProcessesResponseDto GetTopProcesses(int limit = 5);
        bool IsProtectedProcess(int pid, string? processName);
        Task<ProcessTerminationResult> TerminateProcessAsync(
            int pid,
            string mode,
            DateTime? expectedStartTimeUtc,
            CancellationToken cancellationToken = default);
    }

    internal interface IProcessHandle : IDisposable
    {
        int Id { get; }
        string ProcessName { get; }
        bool HasExited { get; }
        DateTime? TryGetStartTimeUtc();
        bool CloseMainWindow();
        void Kill();
    }

    internal sealed class SystemProcessHandle : IProcessHandle
    {
        private readonly Process _process;

        public SystemProcessHandle(Process process)
        {
            _process = process;
        }

        public int Id => _process.Id;
        public string ProcessName => _process.ProcessName;
        public bool HasExited => _process.HasExited;

        public DateTime? TryGetStartTimeUtc() => _process.StartTime.ToUniversalTime();

        public bool CloseMainWindow() => _process.CloseMainWindow();

        public void Kill() => _process.Kill();

        public void Dispose() => _process.Dispose();
    }

    /// <summary>
    /// Consulta e encerramento protegido dos processos mais consumidores de CPU e RAM no host Windows.
    /// Não expõe caminhos de arquivo, variáveis de ambiente ou parâmetros de linha de comando.
    /// </summary>
    public class TopProcessesService : ITopProcessesService
    {
        private static readonly HashSet<string> ProtectedProcessNames = new(StringComparer.OrdinalIgnoreCase)
        {
            "csrss",
            "lsass",
            "smss",
            "wininit",
            "winlogon",
            "services",
            "svchost",
            "dwm",
            "system",
            "registry",
            "idle"
        };

        private readonly ILogger<TopProcessesService> _logger;
        private readonly Func<int, IProcessHandle?> _processLookup;
        private readonly int _hostPid;
        private readonly TimeSpan _gracefulTimeout;
        private readonly TimeSpan _gracefulPollInterval;
        private readonly object _lock = new();
        private readonly Dictionary<int, (TimeSpan CpuTime, DateTime Timestamp)> _cpuSnapshots = new();
        private TopProcessesResponseDto? _cachedResponse;
        private DateTime _lastScanTime = DateTime.MinValue;
        private static readonly TimeSpan CacheTtl = TimeSpan.FromSeconds(2);
        private static readonly TimeSpan StartTimeTolerance = TimeSpan.FromSeconds(5);

        public TopProcessesService(ILogger<TopProcessesService> logger)
            : this(logger, DefaultProcessLookup, Environment.ProcessId, TimeSpan.FromSeconds(2), TimeSpan.FromMilliseconds(100))
        {
        }

        internal TopProcessesService(
            ILogger<TopProcessesService> logger,
            Func<int, IProcessHandle?> processLookup,
            int hostPid,
            TimeSpan? gracefulTimeout = null,
            TimeSpan? gracefulPollInterval = null)
        {
            _logger = logger;
            _processLookup = processLookup ?? throw new ArgumentNullException(nameof(processLookup));
            _hostPid = hostPid;
            _gracefulTimeout = gracefulTimeout ?? TimeSpan.FromSeconds(2);
            _gracefulPollInterval = gracefulPollInterval ?? TimeSpan.FromMilliseconds(100);
        }

        private static IProcessHandle? DefaultProcessLookup(int pid)
        {
            try
            {
                return new SystemProcessHandle(Process.GetProcessById(pid));
            }
            catch (ArgumentException)
            {
                return null;
            }
        }

        public bool IsProtectedProcess(int pid, string? processName)
        {
            if (pid <= 0 || pid == 4 || pid == _hostPid)
            {
                return true;
            }

            if (string.IsNullOrWhiteSpace(processName))
            {
                return false;
            }

            var normalized = processName.Trim();
            if (normalized.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
            {
                normalized = normalized[..^4];
            }

            return ProtectedProcessNames.Contains(normalized);
        }

        public TopProcessesResponseDto GetTopProcesses(int limit = 5)
        {
            int safeLimit = Math.Clamp(limit, 1, 10);
            var now = DateTime.UtcNow;

            lock (_lock)
            {
                if (now - _lastScanTime < CacheTtl && _cachedResponse != null)
                {
                    return new TopProcessesResponseDto
                    {
                        ByMemory = _cachedResponse.ByMemory.Take(safeLimit).ToList(),
                        ByCpu = _cachedResponse.ByCpu.Take(safeLimit).ToList()
                    };
                }

                _cachedResponse = ScanProcesses(now);
                _lastScanTime = now;

                return new TopProcessesResponseDto
                {
                    ByMemory = _cachedResponse.ByMemory.Take(safeLimit).ToList(),
                    ByCpu = _cachedResponse.ByCpu.Take(safeLimit).ToList()
                };
            }
        }

        public async Task<ProcessTerminationResult> TerminateProcessAsync(
            int pid,
            string mode,
            DateTime? expectedStartTimeUtc,
            CancellationToken cancellationToken = default)
        {
            var normalizedMode = string.IsNullOrWhiteSpace(mode)
                ? "graceful"
                : mode.Trim().ToLowerInvariant();

            if (normalizedMode != "graceful" && normalizedMode != "force")
            {
                return new ProcessTerminationResult
                {
                    Success = false,
                    Outcome = ProcessTerminationOutcome.InvalidRequest,
                    Pid = pid,
                    Mode = normalizedMode,
                    ErrorCode = "invalid_mode",
                    ErrorMessage = "Modo inválido. Use 'graceful' ou 'force'."
                };
            }

            if (IsProtectedProcess(pid, null))
            {
                return new ProcessTerminationResult
                {
                    Success = false,
                    Outcome = ProcessTerminationOutcome.ProtectedProcess,
                    Pid = pid,
                    Mode = normalizedMode,
                    ErrorCode = "protected_process",
                    ErrorMessage = "Este processo do sistema ou do host CommandPC é protegido e não pode ser encerrado remotamente."
                };
            }

            IProcessHandle? handle;
            try
            {
                handle = _processLookup(pid);
            }
            catch (Win32Exception)
            {
                return AccessDeniedResult(pid, null, normalizedMode);
            }
            catch (UnauthorizedAccessException)
            {
                return AccessDeniedResult(pid, null, normalizedMode);
            }
            catch (ArgumentException)
            {
                return NotFoundResult(pid, normalizedMode);
            }

            if (handle == null)
            {
                return NotFoundResult(pid, normalizedMode);
            }

            using (handle)
            {
                string processName;
                try
                {
                    processName = handle.ProcessName;
                }
                catch (InvalidOperationException)
                {
                    return NotFoundResult(pid, normalizedMode);
                }
                catch (Win32Exception)
                {
                    return AccessDeniedResult(pid, null, normalizedMode);
                }
                catch (UnauthorizedAccessException)
                {
                    return AccessDeniedResult(pid, null, normalizedMode);
                }

                if (IsProtectedProcess(pid, processName))
                {
                    return new ProcessTerminationResult
                    {
                        Success = false,
                        Outcome = ProcessTerminationOutcome.ProtectedProcess,
                        Pid = pid,
                        ProcessName = processName,
                        Mode = normalizedMode,
                        ErrorCode = "protected_process",
                        ErrorMessage = $"O processo '{processName}' (PID {pid}) é protegido pelo sistema e não pode ser encerrado remotamente."
                    };
                }

                if (expectedStartTimeUtc.HasValue)
                {
                    DateTime? liveStartTimeUtc;
                    try
                    {
                        liveStartTimeUtc = handle.TryGetStartTimeUtc();
                    }
                    catch (Win32Exception)
                    {
                        return AccessDeniedResult(pid, processName, normalizedMode);
                    }
                    catch (UnauthorizedAccessException)
                    {
                        return AccessDeniedResult(pid, processName, normalizedMode);
                    }
                    catch (InvalidOperationException)
                    {
                        return NotFoundResult(pid, normalizedMode);
                    }

                    if (liveStartTimeUtc.HasValue &&
                        Math.Abs((liveStartTimeUtc.Value.ToUniversalTime() - expectedStartTimeUtc.Value.ToUniversalTime()).TotalSeconds) > StartTimeTolerance.TotalSeconds)
                    {
                        return new ProcessTerminationResult
                        {
                            Success = false,
                            Outcome = ProcessTerminationOutcome.PidReused,
                            Pid = pid,
                            ProcessName = processName,
                            Mode = normalizedMode,
                            ErrorCode = "pid_reused",
                            ErrorMessage = $"O PID {pid} foi reutilizado por outra instância. Atualize a lista de processos antes de tentar novamente."
                        };
                    }
                }

                try
                {
                    _logger.LogInformation(
                        "Encerrando processo '{ProcessName}' (PID {Pid}) em modo {Mode}",
                        processName,
                        pid,
                        normalizedMode);

                    if (normalizedMode == "graceful")
                    {
                        handle.CloseMainWindow();

                        var deadline = DateTime.UtcNow + _gracefulTimeout;
                        while (!handle.HasExited)
                        {
                            var remaining = deadline - DateTime.UtcNow;
                            if (remaining <= TimeSpan.Zero)
                            {
                                break;
                            }

                            var delay = remaining < _gracefulPollInterval ? remaining : _gracefulPollInterval;
                            await Task.Delay(delay, cancellationToken).ConfigureAwait(false);
                        }

                        if (!handle.HasExited)
                        {
                            return new ProcessTerminationResult
                            {
                                Success = false,
                                Outcome = ProcessTerminationOutcome.GracefulTimeout,
                                Pid = pid,
                                ProcessName = processName,
                                Mode = normalizedMode,
                                ErrorCode = "graceful_timeout",
                                ErrorMessage = $"O processo '{processName}' (PID {pid}) não respondeu ao fechamento normal em 2 segundos. Use o encerramento forçado se desejar interrompê-lo."
                            };
                        }
                    }
                    else
                    {
                        handle.Kill();
                    }

                    InvalidateCache();
                    return new ProcessTerminationResult
                    {
                        Success = true,
                        Outcome = ProcessTerminationOutcome.Succeeded,
                        Pid = pid,
                        ProcessName = processName,
                        Mode = normalizedMode
                    };
                }
                catch (OperationCanceledException)
                {
                    throw;
                }
                catch (Win32Exception)
                {
                    return AccessDeniedResult(pid, processName, normalizedMode);
                }
                catch (UnauthorizedAccessException)
                {
                    return AccessDeniedResult(pid, processName, normalizedMode);
                }
                catch (InvalidOperationException)
                {
                    InvalidateCache();
                    return new ProcessTerminationResult
                    {
                        Success = true,
                        Outcome = ProcessTerminationOutcome.Succeeded,
                        Pid = pid,
                        ProcessName = processName,
                        Mode = normalizedMode
                    };
                }
            }
        }

        private void InvalidateCache()
        {
            lock (_lock)
            {
                _cachedResponse = null;
                _lastScanTime = DateTime.MinValue;
            }
        }

        private static ProcessTerminationResult NotFoundResult(int pid, string mode) => new()
        {
            Success = false,
            Outcome = ProcessTerminationOutcome.NotFound,
            Pid = pid,
            Mode = mode,
            ErrorCode = "process_not_found",
            ErrorMessage = $"O processo com PID {pid} não foi encontrado ou já foi encerrado."
        };

        private static ProcessTerminationResult AccessDeniedResult(int pid, string? processName, string mode) => new()
        {
            Success = false,
            Outcome = ProcessTerminationOutcome.AccessDenied,
            Pid = pid,
            ProcessName = processName,
            Mode = mode,
            ErrorCode = "access_denied",
            ErrorMessage = "Sem permissão para encerrar este processo. Ele pode estar em execução com privilégios elevados (UAC)."
        };

        private TopProcessesResponseDto ScanProcesses(DateTime now)
        {
            var rawList = new List<TopProcessDto>();
            var seenPids = new HashSet<int>();
            int processorCount = Environment.ProcessorCount;

            Process[] processes;
            try
            {
                processes = Process.GetProcesses();
            }
#pragma warning disable CA1031 // Best-effort process enumeration returns empty snapshot on failure
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao obter lista de processos do sistema");
                return new TopProcessesResponseDto();
            }
#pragma warning restore CA1031

            foreach (var p in processes)
            {
                int pid = p.Id;
                seenPids.Add(pid);

                string name = string.Empty;
                float memoryMB = 0f;
                float? cpuPercent = null;
                DateTime? startTimeUtc = null;

                try
                {
                    name = p.ProcessName;
                    memoryMB = (float)Math.Round(p.WorkingSet64 / (1024f * 1024f), 1);
                }
#pragma warning disable CA1031 // Process may exit or deny access between enumeration and read
                catch (Exception ex)
                {
                    // Processo finalizado ou inacessível
                    Lib.Log.Debug(ex, "TopProcesses: processo PID {Pid} inacessivel ou finalizado", pid);
                    p.Dispose();
                    continue;
                }
#pragma warning restore CA1031

                try
                {
                    startTimeUtc = p.StartTime.ToUniversalTime();
                }
#pragma warning disable CA1031 // Kernel or elevated processes deny StartTime access
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "TopProcesses: sem permissao para ler StartTime do processo PID {Pid}", pid);
                    startTimeUtc = null;
                }
#pragma warning restore CA1031

                // Cálculo do uso de CPU via delta de tempo do processador
                try
                {
                    var currentCpu = p.TotalProcessorTime;
                    if (_cpuSnapshots.TryGetValue(pid, out var prev))
                    {
                        var timeDeltaMs = (now - prev.Timestamp).TotalMilliseconds;
                        if (timeDeltaMs > 200)
                        {
                            var cpuDeltaMs = (currentCpu - prev.CpuTime).TotalMilliseconds;
                            var pct = (float)Math.Round((cpuDeltaMs / (timeDeltaMs * processorCount)) * 100.0, 1);
                            cpuPercent = Math.Clamp(pct, 0f, 100f);
                        }
                    }
                    _cpuSnapshots[pid] = (currentCpu, now);
                }
#pragma warning disable CA1031 // Kernel or elevated processes deny TotalProcessorTime access
                catch (Exception ex)
                {
                    // Sem permissão para ler TotalProcessorTime (ex.: Processos do Kernel ou UAC)
                    Lib.Log.Debug(ex, "TopProcesses: sem permissao para ler CPU do processo PID {Pid}", pid);
                    cpuPercent = null;
                }
#pragma warning restore CA1031
                finally
                {
                    p.Dispose();
                }

                rawList.Add(new TopProcessDto
                {
                    Pid = pid,
                    Name = name,
                    MemoryMB = memoryMB,
                    CpuPercent = cpuPercent,
                    StartTimeUtc = startTimeUtc,
                    IsProtected = IsProtectedProcess(pid, name)
                });
            }

            // Limpa entradas de PIDs que não existem mais
            foreach (var pid in _cpuSnapshots.Keys.Where(k => !seenPids.Contains(k)).ToList())
            {
                _cpuSnapshots.Remove(pid);
            }

            var byMemory = rawList
                .OrderByDescending(p => p.MemoryMB)
                .Take(10)
                .ToList();

            var byCpu = rawList
                .Where(p => p.CpuPercent.HasValue)
                .OrderByDescending(p => p.CpuPercent!.Value)
                .Take(10)
                .ToList();

            return new TopProcessesResponseDto
            {
                ByMemory = byMemory,
                ByCpu = byCpu
            };
        }
    }
}
