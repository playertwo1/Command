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
            foreach (var sid in sessionIds)
            {
                try
                {
                    await _hubContext.Clients.All
                        .SendAsync("ReceiveMediaState", new
                        {
                            sessionId = sid,
                            command,
                            playing
                        })
                        .ConfigureAwait(false);
                }
#pragma warning disable CA1031 // Broadcast SignalR best-effort
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "CallAudio: falha ao transmitir ReceiveMediaState para {SessionId}.", sid);
                }
#pragma warning restore CA1031
            }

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

        private sealed class DeviceCallSnapshot
        {
            public string SourceDeviceId { get; init; } = string.Empty;
            public string CallState { get; set; } = CallAudioStates.Ringing;
            public bool AutoResume { get; set; } = true;
            public List<string> PausedMediaSessionIds { get; } = new();
            public List<string> MutedOutputDeviceIds { get; } = new();
            public DateTimeOffset StartedAtUtc { get; init; }
            public DateTimeOffset UpdatedAtUtc { get; set; }
            public DateTimeOffset ExpiresAtUtc { get; set; }
        }

        private readonly ICallAudioMediaAdapter _mediaAdapter;
        private readonly ICallAudioOutputAdapter _outputAdapter;
        private readonly ICallAudioBroadcaster _broadcaster;
        private readonly ILogger<CallAudioPolicyService> _logger;
        private readonly Func<DateTimeOffset> _clock;
        private readonly TimeSpan _safetyTimeout;
        private readonly SemaphoreSlim _gate = new(1, 1);
        private readonly Dictionary<string, DeviceCallSnapshot> _snapshots = new(StringComparer.Ordinal);
        private readonly object _stateReadSync = new();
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
            _gate.Dispose();
        }

        public CallAudioPolicyStateDto GetState()
        {
            lock (_stateReadSync)
            {
                return _cachedState;
            }
        }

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

            await _gate.WaitAsync().ConfigureAwait(false);
            try
            {
                var now = _clock();
                await ExpireStaleSnapshotsLockedAsync(now).ConfigureAwait(false);

                if (normalizedState == CallAudioStates.Idle)
                {
                    if (!_snapshots.TryGetValue(normalizedSource, out var existing))
                    {
                        var current = UpdateCachedStateLocked();
                        return new CallStateEventResult(true, "ignored", current, "No active call snapshot for device.");
                    }

                    _snapshots.Remove(normalizedSource);
                    var shouldResume = existing.AutoResume && request.AutoResume;
                    if (shouldResume)
                    {
                        await RestoreSnapshotLockedAsync(existing).ConfigureAwait(false);
                    }

                    var stateAfterIdle = UpdateCachedStateLocked();
                    await _broadcaster.BroadcastCallAudioStateAsync(stateAfterIdle).ConfigureAwait(false);
                    return new CallStateEventResult(
                        true,
                        shouldResume ? "resumed" : "dismissed",
                        stateAfterIdle);
                }

                // Se este dispositivo já possui snapshot ativo (ex.: ringing -> offhook ou chamada em espera),
                // preserva o snapshot original sem sobrescrever as sessões/saídas capturadas antes da ligação.
                if (_snapshots.TryGetValue(normalizedSource, out var activeSnapshot))
                {
                    activeSnapshot.CallState = normalizedState;
                    activeSnapshot.AutoResume = request.AutoResume;
                    activeSnapshot.UpdatedAtUtc = now;
                    activeSnapshot.ExpiresAtUtc = now.Add(_safetyTimeout);

                    var updated = UpdateCachedStateLocked();
                    await _broadcaster.BroadcastCallAudioStateAsync(updated).ConfigureAwait(false);
                    return new CallStateEventResult(true, "already_active", updated);
                }

                // Avalia o gatilho configurado: se configurado para "answered", ignora "ringing".
                var shouldTrigger = normalizedState == CallAudioStates.Offhook ||
                    (normalizedState == CallAudioStates.Ringing && trigger == CallAudioTriggers.Ringing);

                if (!shouldTrigger)
                {
                    var current = UpdateCachedStateLocked();
                    return new CallStateEventResult(true, "ignored", current, "Trigger policy waits for answered state.");
                }

                if (!request.PauseMedia && !request.MuteSystemAudio)
                {
                    var current = UpdateCachedStateLocked();
                    return new CallStateEventResult(true, "ignored", current, "Neither pauseMedia nor muteSystemAudio is enabled.");
                }

                var snapshot = new DeviceCallSnapshot
                {
                    SourceDeviceId = normalizedSource,
                    CallState = normalizedState,
                    AutoResume = request.AutoResume,
                    StartedAtUtc = now,
                    UpdatedAtUtc = now,
                    ExpiresAtUtc = now.Add(_safetyTimeout),
                };

                if (request.PauseMedia)
                {
                    var pausedSessions = await _mediaAdapter.PauseAllPlayingSessionsAsync().ConfigureAwait(false);
                    if (pausedSessions.Count > 0)
                    {
                        snapshot.PausedMediaSessionIds.AddRange(pausedSessions);
                        await _broadcaster.BroadcastMediaChangedAsync(pausedSessions, playing: false).ConfigureAwait(false);
                    }
                }

                if (request.MuteSystemAudio)
                {
                    var outputs = _outputAdapter.GetActiveOutputs();
                    foreach (var output in outputs)
                    {
                        if (output.Mute) continue; // Já estava mutado antes da ligação: não registra nem altera.

                        var changed = _outputAdapter.SetOutputMute(output.Id, mute: true);
                        if (changed != null && changed.Mute)
                        {
                            snapshot.MutedOutputDeviceIds.Add(output.Id);
                            await _broadcaster.BroadcastOutputChangedAsync(output.Id, changed).ConfigureAwait(false);
                        }
                    }
                }

                _snapshots[normalizedSource] = snapshot;
                var newState = UpdateCachedStateLocked();
                await _broadcaster.BroadcastCallAudioStateAsync(newState).ConfigureAwait(false);

                _logger.LogInformation(
                    "CallAudio: ligação {CallState} de {Source} — {MediaCount} sessão(ões) pausada(s), {OutputCount} saída(s) mutada(s).",
                    normalizedState,
                    normalizedSource,
                    snapshot.PausedMediaSessionIds.Count,
                    snapshot.MutedOutputDeviceIds.Count);

                return new CallStateEventResult(true, "paused", newState);
            }
            finally
            {
                _gate.Release();
            }
        }

        public async Task<CallStateEventResult> ResumeNowAsync(string? sourceId = null)
        {
            await _gate.WaitAsync().ConfigureAwait(false);
            try
            {
                var targets = TakeSnapshotsLocked(sourceId);
                if (targets.Count == 0)
                {
                    var current = UpdateCachedStateLocked();
                    return new CallStateEventResult(true, "ignored", current, "No active call audio policy to resume.");
                }

                foreach (var snapshot in targets)
                {
                    await RestoreSnapshotLockedAsync(snapshot).ConfigureAwait(false);
                }

                var stateAfter = UpdateCachedStateLocked();
                await _broadcaster.BroadcastCallAudioStateAsync(stateAfter).ConfigureAwait(false);
                return new CallStateEventResult(true, "resumed", stateAfter);
            }
            finally
            {
                _gate.Release();
            }
        }

        public async Task<CallStateEventResult> DismissAsync(string? sourceId = null)
        {
            await _gate.WaitAsync().ConfigureAwait(false);
            try
            {
                var targets = TakeSnapshotsLocked(sourceId);
                if (targets.Count == 0)
                {
                    var current = UpdateCachedStateLocked();
                    return new CallStateEventResult(true, "ignored", current, "No active call audio policy to dismiss.");
                }

                var stateAfter = UpdateCachedStateLocked();
                await _broadcaster.BroadcastCallAudioStateAsync(stateAfter).ConfigureAwait(false);
                return new CallStateEventResult(true, "dismissed", stateAfter);
            }
            finally
            {
                _gate.Release();
            }
        }

        public async Task NotifyManualMediaCommandAsync(string sessionId, string command)
        {
            if (string.IsNullOrWhiteSpace(sessionId)) return;
            var normalized = MediaCommands.Normalize(command);
            if (normalized != MediaCommands.Play && normalized != MediaCommands.Toggle)
            {
                return;
            }

            await _gate.WaitAsync().ConfigureAwait(false);
            try
            {
                var changed = false;
                foreach (var snapshot in _snapshots.Values)
                {
                    if (snapshot.PausedMediaSessionIds.Remove(sessionId))
                    {
                        snapshot.UpdatedAtUtc = _clock();
                        changed = true;
                    }
                }

                if (changed)
                {
                    var state = UpdateCachedStateLocked();
                    await _broadcaster.BroadcastCallAudioStateAsync(state).ConfigureAwait(false);
                }
            }
            finally
            {
                _gate.Release();
            }
        }

        public async Task NotifyManualOutputChangeAsync(string deviceId, bool? mute)
        {
            if (string.IsNullOrWhiteSpace(deviceId) || mute != false) return;

            await _gate.WaitAsync().ConfigureAwait(false);
            try
            {
                var changed = false;
                foreach (var snapshot in _snapshots.Values)
                {
                    if (snapshot.MutedOutputDeviceIds.Remove(deviceId))
                    {
                        snapshot.UpdatedAtUtc = _clock();
                        changed = true;
                    }
                }

                if (changed)
                {
                    var state = UpdateCachedStateLocked();
                    await _broadcaster.BroadcastCallAudioStateAsync(state).ConfigureAwait(false);
                }
            }
            finally
            {
                _gate.Release();
            }
        }

        /// <summary>
        /// Limpa snapshots vencidos pelo timeout de segurança (ex.: celular saiu do Wi-Fi durante a ligação),
        /// desmutando saídas que o Command mutou para nunca deixar o PC sem som.
        /// </summary>
        public async Task<int> ExpireStaleCallsAsync()
        {
            await _gate.WaitAsync().ConfigureAwait(false);
            try
            {
                return await ExpireStaleSnapshotsLockedAsync(_clock()).ConfigureAwait(false);
            }
            finally
            {
                _gate.Release();
            }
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

        private async Task<int> ExpireStaleSnapshotsLockedAsync(DateTimeOffset now)
        {
            var expiredKeys = _snapshots
                .Where(kv => now >= kv.Value.ExpiresAtUtc)
                .Select(kv => kv.Key)
                .ToList();

            if (expiredKeys.Count == 0) return 0;

            foreach (var key in expiredKeys)
            {
                var snapshot = _snapshots[key];
                _snapshots.Remove(key);
                _logger.LogInformation(
                    "CallAudio: snapshot de {Source} expirou por timeout de segurança; restaurando saídas mutadas.",
                    snapshot.SourceDeviceId);
                await UnmuteSnapshotOutputsLockedAsync(snapshot).ConfigureAwait(false);
            }

            var updated = UpdateCachedStateLocked();
            await _broadcaster.BroadcastCallAudioStateAsync(updated).ConfigureAwait(false);
            return expiredKeys.Count;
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

        private async Task RestoreSnapshotLockedAsync(DeviceCallSnapshot snapshot)
        {
            await UnmuteSnapshotOutputsLockedAsync(snapshot).ConfigureAwait(false);

            if (snapshot.PausedMediaSessionIds.Count > 0)
            {
                // Só retoma sessões que não continuam pausadas por outro dispositivo em ligação ativa.
                var heldByOthers = new HashSet<string>(
                    _snapshots.Values.SelectMany(s => s.PausedMediaSessionIds),
                    StringComparer.Ordinal);
                var toResume = snapshot.PausedMediaSessionIds
                    .Where(id => !heldByOthers.Contains(id))
                    .Distinct(StringComparer.Ordinal)
                    .ToList();

                if (toResume.Count > 0)
                {
                    var resumed = await _mediaAdapter.ResumeSessionsAsync(toResume).ConfigureAwait(false);
                    if (resumed.Count > 0)
                    {
                        await _broadcaster.BroadcastMediaChangedAsync(resumed, playing: true).ConfigureAwait(false);
                    }
                }
            }
        }

        private async Task UnmuteSnapshotOutputsLockedAsync(DeviceCallSnapshot snapshot)
        {
            if (snapshot.MutedOutputDeviceIds.Count == 0) return;

            var heldByOthers = new HashSet<string>(
                _snapshots.Values.SelectMany(s => s.MutedOutputDeviceIds),
                StringComparer.Ordinal);

            var currentOutputs = _outputAdapter.GetActiveOutputs()
                .ToDictionary(o => o.Id, o => o.Mute, StringComparer.Ordinal);

            foreach (var deviceId in snapshot.MutedOutputDeviceIds.Distinct(StringComparer.Ordinal))
            {
                if (heldByOthers.Contains(deviceId)) continue;

                // Se a saída já não existe ou já foi desmutada manualmente, pula.
                if (currentOutputs.TryGetValue(deviceId, out var isCurrentlyMuted) && !isCurrentlyMuted)
                {
                    continue;
                }

                var changed = _outputAdapter.SetOutputMute(deviceId, mute: false);
                if (changed != null)
                {
                    await _broadcaster.BroadcastOutputChangedAsync(deviceId, changed).ConfigureAwait(false);
                }
            }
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

            lock (_stateReadSync)
            {
                _cachedState = dto;
            }
            return dto;
        }
    }
}
