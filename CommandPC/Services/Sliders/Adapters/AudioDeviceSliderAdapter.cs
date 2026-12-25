using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using NAudio.CoreAudioApi;

namespace Command.Services.Sliders.Adapters
{
    public abstract class AudioDeviceSliderAdapterBase : ISliderTargetAdapter
    {
        private readonly MixerService _mixer;
        private readonly DataFlow _flow;

        protected AudioDeviceSliderAdapterBase(MixerService mixer, DataFlow flow)
        {
            _mixer = mixer;
            _flow = flow;
        }

        public abstract string TargetId { get; }
        public abstract string Label { get; }
        public double Min => 0.0;
        public double Max => 100.0;
        public double Step => 1.0;
        public string Unit => "%";
        public TimeSpan MinWriteInterval => TimeSpan.FromMilliseconds(50);
        public bool IsAvailable => true;

        public Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
        {
            var devices = _flow == DataFlow.Capture ? _mixer.FindAllInputs() : _mixer.FindAllOutputs();
            var items = new List<SliderTargetItemDto>
            {
                new()
                {
                    Id = "default",
                    Label = _flow == DataFlow.Capture ? "Microfone padrão" : "Saída padrão",
                    Available = true,
                }
            };

            foreach (var d in devices)
            {
                if (string.IsNullOrWhiteSpace(d.Id)) continue;
                var label = !string.IsNullOrWhiteSpace(d.Device?.Title) ? d.Device.Title : d.Id;
                items.Add(new SliderTargetItemDto
                {
                    Id = d.Id,
                    Label = label,
                    Available = true,
                });
            }

            return Task.FromResult<IReadOnlyList<SliderTargetItemDto>>(items);
        }

        public Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
        {
            var resolvedId = ResolveDeviceId(entityId);
            if (string.IsNullOrWhiteSpace(resolvedId))
            {
                throw new SliderTargetUnavailableException("device_unavailable", "Dispositivo de áudio padrão indisponível.");
            }

            var entity = _mixer.FindOne(resolvedId);
            if (entity == null)
            {
                throw new SliderTargetUnavailableException("device_unavailable", $"Dispositivo de áudio '{entityId}' indisponível.");
            }

            return Task.FromResult(new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Clamp(entity.Volume, 0, 100),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Muted = entity.Mute,
                Available = true,
                UpdatedAtUtc = DateTime.UtcNow,
            });
        }

        public Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default)
        {
            var resolvedId = ResolveDeviceId(entityId);
            if (string.IsNullOrWhiteSpace(resolvedId))
            {
                throw new SliderTargetUnavailableException("device_unavailable", "Dispositivo de áudio padrão indisponível.");
            }

            var targetVol = (int)Math.Round(Math.Clamp(value, Min, Max));
            var state = _mixer.SetDeviceAudio(resolvedId, volume: targetVol);
            if (state == null)
            {
                throw new SliderTargetUnavailableException("device_unavailable", $"Dispositivo de áudio '{entityId}' indisponível.");
            }

            return Task.FromResult(new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Clamp(state.Volume, 0, 100),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Muted = state.Mute,
                Available = true,
                UpdatedAtUtc = DateTime.UtcNow,
            });
        }

        private string? ResolveDeviceId(string entityId) =>
            string.Equals(entityId, "default", StringComparison.OrdinalIgnoreCase)
                ? _mixer.GetDefaultDeviceId(_flow)
                : entityId;
    }

    public sealed class AudioOutputSliderAdapter : AudioDeviceSliderAdapterBase
    {
        public AudioOutputSliderAdapter(MixerService mixer) : base(mixer, DataFlow.Render) { }
        public override string TargetId => "audio_output";
        public override string Label => "Saída de áudio";
    }

    public sealed class AudioInputSliderAdapter : AudioDeviceSliderAdapterBase
    {
        public AudioInputSliderAdapter(MixerService mixer) : base(mixer, DataFlow.Capture) { }
        public override string TargetId => "audio_input";
        public override string Label => "Entrada de áudio";
    }
}
