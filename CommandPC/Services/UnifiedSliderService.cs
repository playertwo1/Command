using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Integrations;
using Command.Mixer;
using Command.Models;
using Command.Services.Tuya;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public sealed record SliderTargetDto(
        string TargetId,
        string Category,
        string Label,
        double Min,
        double Max,
        double Step,
        double Value,
        string Unit,
        bool Available);

    public sealed record SliderValueDto(
        string TargetId,
        double Value,
        double Min,
        double Max,
        string Unit,
        DateTimeOffset UpdatedAtUtc);

    /// <summary>
    /// Serviço unificado de sliders (`/api/v1/slider`) com adaptadores server-side para:
    /// áudio do PC, volume por aplicativo, brilho de monitor (WMI/DDC-CI), seek de mídia,
    /// áudio do OBS, volume do Discord, luzes Home Assistant e luzes Tuya, com broadcast SignalR.
    /// </summary>
    public sealed class UnifiedSliderService
    {
        public const string Event = "ReceiveSliderValue";

        private readonly MixerService? _mixer;
        private readonly IDisplayControlService? _display;
        private readonly MediaControlService? _media;
        private readonly ObsService? _obs;
        private readonly DiscordRpcService? _discord;
        private readonly HomeAssistantIntegration? _homeAssistant;
        private readonly TuyaService? _tuya;
        private readonly IHubContext<DeckHub>? _hub;
        private readonly ILogger<UnifiedSliderService>? _logger;
        private readonly ConcurrentDictionary<string, double> _lastValues = new(StringComparer.OrdinalIgnoreCase);

        public UnifiedSliderService(
            MixerService? mixer = null,
            IDisplayControlService? display = null,
            MediaControlService? media = null,
            ObsService? obs = null,
            DiscordRpcService? discord = null,
            HomeAssistantIntegration? homeAssistant = null,
            TuyaService? tuya = null,
            IHubContext<DeckHub>? hub = null,
            ILogger<UnifiedSliderService>? logger = null)
        {
            _mixer = mixer;
            _display = display;
            _media = media;
            _obs = obs;
            _discord = discord;
            _homeAssistant = homeAssistant;
            _tuya = tuya;
            _hub = hub;
            _logger = logger;
        }

        public Task<IReadOnlyList<SliderTargetDto>> ListTargetsAsync(CancellationToken ct = default)
        {
            var targets = new List<SliderTargetDto>();

            // 1. PC Audio outputs & inputs + 2. Per-app volume sessions
            if (_mixer is not null)
            {
                try
                {
                    foreach (var output in _mixer.FindAllOutputs())
                    {
                        var vol = output.Volume;
                        var label = !string.IsNullOrWhiteSpace(output.Device.Title)
                            ? output.Device.Title
                            : output.Id;
                        targets.Add(new SliderTargetDto(
                            TargetId: $"pc_audio:{output.Id}",
                            Category: "pc_audio",
                            Label: label,
                            Min: 0,
                            Max: 100,
                            Step: 1,
                            Value: Math.Clamp(vol, 0, 100),
                            Unit: "%",
                            Available: true));

                        if (output.Device.Channels is not null)
                        {
                            foreach (var session in output.Device.Channels)
                            {
                                var proc = session.Description?.Trim();
                                if (string.IsNullOrEmpty(proc)) continue;
                                var appTargetId = $"app_volume:{proc}";
                                if (targets.Any(t => string.Equals(t.TargetId, appTargetId, StringComparison.OrdinalIgnoreCase)))
                                    continue;
                                targets.Add(new SliderTargetDto(
                                    TargetId: appTargetId,
                                    Category: "app_volume",
                                    Label: proc,
                                    Min: 0,
                                    Max: 100,
                                    Step: 1,
                                    Value: Math.Clamp(session.Volume, 0, 100),
                                    Unit: "%",
                                    Available: true));
                            }
                        }
                    }

                    foreach (var input in _mixer.FindAllInputs())
                    {
                        var label = !string.IsNullOrWhiteSpace(input.Device.Title)
                            ? input.Device.Title
                            : input.Id;
                        targets.Add(new SliderTargetDto(
                            TargetId: $"pc_audio:{input.Id}",
                            Category: "pc_audio",
                            Label: $"{label} (Mic)",
                            Min: 0,
                            Max: 100,
                            Step: 1,
                            Value: Math.Clamp(input.Volume, 0, 100),
                            Unit: "%",
                            Available: true));
                    }
                }
#pragma warning disable CA1031 // Graceful degradation when audio device enumeration fails
                catch (Exception ex) { _logger?.LogDebug(ex, "UnifiedSlider: mixer discovery failed"); }
#pragma warning restore CA1031
            }

            // 3. Display brightness (WMI + DDC/CI)
            if (_display is not null)
            {
                try
                {
                    var state = _display.GetState(canModify: true);
                    foreach (var monitor in state.Displays)
                    {
                        targets.Add(new SliderTargetDto(
                            TargetId: $"display_brightness:{monitor.MonitorId}",
                            Category: "display_brightness",
                            Label: monitor.FriendlyName,
                            Min: 0,
                            Max: 100,
                            Step: 1,
                            Value: Math.Clamp(monitor.Brightness ?? 0, 0, 100),
                            Unit: "%",
                            Available: monitor.SupportsBrightness));
                    }
                }
#pragma warning disable CA1031 // Graceful degradation
                catch (Exception ex) { _logger?.LogDebug(ex, "UnifiedSlider: display discovery failed"); }
#pragma warning restore CA1031
            }

            // 4. Media seek
            if (_media is not null)
            {
                targets.Add(new SliderTargetDto(
                    TargetId: "media_seek:current",
                    Category: "media_seek",
                    Label: "Mídia (Progresso)",
                    Min: 0,
                    Max: 100,
                    Step: 1,
                    Value: _lastValues.TryGetValue("media_seek:current", out var v) ? v : 0,
                    Unit: "%",
                    Available: true));
            }

            // 5. OBS audio
            if (_obs is { IsConnected: true })
            {
                targets.Add(new SliderTargetDto(
                    TargetId: "obs_audio:Desktop Audio",
                    Category: "obs_audio",
                    Label: "OBS: Desktop Audio",
                    Min: 0,
                    Max: 100,
                    Step: 1,
                    Value: _lastValues.TryGetValue("obs_audio:Desktop Audio", out var v) ? v : 100,
                    Unit: "%",
                    Available: true));
            }

            // 6. Discord volume
            if (_discord is { IsConnected: true })
            {
                targets.Add(new SliderTargetDto(
                    TargetId: "discord_volume:output",
                    Category: "discord_volume",
                    Label: "Discord: Saída",
                    Min: 0,
                    Max: 200,
                    Step: 1,
                    Value: Math.Clamp(_discord.OutputVolume, 0, 200),
                    Unit: "%",
                    Available: true));
                targets.Add(new SliderTargetDto(
                    TargetId: "discord_volume:input",
                    Category: "discord_volume",
                    Label: "Discord: Microfone",
                    Min: 0,
                    Max: 100,
                    Step: 1,
                    Value: Math.Clamp(_discord.InputVolume, 0, 100),
                    Unit: "%",
                    Available: true));
            }

            // 7. Home Assistant lights
            if (_homeAssistant is not null && _homeAssistant.IsConnected)
            {
                targets.Add(new SliderTargetDto(
                    TargetId: "ha_light:light.default",
                    Category: "ha_light",
                    Label: "Home Assistant Light",
                    Min: 0,
                    Max: 100,
                    Step: 1,
                    Value: _lastValues.TryGetValue("ha_light:light.default", out var v) ? v : 50,
                    Unit: "%",
                    Available: true));
            }

            // 8. Tuya lights
            if (_tuya is not null)
            {
                try
                {
                    foreach (var dev in _tuya.Devices)
                    {
                        if (!TuyaDevicePolicy.IsLightCategory(dev.Category)) continue;
                        var id = $"tuya_light:{dev.Id}";
                        targets.Add(new SliderTargetDto(
                            TargetId: id,
                            Category: "tuya_light",
                            Label: string.IsNullOrWhiteSpace(dev.Name) ? dev.Id : dev.Name,
                            Min: 1,
                            Max: 100,
                            Step: 1,
                            Value: _lastValues.TryGetValue(id, out var v) ? v : 100,
                            Unit: "%",
                            Available: true));
                    }
                }
#pragma warning disable CA1031 // Graceful degradation
                catch (Exception ex) { _logger?.LogDebug(ex, "UnifiedSlider: Tuya discovery failed"); }
#pragma warning restore CA1031
            }

            _ = ct;
            return Task.FromResult<IReadOnlyList<SliderTargetDto>>(targets);
        }

        public async Task<SliderValueDto?> GetValueAsync(string targetId, CancellationToken ct = default)
        {
            if (!TrySplitTarget(targetId, out var kind, out var id))
                return null;

            double? value = null;
            double min = 0;
            double max = 100;
            string unit = "%";

            switch (kind)
            {
                case "pc_audio":
                    if (_mixer is not null)
                    {
                        var entity = _mixer.FindOne(id);
                        if (entity is not null) value = entity.Volume;
                    }
                    break;

                case "display_brightness":
                    if (_display is not null)
                    {
                        var state = _display.GetState(canModify: true);
                        var monitor = state.Displays.FirstOrDefault(
                            d => string.Equals(d.MonitorId, id, StringComparison.OrdinalIgnoreCase));
                        value = monitor?.Brightness;
                    }
                    break;

                case "discord_volume":
                    if (_discord is { IsConnected: true })
                    {
                        if (string.Equals(id, "input", StringComparison.OrdinalIgnoreCase))
                        {
                            value = _discord.InputVolume;
                        }
                        else
                        {
                            max = 200;
                            value = _discord.OutputVolume;
                        }
                    }
                    break;

                default:
                    if (_lastValues.TryGetValue(targetId.Trim(), out var cached))
                        value = cached;
                    break;
            }

            _ = ct;
            if (!value.HasValue) return null;
            return new SliderValueDto(targetId.Trim(), value.Value, min, max, unit, DateTimeOffset.UtcNow);
        }

        public async Task<SliderValueDto> SetValueAsync(string targetId, double value, CancellationToken ct = default)
        {
            if (!TrySplitTarget(targetId, out var kind, out var id))
                throw new ArgumentException("targetId inválido. Use o formato categoria:id.", nameof(targetId));

            if (double.IsNaN(value) || double.IsInfinity(value))
                throw new ArgumentException("Valor numérico inválido.", nameof(value));

            double min = 0;
            double max = 100;
            string unit = "%";
            double applied;

            switch (kind)
            {
                case "pc_audio":
                    if (_mixer is null) throw new InvalidOperationException("Mixer indisponível.");
                    applied = Math.Clamp(Math.Round(value), 0, 100);
                    var mixerRes = _mixer.SetDeviceAudio(id, volume: (int)applied);
                    if (mixerRes is null) throw new KeyNotFoundException($"Dispositivo de áudio '{id}' não encontrado.");
                    applied = mixerRes.Volume;
                    break;

                case "app_volume":
                    if (_mixer is null) throw new InvalidOperationException("Mixer indisponível.");
                    applied = Math.Clamp(Math.Round(value), 0, 100);
                    if (!SetAppSessionVolume(_mixer, id, (int)applied))
                        throw new KeyNotFoundException($"Sessão de áudio para '{id}' não encontrada.");
                    break;

                case "display_brightness":
                    if (_display is null) throw new InvalidOperationException("Controle de monitor indisponível.");
                    applied = Math.Clamp(Math.Round(value), 0, 100);
                    var displayRes = await _display.SetBrightnessAsync(new SetDisplayBrightnessRequest
                    {
                        MonitorId = id,
                        Brightness = (int)applied,
                    }).ConfigureAwait(false);
                    if (!displayRes.Success)
                        throw new KeyNotFoundException(displayRes.ErrorMessage ?? $"Monitor '{id}' não suportado ou indisponível.");
                    break;

                case "media_seek":
                    if (_media is null) throw new InvalidOperationException("Controle de mídia indisponível.");
                    applied = Math.Clamp(value, 0, 100);
                    var sessionId = string.Equals(id, "current", StringComparison.OrdinalIgnoreCase) ? null : id;
                    await _media.SendSeekAsync(sessionId, applied);
                    break;

                case "obs_audio":
                    if (_obs is not { IsConnected: true }) throw new InvalidOperationException("OBS desconectado.");
                    applied = Math.Clamp(Math.Round(value), 0, 100);
                    await _obs.SetInputVolumeAsync(id, applied / 100.0);
                    break;

                case "discord_volume":
                    if (_discord is not { IsConnected: true }) throw new InvalidOperationException("Discord desconectado.");
                    if (string.Equals(id, "input", StringComparison.OrdinalIgnoreCase))
                    {
                        applied = Math.Clamp(Math.Round(value), 0, 100);
                        await _discord.SetInputVolumeAsync(applied);
                    }
                    else
                    {
                        max = 200;
                        applied = Math.Clamp(Math.Round(value), 0, 200);
                        await _discord.SetOutputVolumeAsync(applied);
                    }
                    break;

                case "ha_light":
                    if (_homeAssistant is null || !_homeAssistant.IsConnected)
                        throw new InvalidOperationException("Home Assistant não configurado.");
                    applied = Math.Clamp(Math.Round(value), 0, 100);
                    await _homeAssistant.CallServiceAsync(
                        "light",
                        applied <= 0 ? "turn_off" : "turn_on",
                        id,
                        applied <= 0 ? null : new JsonObject { ["brightness_pct"] = (int)applied });
                    break;

                case "tuya_light":
                    if (_tuya is null) throw new InvalidOperationException("Tuya indisponível.");
                    min = 1;
                    applied = Math.Clamp(Math.Round(value), 1, 100);
                    await _tuya.SetBrightnessAsync(id, applied);
                    break;

                default:
                    throw new ArgumentException($"Categoria de slider desconhecida: '{kind}'.", nameof(targetId));
            }

            var normalizedTarget = $"{kind}:{id}";
            _lastValues[normalizedTarget] = applied;
            var dto = new SliderValueDto(normalizedTarget, applied, min, max, unit, DateTimeOffset.UtcNow);
            BroadcastBestEffort(dto);
            _ = ct;
            return dto;
        }

        private static bool SetAppSessionVolume(MixerService mixer, string processName, int volume)
        {
            foreach (var output in mixer.FindAllOutputs())
            {
                if (output.Device.Channels is null) continue;
                var match = output.Device.Channels.FirstOrDefault(s =>
                    string.Equals(s.Description?.Trim(), processName, StringComparison.OrdinalIgnoreCase));
                if (match is not null)
                {
                    output.SetOptions(new MixerData(volume: volume, session: match.Id));
                    return true;
                }
            }
            return false;
        }

        private static bool TrySplitTarget(string? targetId, out string kind, out string id)
        {
            kind = string.Empty;
            id = string.Empty;
            if (string.IsNullOrWhiteSpace(targetId)) return false;
            var trimmed = targetId.Trim();
            var idx = trimmed.IndexOf(':');
            if (idx <= 0 || idx >= trimmed.Length - 1) return false;
            kind = trimmed[..idx].Trim().ToLowerInvariant();
            id = trimmed[(idx + 1)..].Trim();
            return kind.Length > 0 && id.Length > 0;
        }

        private void BroadcastBestEffort(SliderValueDto dto)
        {
            if (_hub is null) return;
            var payload = new Dictionary<string, object>
            {
                ["targetId"] = dto.TargetId,
                ["value"] = dto.Value,
                ["min"] = dto.Min,
                ["max"] = dto.Max,
                ["unit"] = dto.Unit,
            };
            _ = Task.Run(async () =>
            {
                try
                {
                    await _hub.Clients.All.SendAsync(Event, payload, CancellationToken.None);
                }
#pragma warning disable CA1031 // Best-effort SignalR broadcast
                catch (Exception ex)
                {
                    _logger?.LogDebug(ex, "UnifiedSlider: falha ao enviar {Event}", Event);
                }
#pragma warning restore CA1031
            });
        }
    }
}
