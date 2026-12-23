using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Models;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public sealed record CallAudioOutputInfo(string Id, bool Mute);

    public interface ICallAudioMediaAdapter
    {
        Task<IReadOnlyList<string>> PauseAllPlayingSessionsAsync();
        Task<IReadOnlyList<string>> ResumeSessionsAsync(IReadOnlyCollection<string> sessionIds);
    }

    public interface ICallAudioOutputAdapter
    {
        IReadOnlyList<CallAudioOutputInfo> GetActiveOutputs();
        DeviceAudioState? SetOutputMute(string deviceId, bool mute);
    }

    public interface ICallAudioBroadcaster
    {
        Task BroadcastCallAudioStateAsync(CallAudioPolicyStateDto state);
        Task BroadcastMediaChangedAsync(IReadOnlyList<string> sessionIds, bool playing);
        Task BroadcastOutputChangedAsync(string deviceId, DeviceAudioState state);
    }

    public interface ICallAudioPolicyService
    {
        CallAudioPolicyStateDto GetState();
        Task<CallStateEventResult> HandleCallStateAsync(CallStateEventRequest? request, string sourceId);
        Task<CallStateEventResult> ResumeNowAsync(string? sourceId = null);
        Task<CallStateEventResult> DismissAsync(string? sourceId = null);
        Task NotifyManualMediaCommandAsync(string sessionId, string command);
        Task NotifyManualOutputChangeAsync(string deviceId, bool? mute);
    }

    public sealed class DefaultCallAudioMediaAdapter : ICallAudioMediaAdapter
    {
        private readonly MediaControlService _mediaService;

        public DefaultCallAudioMediaAdapter(MediaControlService mediaService)
        {
            _mediaService = mediaService ?? throw new ArgumentNullException(nameof(mediaService));
        }

        public async Task<IReadOnlyList<string>> PauseAllPlayingSessionsAsync() =>
            await _mediaService.PauseAllPlayingSessionsAsync().ConfigureAwait(false);

        public async Task<IReadOnlyList<string>> ResumeSessionsAsync(IReadOnlyCollection<string> sessionIds) =>
            await _mediaService.ResumeSessionsAsync(sessionIds).ConfigureAwait(false);
    }

    public sealed class DefaultCallAudioOutputAdapter : ICallAudioOutputAdapter
    {
        private readonly MixerService _mixerService;

        public DefaultCallAudioOutputAdapter(MixerService mixerService)
        {
            _mixerService = mixerService ?? throw new ArgumentNullException(nameof(mixerService));
        }

        public IReadOnlyList<CallAudioOutputInfo> GetActiveOutputs()
        {
            var outputs = _mixerService.FindAllOutputs();
            var result = new List<CallAudioOutputInfo>(outputs.Count);
            foreach (var entity in outputs)
            {
                var id = entity.Device?.Id;
                if (!string.IsNullOrWhiteSpace(id))
                {
                    result.Add(new CallAudioOutputInfo(id, entity.Device?.Mute ?? false));
                }
            }
            return result;
        }

        public DeviceAudioState? SetOutputMute(string deviceId, bool mute) =>
            _mixerService.SetDeviceAudio(deviceId, mute: mute);
    }

    public sealed class SignalRCallAudioBroadcaster : ICallAudioBroadcaster
    {
        private readonly IHubContext<DeckHub> _hubContext;
        private readonly ILogger<SignalRCallAudioBroadcaster> _logger;

        public SignalRCallAudioBroadcaster(
            IHubContext<DeckHub> hubContext,
            ILogger<SignalRCallAudioBroadcaster> logger)
        {
            _hubContext = hubContext ?? throw new ArgumentNullException(nameof(hubContext));
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
        }

        public async Task BroadcastCallAudioStateAsync(CallAudioPolicyStateDto state)
        {
            try
            {
                await _hubContext.Clients.All
                    .SendAsync(CallAudioPolicyService.StateEvent, state)
                    .ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Broadcast SignalR best-effort para não abortar transição de áudio
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "CallAudio: falha ao transmitir {Event}.", CallAudioPolicyService.StateEvent);
            }
#pragma warning restore CA1031
        }

        public async Task BroadcastMediaChangedAsync(IReadOnlyList<string> sessionIds, bool playing)
        {
            if (sessionIds.Count == 0) return;

            var command = playing ? MediaCommands.Play : MediaCommands.Pause;
            var sendTasks = new Task[sessionIds.Count];
            for (var i = 0; i < sessionIds.Count; i++)
            {
                sendTasks[i] = SendMediaStateSafeAsync(sessionIds[i], command, playing);
            }

            await Task.WhenAll(sendTasks).ConfigureAwait(false);

            try
            {
                await _hubContext.Clients.All
                    .SendAsync("ReceiveMediaStatus", new { playing })
                    .ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Broadcast SignalR best-effort
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "CallAudio: falha ao transmitir ReceiveMediaStatus.");
            }
#pragma warning restore CA1031
        }

        private async Task SendMediaStateSafeAsync(string sessionId, string command, bool playing)
        {
            try
            {
                await _hubContext.Clients.All
                    .SendAsync("ReceiveMediaState", new
                    {
                        sessionId,
                        command,
                        playing
                    })
                    .ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Broadcast SignalR best-effort
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "CallAudio: falha ao transmitir ReceiveMediaState para {SessionId}.", sessionId);
            }
#pragma warning restore CA1031
        }

        public async Task BroadcastOutputChangedAsync(string deviceId, DeviceAudioState state)
        {
            try
            {
                await _hubContext.Clients.All
                    .SendAsync("ReceiveVolumeChange", new
                    {
                        deviceId,
                        type = "output",
                        data = state
                    })
                    .ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Broadcast SignalR best-effort
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "CallAudio: falha ao transmitir ReceiveVolumeChange para {DeviceId}.", deviceId);
            }
#pragma warning restore CA1031
        }
    }

    /// <summary>
    /// Serviço stateful de política de áudio do PC durante ligações no Android.
    /// Registra por dispositivo pareado quais sessões GSMTC foram pausadas e quais
    /// saídas de áudio foram mutadas pelo Command, restaurando apenas esses itens ao
    /// receber `idle` ou um toque em "Retomar agora".
    /// </summary>
    public sealed class CallAudioPolicyService : ICallAudioPolicyService, IHostedService, IDisposable
    {
        public const string StateEvent = "ReceiveCallAudioState";
        public static readonly TimeSpan DefaultSafetyTimeout = TimeSpan.FromMinutes(60);
        private static readonly TimeSpan ExpirationSweepInterval = TimeSpan.FromSeconds(30);

        private enum PendingCancellationMode
        {
            None = 0,
            Restore = 1,
            Dismiss = 2,
            Expire = 3,
        }

        private sealed class DeviceCallSnapshot
        {
            public string SourceDeviceId { get; init; } = string.Empty;
            public string CallState { get; set; } = CallAudioStates.Ringing;
            public bool AutoResume { get; set; } = true;
            public bool PauseMediaRequested { get; init; }
            public bool MuteSystemAudioRequested { get; init; }
            public bool IsPending { get; set; }
            public PendingCancellationMode CancellationMode { get; set; }
            public List<string> PausedMediaSessionIds { get; } = new();
            public List<string> MutedOutputDeviceIds { get; } = new();
            public HashSet<string> ManuallyOverriddenMediaSessionIds { get; } = new(StringComparer.Ordinal);
            public HashSet<string> ManuallyOverriddenOutputDeviceIds { get; } = new(StringComparer.Ordinal);
            public DateTimeOffset StartedAtUtc { get; init; }
            public DateTimeOffset UpdatedAtUtc { get; set; }
            public DateTimeOffset ExpiresAtUtc { get; set; }
        }

        private readonly record struct RestorePlan(
            List<string> OutputsToUnmute,
            List<string> MediaSessionsToResume)
        {
            public bool HasWork =>
                (OutputsToUnmute is { Count: > 0 }) ||
                (MediaSessionsToResume is { Count: > 0 });
        }

        private readonly record struct RestoreExecutionResult(
            List<(string DeviceId, DeviceAudioState State)> UnmutedOutputs,
            IReadOnlyList<string> ResumedMediaSessions);

        private readonly ICallAudioMediaAdapter _mediaAdapter;
        private readonly ICallAudioOutputAdapter _outputAdapter;
        private readonly ICallAudioBroadcaster _broadcaster;
        private readonly ILogger<CallAudioPolicyService> _logger;
        private readonly Func<DateTimeOffset> _clock;
        private readonly TimeSpan _safetyTimeout;
        private readonly object _stateLock = new();
        private readonly SemaphoreSlim _audioIoGate = new(1, 1);
        private readonly Dictionary<string, DeviceCallSnapshot> _snapshots = new(StringComparer.Ordinal);
        private int _activeSnapshotCount;
        private long _stateVersion;
        private CallAudioPolicyStateDto _cachedState = CallAudioPolicyStateDto.Inactive;
        private System.Threading.Timer? _sweepTimer;

        public CallAudioPolicyService(
            ICallAudioMediaAdapter mediaAdapter,
            ICallAudioOutputAdapter outputAdapter,
            ICallAudioBroadcaster broadcaster,
            ILogger<CallAudioPolicyService> logger,
            Func<DateTimeOffset>? clock = null,
            TimeSpan? safetyTimeout = null)
        {
            _mediaAdapter = mediaAdapter ?? throw new ArgumentNullException(nameof(mediaAdapter));
            _outputAdapter = outputAdapter ?? throw new ArgumentNullException(nameof(outputAdapter));
            _broadcaster = broadcaster ?? throw new ArgumentNullException(nameof(broadcaster));
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
            _clock = clock ?? (() => DateTimeOffset.UtcNow);
            _safetyTimeout = safetyTimeout ?? DefaultSafetyTimeout;
        }

        public Task StartAsync(CancellationToken cancellationToken)
        {
            _sweepTimer = new System.Threading.Timer(_ => _ = SweepExpiredSafeAsync(), null, ExpirationSweepInterval, ExpirationSweepInterval);
            return Task.CompletedTask;
        }

        public Task StopAsync(CancellationToken cancellationToken)
        {
            _sweepTimer?.Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
            return Task.CompletedTask;
        }

        public void Dispose()
        {
            _sweepTimer?.Dispose();
            _audioIoGate.Dispose();
        }

        public CallAudioPolicyStateDto GetState() => Volatile.Read(ref _cachedState);

        public async Task<CallStateEventResult> HandleCallStateAsync(CallStateEventRequest? request, string sourceId)
        {
            if (request is null)
            {
                return new CallStateEventResult(false, "invalid", GetState(), "Payload is required.");
            }

            var normalizedState = CallAudioStates.Normalize(request.State);
            if (normalizedState is null)
            {
                return new CallStateEventResult(false, "invalid", GetState(), "Invalid call state. Expected ringing, offhook, or idle.");
            }

            var normalizedSource = string.IsNullOrWhiteSpace(sourceId) ? "default" : sourceId.Trim();
            var trigger = CallAudioTriggers.Normalize(request.Trigger);
            var now = _clock();

            await ExpireStaleSnapshotsAsync(now).ConfigureAwait(false);

            if (normalizedState == CallAudioStates.Idle)
            {
                bool found;
                bool shouldResume = false;
                RestorePlan restorePlan = default;
                CallAudioPolicyStateDto stateAfterIdle;
                long versionAfterIdle = 0;

                lock (_stateLock)
                {
                    found = _snapshots.TryGetValue(normalizedSource, out var existing);
                    if (!found || existing is null)
                    {
                        stateAfterIdle = UpdateCachedStateLocked();
                    }
                    else
                    {
                        _snapshots.Remove(normalizedSource);
                        Volatile.Write(ref _activeSnapshotCount, _snapshots.Count);

                        shouldResume = existing.AutoResume && request.AutoResume;
                        if (existing.IsPending)
                        {
                            // A transição em andamento já detém _audioIoGate e fará a restauração
                            // ou transferência de posse ao concluir a chamada de I/O atual.
                            existing.CancellationMode = shouldResume
                                ? PendingCancellationMode.Restore
                                : PendingCancellationMode.Dismiss;
                        }
                        else if (shouldResume)
                        {
                            restorePlan = ComputeAndTransferRestorePlanLocked(new[] { existing }, includeMedia: true, out _);
                        }

                        (stateAfterIdle, versionAfterIdle) = UpdateCachedStateAndVersionLocked();
                    }
                }

                if (!found)
                {
                    return new CallStateEventResult(true, "ignored", stateAfterIdle, "No active call snapshot for device.");
                }

                if (restorePlan.HasWork)
                {
                    await ExecuteRestorePlanWithGateAsync(restorePlan).ConfigureAwait(false);
                }

                await BroadcastStateIfCurrentAsync(stateAfterIdle, versionAfterIdle).ConfigureAwait(false);
                return new CallStateEventResult(
                    true,
                    shouldResume ? "resumed" : "dismissed",
                    stateAfterIdle);
            }

            DeviceCallSnapshot? reservedSnapshot = null;
            CallAudioPolicyStateDto? immediateState = null;
            long immediateVersion = 0;
            string? immediateAction = null;
            string? immediateMessage = null;

            lock (_stateLock)
            {
                // Se este dispositivo já possui snapshot ativo (incluindo reserva em andamento),
                // preserva o snapshot original sem repetir I/O de WinRT ou CoreAudio.
                if (_snapshots.TryGetValue(normalizedSource, out var activeSnapshot))
                {
                    activeSnapshot.CallState = normalizedState;
                    activeSnapshot.AutoResume = request.AutoResume;
                    activeSnapshot.UpdatedAtUtc = now;
                    activeSnapshot.ExpiresAtUtc = now.Add(_safetyTimeout);

                    (immediateState, immediateVersion) = UpdateCachedStateAndVersionLocked();
                    immediateAction = "already_active";
                }
                else
                {
                    // Avalia o gatilho configurado: se configurado para "answered", ignora "ringing".
                    var shouldTrigger = normalizedState == CallAudioStates.Offhook ||
                        (normalizedState == CallAudioStates.Ringing && trigger == CallAudioTriggers.Ringing);

                    if (!shouldTrigger)
                    {
                        immediateState = UpdateCachedStateLocked();
                        immediateAction = "ignored";
                        immediateMessage = "Trigger policy waits for answered state.";
                    }
                    else if (!request.PauseMedia && !request.MuteSystemAudio)
                    {
                        immediateState = UpdateCachedStateLocked();
                        immediateAction = "ignored";
                        immediateMessage = "Neither pauseMedia nor muteSystemAudio is enabled.";
                    }
                    else
                    {
                        reservedSnapshot = new DeviceCallSnapshot
                        {
                            SourceDeviceId = normalizedSource,
                            CallState = normalizedState,
                            AutoResume = request.AutoResume,
                            PauseMediaRequested = request.PauseMedia,
                            MuteSystemAudioRequested = request.MuteSystemAudio,
                            IsPending = true,
                            StartedAtUtc = now,
                            UpdatedAtUtc = now,
                            ExpiresAtUtc = now.Add(_safetyTimeout),
                        };

                        _snapshots[normalizedSource] = reservedSnapshot;
                        Volatile.Write(ref _activeSnapshotCount, _snapshots.Count);
                        UpdateCachedStateLocked();
                    }
                }
            }

            if (immediateAction is not null && immediateState is not null)
            {
                if (immediateAction == "already_active")
                {
                    await BroadcastStateIfCurrentAsync(immediateState, immediateVersion).ConfigureAwait(false);
                }
                return new CallStateEventResult(true, immediateAction, immediateState, immediateMessage);
            }

            var snapshot = reservedSnapshot!;
            try
            {
                List<string>? effectivePausedForBroadcast = null;
                List<(string DeviceId, DeviceAudioState State)>? outputsToBroadcast = null;
                CallAudioPolicyStateDto? finalizedState = null;
                long finalizedVersion = 0;
                int finalMediaCount = 0;
                int finalOutputCount = 0;

                bool canceled = false;
                PendingCancellationMode cancelMode = PendingCancellationMode.None;
                RestoreExecutionResult cancelRestoreResult = default;
                CallAudioPolicyStateDto? cancelTransferState = null;
                long cancelTransferVersion = 0;

                await _audioIoGate.WaitAsync().ConfigureAwait(false);
                try
                {
                    RestorePlan cancelRestorePlan = default;

                    lock (_stateLock)
                    {
                        if (IsSnapshotCanceledLocked(snapshot, normalizedSource))
                        {
                            canceled = true;
                            cancelMode = snapshot.CancellationMode;
                            snapshot.IsPending = false;
                            cancelRestorePlan = ComputeCancelRestorePlanLocked(
                                snapshot,
                                cancelMode,
                                out cancelTransferState,
                                out cancelTransferVersion);
                        }
                    }

                    if (!canceled && request.PauseMedia)
                    {
                        var pausedSessions = await _mediaAdapter.PauseAllPlayingSessionsAsync().ConfigureAwait(false);

                        lock (_stateLock)
                        {
                            var effectivePaused = new List<string>(pausedSessions.Count);
                            foreach (var id in pausedSessions.Distinct(StringComparer.Ordinal))
                            {
                                if (snapshot.ManuallyOverriddenMediaSessionIds.Contains(id))
                                {
                                    continue;
                                }

                                if (!snapshot.PausedMediaSessionIds.Contains(id, StringComparer.Ordinal))
                                {
                                    snapshot.PausedMediaSessionIds.Add(id);
                                    effectivePaused.Add(id);
                                }
                            }

                            if (IsSnapshotCanceledLocked(snapshot, normalizedSource))
                            {
                                canceled = true;
                                cancelMode = snapshot.CancellationMode;
                                snapshot.IsPending = false;
                                cancelRestorePlan = ComputeCancelRestorePlanLocked(
                                    snapshot,
                                    cancelMode,
                                    out cancelTransferState,
                                    out cancelTransferVersion);
                            }
                            else
                            {
                                if (effectivePaused.Count > 0)
                                {
                                    effectivePausedForBroadcast = effectivePaused;
                                }

                                if (request.MuteSystemAudio)
                                {
                                    UpdateCachedStateLocked();
                                }
                            }
                        }
                    }

                    if (!canceled && request.MuteSystemAudio)
                    {
                        HashSet<string> preOverriddenOutputs;
                        lock (_stateLock)
                        {
                            if (IsSnapshotCanceledLocked(snapshot, normalizedSource))
                            {
                                canceled = true;
                                cancelMode = snapshot.CancellationMode;
                                snapshot.IsPending = false;
                                cancelRestorePlan = ComputeCancelRestorePlanLocked(
                                    snapshot,
                                    cancelMode,
                                    out cancelTransferState,
                                    out cancelTransferVersion);
                                preOverriddenOutputs = new HashSet<string>(StringComparer.Ordinal);
                            }
                            else
                            {
                                preOverriddenOutputs = new HashSet<string>(
                                    snapshot.ManuallyOverriddenOutputDeviceIds,
                                    StringComparer.Ordinal);
                            }
                        }

                        if (!canceled)
                        {
                            var mutedOutputs = new List<(string DeviceId, DeviceAudioState State)>();
                            var outputs = _outputAdapter.GetActiveOutputs();
                            foreach (var output in outputs)
                            {
                                if (output.Mute) continue; // Já estava mutado antes da ligação: não registra nem altera.
                                if (preOverriddenOutputs.Contains(output.Id)) continue;

                                var changed = _outputAdapter.SetOutputMute(output.Id, mute: true);
                                if (changed != null && changed.Mute)
                                {
                                    mutedOutputs.Add((output.Id, changed));
                                }
                            }

                            lock (_stateLock)
                            {
                                var newlyMutedForBroadcast = new List<(string DeviceId, DeviceAudioState State)>(mutedOutputs.Count);
                                foreach (var (deviceId, audioState) in mutedOutputs)
                                {
                                    if (snapshot.ManuallyOverriddenOutputDeviceIds.Contains(deviceId))
                                    {
                                        continue;
                                    }

                                    if (!snapshot.MutedOutputDeviceIds.Contains(deviceId, StringComparer.Ordinal))
                                    {
                                        snapshot.MutedOutputDeviceIds.Add(deviceId);
                                        newlyMutedForBroadcast.Add((deviceId, audioState));
                                    }
                                }

                                if (IsSnapshotCanceledLocked(snapshot, normalizedSource))
                                {
                                    canceled = true;
                                    cancelMode = snapshot.CancellationMode;
                                    snapshot.IsPending = false;
                                    cancelRestorePlan = ComputeCancelRestorePlanLocked(
                                        snapshot,
                                        cancelMode,
                                        out cancelTransferState,
                                        out cancelTransferVersion);
                                }
                                else if (newlyMutedForBroadcast.Count > 0)
                                {
                                    outputsToBroadcast = newlyMutedForBroadcast;
                                }
                            }
                        }
                    }

                    if (canceled)
                    {
                        if (cancelRestorePlan.HasWork)
                        {
                            cancelRestoreResult = await ExecuteRestoreIoUnderGateAsync(cancelRestorePlan).ConfigureAwait(false);
                        }
                    }
                    else
                    {
                        lock (_stateLock)
                        {
                            if (IsSnapshotCanceledLocked(snapshot, normalizedSource))
                            {
                                canceled = true;
                                cancelMode = snapshot.CancellationMode;
                                snapshot.IsPending = false;
                                cancelRestorePlan = ComputeCancelRestorePlanLocked(
                                    snapshot,
                                    cancelMode,
                                    out cancelTransferState,
                                    out cancelTransferVersion);
                            }
                            else
                            {
                                snapshot.IsPending = false;
                                (finalizedState, finalizedVersion) = UpdateCachedStateAndVersionLocked();
                                finalMediaCount = snapshot.PausedMediaSessionIds.Count;
                                finalOutputCount = snapshot.MutedOutputDeviceIds.Count;
                            }
                        }

                        if (canceled && cancelRestorePlan.HasWork)
                        {
                            cancelRestoreResult = await ExecuteRestoreIoUnderGateAsync(cancelRestorePlan).ConfigureAwait(false);
                        }
                    }
                }
                finally
                {
                    _audioIoGate.Release();
                }

                if (canceled)
                {
                    await BroadcastRestoreResultAsync(cancelRestoreResult).ConfigureAwait(false);
                    if (cancelTransferState is not null)
                    {
                        await BroadcastStateIfCurrentAsync(cancelTransferState, cancelTransferVersion).ConfigureAwait(false);
                    }

                    return new CallStateEventResult(
                        true,
                        cancelMode == PendingCancellationMode.Restore ? "resumed" : "dismissed",
                        GetState());
                }

                if (effectivePausedForBroadcast is { Count: > 0 })
                {
                    await _broadcaster.BroadcastMediaChangedAsync(effectivePausedForBroadcast, playing: false).ConfigureAwait(false);
                }

                if (outputsToBroadcast is { Count: > 0 })
                {
                    foreach (var (deviceId, audioState) in outputsToBroadcast)
                    {
                        await _broadcaster.BroadcastOutputChangedAsync(deviceId, audioState).ConfigureAwait(false);
                    }
                }

                var newState = finalizedState ?? GetState();
                await BroadcastStateIfCurrentAsync(newState, finalizedVersion).ConfigureAwait(false);

                _logger.LogInformation(
                    "CallAudio: ligação {CallState} de {Source} — {MediaCount} sessão(ões) pausada(s), {OutputCount} saída(s) mutada(s).",
                    normalizedState,
                    normalizedSource,
                    finalMediaCount,
                    finalOutputCount);

                return new CallStateEventResult(true, "paused", newState);
            }
            catch
            {
                CallAudioPolicyStateDto? revertedState = null;
                long revertedVersion = 0;

                lock (_stateLock)
                {
                    snapshot.IsPending = false;
                    if (_snapshots.TryGetValue(normalizedSource, out var current) && ReferenceEquals(current, snapshot))
                    {
                        _snapshots.Remove(normalizedSource);
                        Volatile.Write(ref _activeSnapshotCount, _snapshots.Count);
                        (revertedState, revertedVersion) = UpdateCachedStateAndVersionLocked();
                    }
                }

                if (revertedState is not null)
                {
                    await BroadcastStateIfCurrentAsync(revertedState, revertedVersion).ConfigureAwait(false);
                }

                throw;
            }
        }

        public async Task<CallStateEventResult> ResumeNowAsync(string? sourceId = null)
        {
            RestorePlan restorePlan = default;
            CallAudioPolicyStateDto stateAfter;
            long versionAfter = 0;
            bool hadTargets;

            lock (_stateLock)
            {
                var targets = TakeSnapshotsLocked(sourceId);
                hadTargets = targets.Count > 0;
                if (!hadTargets)
                {
                    stateAfter = UpdateCachedStateLocked();
                }
                else
                {
                    var nonPendingTargets = new List<DeviceCallSnapshot>(targets.Count);
                    foreach (var target in targets)
                    {
                        if (target.IsPending)
                        {
                            target.CancellationMode = PendingCancellationMode.Restore;
                        }
                        else
                        {
                            nonPendingTargets.Add(target);
                        }
                    }

                    Volatile.Write(ref _activeSnapshotCount, _snapshots.Count);
                    if (nonPendingTargets.Count > 0)
                    {
                        restorePlan = ComputeAndTransferRestorePlanLocked(nonPendingTargets, includeMedia: true, out _);
                    }
                    (stateAfter, versionAfter) = UpdateCachedStateAndVersionLocked();
                }
            }

            if (!hadTargets)
            {
                return new CallStateEventResult(true, "ignored", stateAfter, "No active call audio policy to resume.");
            }

            if (restorePlan.HasWork)
            {
                await ExecuteRestorePlanWithGateAsync(restorePlan).ConfigureAwait(false);
            }

            await BroadcastStateIfCurrentAsync(stateAfter, versionAfter).ConfigureAwait(false);
            return new CallStateEventResult(true, "resumed", stateAfter);
        }

        public async Task<CallStateEventResult> DismissAsync(string? sourceId = null)
        {
            CallAudioPolicyStateDto stateAfter;
            long versionAfter = 0;
            bool hadTargets;

            lock (_stateLock)
            {
                var targets = TakeSnapshotsLocked(sourceId);
                hadTargets = targets.Count > 0;
                if (!hadTargets)
                {
                    stateAfter = UpdateCachedStateLocked();
                }
                else
                {
                    foreach (var target in targets)
                    {
                        if (target.IsPending)
                        {
                            target.CancellationMode = PendingCancellationMode.Dismiss;
                        }
                    }

                    Volatile.Write(ref _activeSnapshotCount, _snapshots.Count);
                    (stateAfter, versionAfter) = UpdateCachedStateAndVersionLocked();
                }
            }

            if (!hadTargets)
            {
                return new CallStateEventResult(true, "ignored", stateAfter, "No active call audio policy to dismiss.");
            }

            await BroadcastStateIfCurrentAsync(stateAfter, versionAfter).ConfigureAwait(false);
            return new CallStateEventResult(true, "dismissed", stateAfter);
        }

        public async Task NotifyManualMediaCommandAsync(string sessionId, string command)
        {
            if (string.IsNullOrWhiteSpace(sessionId)) return;
            var normalized = MediaCommands.Normalize(command);
            if (normalized != MediaCommands.Play && normalized != MediaCommands.Toggle)
            {
                return;
            }

            // Caminho rápido sem lock quando não há nenhuma ligação ativa.
            if (Volatile.Read(ref _activeSnapshotCount) == 0) return;

            CallAudioPolicyStateDto? updatedState = null;
            long updatedVersion = 0;

            lock (_stateLock)
            {
                var changed = false;
                var now = _clock();
                foreach (var snapshot in _snapshots.Values)
                {
                    snapshot.ManuallyOverriddenMediaSessionIds.Add(sessionId);

                    if (snapshot.PausedMediaSessionIds.Remove(sessionId))
                    {
                        snapshot.UpdatedAtUtc = now;
                        changed = true;
                    }
                }

                if (changed)
                {
                    (updatedState, updatedVersion) = UpdateCachedStateAndVersionLocked();
                }
            }

            if (updatedState is not null)
            {
                await BroadcastStateIfCurrentAsync(updatedState, updatedVersion).ConfigureAwait(false);
            }
        }

        public async Task NotifyManualOutputChangeAsync(string deviceId, bool? mute)
        {
            if (string.IsNullOrWhiteSpace(deviceId) || mute != false) return;

            // Caminho rápido sem lock quando não há nenhuma ligação ativa.
            if (Volatile.Read(ref _activeSnapshotCount) == 0) return;

            CallAudioPolicyStateDto? updatedState = null;
            long updatedVersion = 0;

            lock (_stateLock)
            {
                var changed = false;
                var now = _clock();
                foreach (var snapshot in _snapshots.Values)
                {
                    snapshot.ManuallyOverriddenOutputDeviceIds.Add(deviceId);

                    if (snapshot.MutedOutputDeviceIds.Remove(deviceId))
                    {
                        snapshot.UpdatedAtUtc = now;
                        changed = true;
                    }
                }

                if (changed)
                {
                    (updatedState, updatedVersion) = UpdateCachedStateAndVersionLocked();
                }
            }

            if (updatedState is not null)
            {
                await BroadcastStateIfCurrentAsync(updatedState, updatedVersion).ConfigureAwait(false);
            }
        }

        /// <summary>
        /// Limpa snapshots vencidos pelo timeout de segurança (ex.: celular saiu do Wi-Fi durante a ligação),
        /// desmutando saídas que o Command mutou para nunca deixar o PC sem som.
        /// </summary>
        public Task<int> ExpireStaleCallsAsync()
        {
            if (Volatile.Read(ref _activeSnapshotCount) == 0)
            {
                return Task.FromResult(0);
            }

            return ExpireStaleSnapshotsAsync(_clock());
        }

        private async Task SweepExpiredSafeAsync()
        {
            try
            {
                await ExpireStaleCallsAsync().ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Timer de limpeza em segundo plano nunca pode derrubar o processo
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "CallAudio: erro ao varrer snapshots expirados.");
            }
#pragma warning restore CA1031
        }

        private async Task<int> ExpireStaleSnapshotsAsync(DateTimeOffset now)
        {
            if (Volatile.Read(ref _activeSnapshotCount) == 0)
            {
                return 0;
            }

            List<DeviceCallSnapshot>? expiredSnapshots = null;
            RestorePlan restorePlan = default;
            CallAudioPolicyStateDto? updatedState = null;
            long updatedVersion = 0;

            lock (_stateLock)
            {
                var expiredKeys = _snapshots
                    .Where(kv => now >= kv.Value.ExpiresAtUtc)
                    .Select(kv => kv.Key)
                    .ToList();

                if (expiredKeys.Count == 0) return 0;

                expiredSnapshots = new List<DeviceCallSnapshot>(expiredKeys.Count);
                var nonPendingExpired = new List<DeviceCallSnapshot>(expiredKeys.Count);
                foreach (var key in expiredKeys)
                {
                    var snapshot = _snapshots[key];
                    _snapshots.Remove(key);
                    if (snapshot.IsPending)
                    {
                        snapshot.CancellationMode = PendingCancellationMode.Expire;
                    }
                    else
                    {
                        nonPendingExpired.Add(snapshot);
                    }
                    expiredSnapshots.Add(snapshot);
                }

                Volatile.Write(ref _activeSnapshotCount, _snapshots.Count);
                if (nonPendingExpired.Count > 0)
                {
                    restorePlan = ComputeAndTransferRestorePlanLocked(nonPendingExpired, includeMedia: false, out _);
                }
                (updatedState, updatedVersion) = UpdateCachedStateAndVersionLocked();
            }

            foreach (var snapshot in expiredSnapshots)
            {
                _logger.LogInformation(
                    "CallAudio: snapshot de {Source} expirou por timeout de segurança; restaurando saídas mutadas.",
                    snapshot.SourceDeviceId);
            }

            if (restorePlan.HasWork)
            {
                await ExecuteRestorePlanWithGateAsync(restorePlan).ConfigureAwait(false);
            }

            if (updatedState is not null)
            {
                await BroadcastStateIfCurrentAsync(updatedState, updatedVersion).ConfigureAwait(false);
            }

            return expiredSnapshots.Count;
        }

        private List<DeviceCallSnapshot> TakeSnapshotsLocked(string? sourceId)
        {
            var removed = new List<DeviceCallSnapshot>();
            if (!string.IsNullOrWhiteSpace(sourceId))
            {
                var key = sourceId.Trim();
                if (_snapshots.TryGetValue(key, out var snap))
                {
                    _snapshots.Remove(key);
                    removed.Add(snap);
                }
                return removed;
            }

            removed.AddRange(_snapshots.Values);
            _snapshots.Clear();
            return removed;
        }

        private bool IsSnapshotCanceledLocked(DeviceCallSnapshot snapshot, string normalizedSource) =>
            snapshot.CancellationMode != PendingCancellationMode.None ||
            !_snapshots.TryGetValue(normalizedSource, out var current) ||
            !ReferenceEquals(current, snapshot);

        private RestorePlan ComputeCancelRestorePlanLocked(
            DeviceCallSnapshot snapshot,
            PendingCancellationMode cancelMode,
            out CallAudioPolicyStateDto? transferState,
            out long transferVersion)
        {
            transferState = null;
            transferVersion = 0;

            if (cancelMode != PendingCancellationMode.Restore && cancelMode != PendingCancellationMode.Expire)
            {
                return default;
            }

            var plan = ComputeAndTransferRestorePlanLocked(
                new[] { snapshot },
                includeMedia: cancelMode == PendingCancellationMode.Restore,
                out var transferred);

            if (transferred)
            {
                (transferState, transferVersion) = UpdateCachedStateAndVersionLocked();
            }

            return plan;
        }

        private RestorePlan ComputeAndTransferRestorePlanLocked(
            IEnumerable<DeviceCallSnapshot> detachedSnapshots,
            bool includeMedia,
            out bool transferred)
        {
            var snapshotsList = detachedSnapshots as IList<DeviceCallSnapshot> ?? detachedSnapshots.ToList();
            var candidateOutputs = snapshotsList
                .SelectMany(s => s.MutedOutputDeviceIds)
                .Distinct(StringComparer.Ordinal)
                .ToList();
            var candidateMedia = includeMedia
                ? snapshotsList
                    .SelectMany(s => s.PausedMediaSessionIds)
                    .Distinct(StringComparer.Ordinal)
                    .ToList()
                : new List<string>();

            return FilterAndTransferRestorePlanLocked(
                new RestorePlan(candidateOutputs, candidateMedia),
                out transferred);
        }

        private RestorePlan FilterAndTransferRestorePlanLocked(RestorePlan plan, out bool transferred)
        {
            transferred = false;

            var heldOutputs = new HashSet<string>(
                _snapshots.Values.SelectMany(s => s.MutedOutputDeviceIds),
                StringComparer.Ordinal);
            var outputsToUnmute = new List<string>();

            if (plan.OutputsToUnmute is { Count: > 0 })
            {
                foreach (var deviceId in plan.OutputsToUnmute)
                {
                    if (heldOutputs.Contains(deviceId)) continue;

                    var claimedByActiveCall = false;
                    foreach (var remaining in _snapshots.Values)
                    {
                        if (!remaining.MuteSystemAudioRequested ||
                            remaining.ManuallyOverriddenOutputDeviceIds.Contains(deviceId))
                        {
                            continue;
                        }

                        if (!remaining.MutedOutputDeviceIds.Contains(deviceId, StringComparer.Ordinal))
                        {
                            remaining.MutedOutputDeviceIds.Add(deviceId);
                            transferred = true;
                        }
                        claimedByActiveCall = true;
                    }

                    if (!claimedByActiveCall)
                    {
                        outputsToUnmute.Add(deviceId);
                    }
                }
            }

            var heldMedia = new HashSet<string>(
                _snapshots.Values.SelectMany(s => s.PausedMediaSessionIds),
                StringComparer.Ordinal);
            var mediaToResume = new List<string>();

            if (plan.MediaSessionsToResume is { Count: > 0 })
            {
                foreach (var sessionId in plan.MediaSessionsToResume)
                {
                    if (heldMedia.Contains(sessionId)) continue;

                    var claimedByActiveCall = false;
                    foreach (var remaining in _snapshots.Values)
                    {
                        if (!remaining.PauseMediaRequested ||
                            remaining.ManuallyOverriddenMediaSessionIds.Contains(sessionId))
                        {
                            continue;
                        }

                        if (!remaining.PausedMediaSessionIds.Contains(sessionId, StringComparer.Ordinal))
                        {
                            remaining.PausedMediaSessionIds.Add(sessionId);
                            transferred = true;
                        }
                        claimedByActiveCall = true;
                    }

                    if (!claimedByActiveCall)
                    {
                        mediaToResume.Add(sessionId);
                    }
                }
            }

            return new RestorePlan(outputsToUnmute, mediaToResume);
        }

        private async Task ExecuteRestorePlanWithGateAsync(RestorePlan plan)
        {
            if (!plan.HasWork) return;

            RestoreExecutionResult result = default;
            CallAudioPolicyStateDto? transferState = null;
            long transferVersion = 0;

            await _audioIoGate.WaitAsync().ConfigureAwait(false);
            try
            {
                RestorePlan effectivePlan;
                lock (_stateLock)
                {
                    // Reavalia sob _audioIoGate + _stateLock para garantir que nenhuma nova ligação
                    // iniciada entre a remoção do snapshot e a aquisição do gate tenha o som restaurado.
                    effectivePlan = FilterAndTransferRestorePlanLocked(plan, out var transferred);
                    if (transferred)
                    {
                        (transferState, transferVersion) = UpdateCachedStateAndVersionLocked();
                    }
                }

                if (effectivePlan.HasWork)
                {
                    result = await ExecuteRestoreIoUnderGateAsync(effectivePlan).ConfigureAwait(false);
                }
            }
            finally
            {
                _audioIoGate.Release();
            }

            await BroadcastRestoreResultAsync(result).ConfigureAwait(false);
            if (transferState is not null)
            {
                await BroadcastStateIfCurrentAsync(transferState, transferVersion).ConfigureAwait(false);
            }
        }

        private async Task<RestoreExecutionResult> ExecuteRestoreIoUnderGateAsync(RestorePlan plan)
        {
            var unmutedOutputs = new List<(string DeviceId, DeviceAudioState State)>();
            if (plan.OutputsToUnmute is { Count: > 0 })
            {
                var currentOutputs = _outputAdapter.GetActiveOutputs()
                    .ToDictionary(o => o.Id, o => o.Mute, StringComparer.Ordinal);

                foreach (var deviceId in plan.OutputsToUnmute)
                {
                    // Se a saída já não existe ou já foi desmutada manualmente, pula.
                    if (currentOutputs.TryGetValue(deviceId, out var isCurrentlyMuted) && !isCurrentlyMuted)
                    {
                        continue;
                    }

                    var changed = _outputAdapter.SetOutputMute(deviceId, mute: false);
                    if (changed != null)
                    {
                        unmutedOutputs.Add((deviceId, changed));
                    }
                }
            }

            IReadOnlyList<string> resumedMedia = Array.Empty<string>();
            if (plan.MediaSessionsToResume is { Count: > 0 })
            {
                resumedMedia = await _mediaAdapter.ResumeSessionsAsync(plan.MediaSessionsToResume).ConfigureAwait(false);
            }

            return new RestoreExecutionResult(unmutedOutputs, resumedMedia);
        }

        private async Task BroadcastRestoreResultAsync(RestoreExecutionResult result)
        {
            if (result.UnmutedOutputs is { Count: > 0 })
            {
                foreach (var (deviceId, changed) in result.UnmutedOutputs)
                {
                    await _broadcaster.BroadcastOutputChangedAsync(deviceId, changed).ConfigureAwait(false);
                }
            }

            if (result.ResumedMediaSessions is { Count: > 0 })
            {
                await _broadcaster.BroadcastMediaChangedAsync(result.ResumedMediaSessions, playing: true).ConfigureAwait(false);
            }
        }

        private Task BroadcastStateIfCurrentAsync(CallAudioPolicyStateDto state, long version)
        {
            if (Volatile.Read(ref _stateVersion) != version)
            {
                return Task.CompletedTask;
            }

            return _broadcaster.BroadcastCallAudioStateAsync(state);
        }

        private (CallAudioPolicyStateDto State, long Version) UpdateCachedStateAndVersionLocked()
        {
            var dto = UpdateCachedStateLocked();
            var version = Interlocked.Increment(ref _stateVersion);
            return (dto, version);
        }

        private CallAudioPolicyStateDto UpdateCachedStateLocked()
        {
            CallAudioPolicyStateDto dto;
            if (_snapshots.Count == 0)
            {
                dto = CallAudioPolicyStateDto.Inactive;
            }
            else
            {
                var ordered = _snapshots.Values.OrderBy(s => s.StartedAtUtc).ToList();
                var primary = ordered[^1];
                var pausedSessions = ordered
                    .SelectMany(s => s.PausedMediaSessionIds)
                    .Distinct(StringComparer.Ordinal)
                    .ToList();
                var mutedOutputs = ordered
                    .SelectMany(s => s.MutedOutputDeviceIds)
                    .Distinct(StringComparer.Ordinal)
                    .ToList();

                dto = new CallAudioPolicyStateDto(
                    Active: true,
                    CallState: primary.CallState,
                    SourceDeviceId: primary.SourceDeviceId,
                    PausedMediaSessionIds: pausedSessions,
                    MutedOutputDeviceIds: mutedOutputs,
                    PausedMediaCount: pausedSessions.Count,
                    MutedOutputCount: mutedOutputs.Count,
                    StartedAtUtc: ordered[0].StartedAtUtc,
                    UpdatedAtUtc: ordered.Max(s => s.UpdatedAtUtc),
                    ExpiresAtUtc: ordered.Max(s => s.ExpiresAtUtc));
            }

            Volatile.Write(ref _cachedState, dto);
            return dto;
        }
    }
}
