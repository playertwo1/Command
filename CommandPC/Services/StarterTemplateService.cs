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
            Func<DeckProfile> BuildProfile);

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
                "streaming",
                "Controles de Live",
                "Mudo de microfone e áudio, mídia, cronômetro, contador e atalhos rápidos.",
                "Streaming",
                "videocam",
                BuildStreaming),
            new(
                "system-monitor",
                "Monitor do Sistema",
                "CPU, memória, GPU, rede, temperatura, relógio e controle rápido de áudio.",
                "Sistema",
                "memory",
                BuildSystemMonitor),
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
                ActionButton(0, 2, "Cena 1 (F9)", "videocam", "#2563EB", "hotkey", new() { ["keys"] = "F9" }),
                ActionButton(0, 3, "Cena 2 (F10)", "videocam", "#1D4ED8", "hotkey", new() { ["keys"] = "F10" }),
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
