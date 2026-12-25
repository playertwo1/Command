using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Sliders.Adapters
{
    public sealed class ObsAudioSliderAdapter : ISliderTargetAdapter
    {
        private readonly ObsService _obs;

        public ObsAudioSliderAdapter(ObsService obs)
        {
            _obs = obs;
        }

        public string TargetId => "obs_audio";
        public string Label => "Áudio do OBS";
        public double Min => 0.0;
        public double Max => 100.0;
        public double Step => 1.0;
        public string Unit => "%";
        public TimeSpan MinWriteInterval => TimeSpan.FromMilliseconds(150);
        public bool IsAvailable => _obs.Connected;

        public async Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
        {
            if (!_obs.Connected)
            {
                return Array.Empty<SliderTargetItemDto>();
            }

            try
            {
                await _obs.RefreshStateAsync().ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Fall back to cached OBS audio inputs when refresh fails
            catch (Exception) { }
#pragma warning restore CA1031

            return _obs.GetCachedAudioInputNames()
                .Select(name => new SliderTargetItemDto
                {
                    Id = name,
                    Label = name,
                    Available = true,
                })
                .ToList();
        }

        public async Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
        {
            if (!_obs.Connected)
            {
                throw new SliderTargetUnavailableException("obs_disconnected", "OBS Studio não está conectado.");
            }

            try
            {
                var (mul, _) = await _obs.GetInputVolumeAsync(entityId).ConfigureAwait(false);
                var pct = Math.Round(Math.Clamp(mul, 0.0, 1.0) * 100.0, 1);
                return new SliderValueDto
                {
                    Target = TargetId,
                    EntityId = entityId,
                    Value = pct,
                    Min = Min,
                    Max = Max,
                    Step = Step,
                    Unit = Unit,
                    Available = true,
                    UpdatedAtUtc = DateTime.UtcNow,
                };
            }
#pragma warning disable CA1031 // Translate OBS WebSocket error into structured unavailable response
            catch (Exception ex)
            {
                throw new SliderTargetUnavailableException("obs_input_unavailable", $"Não foi possível ler o volume da entrada OBS '{entityId}'.", ex);
            }
#pragma warning restore CA1031
        }

        public async Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default)
        {
            if (!_obs.Connected)
            {
                throw new SliderTargetUnavailableException("obs_disconnected", "OBS Studio não está conectado.");
            }

            var clampedPct = Math.Clamp(value, Min, Max);
            try
            {
                await _obs.SetInputVolumeAsync(entityId, clampedPct / 100.0).ConfigureAwait(false);
                return new SliderValueDto
                {
                    Target = TargetId,
                    EntityId = entityId,
                    Value = Math.Round(clampedPct, 1),
                    Min = Min,
                    Max = Max,
                    Step = Step,
                    Unit = Unit,
                    Available = true,
                    UpdatedAtUtc = DateTime.UtcNow,
                };
            }
#pragma warning disable CA1031 // Translate OBS WebSocket error into structured unavailable response
            catch (Exception ex)
            {
                throw new SliderTargetUnavailableException("obs_input_unavailable", $"Não foi possível ajustar o volume da entrada OBS '{entityId}'.", ex);
            }
#pragma warning restore CA1031
        }
    }
}
