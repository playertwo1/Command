using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Services.Tuya;

namespace Command.Services.Sliders.Adapters
{
    public sealed class TuyaLightSliderAdapter : ISliderTargetAdapter
    {
        private readonly TuyaService _tuya;

        public TuyaLightSliderAdapter(TuyaService tuya)
        {
            _tuya = tuya;
        }

        public string TargetId => "tuya_light";
        public string Label => "Luzes Tuya";
        public double Min => 0.0;
        public double Max => 100.0;
        public double Step => 1.0;
        public string Unit => "%";

        // Protect Tuya cloud quota (~0.6 req/min sustained free tier) during continuous slider drags.
        public TimeSpan MinWriteInterval => TimeSpan.FromMilliseconds(500);

        public bool IsAvailable => _tuya.Connected;

        public Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
        {
            if (!_tuya.Connected)
            {
                return Task.FromResult<IReadOnlyList<SliderTargetItemDto>>(Array.Empty<SliderTargetItemDto>());
            }

            var items = _tuya.Devices
                .Where(d => TuyaDevicePolicy.IsAllowedCategory(d.Category) && TuyaCommandCoordinator.SupportsBrightness(d))
                .OrderBy(d => d.Name, StringComparer.CurrentCultureIgnoreCase)
                .Select(d => new SliderTargetItemDto
                {
                    Id = d.Id,
                    Label = string.IsNullOrWhiteSpace(d.Name) ? d.Id : d.Name,
                    Available = d.Online,
                })
                .ToList();

            return Task.FromResult<IReadOnlyList<SliderTargetItemDto>>(items);
        }

        public Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
        {
            if (!_tuya.Connected)
            {
                throw new SliderTargetUnavailableException("tuya_disconnected", "Tuya não está conectado.");
            }

            var device = _tuya.GetDevice(entityId);
            if (device == null || !device.Online)
            {
                throw new SliderTargetUnavailableException("tuya_device_unavailable", $"Dispositivo Tuya '{entityId}' offline ou indisponível.");
            }

            var code = TuyaCommandCoordinator.BrightnessCode(device);
            if (code == null || !device.Functions.TryGetValue(code, out var fn))
            {
                throw new SliderTargetUnavailableException("tuya_brightness_unsupported", $"Dispositivo Tuya '{entityId}' não suporta brilho.");
            }

            double pct = 0.0;
            if (device.Status.TryGetValue(code, out var raw))
            {
                pct = TuyaCommandCoordinator.RawToPercent(fn, raw) ?? 0.0;
            }

            return Task.FromResult(new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Clamp(pct, Min, Max),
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
            if (!_tuya.Connected)
            {
                throw new SliderTargetUnavailableException("tuya_disconnected", "Tuya não está conectado.");
            }

            var clamped = Math.Clamp(value, Min, Max);
            TuyaButtonState result;
            try
            {
                result = await _tuya.SetBrightnessAsync(entityId, clamped).ConfigureAwait(false);
            }
#pragma warning disable CA1031 // Translate Tuya command errors into structured unavailable response
            catch (Exception ex)
            {
                throw new SliderTargetUnavailableException("tuya_command_failed", $"Não foi possível ajustar o brilho de '{entityId}' na Tuya.", ex);
            }
#pragma warning restore CA1031

            if (result.Phase is TuyaButtonPhase.Failed or TuyaButtonPhase.Offline or TuyaButtonPhase.Stale)
            {
                throw new SliderTargetUnavailableException(
                    "tuya_device_unavailable",
                    $"Não foi possível ajustar o brilho de '{entityId}' ({result.Reason ?? result.Phase.ToString()}).");
            }

            return new SliderValueDto
            {
                Target = TargetId,
                EntityId = entityId,
                Value = Math.Round(clamped, 1),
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
