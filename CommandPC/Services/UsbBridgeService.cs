using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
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

        private sealed record SyncCycleSnapshot(
            CancellationTokenSource CycleCts,
            long CycleGeneration,
            string? CustomAdbPath,
            string? CachedAdbPath,
            bool HasAdbPathCache,
            bool CachedAdbExistedOnDisk,
            DateTimeOffset? LastAdbMissingProbeUtc,
            DateTimeOffset? LastReverseVerifyUtc,
            HashSet<string> KnownForwarded);

        private sealed record DeviceSyncOutcome(
            HashSet<string> ForwardedSerials,
            int UnauthorizedCount,
            bool VerifiedAnyExisting,
            bool StartFailedDuringReverse,
            string? LastError);

        private readonly ILogger<UsbBridgeService> _logger;
        private readonly IAdbProcessRunner _runner;
        private readonly Func<string?, string?> _adbLocator;
        private readonly Func<DateTimeOffset> _utcNowProvider;
        private readonly Func<string, bool> _fileExists;
        private readonly UsbBridgeConfigStore _configStore;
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
            _adbLocator = adbLocator ?? AdbExecutableLocator.DefaultFindAdbPath;
            _utcNowProvider = utcNowProvider ?? (() => DateTimeOffset.UtcNow);
            _fileExists = fileExists ?? File.Exists;
            var effectiveConfigPath = configPath ?? Path.Combine(AppPaths.LocalDir, "usb-bridge.json");
            _configStore = new UsbBridgeConfigStore(effectiveConfigPath, logger);
            _pollInterval = pollInterval ?? DefaultPollInterval;
            _missingAdbProbeInterval = missingAdbProbeInterval ?? DefaultMissingAdbProbeInterval;
            _reverseVerifyInterval = reverseVerifyInterval ?? DefaultReverseVerifyInterval;

            var cfg = _configStore.Load();
            _enabled = cfg.Enabled;
            _customAdbPath = AdbExecutableLocator.NormalizeOptionalPath(cfg.CustomAdbPath);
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
                effectiveCustomPath = AdbExecutableLocator.NormalizeOptionalPath(customPath) ?? _customAdbPath;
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
                _configStore.Save(enabled: true, customAdbPath);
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
                _configStore.Save(enabled: false, customAdbPath);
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
            var normalized = AdbExecutableLocator.NormalizeOptionalPath(adbPath);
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
            _configStore.Save(enabled, normalized);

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
            var cycle = await TryAcquireSyncCycleAsync(cancellationToken, isBackgroundPoll).ConfigureAwait(false);
            if (cycle == null)
            {
                return;
            }

            var cycleToken = cycle.CycleCts.Token;
            try
            {
                var resolvedAdbPath = await ResolveAdbPathForCycleAsync(cycle, forceAdbProbe, cycleToken)
                    .ConfigureAwait(false);
                if (resolvedAdbPath == null)
                {
                    return;
                }

                var outcome = await SynchronizeDevicesAndReverseRulesAsync(
                    resolvedAdbPath,
                    cycle,
                    cycleToken).ConfigureAwait(false);
                if (outcome == null)
                {
                    return;
                }

                await CommitSyncResultAsync(resolvedAdbPath, cycle.CycleGeneration, outcome, cycleToken)
                    .ConfigureAwait(false);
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
                await HandleSyncErrorAsync(cycle.CycleGeneration, ex).ConfigureAwait(false);
            }
#pragma warning restore CA1031
            finally
            {
                await ReleaseSyncCycleAsync(cycle.CycleCts).ConfigureAwait(false);
            }
        }

        private async Task<SyncCycleSnapshot?> TryAcquireSyncCycleAsync(
            CancellationToken cancellationToken,
            bool isBackgroundPoll)
        {
            CancellationTokenSource? previousCtsToCancel;
            SyncCycleSnapshot snapshot;

            await _syncLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                if (_disposed || !_enabled)
                {
                    return null;
                }

                if (isBackgroundPoll && _activeCycleCts != null)
                {
                    // Evita sobreposição de ciclos de polling em segundo plano.
                    return null;
                }

                previousCtsToCancel = _activeCycleCts;
                var cycleCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                _activeCycleCts = cycleCts;

                snapshot = new SyncCycleSnapshot(
                    CycleCts: cycleCts,
                    CycleGeneration: _stateGeneration,
                    CustomAdbPath: _customAdbPath,
                    CachedAdbPath: _resolvedAdbPath,
                    HasAdbPathCache: _hasAdbPathCache,
                    CachedAdbExistedOnDisk: _cachedAdbExistedOnDisk,
                    LastAdbMissingProbeUtc: _lastAdbMissingProbeUtc,
                    LastReverseVerifyUtc: _lastReverseVerifyUtc,
                    KnownForwarded: new HashSet<string>(_forwardedSerials, StringComparer.Ordinal));
            }
            finally
            {
                _syncLock.Release();
            }

            TryCancel(previousCtsToCancel);
            return snapshot;
        }

        private async Task<string?> ResolveAdbPathForCycleAsync(
            SyncCycleSnapshot cycle,
            bool forceAdbProbe,
            CancellationToken cycleToken)
        {
            var now = _utcNowProvider();
            var adbPath = cycle.CachedAdbPath;
            var existedOnDisk = cycle.CachedAdbExistedOnDisk;
            var probedAdb = false;

            var needsProbe = !cycle.HasAdbPathCache;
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
                    || !cycle.LastAdbMissingProbeUtc.HasValue
                    || (now - cycle.LastAdbMissingProbeUtc.Value) >= _missingAdbProbeInterval;
            }

            if (needsProbe)
            {
                adbPath = _adbLocator(cycle.CustomAdbPath);
                existedOnDisk = !string.IsNullOrWhiteSpace(adbPath) && _fileExists(adbPath);
                probedAdb = true;
            }

            UsbBridgeStatus? missingStatus = null;
            var stale = false;
            await _syncLock.WaitAsync(cycleToken).ConfigureAwait(false);
            try
            {
                if (_disposed || !_enabled || _stateGeneration != cycle.CycleGeneration)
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
                return null;
            }

            if (missingStatus != null)
            {
                PublishStatus(missingStatus);
                return null;
            }

            return adbPath;
        }

        private async Task<DeviceSyncOutcome?> SynchronizeDevicesAndReverseRulesAsync(
            string resolvedAdbPath,
            SyncCycleSnapshot cycle,
            CancellationToken cycleToken)
        {
            var listResult = await _runner.RunAsync(
                resolvedAdbPath,
                new[] { "devices" },
                CommandTimeout,
                cycleToken).ConfigureAwait(false);

            if (listResult.TimedOut || listResult.ExitCode != 0)
            {
                await HandleDevicesListFailureAsync(resolvedAdbPath, cycle, listResult, cycleToken)
                    .ConfigureAwait(false);
                return null;
            }

            var daemonRestarted = AdbOutputParser.IndicatesDaemonRestart(listResult.StandardOutput, listResult.StandardError);
            var devices = AdbOutputParser.ParseDevicesOutput(listResult.StandardOutput);
            var authorizedSerials = devices
                .Where(d => string.Equals(d.State, "device", StringComparison.OrdinalIgnoreCase))
                .Select(d => d.Serial)
                .ToHashSet(StringComparer.Ordinal);
            var unauthorizedCount = devices.Count(d =>
                string.Equals(d.State, "unauthorized", StringComparison.OrdinalIgnoreCase));

            var knownForwarded = cycle.KnownForwarded;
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
                || (cycle.LastReverseVerifyUtc.HasValue && (verifyNow - cycle.LastReverseVerifyUtc.Value) >= _reverseVerifyInterval);
            var verifiedAnyExisting = false;
            var startFailedDuringReverse = false;
            string? lastError = null;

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
                        && AdbOutputParser.HasReverseRule(verifyResult.StandardOutput, PairingInfo.UsbControlPort))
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
                    lastError = AdbOutputParser.SanitizeAdbOutput(reverseResult.StandardError, authorizedSerials);
                    _logger.LogWarning("USB Bridge: falha ao aplicar adb reverse na porta {Port} para {DeviceTag} (exit={ExitCode}): {Error}",
                        PairingInfo.UsbControlPort, RedactSerial(serial), reverseResult.ExitCode, lastError);
                }
            }

            return new DeviceSyncOutcome(
                ForwardedSerials: knownForwarded,
                UnauthorizedCount: unauthorizedCount,
                VerifiedAnyExisting: verifiedAnyExisting,
                StartFailedDuringReverse: startFailedDuringReverse,
                LastError: lastError);
        }

        private async Task HandleDevicesListFailureAsync(
            string resolvedAdbPath,
            SyncCycleSnapshot cycle,
            AdbProcessResult listResult,
            CancellationToken cycleToken)
        {
            var startFailed = IsProcessStartFailure(listResult);
            var sanitizedErr = AdbOutputParser.SanitizeAdbOutput(listResult.StandardError, cycle.KnownForwarded);
            _logger.LogWarning("USB Bridge: falha ao consultar dispositivos ADB (exit={ExitCode}, timeout={TimedOut}): {Error}",
                listResult.ExitCode, listResult.TimedOut, sanitizedErr);

            UsbBridgeStatus? errorStatus = null;
            await _syncLock.WaitAsync(cycleToken).ConfigureAwait(false);
            try
            {
                if (!_disposed && _enabled && _stateGeneration == cycle.CycleGeneration)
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
        }

        private async Task CommitSyncResultAsync(
            string resolvedAdbPath,
            long cycleGeneration,
            DeviceSyncOutcome outcome,
            CancellationToken cycleToken)
        {
            UsbBridgeStatus? finalStatus = null;
            await _syncLock.WaitAsync(cycleToken).ConfigureAwait(false);
            try
            {
                if (!_disposed && _enabled && _stateGeneration == cycleGeneration)
                {
                    if (outcome.StartFailedDuringReverse)
                    {
                        InvalidateAdbPathCacheLocked();
                    }

                    _forwardedSerials.Clear();
                    foreach (var serial in outcome.ForwardedSerials)
                    {
                        _forwardedSerials.Add(serial);
                    }

                    if (_forwardedSerials.Count == 0)
                    {
                        _lastReverseVerifyUtc = null;
                    }
                    else if (outcome.VerifiedAnyExisting || !_lastReverseVerifyUtc.HasValue)
                    {
                        _lastReverseVerifyUtc = _utcNowProvider();
                    }

                    finalStatus = BuildStatus(
                        enabled: true,
                        adbPath: resolvedAdbPath,
                        forwardedCount: _forwardedSerials.Count,
                        unauthorizedCount: outcome.UnauthorizedCount,
                        lastError: _forwardedSerials.Count == 0 ? outcome.LastError : null);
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

        private async Task HandleSyncErrorAsync(long cycleGeneration, Exception ex)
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

        private async Task ReleaseSyncCycleAsync(CancellationTokenSource cycleCts)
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

        public static string RedactSerial(string? serial) =>
            AdbOutputParser.RedactSerial(serial);

        internal static string SanitizeAdbOutput(string? raw, IEnumerable<string> knownSerials) =>
            AdbOutputParser.SanitizeAdbOutput(raw, knownSerials);

        internal static IReadOnlyList<AdbDeviceEntry> ParseDevicesOutput(string? output) =>
            AdbOutputParser.ParseDevicesOutput(output);

        internal static bool IndicatesDaemonRestart(string? standardOutput, string? standardError) =>
            AdbOutputParser.IndicatesDaemonRestart(standardOutput, standardError);

        internal static bool HasReverseRule(string? reverseListOutput, int port) =>
            AdbOutputParser.HasReverseRule(reverseListOutput, port);

        internal static string? DefaultFindAdbPath(string? customPath) =>
            AdbExecutableLocator.DefaultFindAdbPath(customPath);

        internal static IEnumerable<string> GetStandardSdkAdbCandidates(string exeName) =>
            AdbExecutableLocator.GetStandardSdkAdbCandidates(exeName);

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
