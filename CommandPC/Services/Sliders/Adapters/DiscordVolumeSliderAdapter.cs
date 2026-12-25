using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace Command.Services.Sliders.Adapters
{
    public sealed class DiscordVolumeSliderAdapter : ISliderTargetAdapter
    {
        private readonly DiscordRpcService _discord;

        public DiscordVolumeSliderAdapter(DiscordRpcService discord)
        {
            _discord = discord;
        }

        public string TargetId => "discord_volume";
        public string Label => "Volume do Discord";
        public double Min => 0.0;
        public double Max => 200.0;
        public double Step => 1.0;
        public string Unit => "%";
        public TimeSpan MinWriteInterval => TimeSpan.FromMilliseconds(100);
        public bool IsAvailable => _discord.Connected;

        public Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
        {
            if (!_discord.Connected)
            {
                return Task.FromResult<IReadOnlyList<SliderTargetItemDto>>(Array.Empty<SliderTargetItemDto>());
            }

            var items = new List<SliderTargetItemDto>
            {
                new()
                {
                    Id = "output",
                    Label = "Saída do Discord",
                    Available = true,
                    Min = 0,
                    Max = 200,
                    Step = 1,
                    Unit = "%",
                },
                new()
                {
                    Id = "input",
                    Label = "Microfone do Discord",
                    Available = true,
                    Min = 0,
                    Max = 100,
                    Step = 1,
                    Unit = "%",
                },
            };

            foreach (var (id, name) in _discord.GetParticipants())
            {
                items.Add(new SliderTargetItemDto
                {
                    Id = $"user:{id}",
                    Label = name,
                    Available = true,
                    Min = 0,
                    Max = 200,
                    Step = 1,
                    Unit = "%",
                });
            }

            return Task.FromResult<IReadOnlyList<SliderTargetItemDto>>(items);
        }

        public Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
        {
            if (!_discord.Connected)
            {
                throw new SliderTargetUnavailableException("discord_disconnected", "Discord não está conectado.");
            }

            if (string.Equals(entityId, "output", StringComparison.OrdinalIgnoreCase))
            {
                return Task.FromResult(BuildValue(entityId, _discord.OutputVolume, 200, _discord.SelfDeaf));
            }

            if (string.Equals(entityId, "input", StringComparison.OrdinalIgnoreCase))
            {
                return Task.FromResult(BuildValue(entityId, _discord.InputVolume, 100, _discord.SelfMute));
            }

            if (entityId.StartsWith("user:", StringComparison.OrdinalIgnoreCase) && entityId.Length > 5)
            {
                var userId = entityId.Substring(5);
                return Task.FromResult(BuildValue(entityId, _discord.GetCachedUserVolume(userId), 200, false));
            }

            throw new SliderTargetInvalidException("invalid_entity", $"Entidade Discord inválida: '{entityId}'.");
        }

        public async Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default)
        {
            if (!_discord.Connected)
            {
                throw new SliderTargetUnavailableException("discord_disconnected", "Discord não está conectado.");
            }

            try
            {
                if (string.Equals(entityId, "output", StringComparison.OrdinalIgnoreCase))
                {
                    var clamped = Math.Clamp(value, 0.0, 200.0);
                    await _discord.SetOutputVolumeAsync(clamped).ConfigureAwait(false);
                    return BuildValue(entityId, _discord.OutputVolume, 200, _discord.SelfDeaf);
                }

                if (string.Equals(entityId, "input", StringComparison.OrdinalIgnoreCase))
                {
                    var clamped = Math.Clamp(value, 0.0, 100.0);
                    await _discord.SetInputVolumeAsync(clamped).ConfigureAwait(false);
                    return BuildValue(entityId, _discord.InputVolume, 100, _discord.SelfMute);
                }

                if (entityId.StartsWith("user:", StringComparison.OrdinalIgnoreCase) && entityId.Length > 5)
                {
                    var userId = entityId.Substring(5);
                    var clamped = Math.Clamp(value, 0.0, 200.0);
                    await _discord.SetUserVoiceAsync(userId, null, clamped).ConfigureAwait(false);
                    return BuildValue(entityId, clamped, 200, false);
                }
            }
#pragma warning disable CA1031 // Translate Discord IPC errors into structured unavailable response
            catch (Exception ex) when (ex is not SliderTargetInvalidException)
            {
                throw new SliderTargetUnavailableException("discord_unavailable", $"Não foi possível ajustar o volume no Discord para '{entityId}'.", ex);
            }
#pragma warning restore CA1031

            throw new SliderTargetInvalidException("invalid_entity", $"Entidade Discord inválida: '{entityId}'.");
        }

        private SliderValueDto BuildValue(string entityId, double value, double max, bool muted) => new()
        {
            Target = TargetId,
            EntityId = entityId,
            Value = Math.Round(Math.Clamp(value, 0.0, max), 1),
            Min = 0.0,
            Max = max,
            Step = Step,
            Unit = Unit,
            Muted = muted,
            Available = true,
            UpdatedAtUtc = DateTime.UtcNow,
        };
    }
}
