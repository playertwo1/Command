using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Sliders.Adapters
{
    public sealed class AppVolumeSliderAdapter : ISliderTargetAdapter
    {
        private readonly IAudioControlService _audio;

        public AppVolumeSliderAdapter(IAudioControlService audio)
        {
            _audio = audio;
        }

        public string TargetId => "app_volume";
        public string Label => "Volume por aplicativo";
        public double Min => 0.0;
        public double Max => 100.0;
        public double Step => 1.0;
        public string Unit => "%";
        public TimeSpan MinWriteInterval => TimeSpan.FromMilliseconds(50);
        public bool IsAvailable => true;

        public Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
        {
            var items = _audio.GetActiveAudioProcessNames()
                .Select(name => new SliderTargetItemDto
                {
                    Id = name,
                    Label = name,
                    Available = true,
                })
                .ToList();

            return Task.FromResult<IReadOnlyList<SliderTargetItemDto>>(items);
        }

        public Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
        {
            var volume = _audio.GetVolumeByProcessName(entityId);
            if (!volume.HasValue)
            {
                throw new SliderTargetUnavailableException("app_session_unavailable", $"Nenhuma sessão de áudio ativa para '{entityId}'.");
            }

            var muted = _audio.GetMuteStateByProcessName(entityId) ?? false;
            return Task.FromResult(new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Clamp(volume.Value, Min, Max),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Muted = muted,
                Available = true,
                UpdatedAtUtc = DateTime.UtcNow,
            });
        }

        public Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default)
        {
            var clamped = Math.Clamp(value, Min, Max);
            var affected = _audio.SetVolumeByProcessName(entityId, clamped);
            if (affected <= 0)
            {
                throw new SliderTargetUnavailableException("app_session_unavailable", $"Nenhuma sessão de áudio ativa para '{entityId}'.");
            }

            var actual = _audio.GetVolumeByProcessName(entityId) ?? clamped;
            var muted = _audio.GetMuteStateByProcessName(entityId) ?? false;
            return Task.FromResult(new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Clamp(actual, Min, Max),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Muted = muted,
                Available = true,
                UpdatedAtUtc = DateTime.UtcNow,
            });
        }
    }
}
