using System;
using System.Collections.Generic;
using System.Linq;
using Command.Lib;
using Command.Models;

namespace Command.Services
{
    public sealed class StarterTemplateButtonPreview
    {
        public string Label { get; set; } = "";
        public string? IconName { get; set; }
        public string? BackgroundColor { get; set; }
        public string? ActionType { get; set; }
        public string? DynamicType { get; set; }
    }

    public sealed class StarterTemplateSummary
    {
        public string Id { get; set; } = "";
        public string Name { get; set; } = "";
        public string Description { get; set; } = "";
        public string Category { get; set; } = "";
        public string Icon { get; set; } = "extension";
        public int Rows { get; set; }
        public int Columns { get; set; }
        public int ButtonCount { get; set; }
        public List<string> AutoSwitchApps { get; set; } = new();
        public string? RequiredIntegration { get; set; }
        public List<StarterTemplateButtonPreview> PreviewButtons { get; set; } = new();
    }

    /// <summary>
    /// Catálogo offline de perfis iniciais prontos para uso. Todos os botões usam apenas
    /// ações não privilegiadas ou da allowlist para que qualquer cliente (incluindo celular)
    /// possa aplicar um modelo sem violar a ActionPolicy.
    /// </summary>
    public class StarterTemplateService
    {
        private readonly StreamDeckConfigService _config;

        public StarterTemplateService(StreamDeckConfigService config) => _config = config;

        public List<StarterTemplateSummary> ListTemplates()
        {
            return Definitions.Select(def =>
            {
                var profile = def.BuildProfile();
                return new StarterTemplateSummary
                {
                    Id = def.Id,
                    Name = L.T(def.Name),
                    Description = L.T(def.Description),
                    Category = L.T(def.Category),
                    Icon = def.Icon,
                    Rows = profile.Rows,
                    Columns = profile.Columns,
                    ButtonCount = profile.Buttons.Count,
                    AutoSwitchApps = profile.AutoSwitchApps != null
                        ? new List<string>(profile.AutoSwitchApps)
                        : new List<string>(),
                    RequiredIntegration = def.RequiredIntegration,
                    PreviewButtons = profile.Buttons.Select(b => new StarterTemplateButtonPreview
                    {
                        Label = L.T(b.Label ?? ""),
                        IconName = b.IconName,
                        BackgroundColor = b.BackgroundColor,
                        ActionType = b.Action?.Type,
                        DynamicType = b.DynamicType,
                    }).ToList(),
                };
            }).ToList();
        }

        public DeckProfile? BuildTemplateProfile(string templateId)
        {
            var def = Definitions.FirstOrDefault(d =>
                string.Equals(d.Id, templateId, StringComparison.OrdinalIgnoreCase));
            if (def == null) return null;

            var profile = def.BuildProfile();
            profile.Name = L.T(profile.Name);
            foreach (var button in profile.Buttons)
            {
                if (!string.IsNullOrEmpty(button.Label))
                    button.Label = L.T(button.Label);
            }
            return profile;
        }

        public DeckProfile? ApplyTemplate(string templateId)
        {
            var profile = BuildTemplateProfile(templateId);
            if (profile == null) return null;

            // Garantia defensiva: nenhum modelo embutido pode conter ação privilegiada.
            if (ActionPolicy.FindRemoteViolation(profile, null) != null)
                throw new InvalidOperationException($"Starter template '{templateId}' violates ActionPolicy.");

            _config.SaveProfile(profile);
            return _config.GetProfile(profile.Id) ?? profile;
        }

        private sealed record TemplateDefinition(
            string Id,
            string Name,
            string Description,
            string Category,
            string Icon,
            Func<DeckProfile> BuildProfile,
            string? RequiredIntegration = null);

        private static readonly List<TemplateDefinition> Definitions = new()
        {
            new(
                "media-audio",
                "Mídia e Áudio",
                "Controles de reprodução, volume, microfone e faixa atual.",
                "Mídia",
                "music_note",
                BuildMediaAndAudio),
            new(
                "productivity",
                "Atalhos de Produtividade",
                "Atalhos seguros de teclado, Pomodoro, cronômetro e relógio.",
                "Utilidades",
                "keyboard",
                BuildProductivity),
            new(
                "system-monitor",
                "Monitor do Sistema",
                "CPU, memória, GPU, rede, temperatura, relógio e controle rápido de áudio.",
                "Sistema",
                "memory",
                BuildSystemMonitor),
            new(
                "vs-code",
                "VS Code",
                "Paleta de comandos, abrir arquivo, depuração, busca global e Pomodoro para desenvolvimento.",
                "Apps",
                "code",
                BuildVsCode),
            new(
                "obs-studio",
                "OBS Studio",
                "Transmissão, gravação, câmera virtual, replay buffer e captura de cena nativos do OBS.",
                "Apps",
                "videocam",
                BuildObsStudio,
                "obs"),
            new(
                "discord",
                "Discord",
                "Microfone, ensurdecer, modo de voz, volume e sair da call via Discord RPC.",
                "Apps",
                "headset_mic",
                BuildDiscord,
                "discord"),
            new(
                "spotify",
                "Spotify",
                "Reprodução, curtir, aleatório, repetir, volume e faixa atual pela integração Spotify.",
                "Apps",
                "music_note",
                BuildSpotify,
                "spotify"),
            new(
                "streaming",
                "Controles de Live",
                "Mudo de microfone e áudio, transmissão e gravação no OBS, mídia, cronômetro e contador.",
                "Streaming",
                "videocam",
                BuildStreaming,
                "obs"),
        };

        private static DeckProfile BuildObsStudio() => new()
        {
            Id = Guid.NewGuid().ToString(),
            Name = "OBS Studio",
            Rows = 3,
            Columns = 4,
            AutoSwitchApps = new List<string> { "obs64", "obs32" },
            Buttons = new List<DeckButton>
            {
                ActionButton(0, 0, "Transmitir", "videocam", "#DC2626", "obs", new() { ["operation"] = "toggleStream" }),
                ActionButton(0, 1, "Gravar", "movie", "#B91C1C", "obs", new() { ["operation"] = "toggleRecord" }),
                ActionButton(0, 2, "Pausar Grav.", "pause", "#991B1B", "obs", new() { ["operation"] = "toggleRecordPause" }),
                ActionButton(0, 3, "Câmera Virtual", "camera", "#2563EB", "obs", new() { ["operation"] = "toggleVirtualCam" }),
                ActionButton(1, 0, "Replay Buffer", "bolt", "#7C3AED", "obs", new() { ["operation"] = "toggleReplayBuffer" }),
                ActionButton(1, 1, "Salvar Replay", "save", "#6D28D9", "obs", new() { ["operation"] = "saveReplay" }),
                ActionButton(1, 2, "Capturar Cena", "screenshot", "#0F766E", "obs", new() { ["operation"] = "screenshot" }),
                ActionButton(1, 3, "Capítulo", "flag", "#0D9488", "obs", new() { ["operation"] = "createChapter" }),
                ActionButton(2, 0, "Mudo Mic", "mic_off", "#991B1B", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "input", ["operation"] = "toggleMute" }),
                ActionButton(2, 1, "Mudo Áudio", "volume_off", "#7F1D1D", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "toggleMute" }),
                ActionButton(2, 2, "Tempo Live", "schedule", "#334155", "timer", new() { ["mode"] = "stopwatch", ["operation"] = "toggle" }),
                InfoButton(2, 3, "Relógio", "schedule", "#1E293B", "clock"),
            },
        };

        private static DeckProfile BuildDiscord() => new()
        {
            Id = Guid.NewGuid().ToString(),
            Name = "Discord",
            Rows = 3,
            Columns = 4,
            AutoSwitchApps = new List<string> { "Discord" },
            Buttons = new List<DeckButton>
            {
                ActionButton(0, 0, "Mutar Mic", "mic_off", "#5865F2", "discord", new() { ["operation"] = "toggleMute" }),
                ActionButton(0, 1, "Ensurdecer", "volume_off", "#4752C4", "discord", new() { ["operation"] = "toggleDeafen" }),
                ActionButton(0, 2, "Modo de Voz", "headset_mic", "#3B82F6", "discord", new() { ["operation"] = "toggleVoiceMode" }),
                ActionButton(0, 3, "Sair da Call", "call_end", "#DC2626", "discord", new() { ["operation"] = "leaveChannel" }),
                ActionButton(1, 0, "Mic -", "mic", "#0F766E", "discord", new() { ["operation"] = "inputVolumeDown", ["delta"] = "10" }),
                ActionButton(1, 1, "Mic +", "mic", "#0D9488", "discord", new() { ["operation"] = "inputVolumeUp", ["delta"] = "10" }),
                ActionButton(1, 2, "Áudio -", "headphones", "#1D4ED8", "discord", new() { ["operation"] = "outputVolumeDown", ["delta"] = "10" }),
                ActionButton(1, 3, "Áudio +", "headphones", "#2563EB", "discord", new() { ["operation"] = "outputVolumeUp", ["delta"] = "10" }),
                ActionButton(2, 0, "Play / Pause", "play", "#334155", "media", new() { ["command"] = "playpause" }),
                InfoButton(2, 1, "Tocando", "music_note", "#1E293B", "now_playing", columnSpan: 2),
                InfoButton(2, 3, "Relógio", "schedule", "#1E293B", "clock"),
            },
        };

        private static DeckProfile BuildSpotify() => new()
        {
            Id = Guid.NewGuid().ToString(),
            Name = "Spotify",
            Rows = 3,
            Columns = 4,
            AutoSwitchApps = new List<string> { "Spotify" },
            Buttons = new List<DeckButton>
            {
                ActionButton(0, 0, "Anterior", "play", "#14532D", "spotify", new() { ["operation"] = "previous" }),
                ActionButton(0, 1, "Play / Pause", "play", "#1DB954", "spotify", new() { ["operation"] = "playPause" }),
                ActionButton(0, 2, "Próxima", "play", "#14532D", "spotify", new() { ["operation"] = "next" }),
                ActionButton(0, 3, "Curtir", "favorite", "#15803D", "spotify", new() { ["operation"] = "like" }),
                ActionButton(1, 0, "Aleatório", "graphic_eq", "#166534", "spotify", new() { ["operation"] = "shuffle" }),
                ActionButton(1, 1, "Repetir", "restart", "#166534", "spotify", new() { ["operation"] = "repeat" }),
                ActionButton(1, 2, "Vol -", "volume_up", "#0F766E", "spotify", new() { ["operation"] = "volume", ["step"] = "-10" }),
                ActionButton(1, 3, "Vol +", "volume_up", "#0D9488", "spotify", new() { ["operation"] = "volume", ["step"] = "10" }),
                InfoButton(2, 0, "Tocando", "music_note", "#1E293B", "now_playing", columnSpan: 3),
                InfoButton(2, 3, "Relógio", "schedule", "#1E293B", "clock"),
            },
        };

        private static DeckProfile BuildVsCode() => new()
        {
            Id = Guid.NewGuid().ToString(),
            Name = "VS Code",
            Rows = 3,
            Columns = 4,
            AutoSwitchApps = new List<string> { "Code" },
            Buttons = new List<DeckButton>
            {
                ActionButton(0, 0, "Paleta", "code", "#007ACC", "hotkey", new() { ["keys"] = "Ctrl+Shift+P" }),
                ActionButton(0, 1, "Abrir Arquivo", "folder", "#0284C7", "hotkey", new() { ["keys"] = "Ctrl+P" }),
                ActionButton(0, 2, "Barra Lateral", "web_asset", "#0369A1", "hotkey", new() { ["keys"] = "Ctrl+B" }),
                ActionButton(0, 3, "Salvar", "save", "#0F766E", "hotkey", new() { ["keys"] = "Ctrl+S" }),
                ActionButton(1, 0, "Comentar", "keyboard", "#4338CA", "hotkey", new() { ["keys"] = "Ctrl+/" }),
                ActionButton(1, 1, "Depurar", "play", "#15803D", "hotkey", new() { ["keys"] = "F5" }),
                ActionButton(1, 2, "Parar Debug", "pause", "#B91C1C", "hotkey", new() { ["keys"] = "Shift+F5" }),
                ActionButton(1, 3, "Buscar", "visibility", "#1D4ED8", "hotkey", new() { ["keys"] = "Ctrl+Shift+F" }),
                ActionButton(2, 0, "Definição", "link", "#334155", "hotkey", new() { ["keys"] = "F12" }),
                ActionButton(2, 1, "Desfazer", "keyboard", "#475569", "hotkey", new() { ["keys"] = "Ctrl+Z" }),
                ActionButton(2, 2, "Pomodoro", "timer", "#9333EA", "timer", new() { ["mode"] = "pomodoro", ["workMin"] = "25", ["breakMin"] = "5", ["operation"] = "toggle" }),
                InfoButton(2, 3, "Relógio", "schedule", "#1E293B", "clock"),
            },
        };

        private static DeckProfile BuildMediaAndAudio() => new()
        {
            Id = Guid.NewGuid().ToString(),
            Name = "Mídia e Áudio",
            Rows = 3,
            Columns = 4,
            Buttons = new List<DeckButton>
            {
                ActionButton(0, 0, "Anterior", "play", "#1E3A5F", "media", new() { ["command"] = "previous" }),
                ActionButton(0, 1, "Play / Pause", "play", "#2563EB", "media", new() { ["command"] = "playpause" }),
                ActionButton(0, 2, "Próxima", "play", "#1E3A5F", "media", new() { ["command"] = "next" }),
                ActionButton(0, 3, "Parar", "pause", "#334155", "media", new() { ["command"] = "stop" }),
                ActionButton(1, 0, "Vol -", "volume_up", "#0F766E", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "volumeDown", ["step"] = "5" }),
                ActionButton(1, 1, "Vol +", "volume_up", "#0D9488", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "volumeUp", ["step"] = "5" }),
                ActionButton(1, 2, "Mudo Áudio", "volume_off", "#991B1B", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "toggleMute" }),
                ActionButton(1, 3, "Mudo Mic", "mic_off", "#B91C1C", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "input", ["operation"] = "toggleMute" }),
                InfoButton(2, 0, "Tocando", "music_note", "#1E293B", "now_playing", columnSpan: 3),
                InfoButton(2, 3, "Relógio", "schedule", "#1E293B", "clock"),
            },
        };

        private static DeckProfile BuildProductivity() => new()
        {
            Id = Guid.NewGuid().ToString(),
            Name = "Atalhos de Produtividade",
            Rows = 3,
            Columns = 4,
            Buttons = new List<DeckButton>
            {
                ActionButton(0, 0, "Copiar", "keyboard", "#1D4ED8", "hotkey", new() { ["keys"] = "Ctrl+C" }),
                ActionButton(0, 1, "Colar", "keyboard", "#1D4ED8", "hotkey", new() { ["keys"] = "Ctrl+V" }),
                ActionButton(0, 2, "Desfazer", "keyboard", "#4338CA", "hotkey", new() { ["keys"] = "Ctrl+Z" }),
                ActionButton(0, 3, "Capturar Tela", "screenshot", "#0F766E", "hotkey", new() { ["keys"] = "PrtSc" }),
                ActionButton(1, 0, "Área de Trabalho", "computer", "#334155", "hotkey", new() { ["keys"] = "Win+D" }),
                ActionButton(1, 1, "Alternar Janela", "web_asset", "#334155", "hotkey", new() { ["keys"] = "Alt+Tab" }),
                ActionButton(1, 2, "Gerenciador", "memory", "#475569", "hotkey", new() { ["keys"] = "Ctrl+Shift+Esc" }),
                ActionButton(1, 3, "Mudo Mic", "mic_off", "#B91C1C", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "input", ["operation"] = "toggleMute" }),
                ActionButton(2, 0, "Pomodoro", "timer", "#9333EA", "timer", new() { ["mode"] = "pomodoro", ["workMin"] = "25", ["breakMin"] = "5", ["operation"] = "toggle" }),
                ActionButton(2, 1, "Timer 5m", "timer", "#7C3AED", "timer", new() { ["mode"] = "countdown", ["durationMin"] = "5", ["operation"] = "toggle" }),
                ActionButton(2, 2, "Cronômetro", "schedule", "#6D28D9", "timer", new() { ["mode"] = "stopwatch", ["operation"] = "toggle" }),
                InfoButton(2, 3, "Relógio", "schedule", "#1E293B", "clock"),
            },
        };

        private static DeckProfile BuildStreaming() => new()
        {
            Id = Guid.NewGuid().ToString(),
            Name = "Controles de Live",
            Rows = 3,
            Columns = 4,
            Buttons = new List<DeckButton>
            {
                ActionButton(0, 0, "Mudo Mic", "mic_off", "#DC2626", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "input", ["operation"] = "toggleMute" }),
                ActionButton(0, 1, "Mudo Áudio", "volume_off", "#991B1B", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "toggleMute" }),
                ActionButton(0, 2, "Transmitir", "videocam", "#2563EB", "obs", new() { ["operation"] = "toggleStream" }),
                ActionButton(0, 3, "Gravar", "movie", "#1D4ED8", "obs", new() { ["operation"] = "toggleRecord" }),
                ActionButton(1, 0, "Play / Pause", "play", "#0F766E", "media", new() { ["command"] = "playpause" }),
                ActionButton(1, 1, "Próxima", "play", "#0D9488", "media", new() { ["command"] = "next" }),
                ActionButton(1, 2, "Pausa 5m", "timer", "#7C3AED", "timer", new() { ["mode"] = "countdown", ["durationMin"] = "5", ["operation"] = "toggle" }),
                ActionButton(1, 3, "Contador", "flag", "#9333EA", "timer", new() { ["mode"] = "counter", ["operation"] = "increment", ["step"] = "1" }),
                InfoButton(2, 0, "Tocando", "music_note", "#1E293B", "now_playing", columnSpan: 2),
                ActionButton(2, 2, "Tempo Live", "schedule", "#334155", "timer", new() { ["mode"] = "stopwatch", ["operation"] = "toggle" }),
                InfoButton(2, 3, "Relógio", "schedule", "#1E293B", "clock"),
            },
        };

        private static DeckProfile BuildSystemMonitor() => new()
        {
            Id = Guid.NewGuid().ToString(),
            Name = "Monitor do Sistema",
            Rows = 3,
            Columns = 4,
            Buttons = new List<DeckButton>
            {
                InfoButton(0, 0, "CPU", "memory", "#1E293B", "cpu_monitor"),
                InfoButton(0, 1, "RAM", "memory", "#1E293B", "memory_monitor"),
                InfoButton(0, 2, "GPU", "gamepad", "#1E293B", "gpu_monitor"),
                InfoButton(0, 3, "Temperatura", "thermostat", "#1E293B", "temp_monitor"),
                InfoButton(1, 0, "Rede", "wifi", "#1E293B", "network_monitor"),
                InfoButton(1, 1, "Relógio", "schedule", "#1E293B", "clock"),
                InfoButton(1, 2, "Tocando", "music_note", "#1E293B", "now_playing", columnSpan: 2),
                ActionButton(2, 0, "Vol -", "volume_up", "#0F766E", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "volumeDown", ["step"] = "5" }),
                ActionButton(2, 1, "Vol +", "volume_up", "#0D9488", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "volumeUp", ["step"] = "5" }),
                ActionButton(2, 2, "Mudo Áudio", "volume_off", "#991B1B", "mixer", new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "toggleMute" }),
                ActionButton(2, 3, "Gerenciador", "computer", "#334155", "hotkey", new() { ["keys"] = "Ctrl+Shift+Esc" }),
            },
        };

        private static DeckButton ActionButton(
            int row,
            int column,
            string label,
            string iconName,
            string backgroundColor,
            string actionType,
            Dictionary<string, string> parameters) => new()
            {
                Id = Guid.NewGuid().ToString(),
                Row = row,
                Column = column,
                Label = label,
                IconName = iconName,
                BackgroundColor = backgroundColor,
                Action = new DeckAction
                {
                    Type = actionType,
                    Parameters = parameters,
                },
            };

        private static DeckButton InfoButton(
            int row,
            int column,
            string label,
            string iconName,
            string backgroundColor,
            string dynamicType,
            int columnSpan = 1,
            Dictionary<string, string>? dynamicParameters = null) => new()
            {
                Id = Guid.NewGuid().ToString(),
                Row = row,
                Column = column,
                ColumnSpan = columnSpan,
                Label = label,
                IconName = iconName,
                BackgroundColor = backgroundColor,
                DynamicType = dynamicType,
                DynamicParameters = dynamicParameters,
            };
    }
}
