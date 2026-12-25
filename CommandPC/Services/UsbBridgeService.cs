using System;
using System.Collections.Generic;
using System.ComponentModel;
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
        private static readonly TimeSpan DefaultMissingAdbProbeInterval = TimeSpan.FromSeconds(30);
        private static readonly TimeSpan DefaultReverseVerifyInterval = TimeSpan.FromSeconds(30);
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
        private readonly Func<DateTimeOffset> _utcNowProvider;
        private readonly Func<string, bool> _fileExists;
        private readonly string _configPath;
        private readonly TimeSpan _pollInterval;
        private readonly TimeSpan _missingAdbProbeInterval;
        private readonly TimeSpan _reverseVerifyInterval;
        private readonly SemaphoreSlim _syncLock = new(1, 1);
        private readonly HashSet<string> _forwardedSerials = new(StringComparer.Ordinal);
        private readonly object _statusGate = new();

        private CancellationTokenSource? _loopCts;
        private Task? _loopTask;
        private CancellationTokenSource? _activeCycleCts;
        private long _stateGeneration;
        private bool _enabled;
        private string? _customAdbPath;
        private string? _resolvedAdbPath;
        private bool _hasAdbPathCache;
        private bool _cachedAdbExistedOnDisk;
        private DateTimeOffset? _lastAdbMissingProbeUtc;
        private DateTimeOffset? _lastReverseVerifyUtc;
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
            TimeSpan? pollInterval = null,
            Func<DateTimeOffset>? utcNowProvider = null,
            Func<string, bool>? fileExists = null,
            TimeSpan? missingAdbProbeInterval = null,
            TimeSpan? reverseVerifyInterval = null)
        {
            _logger = logger;
            _runner = runner;
            _adbLocator = adbLocator ?? DefaultFindAdbPath;
            _utcNowProvider = utcNowProvider ?? (() => DateTimeOffset.UtcNow);
            _fileExists = fileExists ?? File.Exists;
            _configPath = configPath ?? Path.Combine(AppPaths.LocalDir, "usb-bridge.json");
            _pollInterval = pollInterval ?? DefaultPollInterval;
            _missingAdbProbeInterval = missingAdbProbeInterval ?? DefaultMissingAdbProbeInterval;
            _reverseVerifyInterval = reverseVerifyInterval ?? DefaultReverseVerifyInterval;

            var cfg = LoadConfig(_configPath);
            _enabled = cfg.Enabled;
            _customAdbPath = NormalizeOptionalPath(cfg.CustomAdbPath);
            if (_enabled)
            {
                _resolvedAdbPath = _adbLocator(_customAdbPath);
                _hasAdbPathCache = true;
                _cachedAdbExistedOnDisk = !string.IsNullOrWhiteSpace(_resolvedAdbPath)
                    && _fileExists(_resolvedAdbPath);
                _lastAdbMissingProbeUtc = string.IsNullOrWhiteSpace(_resolvedAdbPath)
                    ? _utcNowProvider()
                    : null;
            }
            else
            {
                _resolvedAdbPath = null;
            }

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

        public string? FindAdbPath(string? customPath = null)
        {
            string? effectiveCustomPath;
            _syncLock.Wait();
            try
            {
                effectiveCustomPath = NormalizeOptionalPath(customPath) ?? _customAdbPath;
            }
            finally
            {
                _syncLock.Release();
            }

            return _adbLocator(effectiveCustomPath);
        }

        public async Task StartAsync(CancellationToken cancellationToken)
        {
            bool enabled;
            await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                enabled = _enabled;
            }
            finally
            {
                _syncLock.Release();
            }

            if (!enabled)
            {
                return;
            }

            await SyncOnceAsync(cancellationToken, isBackgroundPoll: false, forceAdbProbe: true).ConfigureAwait(false);
            if (IsEnabled())
            {
                StartPollingLoop();
            }
        }

        public async Task StopAsync(CancellationToken cancellationToken)
        {
            CancellationTokenSource? ctsToCancel;
            string? adbPath;
            string? customAdbPath;
            List<string> serialsToRemove;

            await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                _stateGeneration++;
                ctsToCancel = _activeCycleCts;
                _activeCycleCts = null;
                serialsToRemove = _forwardedSerials.ToList();
                _forwardedSerials.Clear();
                _lastReverseVerifyUtc = null;
                adbPath = _resolvedAdbPath;
                customAdbPath = _customAdbPath;
            }
            finally
            {
                _syncLock.Release();
            }

            TryCancel(ctsToCancel);
            await StopPollingLoopAsync().ConfigureAwait(false);
            await RemoveReverseRulesForSerialsAsync(adbPath, customAdbPath, serialsToRemove, cancellationToken)
                .ConfigureAwait(false);
        }

        public async Task<UsbBridgeStatus> SetEnabledAsync(bool enabled, CancellationToken cancellationToken = default)
        {
            if (enabled)
            {
                CancellationTokenSource? ctsToCancel;
                string? customAdbPath;

                await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
                try
                {
                    _enabled = true;
                    _stateGeneration++;
                    ctsToCancel = _activeCycleCts;
                    _activeCycleCts = null;
                    customAdbPath = _customAdbPath;
                }
                finally
                {
                    _syncLock.Release();
                }

                TryCancel(ctsToCancel);
                SaveConfig(enabled: true, customAdbPath);
                await SyncOnceAsync(cancellationToken, isBackgroundPoll: false, forceAdbProbe: true)
                    .ConfigureAwait(false);

                if (IsEnabled())
                {
                    StartPollingLoop();
                }
            }
            else
            {
                CancellationTokenSource? ctsToCancel;
                long generation;
                string? adbPath;
                string? customAdbPath;
                List<string> serialsToRemove;

                await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
                try
                {
                    _enabled = false;
                    _stateGeneration++;
                    generation = _stateGeneration;
                    ctsToCancel = _activeCycleCts;
                    _activeCycleCts = null;
                    serialsToRemove = _forwardedSerials.ToList();
                    _forwardedSerials.Clear();
                    _lastReverseVerifyUtc = null;
                    adbPath = _resolvedAdbPath;
                    customAdbPath = _customAdbPath;
                }
                finally
                {
                    _syncLock.Release();
                }

                TryCancel(ctsToCancel);
                SaveConfig(enabled: false, customAdbPath);
                await StopPollingLoopAsync().ConfigureAwait(false);
                await RemoveReverseRulesForSerialsAsync(adbPath, customAdbPath, serialsToRemove, cancellationToken)
                    .ConfigureAwait(false);

                UsbBridgeStatus? disabledStatus = null;
                await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
                try
                {
                    if (_stateGeneration == generation && !_enabled)
                    {
                        disabledStatus = BuildStatus(
                            enabled: false,
                            adbPath: _resolvedAdbPath,
                            forwardedCount: 0,
                            unauthorizedCount: 0,
                            lastError: null);
                    }
                }
                finally
                {
                    _syncLock.Release();
                }

                if (disabledStatus != null)
                {
                    PublishStatus(disabledStatus);
                }
            }

            return GetStatus();
        }

        public async Task<UsbBridgeStatus> SetCustomAdbPathAsync(string? adbPath, CancellationToken cancellationToken = default)
        {
            var normalized = NormalizeOptionalPath(adbPath);
            CancellationTokenSource? ctsToCancel;
            bool enabled;
            long generation;

            await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                _customAdbPath = normalized;
                InvalidateAdbPathCacheLocked();
                _stateGeneration++;
                generation = _stateGeneration;
                ctsToCancel = _activeCycleCts;
                _activeCycleCts = null;
                enabled = _enabled;
            }
            finally
            {
                _syncLock.Release();
            }

            TryCancel(ctsToCancel);
            SaveConfig(enabled, normalized);

            if (enabled)
            {
                await SyncOnceAsync(cancellationToken, isBackgroundPoll: false, forceAdbProbe: true)
                    .ConfigureAwait(false);
            }
            else
            {
                var found = _adbLocator(normalized);
                var existedOnDisk = !string.IsNullOrWhiteSpace(found) && _fileExists(found);
                UsbBridgeStatus? nextStatus = null;

                await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
                try
                {
                    if (_stateGeneration == generation && !_enabled)
                    {
                        _resolvedAdbPath = found;
                        _hasAdbPathCache = true;
                        _cachedAdbExistedOnDisk = existedOnDisk;
                        _lastAdbMissingProbeUtc = string.IsNullOrWhiteSpace(found)
                            ? _utcNowProvider()
                            : null;

                        nextStatus = BuildStatus(
                            enabled: false,
                            adbPath: found,
                            forwardedCount: 0,
                            unauthorizedCount: 0,
                            lastError: null);
                    }
                }
                finally
                {
                    _syncLock.Release();
                }

                if (nextStatus != null)
                {
                    PublishStatus(nextStatus);
                }
            }

            return GetStatus();
        }

        internal Task SyncOnceAsync(CancellationToken cancellationToken = default) =>
            SyncOnceAsync(cancellationToken, isBackgroundPoll: false, forceAdbProbe: false);

        internal async Task SyncOnceAsync(
            CancellationToken cancellationToken,
            bool isBackgroundPoll,
            bool forceAdbProbe)
        {
            CancellationTokenSource? cycleCts = null;
            CancellationTokenSource? previousCtsToCancel = null;
            long cycleGeneration;
            string? customAdbPath;
            string? cachedAdbPath;
            bool hasAdbPathCache;
            bool cachedAdbExistedOnDisk;
            DateTimeOffset? lastAdbMissingProbeUtc;
            DateTimeOffset? lastReverseVerifyUtc;
            HashSet<string> knownForwarded;

            await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                if (_disposed || !_enabled)
                {
                    return;
                }

                if (isBackgroundPoll && _activeCycleCts != null)
                {
                    // Evita sobreposição de ciclos de polling em segundo plano.
                    return;
                }

                previousCtsToCancel = _activeCycleCts;
                cycleCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                _activeCycleCts = cycleCts;

                cycleGeneration = _stateGeneration;
                customAdbPath = _customAdbPath;
                cachedAdbPath = _resolvedAdbPath;
                hasAdbPathCache = _hasAdbPathCache;
                cachedAdbExistedOnDisk = _cachedAdbExistedOnDisk;
                lastAdbMissingProbeUtc = _lastAdbMissingProbeUtc;
                lastReverseVerifyUtc = _lastReverseVerifyUtc;
                knownForwarded = new HashSet<string>(_forwardedSerials, StringComparer.Ordinal);
            }
            finally
            {
                _syncLock.Release();
            }

            TryCancel(previousCtsToCancel);
            var cycleToken = cycleCts.Token;

            try
            {
                var now = _utcNowProvider();
                var adbPath = cachedAdbPath;
                var existedOnDisk = cachedAdbExistedOnDisk;
                var probedAdb = false;

                var needsProbe = !hasAdbPathCache;
                if (!needsProbe && !string.IsNullOrWhiteSpace(adbPath))
                {
                    if (existedOnDisk && !_fileExists(adbPath))
                    {
                        needsProbe = true;
                        adbPath = null;
                        existedOnDisk = false;
                    }
                }
                else if (!needsProbe && string.IsNullOrWhiteSpace(adbPath))
                {
                    needsProbe = forceAdbProbe
                        || !lastAdbMissingProbeUtc.HasValue
                        || (now - lastAdbMissingProbeUtc.Value) >= _missingAdbProbeInterval;
                }

                if (needsProbe)
                {
                    adbPath = _adbLocator(customAdbPath);
                    existedOnDisk = !string.IsNullOrWhiteSpace(adbPath) && _fileExists(adbPath);
                    probedAdb = true;
                }

                UsbBridgeStatus? missingStatus = null;
                var stale = false;
                await _syncLock.WaitAsync(cycleToken).ConfigureAwait(false);
                try
                {
                    if (_disposed || !_enabled || _stateGeneration != cycleGeneration)
                    {
                        stale = true;
                    }
                    else
                    {
                        if (probedAdb)
                        {
                            _resolvedAdbPath = adbPath;
                            _hasAdbPathCache = true;
                            _cachedAdbExistedOnDisk = existedOnDisk;
                            _lastAdbMissingProbeUtc = string.IsNullOrWhiteSpace(adbPath)
                                ? _utcNowProvider()
                                : null;
                        }

                        if (string.IsNullOrWhiteSpace(adbPath))
                        {
                            _forwardedSerials.Clear();
                            _lastReverseVerifyUtc = null;
                            missingStatus = BuildStatus(
                                enabled: true,
                                adbPath: null,
                                forwardedCount: 0,
                                unauthorizedCount: 0,
                                lastError: null);
                        }
                    }
                }
                finally
                {
                    _syncLock.Release();
                }

                if (stale)
                {
                    return;
                }

                if (missingStatus != null)
                {
                    PublishStatus(missingStatus);
                    return;
                }

                var resolvedAdbPath = adbPath!;
                var listResult = await _runner.RunAsync(
                    resolvedAdbPath,
                    new[] { "devices" },
                    CommandTimeout,
                    cycleToken).ConfigureAwait(false);

                if (listResult.TimedOut || listResult.ExitCode != 0)
                {
                    var startFailed = IsProcessStartFailure(listResult);
                    var sanitizedErr = SanitizeAdbOutput(listResult.StandardError, knownForwarded);
                    _logger.LogWarning("USB Bridge: falha ao consultar dispositivos ADB (exit={ExitCode}, timeout={TimedOut}): {Error}",
                        listResult.ExitCode, listResult.TimedOut, sanitizedErr);

                    UsbBridgeStatus? errorStatus = null;
                    await _syncLock.WaitAsync(cycleToken).ConfigureAwait(false);
                    try
                    {
                        if (!_disposed && _enabled && _stateGeneration == cycleGeneration)
                        {
                            if (startFailed)
                            {
                                InvalidateAdbPathCacheLocked();
                            }

                            errorStatus = BuildStatus(
                                enabled: true,
                                adbPath: resolvedAdbPath,
                                forwardedCount: _forwardedSerials.Count,
                                unauthorizedCount: 0,
                                lastError: string.IsNullOrWhiteSpace(sanitizedErr) ? "ADB error" : sanitizedErr);
                        }
                    }
                    finally
                    {
                        _syncLock.Release();
                    }

                    if (errorStatus != null)
                    {
                        PublishStatus(errorStatus);
                    }
                    return;
                }

                var daemonRestarted = IndicatesDaemonRestart(listResult.StandardOutput, listResult.StandardError);
                var devices = ParseDevicesOutput(listResult.StandardOutput);
                var authorizedSerials = devices
                    .Where(d => string.Equals(d.State, "device", StringComparison.OrdinalIgnoreCase))
                    .Select(d => d.Serial)
                    .ToHashSet(StringComparer.Ordinal);
                var unauthorizedCount = devices.Count(d =>
                    string.Equals(d.State, "unauthorized", StringComparison.OrdinalIgnoreCase));

                // Remove regras de dispositivos desconectados ou não mais autorizados.
                var detached = knownForwarded.Where(s => !authorizedSerials.Contains(s)).ToList();
                foreach (var serial in detached)
                {
                    await RemoveReverseForSerialAsync(resolvedAdbPath, serial, cycleToken).ConfigureAwait(false);
                    knownForwarded.Remove(serial);
                    _logger.LogInformation("USB Bridge: dispositivo desconectado ({DeviceTag}); encaminhamento removido.",
                        RedactSerial(serial));
                }

                var verifyNow = _utcNowProvider();
                var shouldVerifyExisting = daemonRestarted
                    || (lastReverseVerifyUtc.HasValue && (verifyNow - lastReverseVerifyUtc.Value) >= _reverseVerifyInterval);
                var verifiedAnyExisting = false;
                var startFailedDuringReverse = false;
                string? lastError = null;

                // Garante reverse tcp:4789 tcp:4789 para novos dispositivos e verifica regras existentes na cadência lenta ou após reinício do daemon.
                foreach (var serial in authorizedSerials)
                {
                    var alreadyForwarded = knownForwarded.Contains(serial);
                    if (alreadyForwarded)
                    {
                        if (!shouldVerifyExisting)
                        {
                            continue;
                        }

                        verifiedAnyExisting = true;
                        var verifyResult = await _runner.RunAsync(
                            resolvedAdbPath,
                            new[] { "-s", serial, "reverse", "--list" },
                            CommandTimeout,
                            cycleToken).ConfigureAwait(false);

                        if (IsProcessStartFailure(verifyResult))
                        {
                            startFailedDuringReverse = true;
                        }

                        if (!verifyResult.TimedOut
                            && verifyResult.ExitCode == 0
                            && HasReverseRule(verifyResult.StandardOutput, PairingInfo.UsbControlPort))
                        {
                            continue;
                        }
                    }

                    var reverseResult = await _runner.RunAsync(
                        resolvedAdbPath,
                        new[]
                        {
                            "-s",
                            serial,
                            "reverse",
                            $"tcp:{PairingInfo.UsbControlPort}",
                            $"tcp:{PairingInfo.UsbControlPort}",
                        },
                        CommandTimeout,
                        cycleToken).ConfigureAwait(false);

                    if (IsProcessStartFailure(reverseResult))
                    {
                        startFailedDuringReverse = true;
                    }

                    if (!reverseResult.TimedOut && reverseResult.ExitCode == 0)
                    {
                        if (!alreadyForwarded)
                        {
                            knownForwarded.Add(serial);
                            _logger.LogInformation("USB Bridge: túnel HTTPS USB ativo na porta {Port} para {DeviceTag}.",
                                PairingInfo.UsbControlPort, RedactSerial(serial));
                        }
                        else
                        {
                            _logger.LogInformation("USB Bridge: regra adb reverse restaurada na porta {Port} para {DeviceTag}.",
                                PairingInfo.UsbControlPort, RedactSerial(serial));
                        }
                    }
                    else
                    {
                        knownForwarded.Remove(serial);
                        lastError = SanitizeAdbOutput(reverseResult.StandardError, authorizedSerials);
                        _logger.LogWarning("USB Bridge: falha ao aplicar adb reverse na porta {Port} para {DeviceTag} (exit={ExitCode}): {Error}",
                            PairingInfo.UsbControlPort, RedactSerial(serial), reverseResult.ExitCode, lastError);
                    }
                }

                UsbBridgeStatus? finalStatus = null;
                await _syncLock.WaitAsync(cycleToken).ConfigureAwait(false);
                try
                {
                    if (!_disposed && _enabled && _stateGeneration == cycleGeneration)
                    {
                        if (startFailedDuringReverse)
                        {
                            InvalidateAdbPathCacheLocked();
                        }

                        _forwardedSerials.Clear();
                        foreach (var serial in knownForwarded)
                        {
                            _forwardedSerials.Add(serial);
                        }

                        if (_forwardedSerials.Count == 0)
                        {
                            _lastReverseVerifyUtc = null;
                        }
                        else if (verifiedAnyExisting || !_lastReverseVerifyUtc.HasValue)
                        {
                            _lastReverseVerifyUtc = _utcNowProvider();
                        }

                        finalStatus = BuildStatus(
                            enabled: true,
                            adbPath: resolvedAdbPath,
                            forwardedCount: _forwardedSerials.Count,
                            unauthorizedCount: unauthorizedCount,
                            lastError: _forwardedSerials.Count == 0 ? lastError : null);
                    }
                }
                finally
                {
                    _syncLock.Release();
                }

                if (finalStatus != null)
                {
                    PublishStatus(finalStatus);
                }
            }
            catch (OperationCanceledException)
            {
                // Encerramento normal, desativação ou troca de configuração.
            }
            catch (ObjectDisposedException) when (_disposed)
            {
                // Encerramento durante Dispose().
            }
#pragma warning disable CA1031 // Poll loop must never crash the host process
            catch (Exception ex)
            {
                var startFailed = ex is Win32Exception or FileNotFoundException or DirectoryNotFoundException;
                _logger.LogWarning(ex, "USB Bridge: erro inesperado ao sincronizar dispositivos ADB.");

                UsbBridgeStatus? errorStatus = null;
                try
                {
                    await _syncLock.WaitAsync(CancellationToken.None).ConfigureAwait(false);
                    try
                    {
                        if (!_disposed && _stateGeneration == cycleGeneration)
                        {
                            if (startFailed)
                            {
                                InvalidateAdbPathCacheLocked();
                            }

                            errorStatus = BuildStatus(
                                enabled: _enabled,
                                adbPath: _resolvedAdbPath,
                                forwardedCount: _forwardedSerials.Count,
                                unauthorizedCount: 0,
                                lastError: SensitiveTextSanitizer.SanitizeText(ex.Message));
                        }
                    }
                    finally
                    {
                        _syncLock.Release();
                    }
                }
                catch (ObjectDisposedException)
                {
                    // Serviço descartado durante tratamento de erro.
                }

                if (errorStatus != null)
                {
                    PublishStatus(errorStatus);
                }
            }
#pragma warning restore CA1031
            finally
            {
                if (cycleCts != null)
                {
                    try
                    {
                        await _syncLock.WaitAsync(CancellationToken.None).ConfigureAwait(false);
                        try
                        {
                            if (ReferenceEquals(_activeCycleCts, cycleCts))
                            {
                                _activeCycleCts = null;
                            }
                        }
                        finally
                        {
                            _syncLock.Release();
                        }
                    }
                    catch (ObjectDisposedException)
                    {
                        // Serviço descartado durante cleanup.
                    }

                    cycleCts.Dispose();
                }
            }
        }

        private bool IsEnabled()
        {
            if (_disposed) return false;
            try
            {
                _syncLock.Wait();
                try
                {
                    return !_disposed && _enabled;
                }
                finally
                {
                    _syncLock.Release();
                }
            }
            catch (ObjectDisposedException)
            {
                return false;
            }
        }

        private void InvalidateAdbPathCacheLocked()
        {
            _resolvedAdbPath = null;
            _hasAdbPathCache = false;
            _cachedAdbExistedOnDisk = false;
            _lastAdbMissingProbeUtc = null;
        }

        private static void TryCancel(CancellationTokenSource? cts)
        {
            if (cts == null) return;
            try
            {
                cts.Cancel();
            }
            catch (ObjectDisposedException)
            {
                // Ciclo já encerrado e descartado.
            }
        }

        private static bool IsProcessStartFailure(AdbProcessResult result) =>
            !result.TimedOut && result.ExitCode < 0;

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
                        if (!IsEnabled()) break;
                        await SyncOnceAsync(ct, isBackgroundPoll: true, forceAdbProbe: false).ConfigureAwait(false);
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

        private async Task RemoveReverseRulesForSerialsAsync(
            string? cachedAdbPath,
            string? customAdbPath,
            List<string> serials,
            CancellationToken cancellationToken)
        {
            if (serials.Count == 0)
            {
                return;
            }

            try
            {
                var adbPath = cachedAdbPath ?? _adbLocator(customAdbPath);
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
                    || line.StartsWith('*'))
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

        internal static bool IndicatesDaemonRestart(string? standardOutput, string? standardError)
        {
            static bool ContainsDaemonMarker(string? text) =>
                !string.IsNullOrWhiteSpace(text)
                && (text.Contains("daemon not running", StringComparison.OrdinalIgnoreCase)
                    || text.Contains("daemon started successfully", StringComparison.OrdinalIgnoreCase));

            return ContainsDaemonMarker(standardOutput) || ContainsDaemonMarker(standardError);
        }

        internal static bool HasReverseRule(string? reverseListOutput, int port)
        {
            if (string.IsNullOrWhiteSpace(reverseListOutput))
            {
                return false;
            }

            var expectedEndpoint = $"tcp:{port}";
            var lines = reverseListOutput.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (var rawLine in lines)
            {
                var parts = rawLine.Split(new[] { '\t', ' ' }, StringSplitOptions.RemoveEmptyEntries);
                for (var i = 0; i + 1 < parts.Length; i++)
                {
                    if (string.Equals(parts[i], expectedEndpoint, StringComparison.OrdinalIgnoreCase)
                        && string.Equals(parts[i + 1], expectedEndpoint, StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }
                }
            }

            return false;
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

        private void SaveConfig(bool enabled, string? customAdbPath)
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
                _logger.LogWarning(ex, "USB Bridge: falha ao salvar configuração.");
            }
#pragma warning restore CA1031
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            TryCancel(_activeCycleCts);
            _loopCts?.Cancel();
            _loopCts?.Dispose();
            _syncLock.Dispose();
        }
    }
}
