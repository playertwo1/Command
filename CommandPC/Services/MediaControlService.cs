using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;
using Windows.Media.Control;

namespace Command.Services
{
    /// <summary>
    /// Fachada de acesso ao WinRT de mídia (GlobalSystemMediaTransportControls).
    /// Serialização/disjuntor vivem em <see cref="MediaSessionGate"/>, leitura e cache de capas
    /// em <see cref="GsmtcSessionReader"/> e <see cref="MediaThumbnailCache"/>.
    /// </summary>
    public class MediaControlService
    {
        private readonly ILogger<MediaControlService> _logger;
        private readonly MediaSessionGate _gate;
        private readonly MediaThumbnailCache _thumbnailCache = new();
        private readonly GsmtcSessionReader _reader;

        internal MediaThumbnailCache ThumbnailCache => _thumbnailCache;

        public MediaControlService(ILogger<MediaControlService> logger)
        {
            _logger = logger;
            _gate = new MediaSessionGate(logger);
            _reader = new GsmtcSessionReader(logger, _thumbnailCache);
        }

        /// <param name="includeThumbnails">Ler a capa custa uma abertura de stream por sessão
        /// e é o que mais engorda a operação. Quem só quer id/estado passa false.</param>
        public async Task<List<MediaSessionInfo>> GetAllSessionsAsync(bool includeThumbnails = true)
        {
            var pending = await _gate.RunAsync(async manager =>
            {
                var sw = Stopwatch.StartNew();
                var sessions = manager.GetSessions();
                _logger.LogDebug("[diag] GetSessions() -> {N} sessoes em {Ms}ms", sessions.Count, sw.ElapsedMilliseconds);

                var result = new List<SessionReadResult>();
                var activeSessionIds = new HashSet<string>(StringComparer.Ordinal);
                foreach (var session in sessions)
                {
                    var swS = Stopwatch.StartNew();
                    var read = await _reader.GetSessionInfoRawAsync(session, includeThumbnails).ConfigureAwait(false);
                    _logger.LogDebug("[diag] sessao '{Id}' total {Ms}ms", session.SourceAppUserModelId, swS.ElapsedMilliseconds);
                    if (read != null)
                    {
                        result.Add(read);
                        if (!string.IsNullOrEmpty(read.Info.Id))
                            activeSessionIds.Add(read.Info.Id);
                    }
                }

                _thumbnailCache.EvictClosedSessions(activeSessionIds);
                GsmtcSessionReader.ResolveDuplicatesInPlace(result);
                return result;
            },
            new List<SessionReadResult>(),
            nameof(GetAllSessionsAsync),
            MediaGateOrigin.Interactive,
            includeThumbnails ? TimeSpan.FromSeconds(8) : TimeSpan.FromSeconds(4)).ConfigureAwait(false);

            // Resize and Base64-encode any newly read thumbnails outside _gate to avoid blocking WinRT commands.
            var infos = new List<MediaSessionInfo>(pending.Count);
            foreach (var item in pending)
            {
                _reader.FinalizeThumbnailOutsideGate(item);
                infos.Add(item.Info);
            }
            return infos;
        }

        public async Task<MediaSessionInfo?> GetSessionByIdAsync(string sessionId, bool includeThumbnails = true)
        {
            var read = await _gate.RunAsync<SessionReadResult?>(async manager =>
            {
                var matches = manager.GetSessions()
                    .Where(x => x.SourceAppUserModelId == sessionId)
                    .ToList();
                var session = matches.FirstOrDefault(GsmtcMediaSession.CheckIsPlaying) ?? matches.FirstOrDefault();
                if (session == null) return null;
                var info = await _reader.GetSessionInfoRawAsync(session, includeThumbnails).ConfigureAwait(false);
                GsmtcSessionReader.ApplySingleSessionMatchFlags(info, matches);
                return info;
            },
            null,
            nameof(GetSessionByIdAsync),
            MediaGateOrigin.Interactive).ConfigureAwait(false);

            if (read == null) return null;
            _reader.FinalizeThumbnailOutsideGate(read);
            return read.Info;
        }

        /// <summary>
        /// O que está tocando agora (a sessão que as teclas de mídia controlariam), para o botão
        /// "tocando agora". Sem capa por padrão: quem chama pede a capa só quando a faixa muda.
        /// </summary>
        public async Task<MediaSessionInfo?> GetNowPlayingAsync(bool includeThumbnail)
        {
            var read = await _gate.RunAsync<SessionReadResult?>(async manager =>
            {
                var selection = GsmtcSessionReader.ResolveSession(manager, null);
                return selection.Session is GsmtcMediaSession g
                    ? await _reader.GetSessionInfoRawAsync(g.Raw, includeThumbnail).ConfigureAwait(false)
                    : null;
            },
            null,
            nameof(GetNowPlayingAsync),
            includeThumbnail ? MediaGateOrigin.Interactive : MediaGateOrigin.Background,
            includeThumbnail ? TimeSpan.FromSeconds(6) : TimeSpan.FromSeconds(3)).ConfigureAwait(false);

            if (read == null) return null;
            _reader.FinalizeThumbnailOutsideGate(read);
            return read.Info;
        }

        /// <summary>True se há mídia TOCANDO (sessão atual ou qualquer uma). Leve — sem thumbnail/props.</summary>
        public Task<bool> IsAnythingPlayingAsync() =>
            _gate.RunAsync(manager =>
            {
                var current = manager.GetCurrentSession();
                if (current != null && GsmtcMediaSession.CheckIsPlaying(current))
                    return Task.FromResult(true);

                foreach (var s in manager.GetSessions())
                {
                    if (GsmtcMediaSession.CheckIsPlaying(s)) return Task.FromResult(true);
                }
                return Task.FromResult(false);
            },
            false,
            nameof(IsAnythingPlayingAsync),
            MediaGateOrigin.Background,
            TimeSpan.FromSeconds(3));

        /// <summary>Manda um comando de transporte. sessionId vazio = "a sessão que está tocando".</summary>
        public Task<MediaCommandResult> SendCommandAsync(string? sessionId, string command)
        {
            var normalized = MediaCommands.Normalize(command);
            if (normalized == null)
            {
                _logger.LogWarning("Unknown command: {command}", command);
                return Task.FromResult(new MediaCommandResult { Success = false, Error = MediaErrors.UnknownCommand });
            }

            return _gate.RunAsync(
                manager => MediaCommandRunner.RunAsync(GsmtcSessionReader.ResolveSession(manager, sessionId), normalized, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendCommandAsync),
                MediaGateOrigin.Interactive);
        }

        /// <summary>Move a posição de reprodução da sessão pedida, serializado pelo portão.</summary>
        public Task<MediaCommandResult> SendSeekAsync(string? sessionId, double positionSeconds)
        {
            if (!double.IsFinite(positionSeconds) || positionSeconds < 0)
            {
                _logger.LogWarning("Invalid seek position: {positionSeconds}", positionSeconds);
                return Task.FromResult(new MediaCommandResult { Success = false, Error = MediaErrors.InvalidPosition });
            }

            return _gate.RunAsync(
                manager => MediaCommandRunner.SeekAsync(GsmtcSessionReader.ResolveSession(manager, sessionId), positionSeconds, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendSeekAsync),
                MediaGateOrigin.Interactive);
        }

        /// <summary>Altera o estado de reprodução aleatória (shuffle) da sessão.</summary>
        public Task<MediaCommandResult> SendShuffleAsync(string? sessionId, bool enabled) =>
            _gate.RunAsync(
                manager => MediaCommandRunner.SetShuffleAsync(GsmtcSessionReader.ResolveSession(manager, sessionId), enabled, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendShuffleAsync),
                MediaGateOrigin.Interactive);

        /// <summary>Altera o modo de repetição (None, List, Track) da sessão.</summary>
        public Task<MediaCommandResult> SendRepeatModeAsync(string? sessionId, string? mode)
        {
            if (MediaCommandRunner.NormalizeRepeatMode(mode) == null)
            {
                return Task.FromResult(new MediaCommandResult { Success = false, Error = MediaErrors.InvalidRepeatMode });
            }

            return _gate.RunAsync(
                manager => MediaCommandRunner.SetRepeatModeAsync(GsmtcSessionReader.ResolveSession(manager, sessionId), mode, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendRepeatModeAsync),
                MediaGateOrigin.Interactive);
        }

        /// <summary>Avança ou retrocede relativamente em segundos na sessão.</summary>
        public Task<MediaCommandResult> SendSkipRelativeAsync(string? sessionId, double deltaSeconds)
        {
            if (!double.IsFinite(deltaSeconds))
            {
                return Task.FromResult(new MediaCommandResult { Success = false, Error = MediaErrors.InvalidPosition });
            }

            return _gate.RunAsync(
                manager => MediaCommandRunner.SkipRelativeAsync(GsmtcSessionReader.ResolveSession(manager, sessionId), deltaSeconds, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendSkipRelativeAsync),
                MediaGateOrigin.Interactive);
        }

        /// <summary>Pausa todas as sessões GSMTC que estão tocando agora, dentro do portão serializado.</summary>
        public Task<List<string>> PauseAllPlayingSessionsAsync() =>
            _gate.RunAsync(async manager =>
            {
                var pausedIds = new List<string>();
                var seen = new HashSet<string>(StringComparer.Ordinal);
                foreach (var session in manager.GetSessions())
                {
                    if (!GsmtcMediaSession.CheckIsPlaying(session)) continue;

                    var id = GsmtcMediaSession.SafeId(session);
                    if (string.IsNullOrWhiteSpace(id) || id == "?") continue;

                    try
                    {
                        var ok = await session.TryPauseAsync().AsTask().ConfigureAwait(false);
                        if (ok && seen.Add(id))
                        {
                            pausedIds.Add(id);
                        }
                    }
                    catch (COMException ex) when (ex.HResult == GsmtcMediaSession.RPC_E_WRONG_THREAD)
                    {
                        throw;
                    }
#pragma warning disable CA1031 // Sessão WinRT pode fechar entre enumeração e TryPauseAsync
                    catch (Exception ex)
                    {
                        _logger.LogDebug(ex, "Mídia: falha ao pausar sessão '{Id}' durante ligação.", id);
                    }
#pragma warning restore CA1031
                }
                return pausedIds;
            },
            new List<string>(),
            nameof(PauseAllPlayingSessionsAsync),
            MediaGateOrigin.Interactive,
            TimeSpan.FromSeconds(4));

        /// <summary>Retoma apenas as sessões previamente pausadas pelo Command que ainda existem e continuam pausadas.</summary>
        public Task<List<string>> ResumeSessionsAsync(IReadOnlyCollection<string> sessionIds)
        {
            if (sessionIds == null || sessionIds.Count == 0)
            {
                return Task.FromResult(new List<string>());
            }

            var wanted = new HashSet<string>(
                sessionIds.Where(id => !string.IsNullOrWhiteSpace(id)),
                StringComparer.Ordinal);
            if (wanted.Count == 0)
            {
                return Task.FromResult(new List<string>());
            }

            return _gate.RunAsync(async manager =>
            {
                var resumedIds = new List<string>();
                var resumedSet = new HashSet<string>(StringComparer.Ordinal);

                foreach (var session in manager.GetSessions())
                {
                    var id = GsmtcMediaSession.SafeId(session);
                    if (!wanted.Contains(id) || resumedSet.Contains(id)) continue;

                    // Pula sessões que já voltaram a tocar manualmente durante a ligação.
                    if (GsmtcMediaSession.CheckIsPlaying(session)) continue;

                    try
                    {
                        var status = session.GetPlaybackInfo().PlaybackStatus;
                        if (status == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Closed)
                        {
                            continue;
                        }

                        var ok = await session.TryPlayAsync().AsTask().ConfigureAwait(false);
                        if (ok && resumedSet.Add(id))
                        {
                            resumedIds.Add(id);
                        }
                    }
                    catch (COMException ex) when (ex.HResult == GsmtcMediaSession.RPC_E_WRONG_THREAD)
                    {
                        throw;
                    }
#pragma warning disable CA1031 // Sessão WinRT pode fechar entre enumeração e TryPlayAsync
                    catch (Exception ex)
                    {
                        _logger.LogDebug(ex, "Mídia: falha ao retomar sessão '{Id}' após ligação.", id);
                    }
#pragma warning restore CA1031
                }

                return resumedIds;
            },
            new List<string>(),
            nameof(ResumeSessionsAsync),
            MediaGateOrigin.Interactive,
            TimeSpan.FromSeconds(4));
        }
    }
}
