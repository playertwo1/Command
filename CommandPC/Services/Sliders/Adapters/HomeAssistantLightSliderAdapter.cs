using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using Command.Integrations;

namespace Command.Services.Sliders.Adapters
{
    public sealed class HomeAssistantLightSliderAdapter : ISliderTargetAdapter
    {
        private readonly HomeAssistantIntegration _ha;

        public HomeAssistantLightSliderAdapter(HomeAssistantIntegration ha)
        {
            _ha = ha;
        }

        public string TargetId => "homeassistant_light";
        public string Label => "Luzes Home Assistant";
        public double Min => 0.0;
        public double Max => 100.0;
        public double Step => 1.0;
        public string Unit => "%";
        public TimeSpan MinWriteInterval => TimeSpan.FromMilliseconds(150);
        public bool IsAvailable => _ha.IsConnected;

        public Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
        {
            if (!_ha.IsConnected)
            {
                return Task.FromResult<IReadOnlyList<SliderTargetItemDto>>(Array.Empty<SliderTargetItemDto>());
            }

            var items = _ha.GetEntitiesByDomain("light")
                .Select(e => new SliderTargetItemDto
                {
                    Id = e.Id,
                    Label = string.IsNullOrWhiteSpace(e.Name) ? e.Id : e.Name!,
                    Available = !string.Equals(e.State, "unavailable", StringComparison.OrdinalIgnoreCase),
                })
                .ToList();

            return Task.FromResult<IReadOnlyList<SliderTargetItemDto>>(items);
        }

        public Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
        {
            if (!_ha.IsConnected)
            {
                throw new SliderTargetUnavailableException("homeassistant_disconnected", "Home Assistant não está conectado.");
            }

            var entity = _ha.Find(entityId);
            if (entity == null || string.Equals(entity.State, "unavailable", StringComparison.OrdinalIgnoreCase))
            {
                throw new SliderTargetUnavailableException("homeassistant_entity_unavailable", $"Luz '{entityId}' indisponível no Home Assistant.");
            }

            var value = entity.Brightness ?? (string.Equals(entity.State, "on", StringComparison.OrdinalIgnoreCase) ? 100 : 0);
            return Task.FromResult(new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Clamp(value, 0, 100),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Available = true,
                UpdatedAtUtc = DateTime.UtcNow,
            });
        }

        public async Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default)
        {
            if (!_ha.IsConnected)
            {
                throw new SliderTargetUnavailableException("homeassistant_disconnected", "Home Assistant não está conectado.");
            }

            var pct = (int)Math.Round(Math.Clamp(value, Min, Max));
            try
            {
                if (pct <= 0)
                {
                    await _ha.CallServiceAsync("light", "turn_off", entityId).ConfigureAwait(false);
                }
                else
                {
                    await _ha.CallServiceAsync("light", "turn_on", entityId, new JsonObject { ["brightness_pct"] = pct }).ConfigureAwait(false);
                }
            }
#pragma warning disable CA1031 // Translate Home Assistant WebSocket errors into structured unavailable response
            catch (Exception ex)
            {
                throw new SliderTargetUnavailableException("homeassistant_call_failed", $"Não foi possível ajustar o brilho de '{entityId}' no Home Assistant.", ex);
            }
#pragma warning restore CA1031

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
    }
}
