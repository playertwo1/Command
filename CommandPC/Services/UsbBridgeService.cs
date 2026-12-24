using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public enum UsbBridgeStatusKind
    {
        Disabled,
        AdbMissing,
        WaitingForDevice,
        WaitingForAuthorization,
        Connected,
        Error,
    }

    public sealed record UsbBridgeStatus(
        bool Enabled,
        bool AdbAvailable,
        string? AdbPath,
        int UsbControlPort,
        int ForwardedDeviceCount,
        int UnauthorizedDeviceCount,
        UsbBridgeStatusKind Kind,
        string? LastError = null);

    public sealed record AdbProcessResult(
        int ExitCode,
        string StandardOutput,
        string StandardError,
        bool TimedOut = false);

    public sealed record AdbDeviceEntry(string Serial, string State);

    public interface IAdbProcessRunner
    {
        Task<AdbProcessResult> RunAsync(
            string adbPath,
            IReadOnlyList<string> arguments,
            TimeSpan timeout,
            CancellationToken cancellationToken);
    }

    public sealed class ProcessAdbRunner : IAdbProcessRunner
    {
        public async Task<AdbProcessResult> RunAsync(
            string adbPath,
            IReadOnlyList<string> arguments,
            TimeSpan timeout,
            CancellationToken cancellationToken)
        {
            var psi = new ProcessStartInfo
            {
                FileName = adbPath,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
            };
            foreach (var arg in arguments)
            {
                psi.ArgumentList.Add(arg);
            }

            using var process = new Process { StartInfo = psi };
            if (!process.Start())
            {
                return new AdbProcessResult(-1, string.Empty, "Failed to start adb process.");
            }

            var stdoutTask = process.StandardOutput.ReadToEndAsync(cancellationToken);
            var stderrTask = process.StandardError.ReadToEndAsync(cancellationToken);

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeoutCts.CancelAfter(timeout);

            try
            {
                await process.WaitForExitAsync(timeoutCts.Token).ConfigureAwait(false);
                var stdout = await stdoutTask.ConfigureAwait(false);
                var stderr = await stderrTask.ConfigureAwait(false);
                return new AdbProcessResult(process.ExitCode, stdout, stderr);
            }
            catch (OperationCanceledException)
            {
                TryKillProcessTree(process);
                if (cancellationToken.IsCancellationRequested)
                {
                    throw;
                }
                return new AdbProcessResult(-1, string.Empty, "ADB command timed out.", TimedOut: true);
            }
        }

        private static void TryKillProcessTree(Process process)
        {
            try
            {
                if (!process.HasExited)
                {
                    process.Kill(entireProcessTree: true);
                }
            }
#pragma warning disable CA1031 // Best-effort cleanup to prevent orphan adb processes
            catch { }
#pragma warning restore CA1031
        }
    }

    public interface IUsbBridgeService
    {
        event Action<UsbBridgeStatus>? StateChanged;

        UsbBridgeStatus GetStatus();

        string? FindAdbPath(string? customPath = null);

        Task<UsbBridgeStatus> SetEnabledAsync(bool enabled, CancellationToken cancellationToken = default);

        Task<UsbBridgeStatus> SetCustomAdbPathAsync(string? adbPath, CancellationToken cancellationToken = default);
    }

    /// <summary>
    /// Ponte USB opt-in via <c>adb reverse</c> na porta HTTPS dedicada 4789 (127.0.0.1:4789).
    /// Desativada por padrão: nunca invoca <c>adb.exe</c> sem consentimento explícito do usuário,
    /// nunca baixa binários da internet e redige seriais de dispositivos Android nos logs.
    /// </summary>
    public sealed class UsbBridgeService : IUsbBridgeService, IHostedService, IDisposable
    {
        private static readonly TimeSpan DefaultPollInterval = TimeSpan.FromSeconds(3);
        private static readonly TimeSpan CommandTimeout = TimeSpan.FromSeconds(5);
        private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

        private sealed class UsbBridgeConfig
        {
            public bool Enabled { get; set; }
            public string? CustomAdbPath { get; set; }
        }

        private readonly ILogger<UsbBridgeService> _logger;
        private readonly IAdbProcessRunner _runner;
        private readonly Func<string?, string?> _adbLocator;
        private readonly string _configPath;
        private readonly TimeSpan _pollInterval;
        private readonly SemaphoreSlim _syncLock = new(1, 1);
        private readonly HashSet<string> _forwardedSerials = new(StringComparer.Ordinal);
        private readonly object _statusGate = new();

        private CancellationTokenSource? _loopCts;
        private Task? _loopTask;
        private bool _enabled;
        private string? _customAdbPath;
        private string? _resolvedAdbPath;
        private UsbBridgeStatus _status;
        private bool _disposed;

        public event Action<UsbBridgeStatus>? StateChanged;

        public UsbBridgeService(ILogger<UsbBridgeService> logger)
            : this(
                logger,
                new ProcessAdbRunner(),
                adbLocator: null,
                configPath: Path.Combine(AppPaths.LocalDir, "usb-bridge.json"),
                pollInterval: DefaultPollInterval)
        {
        }

        internal UsbBridgeService(
            ILogger<UsbBridgeService> logger,
            IAdbProcessRunner runner,
            Func<string?, string?>? adbLocator = null,
            string? configPath = null,
            TimeSpan? pollInterval = null)
        {
            _logger = logger;
            _runner = runner;
            _adbLocator = adbLocator ?? DefaultFindAdbPath;
            _configPath = configPath ?? Path.Combine(AppPaths.LocalDir, "usb-bridge.json");
            _pollInterval = pollInterval ?? DefaultPollInterval;

            var cfg = LoadConfig(_configPath);
            _enabled = cfg.Enabled;
            _customAdbPath = NormalizeOptionalPath(cfg.CustomAdbPath);
            _resolvedAdbPath = _enabled ? _adbLocator(_customAdbPath) : null;
            _status = BuildStatus(
                enabled: _enabled,
                adbPath: _resolvedAdbPath,
                forwardedCount: 0,
                unauthorizedCount: 0,
                lastError: null);
        }

        public UsbBridgeStatus GetStatus()
        {
            lock (_statusGate)
            {
                return _status;
            }
        }

        public string? FindAdbPath(string? customPath = null) =>
            _adbLocator(NormalizeOptionalPath(customPath) ?? _customAdbPath);

        public async Task StartAsync(CancellationToken cancellationToken)
        {
            if (!_enabled)
            {
                return;
            }

            await SyncOnceAsync(cancellationToken).ConfigureAwait(false);
            StartPollingLoop();
        }

        public async Task StopAsync(CancellationToken cancellationToken)
        {
            await StopPollingLoopAsync().ConfigureAwait(false);
            await RemoveAllReverseRulesAsync(cancellationToken).ConfigureAwait(false);
        }

        public async Task<UsbBridgeStatus> SetEnabledAsync(bool enabled, CancellationToken cancellationToken = default)
        {
            if (enabled)
            {
                _enabled = true;
                SaveConfig();
                await SyncOnceAsync(cancellationToken).ConfigureAwait(false);
                StartPollingLoop();
            }
            else
            {
                _enabled = false;
                SaveConfig();
                await StopPollingLoopAsync().ConfigureAwait(false);
                await RemoveAllReverseRulesAsync(cancellationToken).ConfigureAwait(false);
                PublishStatus(BuildStatus(
                    enabled: false,
                    adbPath: _resolvedAdbPath,
                    forwardedCount: 0,
                    unauthorizedCount: 0,
                    lastError: null));
            }

            return GetStatus();
        }

        public async Task<UsbBridgeStatus> SetCustomAdbPathAsync(string? adbPath, CancellationToken cancellationToken = default)
        {
            _customAdbPath = NormalizeOptionalPath(adbPath);
            SaveConfig();

            if (_enabled)
            {
                await SyncOnceAsync(cancellationToken).ConfigureAwait(false);
            }
            else
            {
                var found = _adbLocator(_customAdbPath);
                _resolvedAdbPath = found;
                PublishStatus(BuildStatus(
                    enabled: false,
                    adbPath: found,
                    forwardedCount: 0,
                    unauthorizedCount: 0,
                    lastError: null));
            }

            return GetStatus();
        }

        internal async Task SyncOnceAsync(CancellationToken cancellationToken = default)
        {
            await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                if (!_enabled)
                {
                    return;
                }

                var adbPath = _adbLocator(_customAdbPath);
                _resolvedAdbPath = adbPath;
                if (string.IsNullOrWhiteSpace(adbPath))
                {
                    _forwardedSerials.Clear();
                    PublishStatus(BuildStatus(
                        enabled: true,
                        adbPath: null,
                        forwardedCount: 0,
                        unauthorizedCount: 0,
                        lastError: null));
                    return;
                }

                var listResult = await _runner.RunAsync(
                    adbPath,
                    new[] { "devices" },
                    CommandTimeout,
                    cancellationToken).ConfigureAwait(false);

                if (listResult.TimedOut || listResult.ExitCode != 0)
                {
                    var sanitizedErr = SanitizeAdbOutput(listResult.StandardError, _forwardedSerials);
                    _logger.LogWarning("USB Bridge: falha ao consultar dispositivos ADB (exit={ExitCode}, timeout={TimedOut}): {Error}",
                        listResult.ExitCode, listResult.TimedOut, sanitizedErr);
                    PublishStatus(BuildStatus(
                        enabled: true,
                        adbPath: adbPath,
                        forwardedCount: _forwardedSerials.Count,
                        unauthorizedCount: 0,
                        lastError: string.IsNullOrWhiteSpace(sanitizedErr) ? "ADB error" : sanitizedErr));
                    return;
                }

                var devices = ParseDevicesOutput(listResult.StandardOutput);
                var authorizedSerials = devices
                    .Where(d => string.Equals(d.State, "device", StringComparison.OrdinalIgnoreCase))
                    .Select(d => d.Serial)
                    .ToHashSet(StringComparer.Ordinal);
                var unauthorizedCount = devices.Count(d =>
                    string.Equals(d.State, "unauthorized", StringComparison.OrdinalIgnoreCase));

                // Remove regras de dispositivos desconectados ou não mais autorizados.
                var detached = _forwardedSerials.Where(s => !authorizedSerials.Contains(s)).ToList();
                foreach (var serial in detached)
                {
                    await RemoveReverseForSerialAsync(adbPath, serial, cancellationToken).ConfigureAwait(false);
                    _forwardedSerials.Remove(serial);
                    _logger.LogInformation("USB Bridge: dispositivo desconectado ({DeviceTag}); encaminhamento removido.",
                        RedactSerial(serial));
                }

                // Garante reverse tcp:4789 tcp:4789 para cada dispositivo autorizado.
                string? lastError = null;
                foreach (var serial in authorizedSerials)
                {
                    var alreadyForwarded = _forwardedSerials.Contains(serial);
                    var reverseResult = await _runner.RunAsync(
                        adbPath,
                        new[]
                        {
                            "-s",
                            serial,
                            "reverse",
                            $"tcp:{PairingInfo.UsbControlPort}",
                            $"tcp:{PairingInfo.UsbControlPort}",
                        },
                        CommandTimeout,
                        cancellationToken).ConfigureAwait(false);

                    if (!reverseResult.TimedOut && reverseResult.ExitCode == 0)
                    {
                        if (!alreadyForwarded)
                        {
                            _forwardedSerials.Add(serial);
                            _logger.LogInformation("USB Bridge: túnel HTTPS USB ativo na porta {Port} para {DeviceTag}.",
                                PairingInfo.UsbControlPort, RedactSerial(serial));
                        }
                    }
                    else
                    {
                        _forwardedSerials.Remove(serial);
                        lastError = SanitizeAdbOutput(reverseResult.StandardError, authorizedSerials);
                        _logger.LogWarning("USB Bridge: falha ao aplicar adb reverse na porta {Port} para {DeviceTag} (exit={ExitCode}): {Error}",
                            PairingInfo.UsbControlPort, RedactSerial(serial), reverseResult.ExitCode, lastError);
                    }
                }

                PublishStatus(BuildStatus(
                    enabled: true,
                    adbPath: adbPath,
                    forwardedCount: _forwardedSerials.Count,
                    unauthorizedCount: unauthorizedCount,
                    lastError: _forwardedSerials.Count == 0 ? lastError : null));
            }
            catch (OperationCanceledException)
            {
                // Encerramento normal ou desativação.
            }
#pragma warning disable CA1031 // Poll loop must never crash the host process
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "USB Bridge: erro inesperado ao sincronizar dispositivos ADB.");
                PublishStatus(BuildStatus(
                    enabled: _enabled,
                    adbPath: _resolvedAdbPath,
                    forwardedCount: _forwardedSerials.Count,
                    unauthorizedCount: 0,
                    lastError: SensitiveTextSanitizer.SanitizeText(ex.Message)));
            }
#pragma warning restore CA1031
            finally
            {
                _syncLock.Release();
            }
        }

        private void StartPollingLoop()
        {
            if (_loopCts != null && !_loopCts.IsCancellationRequested)
            {
                return;
            }

            _loopCts?.Dispose();
            _loopCts = new CancellationTokenSource();
            var ct = _loopCts.Token;
            _loopTask = Task.Run(async () =>
            {
                using var periodic = new PeriodicTimer(_pollInterval);
                try
                {
                    while (await periodic.WaitForNextTickAsync(ct).ConfigureAwait(false))
                    {
                        if (!_enabled) break;
                        await SyncOnceAsync(ct).ConfigureAwait(false);
                    }
                }
                catch (OperationCanceledException)
                {
                    // Cancelamento esperado.
                }
            }, ct);
        }

        private async Task StopPollingLoopAsync()
        {
            var cts = _loopCts;
            var task = _loopTask;
            _loopCts = null;
            _loopTask = null;

            if (cts != null)
            {
                try { cts.Cancel(); }
                catch (ObjectDisposedException) { }
            }

            if (task != null)
            {
                try
                {
                    await task.ConfigureAwait(false);
                }
                catch (OperationCanceledException) { }
            }

            cts?.Dispose();
        }

        private async Task RemoveAllReverseRulesAsync(CancellationToken cancellationToken)
        {
            await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                if (_forwardedSerials.Count == 0)
                {
                    return;
                }

                var adbPath = _resolvedAdbPath ?? _adbLocator(_customAdbPath);
                var serials = _forwardedSerials.ToList();
                _forwardedSerials.Clear();

                if (string.IsNullOrWhiteSpace(adbPath))
                {
                    return;
                }

                foreach (var serial in serials)
                {
                    await RemoveReverseForSerialAsync(adbPath, serial, cancellationToken).ConfigureAwait(false);
                    _logger.LogInformation("USB Bridge: encaminhamento USB removido para {DeviceTag}.",
                        RedactSerial(serial));
                }
            }
            catch (OperationCanceledException)
            {
                // Encerramento interrompido.
            }
            finally
            {
                _syncLock.Release();
            }
        }

        private async Task RemoveReverseForSerialAsync(string adbPath, string serial, CancellationToken cancellationToken)
        {
            try
            {
                await _runner.RunAsync(
                    adbPath,
                    new[]
                    {
                        "-s",
                        serial,
                        "reverse",
                        "--remove",
                        $"tcp:{PairingInfo.UsbControlPort}",
                    },
                    CommandTimeout,
                    cancellationToken).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                throw;
            }
#pragma warning disable CA1031 // Best-effort cleanup when device is already unplugged
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "USB Bridge: falha ignorada ao remover reverse para {DeviceTag}.",
                    RedactSerial(serial));
            }
#pragma warning restore CA1031
        }

        private void PublishStatus(UsbBridgeStatus next)
        {
            bool changed;
            lock (_statusGate)
            {
                changed = !EqualityComparer<UsbBridgeStatus>.Default.Equals(_status, next);
                _status = next;
            }

            if (changed)
            {
                StateChanged?.Invoke(next);
            }
        }

        private static UsbBridgeStatus BuildStatus(
            bool enabled,
            string? adbPath,
            int forwardedCount,
            int unauthorizedCount,
            string? lastError)
        {
            var adbAvailable = !string.IsNullOrWhiteSpace(adbPath);
            UsbBridgeStatusKind kind;
            if (!enabled)
            {
                kind = UsbBridgeStatusKind.Disabled;
            }
            else if (!adbAvailable)
            {
                kind = UsbBridgeStatusKind.AdbMissing;
            }
            else if (forwardedCount > 0)
            {
                kind = UsbBridgeStatusKind.Connected;
            }
            else if (unauthorizedCount > 0)
            {
                kind = UsbBridgeStatusKind.WaitingForAuthorization;
            }
            else if (!string.IsNullOrWhiteSpace(lastError))
            {
                kind = UsbBridgeStatusKind.Error;
            }
            else
            {
                kind = UsbBridgeStatusKind.WaitingForDevice;
            }

            return new UsbBridgeStatus(
                Enabled: enabled,
                AdbAvailable: adbAvailable,
                AdbPath: adbPath,
                UsbControlPort: PairingInfo.UsbControlPort,
                ForwardedDeviceCount: forwardedCount,
                UnauthorizedDeviceCount: unauthorizedCount,
                Kind: kind,
                LastError: lastError);
        }

        public static string FormatStatusText(UsbBridgeStatus status) => status.Kind switch
        {
            UsbBridgeStatusKind.Disabled => L.Ui("USB: desativado"),
            UsbBridgeStatusKind.AdbMissing => L.Ui("USB: adb.exe não encontrado"),
            UsbBridgeStatusKind.WaitingForDevice => L.Ui("USB: aguardando celular…"),
            UsbBridgeStatusKind.WaitingForAuthorization => L.Ui("USB: autorize a depuração USB no celular"),
            UsbBridgeStatusKind.Connected => L.Ui("USB: conectado ({count} dispositivo(s))", ("count", status.ForwardedDeviceCount)),
            _ => L.Ui("USB: erro no ADB"),
        };

        /// <summary>
        /// Redige o número de série de um dispositivo Android para um identificador opaco e estável
        /// nos logs, sem expor o serial real.
        /// </summary>
        public static string RedactSerial(string? serial)
        {
            if (string.IsNullOrWhiteSpace(serial))
            {
                return "[REDACTED]";
            }

            var hash = SHA256.HashData(Encoding.UTF8.GetBytes(serial.Trim()));
            var shortHex = Convert.ToHexString(hash.AsSpan(0, 4)).ToLowerInvariant();
            return $"usb-{shortHex}";
        }

        internal static string SanitizeAdbOutput(string? raw, IEnumerable<string> knownSerials)
        {
            if (string.IsNullOrWhiteSpace(raw))
            {
                return string.Empty;
            }

            var sanitized = raw.Trim();
            foreach (var serial in knownSerials)
            {
                if (!string.IsNullOrWhiteSpace(serial))
                {
                    sanitized = sanitized.Replace(serial, RedactSerial(serial), StringComparison.OrdinalIgnoreCase);
                }
            }

            return SensitiveTextSanitizer.SanitizeText(sanitized);
        }

        internal static IReadOnlyList<AdbDeviceEntry> ParseDevicesOutput(string? output)
        {
            var result = new List<AdbDeviceEntry>();
            if (string.IsNullOrWhiteSpace(output))
            {
                return result;
            }

            var lines = output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (var rawLine in lines)
            {
                var line = rawLine.Trim();
                if (string.IsNullOrEmpty(line)
                    || line.StartsWith("List of devices", StringComparison.OrdinalIgnoreCase)
                    || line.StartsWith("*", StringComparison.Ordinal))
                {
                    continue;
                }

                var parts = line.Split(new[] { '\t', ' ' }, StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 2)
                {
                    continue;
                }

                result.Add(new AdbDeviceEntry(parts[0].Trim(), parts[1].Trim()));
            }

            return result;
        }

        internal static string? DefaultFindAdbPath(string? customPath)
        {
            var exeName = OperatingSystem.IsWindows() ? "adb.exe" : "adb";

            if (!string.IsNullOrWhiteSpace(customPath))
            {
                var trimmed = customPath.Trim();
                if (File.Exists(trimmed)
                    && string.Equals(Path.GetFileName(trimmed), exeName, StringComparison.OrdinalIgnoreCase))
                {
                    return trimmed;
                }
            }

            // 1. Procura no PATH do sistema.
            var pathEnv = Environment.GetEnvironmentVariable("PATH");
            if (!string.IsNullOrWhiteSpace(pathEnv))
            {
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
                        // Ignora entradas inválidas no PATH.
                    }
                }
            }

            // 2. Pastas padrão do Android SDK.
            foreach (var candidate in GetStandardSdkAdbCandidates(exeName))
            {
                if (File.Exists(candidate))
                {
                    return candidate;
                }
            }

            return null;
        }

        internal static IEnumerable<string> GetStandardSdkAdbCandidates(string exeName)
        {
            var envRoots = new[]
            {
                Environment.GetEnvironmentVariable("ANDROID_HOME"),
                Environment.GetEnvironmentVariable("ANDROID_SDK_ROOT"),
            };

            foreach (var root in envRoots)
            {
                if (!string.IsNullOrWhiteSpace(root))
                {
                    yield return Path.Combine(root.Trim(), "platform-tools", exeName);
                }
            }

            var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!string.IsNullOrWhiteSpace(localAppData))
            {
                yield return Path.Combine(localAppData, "Android", "Sdk", "platform-tools", exeName);
            }

            if (OperatingSystem.IsWindows())
            {
                var progX86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
                if (!string.IsNullOrWhiteSpace(progX86))
                {
                    yield return Path.Combine(progX86, "Android", "android-sdk", "platform-tools", exeName);
                }

                var prog = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
                if (!string.IsNullOrWhiteSpace(prog))
                {
                    yield return Path.Combine(prog, "Android", "android-sdk", "platform-tools", exeName);
                }
            }
        }

        private static string? NormalizeOptionalPath(string? value) =>
            string.IsNullOrWhiteSpace(value) ? null : value.Trim();

        private static UsbBridgeConfig LoadConfig(string configPath)
        {
            try
            {
                if (!File.Exists(configPath))
                {
                    return new UsbBridgeConfig { Enabled = false };
                }

                var json = File.ReadAllText(configPath);
                return JsonSerializer.Deserialize<UsbBridgeConfig>(json) ?? new UsbBridgeConfig { Enabled = false };
            }
#pragma warning disable CA1031 // Corrupt config falls back safely to opt-in disabled default
            catch
            {
                return new UsbBridgeConfig { Enabled = false };
            }
#pragma warning restore CA1031
        }

        private void SaveConfig()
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
                    Enabled = _enabled,
                    CustomAdbPath = _customAdbPath,
                }, JsonOpts);
                File.WriteAllText(_configPath, payload);
            }
#pragma warning disable CA1031 // Best-effort config persistence
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "USB Bridge: falha ao salvar configuração.");
            }
#pragma warning restore CA1031
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            _loopCts?.Cancel();
            _loopCts?.Dispose();
            _syncLock.Dispose();
        }
    }
}
