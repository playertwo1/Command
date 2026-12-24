using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;
using Windows.Media.Control;
using Windows.Storage.Streams;

namespace Command.Services
{
    internal sealed record SessionReadResult(
        MediaSessionInfo Info,
        byte[]? RawThumbnailBytes,
        MediaThumbnailKey? ThumbnailKey);

    internal sealed class GsmtcSessionReader
    {
        private readonly ILogger _logger;
        private readonly MediaThumbnailCache _thumbnailCache;

        public GsmtcSessionReader(ILogger logger, MediaThumbnailCache thumbnailCache)
        {
            _logger = logger;
            _thumbnailCache = thumbnailCache;
        }

        /// <summary>Escolha da sessão alvo: ver <see cref="MediaSessionSelector"/>. Nunca chuta —
        /// id que sumiu ou sessões indistinguíveis viram erro, não "a que está tocando".</summary>
        public static MediaSelection ResolveSession(
            GlobalSystemMediaTransportControlsSessionManager manager, string? sessionId)
        {
            var sessions = manager.GetSessions().Select(s => (IMediaSession)new GsmtcMediaSession(s)).ToList();
            var currentRaw = manager.GetCurrentSession();
            var current = currentRaw == null ? null : new GsmtcMediaSession(currentRaw);
            return MediaSessionSelector.Select(sessions, current, sessionId);
        }

        public static void ResolveDuplicatesInPlace(List<SessionReadResult> result)
        {
            // Mesmo id em várias sessões (abas): se exatamente uma toca, só ela é listada,
            // sem Ambiguous (é a que o comando vai controlar); senão todas ficam Ambiguous.
            foreach (var dup in result.GroupBy(i => i.Info.Id).Where(g => g.Count() > 1).ToList())
            {
                var playing = dup.Where(i => string.Equals(i.Info.PlaybackStatus, "Playing", StringComparison.OrdinalIgnoreCase)).ToList();
                if (playing.Count == 1)
                {
                    playing[0].Info.ResolvedByPlaying = true;
                    foreach (var i in dup.Where(i => !ReferenceEquals(i, playing[0])).ToList()) result.Remove(i);
                }
                else
                {
                    foreach (var i in dup) i.Info.Ambiguous = true;
                }
            }
        }

        public static void ApplySingleSessionMatchFlags(
            SessionReadResult? info,
            IReadOnlyList<GlobalSystemMediaTransportControlsSession> matches)
        {
            // Só leitura: mostra o estado, mas avisa que o id não identifica uma aba só.
            if (info != null && matches.Count > 1)
            {
                if (matches.Count(GsmtcMediaSession.CheckIsPlaying) == 1) info.Info.ResolvedByPlaying = true;
                else info.Info.Ambiguous = true;
            }
        }

        public void FinalizeThumbnailOutsideGate(SessionReadResult read)
        {
            if (read.RawThumbnailBytes == null || read.RawThumbnailBytes.Length == 0 || read.ThumbnailKey == null)
            {
                return;
            }

            var encoded = MediaThumbnailCache.ResizeAndEncodeDataUri(read.RawThumbnailBytes);
            _thumbnailCache.Set(read.ThumbnailKey.Value, encoded);
            read.Info.ThumbnailBase64 = encoded;
        }

        public async Task<SessionReadResult?> GetSessionInfoRawAsync(
            GlobalSystemMediaTransportControlsSession session, bool includeThumbnail)
        {
            try
            {
                var sw = Stopwatch.StartNew();
                var mediaProperties = await session.TryGetMediaPropertiesAsync();
                _logger.LogDebug("[diag]   TryGetMediaPropertiesAsync {Ms}ms", sw.ElapsedMilliseconds);

                sw.Restart();
                var playbackInfo = session.GetPlaybackInfo();
                var timelineProperties = session.GetTimelineProperties();
                _logger.LogDebug("[diag]   GetPlaybackInfo+Timeline {Ms}ms", sw.ElapsedMilliseconds);

                var sessionId = session.SourceAppUserModelId;
                var hasThumbnail = mediaProperties.Thumbnail != null;
                string? thumbnailBase64 = null;
                byte[]? rawThumbnailBytes = null;
                MediaThumbnailKey? thumbnailKey = null;

                if (includeThumbnail && hasThumbnail)
                {
                    var key = MediaThumbnailKey.Create(
                        sessionId,
                        mediaProperties.Title,
                        mediaProperties.Artist,
                        mediaProperties.AlbumTitle);
                    thumbnailKey = key;

                    if (_thumbnailCache.TryGet(key, out var cachedThumbnail))
                    {
                        thumbnailBase64 = cachedThumbnail;
                        _logger.LogDebug("[diag]   thumb cache hit para '{Id}'", sessionId);
                    }
                    else
                    {
                        var streamRef = mediaProperties.Thumbnail!;
                        sw.Restart();
                        using var stream = await streamRef.OpenReadAsync();
                        _logger.LogDebug("[diag]   thumb OpenReadAsync {Ms}ms", sw.ElapsedMilliseconds);

                        sw.Restart();
                        using var reader = new DataReader(stream.GetInputStreamAt(0));
                        var bytes = new byte[stream.Size];
                        await reader.LoadAsync((uint)stream.Size);
                        reader.ReadBytes(bytes);
                        rawThumbnailBytes = bytes;
                        _logger.LogDebug("[diag]   thumb LoadAsync+Read {Bytes}B em {Ms}ms", bytes.Length, sw.ElapsedMilliseconds);
                    }
                }

                var info = new MediaSessionInfo
                {
                    Id = sessionId,
                    Title = mediaProperties.Title,
                    Artist = mediaProperties.Artist,
                    AlbumTitle = mediaProperties.AlbumTitle,
                    ThumbnailBase64 = thumbnailBase64,
                    HasThumbnail = hasThumbnail,
                    PlaybackStatus = playbackInfo.PlaybackStatus.ToString(),
                    CanPlayPause = playbackInfo.Controls.IsPlayPauseToggleEnabled,
                    CanGoNext = playbackInfo.Controls.IsNextEnabled,
                    CanGoPrevious = playbackInfo.Controls.IsPreviousEnabled,
                    CanSeek = playbackInfo.Controls.IsPlaybackPositionEnabled,
                    CanShuffle = playbackInfo.Controls.IsShuffleEnabled,
                    IsShuffleActive = playbackInfo.IsShuffleActive,
                    CanRepeat = playbackInfo.Controls.IsRepeatEnabled,
                    RepeatMode = playbackInfo.AutoRepeatMode?.ToString(),
                    Position = timelineProperties.Position.TotalSeconds,
                    Duration = timelineProperties.EndTime.TotalSeconds,
                    PositionUpdatedAtUtc = timelineProperties.LastUpdatedTime != default
                        ? timelineProperties.LastUpdatedTime.UtcDateTime
                        : null
                };
                return new SessionReadResult(info, rawThumbnailBytes, thumbnailKey);
            }
            catch (COMException ex) when (ex.HResult == GsmtcMediaSession.RPC_E_WRONG_THREAD)
            {
                // Proxy do manager preso a outra thread: pular a sessão e seguir repetia o erro a
                // cada consulta para sempre (o log mostrou um por minuto durante 40 minutos).
                // Subir faz o RunAsync descartar o manager e criar outro na próxima chamada.
                throw;
            }
#pragma warning disable CA1031 // WinRT session read fault isolation returns null for broken session
            catch (Exception ex)
            {
                _logger.LogError(ex, "Mídia: falha lendo a sessão '{Id}' (thread {Thread}, {Apt})",
                    GsmtcMediaSession.SafeId(session), Environment.CurrentManagedThreadId, Thread.CurrentThread.GetApartmentState());
                return null;
            }
#pragma warning restore CA1031
        }
    }
}
