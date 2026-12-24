using System;
using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public record UsbBridgeStatus(
        bool Enabled,
        string State,
        int Port,
        string? AdbPath,
        string? LastError,
        DateTimeOffset? LastCheckedUtc);

    /// <summary>
    /// Ponte USB opt-in via `adb reverse tcp:4789 tcp:4789` (desativada por padrão).
    /// Quando ativada pelo usuário na bandeja, mantém o túnel loopback dedicado para
    /// o listener HTTPS exclusivo da porta 4789 (autenticação PairedDevice-only).
    /// </summary>
    public sealed class UsbBridgeService : BackgroundService
    {
        private readonly ILogger<UsbBridgeService> _logger;
        private readonly string _configPath;
        private readonly object _lock = new();
        private bool _enabled;
        private string _state = "disabled";
        private string? _adbPath;
        private string? _lastError;
        private DateTimeOffset? _lastCheckedUtc;

        private sealed class UsbBridgeConfig
        {
            public bool Enabled { get; set; }
        }

        public UsbBridgeService(ILogger<UsbBridgeService> logger)
        {
            _logger = logger;
            _configPath = Path.Combine(AppPaths.RoamingDir, "usb_bridge.json");
            _enabled = LoadEnabledFlag();
            _state = _enabled ? "starting" : "disabled";
        }

        public bool IsEnabled
        {
            get { lock (_lock) return _enabled; }
        }

        public UsbBridgeStatus GetStatus()
        {
            lock (_lock)
            {
                return new UsbBridgeStatus(
                    _enabled,
                    _state,
                    PairingInfo.UsbBridgePort,
                    _adbPath,
                    _lastError,
                    _lastCheckedUtc);
            }
        }

        public void SetEnabled(bool enabled)
        {
            lock (_lock)
            {
                _enabled = enabled;
                _state = enabled ? "starting" : "disabled";
                _lastError = null;
            }
            SaveEnabledFlag(enabled);

            if (!enabled)
            {
                _ = Task.Run(() => TryRemoveReverse());
            }
        }

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            while (!stoppingToken.IsCancellationRequested)
            {
                if (IsEnabled)
                {
                    await RefreshTunnelAsync(stoppingToken).ConfigureAwait(false);
                }

                try
                {
                    await Task.Delay(TimeSpan.FromSeconds(5), stoppingToken).ConfigureAwait(false);
                }
                catch (OperationCanceledException)
                {
                    break;
                }
            }
        }

        internal async Task RefreshTunnelAsync(CancellationToken cancellationToken)
        {
            var adb = FindAdbPath();
            if (string.IsNullOrEmpty(adb))
            {
                lock (_lock)
                {
                    _adbPath = null;
                    _state = "adb_not_found";
                    _lastError = "adb.exe não encontrado no PATH nem no Android SDK.";
                    _lastCheckedUtc = DateTimeOffset.UtcNow;
                }
                return;
            }

            var port = PairingInfo.UsbBridgePort;
            var (exitCode, stderr) = await RunAdbAsync(adb, $"reverse tcp:{port} tcp:{port}", cancellationToken)
                .ConfigureAwait(false);

            lock (_lock)
            {
                _adbPath = adb;
                _lastCheckedUtc = DateTimeOffset.UtcNow;
                if (exitCode == 0)
                {
                    _state = "connected";
                    _lastError = null;
                }
                else
                {
                    _state = "waiting_for_device";
                    _lastError = string.IsNullOrWhiteSpace(stderr)
                        ? "Nenhum dispositivo Android conectado via USB."
                        : stderr.Trim();
                }
            }
        }

        private void TryRemoveReverse()
        {
            var adb = FindAdbPath();
            if (string.IsNullOrEmpty(adb))
            {
                return;
            }

            try
            {
                _ = RunAdbAsync(adb, $"reverse --remove tcp:{PairingInfo.UsbBridgePort}", CancellationToken.None)
                    .GetAwaiter().GetResult();
            }
#pragma warning disable CA1031 // Best-effort cleanup of adb reverse mapping on disable.
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "Falha ao remover adb reverse na desativação da ponte USB");
            }
#pragma warning restore CA1031
        }

        private static async Task<(int exitCode, string stderr)> RunAdbAsync(
            string adbPath,
            string arguments,
            CancellationToken cancellationToken)
        {
            try
            {
                using var proc = new Process();
                proc.StartInfo = new ProcessStartInfo
                {
                    FileName = adbPath,
                    Arguments = arguments,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                };
                if (!proc.Start())
                {
                    return (-1, "Não foi possível iniciar o adb.");
                }

                var stderrTask = proc.StandardError.ReadToEndAsync(cancellationToken);
                using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                timeoutCts.CancelAfter(TimeSpan.FromSeconds(4));
                await proc.WaitForExitAsync(timeoutCts.Token).ConfigureAwait(false);
                var stderr = await stderrTask.ConfigureAwait(false);
                return (proc.ExitCode, stderr);
            }
#pragma warning disable CA1031 // External adb invocation may fail or time out without affecting host stability.
            catch (Exception ex)
            {
                return (-1, ex.Message);
            }
#pragma warning restore CA1031
        }

        private static string? FindAdbPath()
        {
            var exeName = OperatingSystem.IsWindows() ? "adb.exe" : "adb";
            var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? string.Empty;
            foreach (var dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
            {
                try
                {
                    var candidate = Path.Combine(dir.Trim(), exeName);
                    if (File.Exists(candidate))
                    {
                        return candidate;
                    }
                }
                catch (ArgumentException)
                {
                }
            }

            var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!string.IsNullOrEmpty(localAppData))
            {
                var sdkCandidate = Path.Combine(localAppData, "Android", "Sdk", "platform-tools", exeName);
                if (File.Exists(sdkCandidate))
                {
                    return sdkCandidate;
                }
            }

            return null;
        }

        private bool LoadEnabledFlag()
        {
            try
            {
                if (!File.Exists(_configPath)) return false;
                var json = File.ReadAllText(_configPath);
                var cfg = JsonSerializer.Deserialize<UsbBridgeConfig>(json);
                return cfg?.Enabled ?? false;
            }
#pragma warning disable CA1031 // Corrupted or missing optional config defaults safely to disabled.
            catch (Exception)
            {
                return false;
            }
#pragma warning restore CA1031
        }

        private void SaveEnabledFlag(bool enabled)
        {
            try
            {
                var dir = Path.GetDirectoryName(_configPath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                File.WriteAllText(_configPath, JsonSerializer.Serialize(new UsbBridgeConfig { Enabled = enabled }));
            }
#pragma warning disable CA1031 // Best-effort persistence of opt-in USB bridge toggle.
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Não foi possível salvar preferência da ponte USB");
            }
#pragma warning restore CA1031
        }
    }
}
