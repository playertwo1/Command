using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Threading;
using System.Threading.Tasks;
using Command.Interop;

namespace Command.Services
{
    internal sealed class DdcciBrightnessController
    {
        internal const int DefaultDdcciTimeoutMs = 1500;
        private const uint MonitorInfoPrimaryFlag = 0x00000001;

        private readonly ConcurrentDictionary<IntPtr, Task> _inFlightDdcciByHandle = new();
        private readonly TimeSpan _ddcciTimeout;

        internal DdcciBrightnessController(TimeSpan? ddcciTimeout = null)
        {
            _ddcciTimeout = ddcciTimeout.HasValue && ddcciTimeout.Value > TimeSpan.Zero
                ? ddcciTimeout.Value
                : TimeSpan.FromMilliseconds(DefaultDdcciTimeoutMs);
        }

        internal static async Task<(bool Completed, T Result)> WaitWithTimeoutAsync<T>(
            Task<T> operationTask,
            TimeSpan timeout,
            CancellationToken cancellationToken = default)
        {
            using var delayCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            var delayTask = Task.Delay(timeout, delayCts.Token);
            var completed = await Task.WhenAny(operationTask, delayTask).ConfigureAwait(false);
            if (completed == operationTask)
            {
                delayCts.Cancel();
                return (true, await operationTask.ConfigureAwait(false));
            }

            // Observe eventual faults on timed-out background tasks so they never trigger UnobservedTaskException.
            _ = operationTask.ContinueWith(
                static t => _ = t.Exception,
                CancellationToken.None,
                TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously,
                TaskScheduler.Default);

            cancellationToken.ThrowIfCancellationRequested();
            return (false, default!);
        }

        internal bool TryRunDdcciOperationForHandle<T>(
            IntPtr hMonitor,
            Func<T> operation,
            out T result,
            out bool timedOut,
            out bool busy)
        {
            result = default!;
            timedOut = false;
            busy = false;

            if (!TryReserveHandle(hMonitor, operation, out var task))
            {
                busy = true;
                return false;
            }

            if (!task.Wait(_ddcciTimeout))
            {
                timedOut = true;
                return false;
            }

            result = task.Result;
            return true;
        }

        internal async Task<(bool Completed, bool TimedOut, bool Busy, T Result)> TryRunDdcciOperationForHandleAsync<T>(
            IntPtr hMonitor,
            Func<T> operation,
            CancellationToken cancellationToken)
        {
            if (!TryReserveHandle(hMonitor, operation, out var task))
            {
                return (false, false, true, default!);
            }

            var (completed, result) = await WaitWithTimeoutAsync(task, _ddcciTimeout, cancellationToken).ConfigureAwait(false);
            if (!completed)
            {
                return (false, true, false, default!);
            }

            return (true, false, false, result);
        }

        private bool TryReserveHandle<T>(IntPtr hMonitor, Func<T> operation, out Task<T> task)
        {
            var tcs = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);

            while (true)
            {
                if (_inFlightDdcciByHandle.TryAdd(hMonitor, tcs.Task))
                {
                    break;
                }

                if (_inFlightDdcciByHandle.TryGetValue(hMonitor, out var existing) && existing.IsCompleted)
                {
                    _inFlightDdcciByHandle.TryRemove(new KeyValuePair<IntPtr, Task>(hMonitor, existing));
                    continue;
                }

                task = default!;
                return false;
            }

            _ = Task.Run(() =>
            {
                try
                {
                    tcs.TrySetResult(operation());
                }
#pragma warning disable CA1031 // Propagate operation failure to awaiting task without crashing ThreadPool
                catch (Exception ex)
                {
                    tcs.TrySetException(ex);
                }
#pragma warning restore CA1031
                finally
                {
                    _inFlightDdcciByHandle.TryRemove(new KeyValuePair<IntPtr, Task>(hMonitor, tcs.Task));
                }
            });

            task = tcs.Task;
            return true;
        }

        [SupportedOSPlatform("windows")]
        internal async Task<(bool Probed, bool Supported, int Brightness, string? FriendlyName)> TryReadDdcciMonitorWithTimeoutAsync(
            IntPtr hMonitor,
            CancellationToken cancellationToken)
        {
            var (completed, timedOut, busy, probe) = await TryRunDdcciOperationForHandleAsync(
                hMonitor,
                () => TryReadDdcciMonitorSync(hMonitor),
                cancellationToken).ConfigureAwait(false);

            if (!completed)
            {
                if (busy)
                {
                    Lib.Log.Debug("DisplayControlAdapter: operação DDC/CI anterior ainda em andamento para o monitor");
                }
                else if (timedOut)
                {
                    Lib.Log.Debug("DisplayControlAdapter: timeout ao consultar monitor DDC/CI");
                }
                return (false, false, 0, null);
            }

            return probe;
        }

        [SupportedOSPlatform("windows")]
        internal bool TrySetDdcciBrightnessWindows(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
        {
            var result = TrySetDdcciBrightnessWindowsAsync(monitorId, brightness, CancellationToken.None).GetAwaiter().GetResult();
            appliedBrightness = result.AppliedBrightness;
            errorMessage = result.ErrorMessage;
            return result.Success;
        }

        [SupportedOSPlatform("windows")]
        internal async Task<(bool Success, int AppliedBrightness, string? ErrorMessage)> TrySetDdcciBrightnessWindowsAsync(
            string monitorId,
            int brightness,
            CancellationToken cancellationToken)
        {
            string targetDevice = monitorId.Substring("ddcci:".Length);

            var monitors = await Task.Run(EnumerateHMonitorsWindows, cancellationToken).ConfigureAwait(false);
            int index = 0;
            IntPtr targetHandle = IntPtr.Zero;
            foreach (var mon in monitors)
            {
                string deviceId = DisplayReconciler.NormalizeDeviceName(mon.DeviceName, ++index);
                if (string.Equals(deviceId, targetDevice, StringComparison.OrdinalIgnoreCase))
                {
                    targetHandle = mon.Handle;
                    break;
                }
            }

            if (targetHandle == IntPtr.Zero)
            {
                return (false, brightness, "Monitor externo não encontrado.");
            }

            var (completed, _, busy, result) = await TryRunDdcciOperationForHandleAsync(
                targetHandle,
                () => TrySetDdcciBrightnessSync(targetHandle, brightness),
                cancellationToken).ConfigureAwait(false);

            if (!completed)
            {
                return (
                    false,
                    brightness,
                    busy
                        ? "Monitor ocupado com comando DDC/CI anterior em andamento."
                        : "Tempo esgotado ao enviar comando DDC/CI para o monitor.");
            }

            return result;
        }

        [SupportedOSPlatform("windows")]
        internal List<(IntPtr Handle, string DeviceName, bool IsPrimary)> EnumerateHMonitorsWindows()
        {
            var monitors = new List<(IntPtr Handle, string DeviceName, bool IsPrimary)>();
            User32NativeMethods.EnumDisplayMonitors(
                IntPtr.Zero,
                IntPtr.Zero,
                (IntPtr hMonitor, IntPtr _, ref User32NativeMethods.RECT _, IntPtr _) =>
                {
                    var info = new User32NativeMethods.MONITORINFOEX
                    {
                        cbSize = (uint)Marshal.SizeOf<User32NativeMethods.MONITORINFOEX>()
                    };
                    if (User32NativeMethods.GetMonitorInfo(hMonitor, ref info))
                    {
                        monitors.Add((hMonitor, info.GetDeviceName(), (info.dwFlags & MonitorInfoPrimaryFlag) != 0));
                    }
                    return true;
                },
                IntPtr.Zero);
            return monitors;
        }

        [SupportedOSPlatform("windows")]
        private static (bool Probed, bool Supported, int Brightness, string? FriendlyName) TryReadDdcciMonitorSync(IntPtr hMonitor)
        {
            if (!Dxva2NativeMethods.GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out uint count) || count == 0)
            {
                return (false, false, 0, null);
            }

            var physicalMonitors = new Dxva2NativeMethods.PHYSICAL_MONITOR[count];
            if (!Dxva2NativeMethods.GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physicalMonitors))
            {
                return (false, false, 0, null);
            }

            try
            {
                string? name = physicalMonitors[0].GetDescription().Trim();
                if (Dxva2NativeMethods.GetMonitorBrightness(physicalMonitors[0].hPhysicalMonitor, out uint min, out uint current, out uint max) &&
                    max > min)
                {
                    int pct = (int)Math.Round(((current - min) * 100.0) / (max - min));
                    return (true, true, Math.Clamp(pct, 0, 100), name);
                }

                return (true, false, 0, name);
            }
            finally
            {
                Dxva2NativeMethods.DestroyPhysicalMonitors(count, physicalMonitors);
            }
        }

        [SupportedOSPlatform("windows")]
        private static (bool Success, int AppliedBrightness, string? ErrorMessage) TrySetDdcciBrightnessSync(IntPtr hMonitor, int brightness)
        {
            if (!Dxva2NativeMethods.GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out uint count) || count == 0)
            {
                return (false, brightness, "Nenhum monitor físico retornado pelo DXVA2.");
            }

            var physicalMonitors = new Dxva2NativeMethods.PHYSICAL_MONITOR[count];
            if (!Dxva2NativeMethods.GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physicalMonitors))
            {
                return (false, brightness, "Falha ao obter handle físico do monitor via DXVA2.");
            }

            try
            {
                IntPtr handle = physicalMonitors[0].hPhysicalMonitor;
                if (!Dxva2NativeMethods.GetMonitorBrightness(handle, out uint min, out _, out uint max) || max <= min)
                {
                    return (false, brightness, "Monitor não suporta controle de brilho DDC/CI.");
                }

                uint rawTarget = min + (uint)Math.Round((brightness / 100.0) * (max - min));
                if (!Dxva2NativeMethods.SetMonitorBrightness(handle, rawTarget))
                {
                    int err = Marshal.GetLastWin32Error();
                    return (false, brightness, $"Falha ao aplicar brilho DDC/CI (Win32={err}).");
                }

                return (true, brightness, null);
            }
            finally
            {
                Dxva2NativeMethods.DestroyPhysicalMonitors(count, physicalMonitors);
            }
        }
    }
}
