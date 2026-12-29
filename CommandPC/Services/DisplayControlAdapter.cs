using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.Versioning;
using System.Threading;
using System.Threading.Tasks;
using Command.Interop;
using Command.Models;

namespace Command.Services
{
    public interface IDisplayControlAdapter
    {
        bool HasValidInteractiveSession();
        IReadOnlyList<DisplayMonitorStateDto> GetDisplays();
        string GetProjectionMode();
        bool TrySetBrightness(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage);
        bool TrySetProjectionMode(string mode, out string? errorMessage);
    }

    internal interface IAsyncDisplayControlAdapter : IDisplayControlAdapter
    {
        Task<IReadOnlyList<DisplayMonitorStateDto>> GetDisplaysAsync(CancellationToken cancellationToken = default);
        Task<string> GetProjectionModeAsync(CancellationToken cancellationToken = default);
        (IReadOnlyList<DisplayMonitorStateDto> Displays, string ProjectionMode) GetTopologySnapshot();
        Task<(IReadOnlyList<DisplayMonitorStateDto> Displays, string ProjectionMode)> GetTopologySnapshotAsync(CancellationToken cancellationToken = default);
        Task<(bool Success, int AppliedBrightness, string? ErrorMessage)> TrySetBrightnessAsync(string monitorId, int brightness, CancellationToken cancellationToken = default);
        Task<(bool Success, string? ErrorMessage)> TrySetProjectionModeAsync(string mode, CancellationToken cancellationToken = default);
    }

    public sealed class WindowsDisplayControlAdapter : IAsyncDisplayControlAdapter, IDisposable
    {
        private const uint InvalidSessionId = 0xFFFFFFFF;

        private readonly SemaphoreSlim _hardwareLock = new(1, 1);
        private readonly DisplayTopologyController _topology = new();
        private readonly WmiBrightnessController _wmi = new();
        private readonly DdcciBrightnessController _ddcci;

        public WindowsDisplayControlAdapter(TimeSpan? ddcciTimeout = null)
        {
            _ddcci = new DdcciBrightnessController(ddcciTimeout);
        }

        public bool HasValidInteractiveSession()
        {
            if (!OperatingSystem.IsWindows())
            {
                return false;
            }

            try
            {
                if (!Environment.UserInteractive)
                {
                    return false;
                }

                if (Process.GetCurrentProcess().SessionId == 0)
                {
                    return false;
                }

                return Kernel32NativeMethods.WTSGetActiveConsoleSessionId() != InvalidSessionId;
            }
#pragma warning disable CA1031 // Interactive session probe is best-effort
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "DisplayControlAdapter: falha ao verificar sessão interativa");
                return false;
            }
#pragma warning restore CA1031
        }

        public IReadOnlyList<DisplayMonitorStateDto> GetDisplays()
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return Array.Empty<DisplayMonitorStateDto>();
            }

            return EnumerateDisplaysWindowsAsync(CancellationToken.None).GetAwaiter().GetResult();
        }

        public Task<IReadOnlyList<DisplayMonitorStateDto>> GetDisplaysAsync(CancellationToken cancellationToken = default)
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return Task.FromResult<IReadOnlyList<DisplayMonitorStateDto>>(Array.Empty<DisplayMonitorStateDto>());
            }

            return EnumerateDisplaysWindowsAsync(cancellationToken);
        }

        public string GetProjectionMode()
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return DisplayProjectionModes.Unknown;
            }

            return _topology.QueryProjectionModeWindows();
        }

        public Task<string> GetProjectionModeAsync(CancellationToken cancellationToken = default)
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return Task.FromResult(DisplayProjectionModes.Unknown);
            }

            return Task.Run(() => _topology.QueryProjectionModeWindows(), cancellationToken);
        }

        public (IReadOnlyList<DisplayMonitorStateDto> Displays, string ProjectionMode) GetTopologySnapshot()
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return (Array.Empty<DisplayMonitorStateDto>(), DisplayProjectionModes.Unknown);
            }

            return GetTopologySnapshotWindowsAsync(CancellationToken.None).GetAwaiter().GetResult();
        }

        public Task<(IReadOnlyList<DisplayMonitorStateDto> Displays, string ProjectionMode)> GetTopologySnapshotAsync(
            CancellationToken cancellationToken = default)
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return Task.FromResult<(IReadOnlyList<DisplayMonitorStateDto>, string)>(
                    (Array.Empty<DisplayMonitorStateDto>(), DisplayProjectionModes.Unknown));
            }

            return GetTopologySnapshotWindowsAsync(cancellationToken);
        }

        public bool TrySetBrightness(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
        {
            appliedBrightness = brightness;
            errorMessage = null;

            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                errorMessage = "Nenhuma sessão interativa válida disponível para ajustar o brilho.";
                return false;
            }

            int clamped = Math.Clamp(brightness, 0, 100);
            if (monitorId.StartsWith("wmi:", StringComparison.OrdinalIgnoreCase))
            {
                return _wmi.TrySetWmiBrightnessWindows(monitorId, clamped, out appliedBrightness, out errorMessage);
            }

            if (monitorId.StartsWith("ddcci:", StringComparison.OrdinalIgnoreCase))
            {
                return _ddcci.TrySetDdcciBrightnessWindows(monitorId, clamped, out appliedBrightness, out errorMessage);
            }

            appliedBrightness = clamped;
            errorMessage = "Monitor não suporta controle de brilho por WMI ou DDC/CI.";
            return false;
        }

        public Task<(bool Success, int AppliedBrightness, string? ErrorMessage)> TrySetBrightnessAsync(
            string monitorId,
            int brightness,
            CancellationToken cancellationToken = default)
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return Task.FromResult<(bool, int, string?)>(
                    (false, brightness, "Nenhuma sessão interativa válida disponível para ajustar o brilho."));
            }

            int clamped = Math.Clamp(brightness, 0, 100);
            if (monitorId.StartsWith("wmi:", StringComparison.OrdinalIgnoreCase))
            {
                return Task.Run(() =>
                {
                    bool ok = _wmi.TrySetWmiBrightnessWindows(monitorId, clamped, out var applied, out var error);
                    return (ok, applied, error);
                }, cancellationToken);
            }

            if (monitorId.StartsWith("ddcci:", StringComparison.OrdinalIgnoreCase))
            {
                return _ddcci.TrySetDdcciBrightnessWindowsAsync(monitorId, clamped, cancellationToken);
            }

            return Task.FromResult<(bool, int, string?)>(
                (false, clamped, "Monitor não suporta controle de brilho por WMI ou DDC/CI."));
        }

        public bool TrySetProjectionMode(string mode, out string? errorMessage)
        {
            errorMessage = null;
            if (!DisplayProjectionModes.TryNormalize(mode, out var normalized))
            {
                errorMessage = "Modo de projeção inválido.";
                return false;
            }

            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                errorMessage = "Nenhuma sessão interativa válida disponível para alterar o modo de projeção.";
                return false;
            }

            uint topologyFlag = DisplayTopologyController.MapTopologyFlag(normalized);
            if (topologyFlag == 0u)
            {
                errorMessage = "Modo de projeção não suportado.";
                return false;
            }

            var (ok, localError) = ExecuteSerialized(() => _topology.TrySetProjectionModeWindows(normalized, topologyFlag));
            errorMessage = localError;
            return ok;
        }

        public Task<(bool Success, string? ErrorMessage)> TrySetProjectionModeAsync(
            string mode,
            CancellationToken cancellationToken = default)
        {
            if (!DisplayProjectionModes.TryNormalize(mode, out var normalized))
            {
                return Task.FromResult<(bool, string?)>((false, "Modo de projeção inválido."));
            }

            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return Task.FromResult<(bool, string?)>(
                    (false, "Nenhuma sessão interativa válida disponível para alterar o modo de projeção."));
            }

            uint topologyFlag = DisplayTopologyController.MapTopologyFlag(normalized);
            if (topologyFlag == 0u)
            {
                return Task.FromResult<(bool, string?)>((false, "Modo de projeção não suportado."));
            }

            return ExecuteSerializedAsync(
                () => Task.Run(() => _topology.TrySetProjectionModeWindows(normalized, topologyFlag), cancellationToken),
                cancellationToken);
        }

        private T ExecuteSerialized<T>(Func<T> action)
        {
            _hardwareLock.Wait();
            try
            {
                return action();
            }
            finally
            {
                _hardwareLock.Release();
            }
        }

        private async Task<T> ExecuteSerializedAsync<T>(Func<Task<T>> action, CancellationToken cancellationToken)
        {
            await _hardwareLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                return await action().ConfigureAwait(false);
            }
            finally
            {
                _hardwareLock.Release();
            }
        }

        [SupportedOSPlatform("windows")]
        private async Task<IReadOnlyList<DisplayMonitorStateDto>> EnumerateDisplaysWindowsAsync(CancellationToken cancellationToken)
        {
            var wmiTask = Task.Run(_wmi.ReadWmiDisplaysWindows, cancellationToken);
            var monitorsTask = Task.Run(_ddcci.EnumerateHMonitorsWindows, cancellationToken);
            var activePathsTask = Task.Run(_topology.QueryActivePathsSnapshotWindows, cancellationToken);

            await Task.WhenAll(wmiTask, monitorsTask, activePathsTask).ConfigureAwait(false);

            return await DisplayReconciler.ProbeAndReconcileAsync(
                wmiTask.Result,
                monitorsTask.Result,
                activePathsTask.Result.DeviceInternalMap,
                _ddcci.TryReadDdcciMonitorWithTimeoutAsync,
                cancellationToken).ConfigureAwait(false);
        }

        [SupportedOSPlatform("windows")]
        private async Task<(IReadOnlyList<DisplayMonitorStateDto> Displays, string ProjectionMode)> GetTopologySnapshotWindowsAsync(
            CancellationToken cancellationToken)
        {
            var wmiTask = Task.Run(_wmi.ReadWmiDisplaysWindows, cancellationToken);
            var monitorsTask = Task.Run(_ddcci.EnumerateHMonitorsWindows, cancellationToken);
            var activePathsTask = Task.Run(_topology.QueryActivePathsSnapshotWindows, cancellationToken);

            await Task.WhenAll(wmiTask, monitorsTask, activePathsTask).ConfigureAwait(false);

            var activePathsSnapshot = activePathsTask.Result;
            var displaysTask = DisplayReconciler.ProbeAndReconcileAsync(
                wmiTask.Result,
                monitorsTask.Result,
                activePathsSnapshot.DeviceInternalMap,
                _ddcci.TryReadDdcciMonitorWithTimeoutAsync,
                cancellationToken);
            var projectionTask = Task.Run(
                () => _topology.QueryProjectionModeWindows(activePathsSnapshot.ActivePaths),
                cancellationToken);

            await Task.WhenAll(displaysTask, projectionTask).ConfigureAwait(false);
            return (displaysTask.Result, projectionTask.Result);
        }

        public void Dispose()
        {
            _hardwareLock.Dispose();
        }
    }
}
