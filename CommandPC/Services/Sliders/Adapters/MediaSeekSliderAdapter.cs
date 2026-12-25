using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Sliders.Adapters
{
    public sealed class MediaSeekSliderAdapter : ISliderTargetAdapter
    {
        private readonly MediaControlService _media;

        public MediaSeekSliderAdapter(MediaControlService media)
        {
            _media = media;
        }

        public string TargetId => "media_seek";
        public string Label => "Posição da mídia";
        public double Min => 0.0;
        public double Max => 100.0;
        public double Step => 1.0;
        public string Unit => "%";
        public TimeSpan MinWriteInterval => TimeSpan.FromMilliseconds(100);
        public bool IsAvailable => true;

        public async Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
        {
            var sessions = await _media.GetAllSessionsAsync(includeThumbnails: false).ConfigureAwait(false);
            var items = new List<SliderTargetItemDto>
            {
                new()
                {
                    Id = "active",
                    Label = "Mídia ativa",
                    Available = true,
                }
            };

            foreach (var session in sessions)
            {
                if (string.IsNullOrWhiteSpace(session.Id)) continue;
                var label = string.IsNullOrWhiteSpace(session.Title)
                    ? session.Id
                    : $"{session.Title} ({session.Id})";
                items.Add(new SliderTargetItemDto
                {
                    Id = session.Id,
                    Label = label,
                    Available = session.CanSeek && session.Duration > 0,
                });
            }

            return items;
        }

        public async Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
        {
            var session = await ResolveSessionAsync(entityId).ConfigureAwait(false);
            if (session == null || session.Duration <= 0)
            {
                throw new SliderTargetUnavailableException("media_session_unavailable", "Nenhuma sessão de mídia com duração disponível.");
            }

            var pct = Math.Clamp(session.Position / session.Duration * 100.0, 0.0, 100.0);
            return new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Round(pct, 1),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Available = session.CanSeek,
                DisplayValue = FormatTime(session.Position),
                UpdatedAtUtc = DateTime.UtcNow,
            };
        }

        public async Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default)
        {
            var session = await ResolveSessionAsync(entityId).ConfigureAwait(false);
            if (session == null || string.IsNullOrWhiteSpace(session.Id) || session.Duration <= 0)
            {
                throw new SliderTargetUnavailableException("media_session_unavailable", "Nenhuma sessão de mídia com duração disponível.");
            }

            if (!session.CanSeek)
            {
                throw new SliderTargetUnavailableException("media_seek_unsupported", "A sessão de mídia atual não suporta busca de posição.");
            }

            var pct = Math.Clamp(value, Min, Max);
            var targetSeconds = Math.Clamp(pct / 100.0 * session.Duration, 0.0, session.Duration);
            var result = await _media.SendSeekAsync(session.Id, targetSeconds).ConfigureAwait(false);
            if (!result.Success)
            {
                throw new SliderTargetUnavailableException("media_seek_failed", $"Não foi possível mover a posição da mídia ({result.Error ?? "failed"}).");
            }

            var actualSeconds = result.Position ?? targetSeconds;
            var actualPct = Math.Clamp(actualSeconds / session.Duration * 100.0, 0.0, 100.0);
            return new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Round(actualPct, 1),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Available = true,
                DisplayValue = FormatTime(actualSeconds),
                UpdatedAtUtc = DateTime.UtcNow,
            };
        }

        private async Task<MediaSessionInfo?> ResolveSessionAsync(string entityId)
        {
            if (string.Equals(entityId, "active", StringComparison.OrdinalIgnoreCase))
            {
                var sessions = await _media.GetAllSessionsAsync(includeThumbnails: false).ConfigureAwait(false);
                return sessions.FirstOrDefault(s => string.Equals(s.PlaybackStatus, "Playing", StringComparison.OrdinalIgnoreCase) && s.Duration > 0)
                    ?? sessions.FirstOrDefault(s => s.Duration > 0);
            }

            return await _media.GetSessionByIdAsync(entityId, includeThumbnails: false).ConfigureAwait(false);
        }

        private static string FormatTime(double seconds)
        {
            var clamped = Math.Max(0, (int)Math.Round(seconds));
            var ts = TimeSpan.FromSeconds(clamped);
            return ts.TotalHours >= 1
                ? $"{(int)ts.TotalHours}:{ts.Minutes:D2}:{ts.Seconds:D2}"
                : $"{ts.Minutes}:{ts.Seconds:D2}";
        }
    }
}
