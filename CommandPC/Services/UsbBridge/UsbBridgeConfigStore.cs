using System;
using System.IO;
using System.Text.Json;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    internal sealed class UsbBridgeConfig
    {
        public bool Enabled { get; set; }
        public string? CustomAdbPath { get; set; }
    }

    internal sealed class UsbBridgeConfigStore
    {
        private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

        private readonly string _configPath;
        private readonly ILogger? _logger;

        public UsbBridgeConfigStore(string configPath, ILogger? logger = null)
        {
            _configPath = configPath;
            _logger = logger;
        }

        public UsbBridgeConfig Load()
        {
            try
            {
                if (!File.Exists(_configPath))
                {
                    return new UsbBridgeConfig { Enabled = false };
                }

                var json = File.ReadAllText(_configPath);
                return JsonSerializer.Deserialize<UsbBridgeConfig>(json) ?? new UsbBridgeConfig { Enabled = false };
            }
#pragma warning disable CA1031 // Corrupt config falls back safely to opt-in disabled default
            catch
            {
                return new UsbBridgeConfig { Enabled = false };
            }
#pragma warning restore CA1031
        }

        public void Save(bool enabled, string? customAdbPath)
        {
            try
            {
                var dir = Path.GetDirectoryName(_configPath);
                if (!string.IsNullOrEmpty(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                var payload = JsonSerializer.Serialize(new UsbBridgeConfig
                {
                    Enabled = enabled,
                    CustomAdbPath = customAdbPath,
                }, JsonOpts);
                File.WriteAllText(_configPath, payload);
            }
#pragma warning disable CA1031 // Best-effort config persistence
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "USB Bridge: falha ao salvar configuração.");
            }
#pragma warning restore CA1031
        }
    }
}
