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
        Task<DisplayControlResultDto> SetContrastAsync(SetDisplayContrastRequest? request, string? deviceId = null);
        Task<DisplayControlResultDto> SetInputSourceAsync(SetDisplayInputSourceRequest? request, string? deviceId = null);
        Task<DisplayControlResultDto> SetDisplayModeAsync(SetDisplayModeRequest? request, string? deviceId = null);
    }

    public sealed class DisplayControlService : IDisplayControlService, IDisposable
    {
        public const string StateEvent = "ReceiveDisplayState";
        private static readonly TimeSpan DefaultTopologyCacheTtl = TimeSpan.FromSeconds(10);

        private sealed record CachedTopologySnapshot(
            IReadOnlyList<DisplayMonitorStateDto> Displays,
            string ProjectionMode,
            long Timestamp);

        private sealed class PendingBrightnessWrite
        {
            public int Brightness;
            public DateTime TimestampUtc;
            public TaskCompletionSource<DisplayControlResultDto> Completion { get; } =
                new(TaskCreationOptions.RunContinuationsAsynchronously);
        }

        private sealed class CoalescedBrightnessChannel
        {
            public PendingBrightnessWrite? Pending;
            public bool IsRunning;
        }

        private readonly IDisplayControlAdapter? _adapter;
        private WindowsDisplayControlAdapter? _ownedNativeAdapter;
        private readonly IJobHistoryService? _jobHistory;
        private readonly IDesktopCaptureProvider? _captureProvider;
        private readonly IHubContext<DeckHub>? _hubContext;
        private readonly ILogger<DisplayControlService>? _logger;
        private readonly TimeProvider _timeProvider;
        private readonly TimeSpan _topologyCacheTtl;
        private readonly object _syncLock = new();
        private readonly SemaphoreSlim _hardwareLock = new(1, 1);
        private readonly Dictionary<string, CoalescedBrightnessChannel> _brightnessChannels =
            new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, CoalescedBrightnessChannel> _contrastChannels =
            new(StringComparer.OrdinalIgnoreCase);

        private CachedTopologySnapshot? _topologyCache;
        private long _topologyCacheVersion;
        private int _disposed;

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
                Brightness = 60,
                SupportsContrast = true,
                Contrast = 50,
                SupportsInputSource = true,
                InputSource = "hdmi1",
                AvailableInputs = DisplayInputSources.StandardPresets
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
            TimeSpan? topologyCacheTtl = null)
        {
            _adapter = adapter;
            _jobHistory = jobHistory;
            _captureProvider = captureProvider;
            _hubContext = hubContext;
            _logger = logger;
            _timeProvider = timeProvider ?? TimeProvider.System;
            _topologyCacheTtl = topologyCacheTtl.HasValue && topologyCacheTtl.Value > TimeSpan.Zero
                ? topologyCacheTtl.Value
                : DefaultTopologyCacheTtl;
        }

        public DisplayStateDto GetState(bool canModify = true)
        {
            var now = DateTime.UtcNow;
            var adapter = ResolveAdapter();
            if (adapter == null)
            {
                lock (_syncLock)
                {
                    return BuildSimulatedStateLocked(canModify, now);
                }
            }

            if (!adapter.HasValidInteractiveSession())
            {
                InvalidateTopologyCache();
                return BuildNoInteractiveSessionState(now);
            }

            var snapshot = GetOrRefreshTopologySnapshotSync(adapter);
            return BuildStateFromSnapshot(snapshot, canModify, now);
        }

        public async Task<DisplayControlResultDto> SetBrightnessAsync(SetDisplayBrightnessRequest? request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;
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

            var adapter = ResolveAdapter();
            if (adapter == null)
            {
                DisplayControlResultDto simulatedResult;
                lock (_syncLock)
                {
                    simulatedResult = ExecuteSimulatedBrightnessLocked(targetId, request.Brightness, now);
                }

                if (simulatedResult.Success && simulatedResult.DisplayState != null)
                {
                    await BroadcastStateAsync(simulatedResult.DisplayState).ConfigureAwait(false);
                }

                return simulatedResult;
            }

            Task<DisplayControlResultDto> completionTask;
            CoalescedBrightnessChannel channel;
            bool startRunner = false;

            lock (_syncLock)
            {
                if (!_brightnessChannels.TryGetValue(targetId, out channel!))
                {
                    channel = new CoalescedBrightnessChannel();
                    _brightnessChannels[targetId] = channel;
                }

                if (channel.Pending == null)
                {
                    channel.Pending = new PendingBrightnessWrite
                    {
                        Brightness = request.Brightness,
                        TimestampUtc = now
                    };
                }
                else
                {
                    channel.Pending.Brightness = request.Brightness;
                    channel.Pending.TimestampUtc = now;
                }

                completionTask = channel.Pending.Completion.Task;
                if (!channel.IsRunning)
                {
                    channel.IsRunning = true;
                    startRunner = true;
                }
            }

            if (startRunner)
            {
                _ = DrainBrightnessChannelAsync(targetId, channel, adapter);
            }

            return await completionTask.ConfigureAwait(false);
        }

        public async Task<DisplayControlResultDto> SetContrastAsync(SetDisplayContrastRequest? request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;
            if (request == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_REQUEST",
                    ErrorMessage = "Corpo da requisição de contraste é obrigatório.",
                    TimestampUtc = now
                };
            }

            if (request.Contrast < 0 || request.Contrast > 100)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_CONTRAST",
                    ErrorMessage = "O contraste deve estar entre 0 e 100.",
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

            var adapter = ResolveAdapter();
            if (adapter == null)
            {
                DisplayControlResultDto simulatedResult;
                lock (_syncLock)
                {
                    simulatedResult = ExecuteSimulatedContrastLocked(targetId, request.Contrast, now);
                }

                if (simulatedResult.Success && simulatedResult.DisplayState != null)
                {
                    await BroadcastStateAsync(simulatedResult.DisplayState).ConfigureAwait(false);
                }

                return simulatedResult;
            }

            Task<DisplayControlResultDto> completionTask;
            CoalescedBrightnessChannel channel;
            bool startRunner = false;

            lock (_syncLock)
            {
                if (!_contrastChannels.TryGetValue(targetId, out channel!))
                {
                    channel = new CoalescedBrightnessChannel();
                    _contrastChannels[targetId] = channel;
                }

                if (channel.Pending == null)
                {
                    channel.Pending = new PendingBrightnessWrite
                    {
                        Brightness = request.Contrast,
                        TimestampUtc = now
                    };
                }
                else
                {
                    channel.Pending.Brightness = request.Contrast;
                    channel.Pending.TimestampUtc = now;
                }

                completionTask = channel.Pending.Completion.Task;
                if (!channel.IsRunning)
                {
                    channel.IsRunning = true;
                    startRunner = true;
                }
            }

            if (startRunner)
            {
                _ = DrainContrastChannelAsync(targetId, channel, adapter);
            }

            return await completionTask.ConfigureAwait(false);
        }

        public async Task<DisplayControlResultDto> SetInputSourceAsync(SetDisplayInputSourceRequest? request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;
            if (request == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_REQUEST",
                    ErrorMessage = "Corpo da requisição de entrada é obrigatório.",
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

            if (!DisplayInputSources.TryResolve(request.InputSource, request.InputCode, out var resolvedInput) || resolvedInput == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "INVALID_INPUT_SOURCE",
                    ErrorMessage = "Entrada de vídeo inválida. Use: hdmi1, hdmi2, dp1, dp2, dvi1 ou vga1.",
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
                    job = _jobHistory.GetOrCreateJob(reqId, "display.set_input", $"{targetId}:{resolvedInput.Name}", deviceId, out _);
                }
#pragma warning disable CA1031 // Job history failure must not block display input switch
                catch (Exception ex)
                {
                    _logger?.LogWarning(ex, "DisplayControl: falha ao criar job de histórico para entrada {Input}", resolvedInput.Name);
                }
#pragma warning restore CA1031
            }

            DisplayControlResultDto result;
            var adapter = ResolveAdapter();
            if (adapter == null)
            {
                lock (_syncLock)
                {
                    result = ExecuteSimulatedInputSourceLocked(targetId, resolvedInput, job?.Id, now);
                }
            }
            else
            {
                await _hardwareLock.WaitAsync().ConfigureAwait(false);
                try
                {
                    result = await ExecuteNativeInputSourceAsync(adapter, targetId, resolvedInput, job?.Id, now).ConfigureAwait(false);
                }
                finally
                {
                    _hardwareLock.Release();
                }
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

        public async Task<DisplayControlResultDto> SetDisplayModeAsync(SetDisplayModeRequest? request, string? deviceId = null)
        {
            var now = DateTime.UtcNow;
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
            var adapter = ResolveAdapter();
            if (adapter != null)
            {
                await _hardwareLock.WaitAsync().ConfigureAwait(false);
                try
                {
                    bool hasSession = await HasValidInteractiveSessionAsync(adapter).ConfigureAwait(false);
                    if (!hasSession)
                    {
                        InvalidateTopologyCache();
                        result = new DisplayControlResultDto
                        {
                            Success = false,
                            Status = "failed",
                            JobId = job?.Id,
                            ErrorCode = "NO_INTERACTIVE_SESSION",
                            ErrorMessage = "Nenhuma sessão interativa válida disponível para alterar o modo de projeção.",
                            TimestampUtc = DateTime.UtcNow
                        };
                    }
                    else
                    {
                        var (modeOk, err) = await TrySetProjectionModeAsync(adapter, normalizedMode).ConfigureAwait(false);
                        if (!modeOk)
                        {
                            result = new DisplayControlResultDto
                            {
                                Success = false,
                                Status = "failed",
                                JobId = job?.Id,
                                ErrorCode = "DISPLAY_MODE_FAILED",
                                ErrorMessage = err ?? "Falha ao alterar o modo de projeção.",
                                TimestampUtc = DateTime.UtcNow
                            };
                        }
                        else
                        {
                            InvalidateTopologyCache();
                            _captureProvider?.InvalidateDisplayCache();

                            var freshDisplays = CloneDisplays(await GetDisplaysAsync(adapter).ConfigureAwait(false));
                            var freshMode = NormalizeProjectionMode(await GetProjectionModeAsync(adapter).ConfigureAwait(false));
                            var stateNow = DateTime.UtcNow;

                            result = new DisplayControlResultDto
                            {
                                Success = true,
                                Status = "executed",
                                JobId = job?.Id,
                                DisplayState = new DisplayStateDto
                                {
                                    Displays = freshDisplays,
                                    ProjectionMode = freshMode,
                                    SupportedModes = DisplayProjectionModes.AllowedModes,
                                    CanModify = true,
                                    State = "ready",
                                    TimestampUtc = stateNow
                                },
                                TimestampUtc = stateNow
                            };
                        }
                    }
                }
                finally
                {
                    _hardwareLock.Release();
                }
            }
            else
            {
                lock (_syncLock)
                {
                    _simulatedMode = normalizedMode;
                    _captureProvider?.InvalidateDisplayCache();
                    result = new DisplayControlResultDto
                    {
                        Success = true,
                        Status = "simulated",
                        JobId = job?.Id,
                        DisplayState = BuildSimulatedStateLocked(canModify: true, DateTime.UtcNow),
                        TimestampUtc = DateTime.UtcNow
                    };
                }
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
                lock (_syncLock)
                {
                    return _ownedNativeAdapter ??= new WindowsDisplayControlAdapter();
                }
            }

            return null;
        }

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _disposed, 1) != 0)
            {
                return;
            }

            _ownedNativeAdapter?.Dispose();
            _ownedNativeAdapter = null;
            _hardwareLock.Dispose();
        }

        private void InvalidateTopologyCache()
        {
            lock (_syncLock)
            {
                _topologyCacheVersion++;
                Volatile.Write(ref _topologyCache, null);
            }
        }

        private bool IsSnapshotFresh(CachedTopologySnapshot? snapshot) =>
            snapshot != null &&
            snapshot.Displays.Count > 0 &&
            _timeProvider.GetElapsedTime(snapshot.Timestamp) < _topologyCacheTtl;

        private CachedTopologySnapshot GetOrRefreshTopologySnapshotSync(IDisplayControlAdapter adapter)
        {
            var cached = Volatile.Read(ref _topologyCache);
            if (IsSnapshotFresh(cached))
            {
                return cached!;
            }

            long versionBefore;
            lock (_syncLock)
            {
                if (IsSnapshotFresh(_topologyCache))
                {
                    return _topologyCache!;
                }

                versionBefore = _topologyCacheVersion;
            }

            var displays = CloneDisplays(adapter.GetDisplays());
            var mode = NormalizeProjectionMode(adapter.GetProjectionMode());
            var snapshot = new CachedTopologySnapshot(displays, mode, _timeProvider.GetTimestamp());

            if (displays.Length > 0)
            {
                lock (_syncLock)
                {
                    if (_topologyCacheVersion == versionBefore)
                    {
                        Volatile.Write(ref _topologyCache, snapshot);
                    }
                }
            }

            return snapshot;
        }

        private async Task<(CachedTopologySnapshot Snapshot, bool FromCache, long Version)> GetOrRefreshTopologySnapshotAsync(
            IDisplayControlAdapter adapter,
            bool forceRefresh)
        {
            long versionBefore;
            lock (_syncLock)
            {
                if (!forceRefresh && IsSnapshotFresh(_topologyCache))
                {
                    return (_topologyCache!, true, _topologyCacheVersion);
                }

                if (forceRefresh)
                {
                    _topologyCacheVersion++;
                    Volatile.Write(ref _topologyCache, null);
                }

                versionBefore = _topologyCacheVersion;
            }

            var displays = CloneDisplays(await GetDisplaysAsync(adapter).ConfigureAwait(false));
            var mode = NormalizeProjectionMode(await GetProjectionModeAsync(adapter).ConfigureAwait(false));
            var snapshot = new CachedTopologySnapshot(displays, mode, _timeProvider.GetTimestamp());

            if (displays.Length > 0)
            {
                lock (_syncLock)
                {
                    if (_topologyCacheVersion == versionBefore)
                    {
                        Volatile.Write(ref _topologyCache, snapshot);
                    }
                }
            }

            return (snapshot, false, versionBefore);
        }

        private DisplayStateDto UpdateCachedBrightnessAndBuildState(
            CachedTopologySnapshot baseSnapshot,
            long snapshotVersion,
            Dictionary<string, int> appliedByMonitorId)
        {
            var updatedDisplays = new List<DisplayMonitorStateDto>(baseSnapshot.Displays.Count);
            foreach (var display in baseSnapshot.Displays)
            {
                var cloned = CloneDisplay(display);
                if (appliedByMonitorId.TryGetValue(cloned.MonitorId, out var applied))
                {
                    cloned.Brightness = applied;
                }

                updatedDisplays.Add(cloned);
            }

            var updatedSnapshot = new CachedTopologySnapshot(
                updatedDisplays,
                baseSnapshot.ProjectionMode,
                baseSnapshot.Timestamp);

            if (updatedDisplays.Count > 0)
            {
                lock (_syncLock)
                {
                    if (_topologyCacheVersion == snapshotVersion)
                    {
                        Volatile.Write(ref _topologyCache, updatedSnapshot);
                    }
                }
            }

            return BuildStateFromSnapshot(updatedSnapshot, canModify: true, DateTime.UtcNow);
        }

        private DisplayStateDto UpdateCachedContrastAndBuildState(
            CachedTopologySnapshot baseSnapshot,
            long snapshotVersion,
            string monitorId,
            int appliedContrast)
        {
            var updatedDisplays = new List<DisplayMonitorStateDto>(baseSnapshot.Displays.Count);
            foreach (var display in baseSnapshot.Displays)
            {
                var cloned = CloneDisplay(display);
                if (string.Equals(cloned.MonitorId, monitorId, StringComparison.OrdinalIgnoreCase))
                {
                    cloned.Contrast = appliedContrast;
                }

                updatedDisplays.Add(cloned);
            }

            var updatedSnapshot = new CachedTopologySnapshot(
                updatedDisplays,
                baseSnapshot.ProjectionMode,
                baseSnapshot.Timestamp);

            if (updatedDisplays.Count > 0)
            {
                lock (_syncLock)
                {
                    if (_topologyCacheVersion == snapshotVersion)
                    {
                        Volatile.Write(ref _topologyCache, updatedSnapshot);
                    }
                }
            }

            return BuildStateFromSnapshot(updatedSnapshot, canModify: true, DateTime.UtcNow);
        }

        private DisplayStateDto UpdateCachedInputSourceAndBuildState(
            CachedTopologySnapshot baseSnapshot,
            long snapshotVersion,
            string monitorId,
            string inputSourceName)
        {
            var updatedDisplays = new List<DisplayMonitorStateDto>(baseSnapshot.Displays.Count);
            foreach (var display in baseSnapshot.Displays)
            {
                var cloned = CloneDisplay(display);
                if (string.Equals(cloned.MonitorId, monitorId, StringComparison.OrdinalIgnoreCase))
                {
                    cloned.InputSource = inputSourceName;
                }

                updatedDisplays.Add(cloned);
            }

            var updatedSnapshot = new CachedTopologySnapshot(
                updatedDisplays,
                baseSnapshot.ProjectionMode,
                baseSnapshot.Timestamp);

            if (updatedDisplays.Count > 0)
            {
                lock (_syncLock)
                {
                    if (_topologyCacheVersion == snapshotVersion)
                    {
                        Volatile.Write(ref _topologyCache, updatedSnapshot);
                    }
                }
            }

            return BuildStateFromSnapshot(updatedSnapshot, canModify: true, DateTime.UtcNow);
        }

        private async Task DrainContrastChannelAsync(
            string targetId,
            CoalescedBrightnessChannel channel,
            IDisplayControlAdapter adapter)
        {
            while (true)
            {
                PendingBrightnessWrite current;
                lock (_syncLock)
                {
                    if (channel.Pending == null)
                    {
                        channel.IsRunning = false;
                        _contrastChannels.Remove(targetId);
                        return;
                    }

                    current = channel.Pending;
                    channel.Pending = null;
                }

                try
                {
                    DisplayControlResultDto result;
                    await _hardwareLock.WaitAsync().ConfigureAwait(false);
                    try
                    {
                        result = await ExecuteNativeContrastAsync(
                            adapter,
                            targetId,
                            current.Brightness,
                            current.TimestampUtc).ConfigureAwait(false);
                    }
                    finally
                    {
                        _hardwareLock.Release();
                    }

                    if (result.Success && result.DisplayState != null)
                    {
                        await BroadcastStateAsync(result.DisplayState).ConfigureAwait(false);
                    }

                    current.Completion.TrySetResult(result);
                }
#pragma warning disable CA1031 // Propagate operation failure to awaiting callers without crashing drain loop
                catch (Exception ex)
                {
                    current.Completion.TrySetException(ex);
                }
#pragma warning restore CA1031
            }
        }

        private async Task<DisplayControlResultDto> ExecuteNativeContrastAsync(
            IDisplayControlAdapter adapter,
            string targetId,
            int contrast,
            DateTime now)
        {
            bool hasSession = await HasValidInteractiveSessionAsync(adapter).ConfigureAwait(false);
            if (!hasSession)
            {
                InvalidateTopologyCache();
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "NO_INTERACTIVE_SESSION",
                    ErrorMessage = "Nenhuma sessão interativa válida disponível para ajustar o contraste.",
                    TimestampUtc = now
                };
            }

            var (snapshot, fromCache, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                adapter,
                forceRefresh: false).ConfigureAwait(false);

            var matched = FindMonitor(snapshot.Displays, targetId);
            if (matched == null && fromCache)
            {
                (snapshot, fromCache, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                    adapter,
                    forceRefresh: true).ConfigureAwait(false);
                matched = FindMonitor(snapshot.Displays, targetId);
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

            if (!matched.SupportsContrast)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "CONTRAST_UNSUPPORTED",
                    ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta ajuste de contraste DDC/CI.",
                    TimestampUtc = now
                };
            }

            var (writeOk, appliedContrast, setError) = await TrySetContrastAsync(
                adapter,
                matched.MonitorId,
                contrast).ConfigureAwait(false);

            if (!writeOk && fromCache)
            {
                (snapshot, _, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                    adapter,
                    forceRefresh: true).ConfigureAwait(false);
                matched = FindMonitor(snapshot.Displays, targetId);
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

                if (!matched.SupportsContrast)
                {
                    return new DisplayControlResultDto
                    {
                        Success = false,
                        Status = "failed",
                        ErrorCode = "CONTRAST_UNSUPPORTED",
                        ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta ajuste de contraste DDC/CI.",
                        TimestampUtc = now
                    };
                }

                (writeOk, appliedContrast, setError) = await TrySetContrastAsync(
                    adapter,
                    matched.MonitorId,
                    contrast).ConfigureAwait(false);
            }

            if (!writeOk)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "CONTRAST_FAILED",
                    ErrorMessage = setError ?? "Falha ao ajustar o contraste do monitor.",
                    TimestampUtc = now
                };
            }

            var updatedState = UpdateCachedContrastAndBuildState(snapshot, snapshotVersion, matched.MonitorId, appliedContrast);
            return new DisplayControlResultDto
            {
                Success = true,
                Status = "executed",
                DisplayState = updatedState,
                TimestampUtc = updatedState.TimestampUtc
            };
        }

        private async Task<DisplayControlResultDto> ExecuteNativeInputSourceAsync(
            IDisplayControlAdapter adapter,
            string targetId,
            DisplayInputSourceOptionDto resolvedInput,
            string? jobId,
            DateTime now)
        {
            bool hasSession = await HasValidInteractiveSessionAsync(adapter).ConfigureAwait(false);
            if (!hasSession)
            {
                InvalidateTopologyCache();
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    JobId = jobId,
                    ErrorCode = "NO_INTERACTIVE_SESSION",
                    ErrorMessage = "Nenhuma sessão interativa válida disponível para trocar a entrada de vídeo.",
                    TimestampUtc = now
                };
            }

            var (snapshot, fromCache, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                adapter,
                forceRefresh: false).ConfigureAwait(false);

            var matched = FindMonitor(snapshot.Displays, targetId);
            if (matched == null && fromCache)
            {
                (snapshot, fromCache, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                    adapter,
                    forceRefresh: true).ConfigureAwait(false);
                matched = FindMonitor(snapshot.Displays, targetId);
            }

            if (matched == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    JobId = jobId,
                    ErrorCode = "UNKNOWN_MONITOR",
                    ErrorMessage = $"Monitor '{targetId}' não encontrado.",
                    TimestampUtc = now
                };
            }

            if (!matched.SupportsInputSource)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    JobId = jobId,
                    ErrorCode = "INPUT_SOURCE_UNSUPPORTED",
                    ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta troca de entrada DDC/CI.",
                    TimestampUtc = now
                };
            }

            var (writeOk, setError) = await TrySetInputSourceAsync(
                adapter,
                matched.MonitorId,
                (byte)resolvedInput.Code).ConfigureAwait(false);

            if (!writeOk)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    JobId = jobId,
                    ErrorCode = "INPUT_SOURCE_FAILED",
                    ErrorMessage = setError ?? "Falha ao alterar a entrada de vídeo do monitor.",
                    TimestampUtc = now
                };
            }

            var updatedState = UpdateCachedInputSourceAndBuildState(snapshot, snapshotVersion, matched.MonitorId, resolvedInput.Name);
            return new DisplayControlResultDto
            {
                Success = true,
                Status = "executed",
                JobId = jobId,
                DisplayState = updatedState,
                TimestampUtc = updatedState.TimestampUtc
            };
        }

        private async Task DrainBrightnessChannelAsync(
            string targetId,
            CoalescedBrightnessChannel channel,
            IDisplayControlAdapter adapter)
        {
            while (true)
            {
                PendingBrightnessWrite current;
                lock (_syncLock)
                {
                    if (channel.Pending == null)
                    {
                        channel.IsRunning = false;
                        _brightnessChannels.Remove(targetId);
                        return;
                    }

                    current = channel.Pending;
                    channel.Pending = null;
                }

                try
                {
                    DisplayControlResultDto result;
                    await _hardwareLock.WaitAsync().ConfigureAwait(false);
                    try
                    {
                        result = await ExecuteNativeBrightnessAsync(
                            adapter,
                            targetId,
                            current.Brightness,
                            current.TimestampUtc).ConfigureAwait(false);
                    }
                    finally
                    {
                        _hardwareLock.Release();
                    }

                    if (result.Success && result.DisplayState != null)
                    {
                        await BroadcastStateAsync(result.DisplayState).ConfigureAwait(false);
                    }

                    current.Completion.TrySetResult(result);
                }
#pragma warning disable CA1031 // Propagate operation failure to awaiting callers without crashing drain loop
                catch (Exception ex)
                {
                    current.Completion.TrySetException(ex);
                }
#pragma warning restore CA1031
            }
        }

        private async Task<DisplayControlResultDto> ExecuteNativeBrightnessAsync(
            IDisplayControlAdapter adapter,
            string targetId,
            int brightness,
            DateTime now)
        {
            bool hasSession = await HasValidInteractiveSessionAsync(adapter).ConfigureAwait(false);
            if (!hasSession)
            {
                InvalidateTopologyCache();
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "NO_INTERACTIVE_SESSION",
                    ErrorMessage = "Nenhuma sessão interativa válida disponível para ajustar o brilho.",
                    TimestampUtc = now
                };
            }

            var (snapshot, fromCache, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                adapter,
                forceRefresh: false).ConfigureAwait(false);

            if (string.Equals(targetId, "all", StringComparison.OrdinalIgnoreCase))
            {
                var controllable = snapshot.Displays.Where(d => d.SupportsBrightness).ToList();
                if (controllable.Count == 0 && fromCache)
                {
                    (snapshot, fromCache, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                        adapter,
                        forceRefresh: true).ConfigureAwait(false);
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

                var (appliedByMonitorId, lastError) = await TrySetAllBrightnessAsync(
                    adapter,
                    controllable,
                    brightness).ConfigureAwait(false);

                if (appliedByMonitorId.Count == 0 && fromCache)
                {
                    (snapshot, _, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                        adapter,
                        forceRefresh: true).ConfigureAwait(false);
                    controllable = snapshot.Displays.Where(d => d.SupportsBrightness).ToList();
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

                    (appliedByMonitorId, lastError) = await TrySetAllBrightnessAsync(
                        adapter,
                        controllable,
                        brightness).ConfigureAwait(false);
                }

                if (appliedByMonitorId.Count == 0)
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

                var updatedState = UpdateCachedBrightnessAndBuildState(snapshot, snapshotVersion, appliedByMonitorId);
                return new DisplayControlResultDto
                {
                    Success = true,
                    Status = "executed",
                    DisplayState = updatedState,
                    TimestampUtc = updatedState.TimestampUtc
                };
            }

            var matched = FindMonitor(snapshot.Displays, targetId);
            if (matched == null && fromCache)
            {
                (snapshot, fromCache, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                    adapter,
                    forceRefresh: true).ConfigureAwait(false);
                matched = FindMonitor(snapshot.Displays, targetId);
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

            var (writeOk, appliedBrightness, setError) = await TrySetBrightnessAsync(
                adapter,
                matched.MonitorId,
                brightness).ConfigureAwait(false);

            if (!writeOk && fromCache)
            {
                (snapshot, _, snapshotVersion) = await GetOrRefreshTopologySnapshotAsync(
                    adapter,
                    forceRefresh: true).ConfigureAwait(false);
                matched = FindMonitor(snapshot.Displays, targetId);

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

                (writeOk, appliedBrightness, setError) = await TrySetBrightnessAsync(
                    adapter,
                    matched.MonitorId,
                    brightness).ConfigureAwait(false);
            }

            if (!writeOk)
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

            var singleApplied = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase)
            {
                [matched.MonitorId] = appliedBrightness
            };
            var singleUpdatedState = UpdateCachedBrightnessAndBuildState(snapshot, snapshotVersion, singleApplied);
            return new DisplayControlResultDto
            {
                Success = true,
                Status = "executed",
                DisplayState = singleUpdatedState,
                TimestampUtc = singleUpdatedState.TimestampUtc
            };
        }

        private static async Task<(Dictionary<string, int> AppliedByMonitorId, string? LastError)> TrySetAllBrightnessAsync(
            IDisplayControlAdapter adapter,
            List<DisplayMonitorStateDto> controllable,
            int brightness)
        {
            var appliedByMonitorId = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            string? lastError = null;
            foreach (var display in controllable)
            {
                var (ok, applied, err) = await TrySetBrightnessAsync(adapter, display.MonitorId, brightness).ConfigureAwait(false);
                if (ok)
                {
                    appliedByMonitorId[display.MonitorId] = applied;
                }
                else
                {
                    lastError = err;
                }
            }

            return (appliedByMonitorId, lastError);
        }

        private static Task<bool> HasValidInteractiveSessionAsync(IDisplayControlAdapter adapter) =>
            Task.Run(adapter.HasValidInteractiveSession);

        private static Task<IReadOnlyList<DisplayMonitorStateDto>> GetDisplaysAsync(IDisplayControlAdapter adapter) =>
            adapter is IAsyncDisplayControlAdapter asyncAdapter
                ? asyncAdapter.GetDisplaysAsync()
                : Task.Run(adapter.GetDisplays);

        private static Task<string> GetProjectionModeAsync(IDisplayControlAdapter adapter) =>
            adapter is IAsyncDisplayControlAdapter asyncAdapter
                ? asyncAdapter.GetProjectionModeAsync()
                : Task.Run(adapter.GetProjectionMode);

        private static Task<(bool Success, int AppliedBrightness, string? ErrorMessage)> TrySetBrightnessAsync(
            IDisplayControlAdapter adapter,
            string monitorId,
            int brightness) =>
            adapter is IAsyncDisplayControlAdapter asyncAdapter
                ? asyncAdapter.TrySetBrightnessAsync(monitorId, brightness)
                : Task.Run(() =>
                {
                    bool ok = adapter.TrySetBrightness(monitorId, brightness, out var applied, out var err);
                    return (ok, applied, err);
                });

        private static Task<(bool Success, int AppliedContrast, string? ErrorMessage)> TrySetContrastAsync(
            IDisplayControlAdapter adapter,
            string monitorId,
            int contrast) =>
            adapter is IAsyncDisplayControlAdapter asyncAdapter
                ? asyncAdapter.TrySetContrastAsync(monitorId, contrast)
                : Task.Run(() =>
                {
                    bool ok = adapter.TrySetContrast(monitorId, contrast, out var applied, out var err);
                    return (ok, applied, err);
                });

        private static Task<(bool Success, string? ErrorMessage)> TrySetInputSourceAsync(
            IDisplayControlAdapter adapter,
            string monitorId,
            byte vcpInputCode) =>
            adapter is IAsyncDisplayControlAdapter asyncAdapter
                ? asyncAdapter.TrySetInputSourceAsync(monitorId, vcpInputCode)
                : Task.Run(() =>
                {
                    bool ok = adapter.TrySetInputSource(monitorId, vcpInputCode, out var err);
                    return (ok, err);
                });

        private static Task<(bool Success, string? ErrorMessage)> TrySetProjectionModeAsync(
            IDisplayControlAdapter adapter,
            string mode) =>
            adapter is IAsyncDisplayControlAdapter asyncAdapter
                ? asyncAdapter.TrySetProjectionModeAsync(mode)
                : Task.Run(() =>
                {
                    bool ok = adapter.TrySetProjectionMode(mode, out var err);
                    return (ok, err);
                });

        private static DisplayMonitorStateDto? FindMonitor(IReadOnlyList<DisplayMonitorStateDto> displays, string targetId) =>
            displays.FirstOrDefault(d => string.Equals(d.MonitorId, targetId, StringComparison.OrdinalIgnoreCase));

        private static string NormalizeProjectionMode(string? mode) =>
            string.IsNullOrWhiteSpace(mode) ? DisplayProjectionModes.Unknown : mode;

        private static DisplayStateDto BuildNoInteractiveSessionState(DateTime now) => new()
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

        private static DisplayStateDto BuildStateFromSnapshot(
            CachedTopologySnapshot snapshot,
            bool canModify,
            DateTime now) => new()
            {
                Displays = CloneDisplays(snapshot.Displays),
                ProjectionMode = snapshot.ProjectionMode,
                SupportedModes = DisplayProjectionModes.AllowedModes,
                CanModify = canModify,
                State = "ready",
                TimestampUtc = now
            };

        private DisplayStateDto BuildSimulatedStateLocked(bool canModify, DateTime now) => new()
        {
            Displays = _simulatedDisplays.Select(CloneDisplay).ToList(),
            ProjectionMode = _simulatedMode,
            SupportedModes = DisplayProjectionModes.AllowedModes,
            CanModify = canModify,
            State = "ready",
            TimestampUtc = now
        };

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
                    DisplayState = BuildSimulatedStateLocked(canModify: true, DateTime.UtcNow),
                    TimestampUtc = DateTime.UtcNow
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
                DisplayState = BuildSimulatedStateLocked(canModify: true, DateTime.UtcNow),
                TimestampUtc = DateTime.UtcNow
            };
        }

        private DisplayControlResultDto ExecuteSimulatedContrastLocked(string targetId, int contrast, DateTime now)
        {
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

            if (!matched.SupportsContrast)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    ErrorCode = "CONTRAST_UNSUPPORTED",
                    ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta ajuste de contraste DDC/CI.",
                    TimestampUtc = now
                };
            }

            matched.Contrast = contrast;
            return new DisplayControlResultDto
            {
                Success = true,
                Status = "simulated",
                DisplayState = BuildSimulatedStateLocked(canModify: true, DateTime.UtcNow),
                TimestampUtc = DateTime.UtcNow
            };
        }

        private DisplayControlResultDto ExecuteSimulatedInputSourceLocked(
            string targetId,
            DisplayInputSourceOptionDto resolvedInput,
            string? jobId,
            DateTime now)
        {
            var matched = _simulatedDisplays.FirstOrDefault(
                d => string.Equals(d.MonitorId, targetId, StringComparison.OrdinalIgnoreCase));

            if (matched == null)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    JobId = jobId,
                    ErrorCode = "UNKNOWN_MONITOR",
                    ErrorMessage = $"Monitor '{targetId}' não encontrado.",
                    TimestampUtc = now
                };
            }

            if (!matched.SupportsInputSource)
            {
                return new DisplayControlResultDto
                {
                    Success = false,
                    Status = "failed",
                    JobId = jobId,
                    ErrorCode = "INPUT_SOURCE_UNSUPPORTED",
                    ErrorMessage = matched.UnsupportedReason ?? "Este monitor não suporta troca de entrada DDC/CI.",
                    TimestampUtc = now
                };
            }

            matched.InputSource = resolvedInput.Name;
            return new DisplayControlResultDto
            {
                Success = true,
                Status = "simulated",
                JobId = jobId,
                DisplayState = BuildSimulatedStateLocked(canModify: true, DateTime.UtcNow),
                TimestampUtc = DateTime.UtcNow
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

        private static DisplayMonitorStateDto[] CloneDisplays(IReadOnlyList<DisplayMonitorStateDto> source)
        {
            if (source.Count == 0)
            {
                return Array.Empty<DisplayMonitorStateDto>();
            }

            var result = new DisplayMonitorStateDto[source.Count];
            for (int i = 0; i < source.Count; i++)
            {
                result[i] = CloneDisplay(source[i]);
            }

            return result;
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
            SupportsContrast = source.SupportsContrast,
            Contrast = source.Contrast,
            SupportsInputSource = source.SupportsInputSource,
            InputSource = source.InputSource,
            AvailableInputs = source.AvailableInputs ?? Array.Empty<DisplayInputSourceOptionDto>(),
            UnsupportedReason = source.UnsupportedReason
        };
    }
}
