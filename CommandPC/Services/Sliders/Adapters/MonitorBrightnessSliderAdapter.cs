using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Sliders.Adapters
{
    public sealed class MonitorBrightnessSliderAdapter : ISliderTargetAdapter
    {
        private readonly IMonitorBrightnessService _monitors;

        public MonitorBrightnessSliderAdapter(IMonitorBrightnessService monitors)
        {
            _monitors = monitors;
        }

        public string TargetId => "monitor_brightness";
        public string Label => "Brilho do monitor";
        public double Min => 0.0;
        public double Max => 100.0;
        public double Step => 1.0;
        public string Unit => "%";
        public TimeSpan MinWriteInterval => TimeSpan.FromMilliseconds(150);
        public bool IsAvailable => true;

        public Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
        {
            return Task.Run<IReadOnlyList<SliderTargetItemDto>>(() =>
            {
                ct.ThrowIfCancellationRequested();
                return _monitors.ListMonitors()
                    .Select(m => new SliderTargetItemDto
                    {
                        Id = m.Id,
                        Label = m.Label,
                        Available = m.Supported,
                    })
                    .ToList();
            }, ct);
        }

        public Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
        {
            var brightness = _monitors.GetBrightness(entityId);
            if (!brightness.HasValue)
            {
                throw new SliderTargetUnavailableException(
                    "monitor_brightness_unavailable",
                    $"Monitor '{entityId}' não suporta leitura de brilho DDC/CI ou WMI ou está desconectado.");
            }

            return Task.FromResult(new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Clamp(brightness.Value, 0, 100),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Available = true,
                UpdatedAtUtc = DateTime.UtcNow,
            });
        }

        public Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default)
        {
            var target = (int)Math.Round(Math.Clamp(value, Min, Max));
            if (!_monitors.SetBrightness(entityId, target))
            {
                throw new SliderTargetUnavailableException(
                    "monitor_brightness_unavailable",
                    $"Monitor '{entityId}' não suporta ajuste de brilho DDC/CI ou WMI ou está desconectado.");
            }

            var actual = _monitors.GetBrightness(entityId) ?? target;
            return Task.FromResult(new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Clamp(actual, 0, 100),
                Min = Min,
                Max = Max,
                Step = Step,
                Unit = Unit,
                Available = true,
                UpdatedAtUtc = DateTime.UtcNow,
            });
        }
    }
}
