using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public interface IDisplayControlService
    {
        bool AllowNativeExecution { get; set; }
        DisplayStateDto GetState(bool canModify = true);
        Task<DisplayControlResultDto> SetBrightnessAsync(SetDisplayBrightnessRequest? request, string? deviceId = null);
        Task<DisplayControlResultDto> SetDisplayModeAsync(SetDisplayModeRequest? request, string? deviceId = null);
    }

    public sealed class DisplayControlService : IDisplayControlService, IDisposable
    {
        public const string StateEvent = "ReceiveDisplayState";
        private static readonly TimeSpan DefaultCacheTtl = TimeSpan.FromSeconds(5);

        private sealed record CachedDisplaySnapshot(
            List<DisplayMonitorStateDto> Displays,
            string? ProjectionMode,
            long Timestamp,
            long Version);

        private readonly IDisplayControlAdapter? _adapter;
        private WindowsDisplayControlAdapter? _ownedNativeAdapter;
        private readonly IJobHistoryService? _jobHistory;
        private readonly IDesktopCaptureProvider? _captureProvider;
        private readonly IHubContext<DeckHub>? _hubContext;
        private readonly ILogger<DisplayControlService>? _logger;
        private readonly TimeProvider _timeProvider;
        private readonly TimeSpan _cacheTtl;
        private readonly SemaphoreSlim _syncLock = new(1, 1);

        private CachedDisplaySnapshot? _cachedSnapshot;
        private long _cacheVersion;

        private readonly List<DisplayMonitorStateDto> _simulatedDisplays = new()
        {
            new DisplayMonitorStateDto
            {
                MonitorId = "wmi:internal-0",
                FriendlyName = "Tela integrada (simulada)",
                IsPrimary = true,
                IsInternal = true,
                ControlMethod = DisplayControlMethods.Wmi,
                SupportsBrightness = true,
                Brightness = 75
            },
            new DisplayMonitorStateDto
            {
                MonitorId = "ddcci:DISPLAY2",
                FriendlyName = "Monitor externo (simulado)",
                IsPrimary = false,
                IsInternal = false,
                ControlMethod = DisplayControlMethods.Ddcci,
                SupportsBrightness = true,
                Brightness = 60
            }
        };
        private string _simulatedMode = DisplayProjectionModes.Extend;

        /// <summary>
        /// Quando falso (padrão em dev/testes), operações de brilho e topologia são simuladas
        /// de forma segura sem tocar em hardware real.
        /// </summary>
        public bool AllowNativeExecution { get; set; } = false;

        public DisplayControlService(
            IDisplayControlAdapter? adapter = null,
            IJobHistoryService? jobHistory = null,
            IDesktopCaptureProvider? captureProvider = null,
            IHubContext<DeckHub>? hubContext = null,
            ILogger<DisplayControlService>? logger = null,
            TimeProvider? timeProvider = null,
            TimeSpan? cacheTtl = null)
        {
            _adapter = adapter;
            _jobHistory = jobHistory;
            _captureProvider = captureProvider;
            _hubContext = hubContext;
            _logger = logger;
            _timeProvider = timeProvider ?? TimeProvider.System;
            _cacheTtl = cacheTtl.HasValue && cacheTtl.Value > TimeSpan.Zero
                ? cacheTtl.Value
                : DefaultCacheTtl;
        }

        public DisplayStateDto GetState(bool canModify = true)
        {
            _syncLock.Wait();
            try
            {
                return BuildStateLocked(canModify, forceRefresh: false);
            }
            finally
            {
                _syncLock.Release();
            }
        }

        public async Task<DisplayControlResultDto> SetBrightnessAsync(SetDisplayBrightnessRequest? request, string? deviceId = null)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            if (request == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_REQUEST",
                    ErrorMessage = "Corpo da requisição de brilho é obrigatório.",
                    TimestampUtc = now
                };
            }

            if (request.Brightness < 0 || request.Brightness > 100)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_BRIGHTNESS",
                    ErrorMessage = "O brilho deve estar entre 0 e 100.",
                    TimestampUtc = now
                };
            }

            string targetId = string.IsNullOrWhiteSpace(request.MonitorId)
                ? string.Empty
                : request.MonitorId.Trim();

            if (string.IsNullOrEmpty(targetId))
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "UNKNOWN_MONITOR",
                    ErrorMessage = "Monitor inválido ou não informado.",
                    TimestampUtc = now
                };
            }

            DisplayControlResultDto result;
            await _syncLock.WaitAsync().ConfigureAwait(false);
            try
            {
                var adapter = ResolveAdapter();
                if (adapter != null)
                {
                    result = await Task.Run(
                        () => ExecuteNativeBrightnessLocked(adapter, targetId, request.Brightness, now))
                        .ConfigureAwait(false);
                }
                else
                {
                    result = ExecuteSimulatedBrightnessLocked(targetId, request.Brightness, now);
                }
            }
            finally
            {
                _syncLock.Release();
            }

            if (result.Success && result.DisplayState != null)
            {
                await BroadcastStateAsync(result.DisplayState).ConfigureAwait(false);
            }

            return result;
        }

        public async Task<DisplayControlResultDto> SetDisplayModeAsync(SetDisplayModeRequest? request, string? deviceId = null)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            if (request == null || !DisplayProjectionModes.TryNormalize(request.Mode, out var normalizedMode))
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_DISPLAY_MODE",
                    ErrorMessage = "Modo de projeção inválido. Use: internal, clone, extend ou external.",
                    TimestampUtc = now
                };
            }

            string reqId = string.IsNullOrWhiteSpace(request.RequestId)
                ? Guid.NewGuid().ToString("N")
                : request.RequestId.Trim();
            CommandJob? job = null;

            if (_jobHistory != null)
            {
                try
                {
                    job = _jobHistory.GetOrCreateJob(reqId, "display.set_mode", normalizedMode, deviceId, out _);
                }
#pragma warning disable CA1031 // Job history failure must not block display topology switch
                catch (Exception ex)
                {
                    _logger?.LogWarning(ex, "DisplayControl: falha ao criar job de histórico para modo {Mode}", normalizedMode);
                }
#pragma warning restore CA1031
            }

            DisplayControlResultDto result;
            await _syncLock.WaitAsync().ConfigureAwait(false);
            try
            {
                var adapter = ResolveAdapter();
                if (adapter != null)
                {
                    result = await Task.Run(() =>
                    {
                        if (!adapter.HasValidInteractiveSession())
                        {
                            return new DisplayControlResultDto
                            {
                                Success = false,
                                Status = "failed",
                                JobId = job?.Id,
                                ErrorCode = "NO_INTERACTIVE_SESSION",
                                ErrorMessage = "Nenhuma sessão interativa válida disponível para alterar o modo de projeção.",
                                TimestampUtc = _timeProvider.GetUtcNow().UtcDateTime
                            };
                        }

                        if (!adapter.TrySetProjectionMode(normalizedMode, out var err))
                        {
                            return new DisplayControlResultDto
                            {
                                Success = false,
                                Status = "failed",
                                JobId = job?.Id,
                                ErrorCode = "DISPLAY_MODE_FAILED",
                                ErrorMessage = err ?? "Falha ao alterar o modo de projeção.",
                                TimestampUtc = _timeProvider.GetUtcNow().UtcDateTime
                            };
                        }

                        InvalidateCacheLocked();
                        _captureProvider?.InvalidateDisplayCache();
                        return new DisplayControlResultDto
                        {
                            Success = true,
                            Status = "executed",
                            JobId = job?.Id,
                            DisplayState = BuildStateLocked(canModify: true, forceRefresh: true),
                            TimestampUtc = _timeProvider.GetUtcNow().UtcDateTime
                        };
                    }).ConfigureAwait(false);
                }
                else
                {
                    _simulatedMode = normalizedMode;
                    InvalidateCacheLocked();
                    _captureProvider?.InvalidateDisplayCache();
                    result = new DisplayControlResultDto
                    {
                        Success = true,
                        Status = "simulated",
                        JobId = job?.Id,
                        DisplayState = BuildStateLocked(canModify: true, forceRefresh: true),
                        TimestampUtc = _timeProvider.GetUtcNow().UtcDateTime
                    };
                }
            }
            finally
            {
                _syncLock.Release();
            }

            if (job != null)
            {
                TryUpdateJob(job.Id, result.Success ? "succeeded" : "failed", result.ErrorMessage ?? result.ErrorCode);
            }

            if (result.Success && result.DisplayState != null)
            {
                await BroadcastStateAsync(result.DisplayState).ConfigureAwait(false);
            }

            return result;
        }

        private IDisplayControlAdapter? ResolveAdapter()
        {
            if (_adapter != null)
            {
                return _adapter;
            }

            if (AllowNativeExecution && OperatingSystem.IsWindows())
            {
                return _ownedNativeAdapter ??= new WindowsDisplayControlAdapter();
            }

            return null;
        }

        public void Dispose()
        {
            _ownedNativeAdapter?.Dispose();
            _ownedNativeAdapter = null;
            _syncLock.Dispose();
        }

        private void InvalidateCacheLocked()
        {
            _cacheVersion++;
            _cachedSnapshot = null;
        }

        private bool IsSnapshotFresh(CachedDisplaySnapshot? snapshot)
        {
            return snapshot != null && _timeProvider.GetElapsedTime(snapshot.Timestamp) < _cacheTtl;
        }

        private CachedDisplaySnapshot GetOrRefreshDisplaysLocked(
            IDisplayControlAdapter adapter,
            bool forceRefresh,
            out bool wasCacheHit)
        {
            if (!forceRefresh && IsSnapshotFresh(_cachedSnapshot))
            {
                wasCacheHit = true;
                return _cachedSnapshot!;
            }

            wasCacheHit = false;
            var displays = adapter.GetDisplays().Select(CloneDisplay).ToList();
            string? preservedMode = !forceRefresh && _cachedSnapshot != null
                ? _cachedSnapshot.ProjectionMode
                : null;
            var snapshot = new CachedDisplaySnapshot(
                displays,
                preservedMode,
                _timeProvider.GetTimestamp(),
                _cacheVersion);
            _cachedSnapshot = snapshot;
            return snapshot;
        }

        private DisplayStateDto BuildStateLocked(bool canModify, bool forceRefresh)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            var adapter = ResolveAdapter();
            if (adapter == null)
            {
                return new DisplayStateDto
                {
                    Displays = _simulatedDisplays.Select(CloneDisplay).ToList(),
                    ProjectionMode = _simulatedMode,
                    SupportedModes = DisplayProjectionModes.AllowedModes,
                    CanModify = canModify,
                    State = "ready",
                    TimestampUtc = now
                };
            }

            if (!adapter.HasValidInteractiveSession())
            {
                return new DisplayStateDto
                {
                    Displays = Array.Empty<DisplayMonitorStateDto>(),
                    ProjectionMode = DisplayProjectionModes.Unknown,
                    SupportedModes = DisplayProjectionModes.AllowedModes,
                    CanModify = false,
                    State = "no_interactive_session",
                    ErrorCode = "NO_INTERACTIVE_SESSION",
                    ErrorMessage = "Nenhuma sessão interativa ativa disponível no PC.",
                    TimestampUtc = now
                };
            }

            var snapshot = GetOrRefreshDisplaysLocked(adapter, forceRefresh, out _);
            string? mode = snapshot.ProjectionMode;
            if (forceRefresh || string.IsNullOrWhiteSpace(mode))
            {
                string queried = adapter.GetProjectionMode();
                mode = string.IsNullOrWhiteSpace(queried) ? DisplayProjectionModes.Unknown : queried;
                snapshot = snapshot with { ProjectionMode = mode };
                _cachedSnapshot = snapshot;
            }

            return BuildStateDtoFromSnapshot(snapshot, canModify, now);
        }

        private static DisplayStateDto BuildStateDtoFromSnapshot(
            CachedDisplaySnapshot snapshot,
            bool canModify,
            DateTime now)
        {
            return new DisplayStateDto
            {
                Displays = snapshot.Displays.Select(CloneDisplay).ToList(),
                ProjectionMode = string.IsNullOrWhiteSpace(snapshot.ProjectionMode)
                    ? DisplayProjectionModes.Unknown
                    : snapshot.ProjectionMode,
                SupportedModes = DisplayProjectionModes.AllowedModes,
                CanModify = canModify,
                State = "ready",
                TimestampUtc = now
            };
        }

        private DisplayControlResultDto ExecuteNativeBrightnessLocked(
            IDisplayControlAdapter adapter,
            string targetId,
            int brightness,
            DateTime now)
        {
            if (!adapter.HasValidInteractiveSession())
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "NO_INTERACTIVE_SESSION",
                    ErrorMessage = "Nenhuma sessão interativa válida disponível para ajustar o brilho.",
                    TimestampUtc = now
                };
            }

            var snapshot = GetOrRefreshDisplaysLocked(adapter, forceRefresh: false, out bool wasCacheHit);
            if (string.Equals(targetId, "all", StringComparison.OrdinalIgnoreCase))
            {
                var controllable = snapshot.Displays.Where(d => d.SupportsBrightness).ToList();
                if (controllable.Count == 0 && wasCacheHit)
                {
                    InvalidateCacheLocked();
                    snapshot = GetOrRefreshDisplaysLocked(adapter, forceRefresh: true, out _);
                    controllable = snapshot.Displays.Where(d => d.SupportsBrightness).ToList();
                }

                if (controllable.Count == 0)
                {
                    return new DisplayControlResultDto
                    {
                        Success = false,
                        Status = "failed",
                        ErrorCode = "BRIGHTNESS_UNSUPPORTED",
                        ErrorMessage = "Nenhum monitor conectado suporta ajuste de brilho por WMI ou DDC/CI.",
                        TimestampUtc = now
                    };
                }

                string? lastError = null;
                int updatedCount = 0;
                foreach (var display in controllable)
                {
                    if (adapter.TrySetBrightness(display.MonitorId, brightness, out int appliedBrightness, out var err))
                    {
                        display.Brightness = appliedBrightness;
                        updatedCount++;
                    }
                    else
                    {
                        lastError = err;
                    }
                }

                if (updatedCount == 0)
                {
                    return new DisplayControlResultDto
                    {
                        Success = false,
                        Status = "failed",
                        ErrorCode = "BRIGHTNESS_FAILED",
                        ErrorMessage = lastError ?? "Falha ao ajustar o brilho dos monitores.",
                        TimestampUtc = now
                    };
                }

                var updatedUtc = _timeProvider.GetUtcNow().UtcDateTime;
                return new DisplayControlResultDto
                {
                    Success = true,
                    Status = "executed",
                    DisplayState = BuildStateDtoFromSnapshot(snapshot, canModify: true, updatedUtc),
                    TimestampUtc = updatedUtc
                };
            }

            var matched = snapshot.Displays.FirstOrDefault(
                d => string.Equals(d.MonitorId, targetId, StringComparison.OrdinalIgnoreCase));

            if (matched == null && wasCacheHit)
            {
                InvalidateCacheLocked();
                snapshot = GetOrRefreshDisplaysLocked(adapter, forceRefresh: true, out _);
                matched = snapshot.Displays.FirstOrDefault(
                    d => string.Equals(d.MonitorId, targetId, StringComparison.OrdinalIgnoreCase));
            }

            if (matched == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "UNKNOWN_MONITOR",
                    ErrorMessage = $"Monitor '{targetId}' não encontrado.",
                    TimestampUtc = now
                };
            }

            if (!matched.SupportsBrightness)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "BRIGHTNESS_UNSUPPORTED",
                    ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta ajuste de brilho.",
                    TimestampUtc = now
                };
            }

            if (!adapter.TrySetBrightness(matched.MonitorId, brightness, out int applied, out var setError))
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "BRIGHTNESS_FAILED",
                    ErrorMessage = setError ?? "Falha ao ajustar o brilho do monitor.",
                    TimestampUtc = now
                };
            }

            matched.Brightness = applied;
            var doneUtc = _timeProvider.GetUtcNow().UtcDateTime;
            return new DisplayControlResultDto
            {
                Success = true,
                Status = "executed",
                DisplayState = BuildStateDtoFromSnapshot(snapshot, canModify: true, doneUtc),
                TimestampUtc = doneUtc
            };
        }

        private DisplayControlResultDto ExecuteSimulatedBrightnessLocked(string targetId, int brightness, DateTime now)
        {
            if (string.Equals(targetId, "all", StringComparison.OrdinalIgnoreCase))
            {
                var controllable = _simulatedDisplays.Where(d => d.SupportsBrightness).ToList();
                if (controllable.Count == 0)
                {
                    return new DisplayControlResultDto
                    {
                        Success = false,
                        Status = "failed",
                        ErrorCode = "BRIGHTNESS_UNSUPPORTED",
                        ErrorMessage = "Nenhum monitor suporta ajuste de brilho.",
                        TimestampUtc = now
                    };
                }

                foreach (var display in controllable)
                {
                    display.Brightness = brightness;
                }

                return new DisplayControlResultDto
                {
                    Success = true,
                    Status = "simulated",
                    DisplayState = BuildStateLocked(canModify: true, forceRefresh: false),
                    TimestampUtc = _timeProvider.GetUtcNow().UtcDateTime
                };
            }

            var matched = _simulatedDisplays.FirstOrDefault(
                d => string.Equals(d.MonitorId, targetId, StringComparison.OrdinalIgnoreCase));

            if (matched == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "UNKNOWN_MONITOR",
                    ErrorMessage = $"Monitor '{targetId}' não encontrado.",
                    TimestampUtc = now
                };
            }

            if (!matched.SupportsBrightness)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "BRIGHTNESS_UNSUPPORTED",
                    ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta ajuste de brilho.",
                    TimestampUtc = now
                };
            }

            matched.Brightness = brightness;
            return new DisplayControlResultDto
            {
                Success = true,
                Status = "simulated",
                DisplayState = BuildStateLocked(canModify: true, forceRefresh: false),
                TimestampUtc = _timeProvider.GetUtcNow().UtcDateTime
            };
        }

        private async Task BroadcastStateAsync(DisplayStateDto state)
        {
            if (_hubContext == null)
            {
                return;
            }

            try
            {
                await _hubContext.Clients.All.SendAsync(StateEvent, state).ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Best-effort SignalR display state broadcast
            catch (Exception ex)
            {
                _logger?.LogDebug(ex, "DisplayControl: falha ao transmitir estado via SignalR");
            }
#pragma warning restore CA1031
        }

        private void TryUpdateJob(string jobId, string status, string? errorMessage = null)
        {
            try
            {
                _jobHistory?.UpdateJob(jobId, status, errorMessage);
            }
#pragma warning disable CA1031 // Job history update failure must not alter operation result
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "DisplayControl: falha ao atualizar job {JobId} para {Status}", jobId, status);
            }
#pragma warning restore CA1031
        }

        private static DisplayMonitorStateDto CloneDisplay(DisplayMonitorStateDto source) => new()
        {
            MonitorId = source.MonitorId,
            FriendlyName = source.FriendlyName,
            IsPrimary = source.IsPrimary,
            IsInternal = source.IsInternal,
            ControlMethod = source.ControlMethod,
            SupportsBrightness = source.SupportsBrightness,
            Brightness = source.Brightness,
            UnsupportedReason = source.UnsupportedReason
        };
    }
}
