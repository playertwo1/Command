using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Management;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Threading;
using System.Threading.Tasks;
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
        Task<(bool Success, int AppliedBrightness, string? ErrorMessage)> TrySetBrightnessAsync(string monitorId, int brightness, CancellationToken cancellationToken = default);
        Task<(bool Success, string? ErrorMessage)> TrySetProjectionModeAsync(string mode, CancellationToken cancellationToken = default);
    }

    public sealed partial class WindowsDisplayControlAdapter : IAsyncDisplayControlAdapter, IDisposable
    {
        private const uint InvalidSessionId = 0xFFFFFFFF;
        private const uint MonitorInfoPrimaryFlag = 0x00000001;
        private const int DefaultDdcciTimeoutMs = 1500;

        // QueryDisplayConfig / SetDisplayConfig constants
        private const uint QdcOnlyActivePaths = 0x00000002;
        private const uint QdcDatabaseCurrent = 0x00000004;
        private const uint SdcTopologyInternal = 0x00000001;
        private const uint SdcTopologyClone = 0x00000002;
        private const uint SdcTopologyExtend = 0x00000004;
        private const uint SdcTopologyExternal = 0x00000008;
        private const uint SdcApply = 0x00000080;
        private const uint SdcAllowChanges = 0x00000400;
        private const int ErrorSuccess = 0;

        // DISPLAYCONFIG_VIDEO_OUTPUT_TECHNOLOGY internal panel values
        private const uint OutputTechLvds = 6u;
        private const uint OutputTechDisplayPortEmbedded = 11u;
        private const uint OutputTechUdiEmbedded = 13u;
        private const uint OutputTechInternal = 0x80000000u;

        // DISPLAYCONFIG_DEVICE_INFO_TYPE
        private const uint DisplayConfigDeviceInfoGetSourceName = 1u;

        internal sealed record EnumeratedMonitorInfo(
            string DeviceId,
            string? FriendlyName,
            bool IsPrimary,
            bool DdcciProbed,
            bool DdcciSupported,
            int DdcciBrightness);

        internal sealed record ActiveDisplayPathSummary(
            uint AdapterLowPart,
            int AdapterHighPart,
            uint SourceId,
            uint TargetId,
            uint OutputTechnology);

        private readonly SemaphoreSlim _hardwareLock = new(1, 1);
        private readonly ConcurrentDictionary<IntPtr, Task> _inFlightDdcciByHandle = new();
        private readonly TimeSpan _ddcciTimeout;

        public WindowsDisplayControlAdapter(TimeSpan? ddcciTimeout = null)
        {
            _ddcciTimeout = ddcciTimeout.HasValue && ddcciTimeout.Value > TimeSpan.Zero
                ? ddcciTimeout.Value
                : TimeSpan.FromMilliseconds(DefaultDdcciTimeoutMs);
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

                return WTSGetActiveConsoleSessionId() != InvalidSessionId;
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

            return ExecuteSerialized(() => EnumerateDisplaysWindows());
        }

        public Task<IReadOnlyList<DisplayMonitorStateDto>> GetDisplaysAsync(CancellationToken cancellationToken = default)
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return Task.FromResult<IReadOnlyList<DisplayMonitorStateDto>>(Array.Empty<DisplayMonitorStateDto>());
            }

            return ExecuteSerializedAsync(() => EnumerateDisplaysWindowsAsync(cancellationToken), cancellationToken);
        }

        public string GetProjectionMode()
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return DisplayProjectionModes.Unknown;
            }

            return ExecuteSerialized(() => QueryProjectionModeWindows());
        }

        public Task<string> GetProjectionModeAsync(CancellationToken cancellationToken = default)
        {
            if (!OperatingSystem.IsWindows() || !HasValidInteractiveSession())
            {
                return Task.FromResult(DisplayProjectionModes.Unknown);
            }

            return ExecuteSerializedAsync(() => Task.Run(QueryProjectionModeWindows, cancellationToken), cancellationToken);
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
            int localApplied = clamped;
            string? localError = null;

            bool ok = ExecuteSerialized(() =>
            {
                if (monitorId.StartsWith("wmi:", StringComparison.OrdinalIgnoreCase))
                {
                    return TrySetWmiBrightnessWindows(monitorId, clamped, out localApplied, out localError);
                }

                if (monitorId.StartsWith("ddcci:", StringComparison.OrdinalIgnoreCase))
                {
                    return TrySetDdcciBrightnessWindows(monitorId, clamped, out localApplied, out localError);
                }

                localError = "Monitor não suporta controle de brilho por WMI ou DDC/CI.";
                return false;
            });

            appliedBrightness = localApplied;
            errorMessage = localError;
            return ok;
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
            return ExecuteSerializedAsync(async () =>
            {
                if (monitorId.StartsWith("wmi:", StringComparison.OrdinalIgnoreCase))
                {
                    return await Task.Run(() =>
                    {
                        bool ok = TrySetWmiBrightnessWindows(monitorId, clamped, out var applied, out var error);
                        return (ok, applied, error);
                    }, cancellationToken).ConfigureAwait(false);
                }

                if (monitorId.StartsWith("ddcci:", StringComparison.OrdinalIgnoreCase))
                {
                    return await TrySetDdcciBrightnessWindowsAsync(monitorId, clamped, cancellationToken).ConfigureAwait(false);
                }

                return (false, clamped, (string?)"Monitor não suporta controle de brilho por WMI ou DDC/CI.");
            }, cancellationToken);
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

            uint topologyFlag = normalized switch
            {
                DisplayProjectionModes.Internal => SdcTopologyInternal,
                DisplayProjectionModes.Clone => SdcTopologyClone,
                DisplayProjectionModes.Extend => SdcTopologyExtend,
                DisplayProjectionModes.External => SdcTopologyExternal,
                _ => 0u
            };

            if (topologyFlag == 0u)
            {
                errorMessage = "Modo de projeção não suportado.";
                return false;
            }

            string? localError = null;
            bool ok = ExecuteSerialized(() =>
            {
                int result = SetDisplayConfigNative(
                    0,
                    IntPtr.Zero,
                    0,
                    IntPtr.Zero,
                    topologyFlag | SdcApply | SdcAllowChanges);

                if (result != ErrorSuccess)
                {
                    localError = $"Falha ao aplicar modo de projeção '{normalized}' (Win32={result}).";
                    return false;
                }

                return true;
            });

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

            uint topologyFlag = normalized switch
            {
                DisplayProjectionModes.Internal => SdcTopologyInternal,
                DisplayProjectionModes.Clone => SdcTopologyClone,
                DisplayProjectionModes.Extend => SdcTopologyExtend,
                DisplayProjectionModes.External => SdcTopologyExternal,
                _ => 0u
            };

            if (topologyFlag == 0u)
            {
                return Task.FromResult<(bool, string?)>((false, "Modo de projeção não suportado."));
            }

            return ExecuteSerializedAsync(() => Task.Run<(bool, string?)>(() =>
            {
                int result = SetDisplayConfigNative(
                    0,
                    IntPtr.Zero,
                    0,
                    IntPtr.Zero,
                    topologyFlag | SdcApply | SdcAllowChanges);

                if (result != ErrorSuccess)
                {
                    return (false, $"Falha ao aplicar modo de projeção '{normalized}' (Win32={result}).");
                }

                return (true, null);
            }, cancellationToken), cancellationToken);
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

        [SupportedOSPlatform("windows")]
        private async Task<IReadOnlyList<DisplayMonitorStateDto>> EnumerateDisplaysWindowsAsync(CancellationToken cancellationToken)
        {
            var wmiDisplays = await Task.Run(ReadWmiDisplaysWindows, cancellationToken).ConfigureAwait(false);
            var monitors = await Task.Run(EnumerateHMonitorsWindows, cancellationToken).ConfigureAwait(false);
            var deviceInternalMap = await Task.Run(QueryDeviceInternalFlagsWindows, cancellationToken).ConfigureAwait(false);
            var enumerated = new List<EnumeratedMonitorInfo>(monitors.Count);
            int externalIndex = 0;

            foreach (var mon in monitors)
            {
                string deviceId = NormalizeDeviceName(mon.DeviceName, ++externalIndex);
                var probe = await TryReadDdcciMonitorWithTimeoutAsync(mon.Handle, cancellationToken).ConfigureAwait(false);
                enumerated.Add(new EnumeratedMonitorInfo(
                    deviceId,
                    probe.FriendlyName,
                    mon.IsPrimary,
                    probe.Probed,
                    probe.Supported,
                    probe.Brightness));
            }

            return ReconcileDisplays(wmiDisplays, enumerated, deviceInternalMap);
        }

        [SupportedOSPlatform("windows")]
        private IReadOnlyList<DisplayMonitorStateDto> EnumerateDisplaysWindows()
        {
            var wmiDisplays = ReadWmiDisplaysWindows();
            var monitors = EnumerateHMonitorsWindows();
            var deviceInternalMap = QueryDeviceInternalFlagsWindows();
            var enumerated = new List<EnumeratedMonitorInfo>(monitors.Count);
            int externalIndex = 0;

            foreach (var mon in monitors)
            {
                string deviceId = NormalizeDeviceName(mon.DeviceName, ++externalIndex);
                bool probed = TryReadDdcciMonitorWithTimeout(mon.Handle, out var physicalName, out var ddcciBrightness, out var ddcciSupported);
                enumerated.Add(new EnumeratedMonitorInfo(
                    deviceId,
                    physicalName,
                    mon.IsPrimary,
                    probed,
                    ddcciSupported,
                    ddcciBrightness));
            }

            return ReconcileDisplays(wmiDisplays, enumerated, deviceInternalMap);
        }

        internal static bool IsInternalOutputTechnology(uint outputTechnology)
        {
            return outputTechnology == OutputTechInternal ||
                   outputTechnology == OutputTechDisplayPortEmbedded ||
                   outputTechnology == OutputTechUdiEmbedded ||
                   outputTechnology == OutputTechLvds;
        }

        internal static IReadOnlyList<DisplayMonitorStateDto> ReconcileDisplays(
            IReadOnlyList<DisplayMonitorStateDto> wmiDisplays,
            IReadOnlyList<EnumeratedMonitorInfo> hMonitors,
            IReadOnlyDictionary<string, bool> deviceIsInternalMap)
        {
            var displays = new List<DisplayMonitorStateDto>();
            var wmiClones = new List<DisplayMonitorStateDto>(wmiDisplays.Count);
            foreach (var wmi in wmiDisplays)
            {
                wmiClones.Add(new DisplayMonitorStateDto
                {
                    MonitorId = wmi.MonitorId,
                    FriendlyName = wmi.FriendlyName,
                    IsPrimary = wmi.IsPrimary,
                    IsInternal = wmi.IsInternal,
                    ControlMethod = wmi.ControlMethod,
                    SupportsBrightness = wmi.SupportsBrightness,
                    Brightness = wmi.Brightness,
                    UnsupportedReason = wmi.UnsupportedReason
                });
            }

            bool hasWmiInternal = wmiClones.Count > 0;
            bool hasCcdInfo = deviceIsInternalMap.Count > 0;
            int nextUnmatchedWmi = 0;
            bool anyExternalPrimary = false;

            var nonInternalDisplays = new List<DisplayMonitorStateDto>();

            foreach (var mon in hMonitors)
            {
                bool isInternalByCcd = hasCcdInfo &&
                    deviceIsInternalMap.TryGetValue(mon.DeviceId, out bool isInternal) &&
                    isInternal;

                if (isInternalByCcd && hasWmiInternal)
                {
                    if (nextUnmatchedWmi < wmiClones.Count)
                    {
                        wmiClones[nextUnmatchedWmi].IsPrimary = mon.IsPrimary;
                        nextUnmatchedWmi++;
                    }
                    continue;
                }

                if (mon.IsPrimary)
                {
                    anyExternalPrimary = true;
                }

                if (mon.DdcciProbed && mon.DdcciSupported)
                {
                    nonInternalDisplays.Add(new DisplayMonitorStateDto
                    {
                        MonitorId = $"ddcci:{mon.DeviceId}",
                        FriendlyName = string.IsNullOrWhiteSpace(mon.FriendlyName) ? $"Monitor {mon.DeviceId}" : mon.FriendlyName,
                        IsPrimary = mon.IsPrimary,
                        IsInternal = false,
                        ControlMethod = DisplayControlMethods.Ddcci,
                        SupportsBrightness = true,
                        Brightness = mon.DdcciBrightness
                    });
                }
                else if (!hasCcdInfo && mon.IsPrimary && hasWmiInternal)
                {
                    // Fallback quando CCD não retornou caminhos ativos: painel interno já representado via WMI.
                    if (nextUnmatchedWmi < wmiClones.Count)
                    {
                        wmiClones[nextUnmatchedWmi].IsPrimary = true;
                        nextUnmatchedWmi++;
                    }
                    anyExternalPrimary = false;
                }
                else
                {
                    nonInternalDisplays.Add(new DisplayMonitorStateDto
                    {
                        MonitorId = $"display:{mon.DeviceId}",
                        FriendlyName = string.IsNullOrWhiteSpace(mon.FriendlyName) ? $"Monitor {mon.DeviceId}" : mon.FriendlyName,
                        IsPrimary = mon.IsPrimary,
                        IsInternal = false,
                        ControlMethod = DisplayControlMethods.Unsupported,
                        SupportsBrightness = false,
                        Brightness = null,
                        UnsupportedReason = "Este monitor não responde a DDC/CI ou o recurso está desativado no menu OSD."
                    });
                }
            }

            if (anyExternalPrimary)
            {
                for (int i = nextUnmatchedWmi; i < wmiClones.Count; i++)
                {
                    wmiClones[i].IsPrimary = false;
                }
            }

            displays.AddRange(wmiClones);
            displays.AddRange(nonInternalDisplays);
            return displays;
        }

        [SupportedOSPlatform("windows")]
        private static Dictionary<string, bool> QueryDeviceInternalFlagsWindows()
        {
            var result = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
            uint flags = QdcOnlyActivePaths;
            int sizeResult = GetDisplayConfigBufferSizes(flags, out uint numPaths, out uint numModes);
            if (sizeResult != ErrorSuccess || numPaths == 0)
            {
                return result;
            }

            var paths = new DisplayConfigPathInfo[numPaths];
            var modes = new DisplayConfigModeInfo[Math.Max(1u, numModes)];
            int queryResult = QueryDisplayConfigActivePaths(
                flags,
                ref numPaths,
                paths,
                ref numModes,
                modes,
                IntPtr.Zero);
            if (queryResult != ErrorSuccess)
            {
                return result;
            }

            for (int i = 0; i < numPaths && i < paths.Length; i++)
            {
                var path = paths[i];
                var sourceName = new DisplayConfigSourceDeviceName
                {
                    Header = new DisplayConfigDeviceInfoHeader
                    {
                        Type = DisplayConfigDeviceInfoGetSourceName,
                        Size = (uint)Marshal.SizeOf<DisplayConfigSourceDeviceName>(),
                        AdapterId = path.SourceInfo.AdapterId,
                        Id = path.SourceInfo.Id
                    }
                };
                if (DisplayConfigGetDeviceInfo(ref sourceName) == ErrorSuccess)
                {
                    string gdiDeviceName = sourceName.GetViewGdiDeviceName();
                    if (!string.IsNullOrWhiteSpace(gdiDeviceName))
                    {
                        string normalized = NormalizeDeviceName(gdiDeviceName, i + 1);
                        bool isInternal = IsInternalOutputTechnology(path.TargetInfo.OutputTechnology);
                        if (result.TryGetValue(normalized, out bool existing))
                        {
                            result[normalized] = existing || isInternal;
                        }
                        else
                        {
                            result[normalized] = isInternal;
                        }
                    }
                }
            }

            return result;
        }

        [SupportedOSPlatform("windows")]
        private static List<DisplayMonitorStateDto> ReadWmiDisplaysWindows()
        {
            var result = new List<DisplayMonitorStateDto>();
            try
            {
                using var searcher = new ManagementObjectSearcher(@"root\WMI", "SELECT InstanceName, CurrentBrightness FROM WmiMonitorBrightness");
                using var collection = searcher.Get();
                int idx = 0;
                foreach (ManagementBaseObject obj in collection)
                {
                    using (obj)
                    {
                        idx++;
                        string instanceName = obj["InstanceName"]?.ToString()?.Trim() ?? $"internal-{idx}";
                        int current = Convert.ToInt32(obj["CurrentBrightness"], CultureInfo.InvariantCulture);
                        result.Add(new DisplayMonitorStateDto
                        {
                            MonitorId = $"wmi:{instanceName}",
                            FriendlyName = idx == 1 ? "Tela integrada" : $"Tela integrada {idx}",
                            IsPrimary = idx == 1,
                            IsInternal = true,
                            ControlMethod = DisplayControlMethods.Wmi,
                            SupportsBrightness = true,
                            Brightness = Math.Clamp(current, 0, 100)
                        });
                    }
                }
            }
#pragma warning disable CA1031 // WMI brightness class is unavailable on desktops without internal panels
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "DisplayControlAdapter: WmiMonitorBrightness indisponível");
            }
#pragma warning restore CA1031

            return result;
        }

        [SupportedOSPlatform("windows")]
        private static bool TrySetWmiBrightnessWindows(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
        {
            appliedBrightness = brightness;
            errorMessage = null;
            string targetInstance = monitorId.Substring("wmi:".Length);

            try
            {
                using var searcher = new ManagementObjectSearcher(@"root\WMI", "SELECT InstanceName FROM WmiMonitorBrightnessMethods");
                using var collection = searcher.Get();
                foreach (ManagementObject obj in collection)
                {
                    using (obj)
                    {
                        string instance = obj["InstanceName"]?.ToString()?.Trim() ?? string.Empty;
                        if (string.Equals(instance, targetInstance, StringComparison.OrdinalIgnoreCase) ||
                            string.IsNullOrEmpty(targetInstance))
                        {
                            obj.InvokeMethod("WmiSetBrightness", new object[] { 1u, (byte)brightness });
                            appliedBrightness = brightness;
                            return true;
                        }
                    }
                }

                errorMessage = "Painel interno WMI não encontrado.";
                return false;
            }
#pragma warning disable CA1031 // WMI invocation can fail with ManagementException or COMException
            catch (Exception ex)
            {
                errorMessage = $"Falha ao ajustar brilho via WMI: {ex.Message}";
                return false;
            }
#pragma warning restore CA1031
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

            if (_inFlightDdcciByHandle.TryGetValue(hMonitor, out var existing) && !existing.IsCompleted)
            {
                busy = true;
                return false;
            }

            Task<T>? task = null;
            task = Task.Run(() =>
            {
                try
                {
                    return operation();
                }
                finally
                {
                    if (task != null)
                    {
                        _inFlightDdcciByHandle.TryRemove(new KeyValuePair<IntPtr, Task>(hMonitor, task));
                    }
                }
            });

            _inFlightDdcciByHandle[hMonitor] = task;

            if (!task.Wait(_ddcciTimeout))
            {
                timedOut = true;
                return false;
            }

            result = task.Result;
            return true;
        }

        private async Task<(bool Completed, bool TimedOut, bool Busy, T Result)> TryRunDdcciOperationForHandleAsync<T>(
            IntPtr hMonitor,
            Func<T> operation,
            CancellationToken cancellationToken)
        {
            if (_inFlightDdcciByHandle.TryGetValue(hMonitor, out var existing) && !existing.IsCompleted)
            {
                return (false, false, true, default!);
            }

            Task<T>? task = null;
            task = Task.Run(() =>
            {
                try
                {
                    return operation();
                }
                finally
                {
                    if (task != null)
                    {
                        _inFlightDdcciByHandle.TryRemove(new KeyValuePair<IntPtr, Task>(hMonitor, task));
                    }
                }
            });

            _inFlightDdcciByHandle[hMonitor] = task;

            var (completed, result) = await WaitWithTimeoutAsync(task, _ddcciTimeout, cancellationToken).ConfigureAwait(false);
            if (!completed)
            {
                return (false, true, false, default!);
            }

            return (true, false, false, result);
        }

        [SupportedOSPlatform("windows")]
        private bool TryReadDdcciMonitorWithTimeout(
            IntPtr hMonitor,
            out string? friendlyName,
            out int brightness,
            out bool supported)
        {
            friendlyName = null;
            brightness = 0;
            supported = false;

            if (!TryRunDdcciOperationForHandle(
                hMonitor,
                () => TryReadDdcciMonitorSync(hMonitor),
                out var probe,
                out bool timedOut,
                out bool busy))
            {
                if (busy)
                {
                    Lib.Log.Debug("DisplayControlAdapter: operação DDC/CI anterior ainda em andamento para o monitor");
                }
                else if (timedOut)
                {
                    Lib.Log.Debug("DisplayControlAdapter: timeout ao consultar monitor DDC/CI");
                }
                return false;
            }

            friendlyName = probe.FriendlyName;
            brightness = probe.Brightness;
            supported = probe.Supported;
            return probe.Probed;
        }

        [SupportedOSPlatform("windows")]
        private async Task<(bool Probed, bool Supported, int Brightness, string? FriendlyName)> TryReadDdcciMonitorWithTimeoutAsync(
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
        private static (bool Probed, bool Supported, int Brightness, string? FriendlyName) TryReadDdcciMonitorSync(IntPtr hMonitor)
        {
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out uint count) || count == 0)
            {
                return (false, false, 0, null);
            }

            var physicalMonitors = new PhysicalMonitor[count];
            if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physicalMonitors))
            {
                return (false, false, 0, null);
            }

            try
            {
                string? name = physicalMonitors[0].GetDescription().Trim();
                if (GetMonitorBrightness(physicalMonitors[0].HPhysicalMonitor, out uint min, out uint current, out uint max) &&
                    max > min)
                {
                    int pct = (int)Math.Round(((current - min) * 100.0) / (max - min));
                    return (true, true, Math.Clamp(pct, 0, 100), name);
                }

                return (true, false, 0, name);
            }
            finally
            {
                DestroyPhysicalMonitors(count, physicalMonitors);
            }
        }

        [SupportedOSPlatform("windows")]
        private bool TrySetDdcciBrightnessWindows(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
        {
            var result = TrySetDdcciBrightnessWindowsAsync(monitorId, brightness, CancellationToken.None).GetAwaiter().GetResult();
            appliedBrightness = result.AppliedBrightness;
            errorMessage = result.ErrorMessage;
            return result.Success;
        }

        [SupportedOSPlatform("windows")]
        private async Task<(bool Success, int AppliedBrightness, string? ErrorMessage)> TrySetDdcciBrightnessWindowsAsync(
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
                string deviceId = NormalizeDeviceName(mon.DeviceName, ++index);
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
        private static (bool Success, int AppliedBrightness, string? ErrorMessage) TrySetDdcciBrightnessSync(IntPtr hMonitor, int brightness)
        {
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out uint count) || count == 0)
            {
                return (false, brightness, "Nenhum monitor físico retornado pelo DXVA2.");
            }

            var physicalMonitors = new PhysicalMonitor[count];
            if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physicalMonitors))
            {
                return (false, brightness, "Falha ao obter handle físico do monitor via DXVA2.");
            }

            try
            {
                IntPtr handle = physicalMonitors[0].HPhysicalMonitor;
                if (!GetMonitorBrightness(handle, out uint min, out _, out uint max) || max <= min)
                {
                    return (false, brightness, "Monitor não suporta controle de brilho DDC/CI.");
                }

                uint rawTarget = min + (uint)Math.Round((brightness / 100.0) * (max - min));
                if (!SetMonitorBrightness(handle, rawTarget))
                {
                    int err = Marshal.GetLastWin32Error();
                    return (false, brightness, $"Falha ao aplicar brilho DDC/CI (Win32={err}).");
                }

                return (true, brightness, null);
            }
            finally
            {
                DestroyPhysicalMonitors(count, physicalMonitors);
            }
        }

        [SupportedOSPlatform("windows")]
        private static string QueryProjectionModeWindows()
        {
            int sizeResult = GetDisplayConfigBufferSizes(QdcDatabaseCurrent, out uint numPathArrayElements, out uint numModeInfoArrayElements);
            if (sizeResult == ErrorSuccess && numPathArrayElements > 0)
            {
                var paths = new DisplayConfigPathInfo[numPathArrayElements];
                var modes = new DisplayConfigModeInfo[Math.Max(1u, numModeInfoArrayElements)];
                int queryResult = QueryDisplayConfig(
                    QdcDatabaseCurrent,
                    ref numPathArrayElements,
                    paths,
                    ref numModeInfoArrayElements,
                    modes,
                    out uint currentTopologyId);

                if (queryResult == ErrorSuccess)
                {
                    string mapped = currentTopologyId switch
                    {
                        SdcTopologyInternal => DisplayProjectionModes.Internal,
                        SdcTopologyClone => DisplayProjectionModes.Clone,
                        SdcTopologyExtend => DisplayProjectionModes.Extend,
                        SdcTopologyExternal => DisplayProjectionModes.External,
                        _ => DisplayProjectionModes.Unknown
                    };
                    if (!string.Equals(mapped, DisplayProjectionModes.Unknown, StringComparison.Ordinal))
                    {
                        return mapped;
                    }
                }
            }

            // Fallback com QDC_ONLY_ACTIVE_PATHS exige currentTopologyId = IntPtr.Zero no Win32.
            int activeSizeResult = GetDisplayConfigBufferSizes(QdcOnlyActivePaths, out uint activePathsCount, out uint activeModesCount);
            if (activeSizeResult != ErrorSuccess || activePathsCount == 0)
            {
                return DisplayProjectionModes.Unknown;
            }

            var activePaths = new DisplayConfigPathInfo[activePathsCount];
            var activeModes = new DisplayConfigModeInfo[Math.Max(1u, activeModesCount)];
            int activeQueryResult = QueryDisplayConfigActivePaths(
                QdcOnlyActivePaths,
                ref activePathsCount,
                activePaths,
                ref activeModesCount,
                activeModes,
                IntPtr.Zero);

            if (activeQueryResult != ErrorSuccess || activePathsCount == 0)
            {
                return DisplayProjectionModes.Unknown;
            }

            var summaries = new List<ActiveDisplayPathSummary>((int)activePathsCount);
            for (int i = 0; i < activePathsCount && i < activePaths.Length; i++)
            {
                var p = activePaths[i];
                summaries.Add(new ActiveDisplayPathSummary(
                    p.SourceInfo.AdapterId.LowPart,
                    p.SourceInfo.AdapterId.HighPart,
                    p.SourceInfo.Id,
                    p.TargetInfo.Id,
                    p.TargetInfo.OutputTechnology));
            }

            return InferProjectionModeFromActivePaths(summaries);
        }

        internal static string InferProjectionModeFromActivePaths(IReadOnlyList<ActiveDisplayPathSummary> activePaths)
        {
            if (activePaths == null || activePaths.Count == 0)
            {
                return DisplayProjectionModes.Unknown;
            }

            var sourceGroups = activePaths
                .GroupBy(p => (p.AdapterLowPart, p.AdapterHighPart, p.SourceId))
                .ToList();

            if (sourceGroups.Any(g => g.Count() > 1))
            {
                return DisplayProjectionModes.Clone;
            }

            if (sourceGroups.Count > 1)
            {
                return DisplayProjectionModes.Extend;
            }

            return IsInternalOutputTechnology(activePaths[0].OutputTechnology)
                ? DisplayProjectionModes.Internal
                : DisplayProjectionModes.External;
        }

        [SupportedOSPlatform("windows")]
        private static List<(IntPtr Handle, string DeviceName, bool IsPrimary)> EnumerateHMonitorsWindows()
        {
            var monitors = new List<(IntPtr Handle, string DeviceName, bool IsPrimary)>();
            MonitorEnumProc callback = (IntPtr hMonitor, IntPtr _, ref Rect _, IntPtr _) =>
            {
                var info = new MonitorInfoEx { CbSize = (uint)Marshal.SizeOf<MonitorInfoEx>() };
                if (GetMonitorInfo(hMonitor, ref info))
                {
                    monitors.Add((hMonitor, info.GetDeviceName(), (info.DwFlags & MonitorInfoPrimaryFlag) != 0));
                }
                return true;
            };
            EnumDisplayMonitors(
                IntPtr.Zero,
                IntPtr.Zero,
                Marshal.GetFunctionPointerForDelegate(callback),
                IntPtr.Zero);
            GC.KeepAlive(callback);
            return monitors;
        }

        private static string NormalizeDeviceName(string? deviceName, int fallbackIndex)
        {
            if (string.IsNullOrWhiteSpace(deviceName))
            {
                return $"DISPLAY{fallbackIndex}";
            }

            string trimmed = deviceName.Trim();
            if (trimmed.StartsWith(@"\\.\", StringComparison.Ordinal))
            {
                trimmed = trimmed.Substring(4);
            }

            return string.IsNullOrWhiteSpace(trimmed) ? $"DISPLAY{fallbackIndex}" : trimmed;
        }

        public void Dispose()
        {
            _hardwareLock.Dispose();
        }

        // ---- Win32 P/Invoke ----

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref Rect lprcMonitor, IntPtr dwData);

        [StructLayout(LayoutKind.Sequential)]
        private struct Rect
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [StructLayout(LayoutKind.Sequential)]
        private unsafe struct MonitorInfoEx
        {
            public uint CbSize;
            public Rect RcMonitor;
            public Rect RcWork;
            public uint DwFlags;
            public fixed char SzDevice[32];

            public string GetDeviceName()
            {
                fixed (char* ptr = SzDevice)
                {
                    var span = new ReadOnlySpan<char>(ptr, 32);
                    int nullIdx = span.IndexOf('\0');
                    return new string(nullIdx >= 0 ? span[..nullIdx] : span);
                }
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private unsafe struct PhysicalMonitor
        {
            public IntPtr HPhysicalMonitor;
            public fixed char SzPhysicalMonitorDescription[128];

            public string GetDescription()
            {
                fixed (char* ptr = SzPhysicalMonitorDescription)
                {
                    var span = new ReadOnlySpan<char>(ptr, 128);
                    int nullIdx = span.IndexOf('\0');
                    return new string(nullIdx >= 0 ? span[..nullIdx] : span);
                }
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct Luid
        {
            public uint LowPart;
            public int HighPart;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct DisplayConfigRational
        {
            public uint Numerator;
            public uint Denominator;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct DisplayConfigPathSourceInfo
        {
            public Luid AdapterId;
            public uint Id;
            public uint ModeInfoIdx;
            public uint StatusFlags;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct DisplayConfigPathTargetInfo
        {
            public Luid AdapterId;
            public uint Id;
            public uint ModeInfoIdx;
            public uint OutputTechnology;
            public uint Rotation;
            public uint Scaling;
            public DisplayConfigRational RefreshRate;
            public uint ScanLineOrdering;
            public int TargetAvailable;
            public uint StatusFlags;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct DisplayConfigPathInfo
        {
            public DisplayConfigPathSourceInfo SourceInfo;
            public DisplayConfigPathTargetInfo TargetInfo;
            public uint Flags;
        }

        [StructLayout(LayoutKind.Sequential)]
        private unsafe struct DisplayConfigModeInfo
        {
            public uint InfoType;
            public uint Id;
            public Luid AdapterId;
            public fixed byte ModeData[48];
        }

        [LibraryImport("kernel32.dll", SetLastError = false)]
        private static partial uint WTSGetActiveConsoleSessionId();

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool EnumDisplayMonitors(
            IntPtr hdc,
            IntPtr lprcClip,
            IntPtr lpfnEnum,
            IntPtr dwData);

        [LibraryImport("user32.dll", EntryPoint = "GetMonitorInfoW", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool GetMonitorInfo(IntPtr hMonitor, ref MonitorInfoEx lpmi);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool GetNumberOfPhysicalMonitorsFromHMONITOR(
            IntPtr hMonitor,
            out uint pdwNumberOfPhysicalMonitors);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool GetPhysicalMonitorsFromHMONITOR(
            IntPtr hMonitor,
            uint dwPhysicalMonitorArraySize,
            [Out] PhysicalMonitor[] pPhysicalMonitorArray);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool GetMonitorBrightness(
            IntPtr hMonitor,
            out uint pdwMinimumBrightness,
            out uint pdwCurrentBrightness,
            out uint pdwMaximumBrightness);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool SetMonitorBrightness(
            IntPtr hMonitor,
            uint dwNewBrightness);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool DestroyPhysicalMonitors(
            uint dwPhysicalMonitorArraySize,
            [In] PhysicalMonitor[] pPhysicalMonitorArray);

        [LibraryImport("user32.dll", SetLastError = false)]
        private static partial int GetDisplayConfigBufferSizes(
            uint flags,
            out uint numPathArrayElements,
            out uint numModeInfoArrayElements);

        [StructLayout(LayoutKind.Sequential)]
        private struct DisplayConfigDeviceInfoHeader
        {
            public uint Type;
            public uint Size;
            public Luid AdapterId;
            public uint Id;
        }

        [StructLayout(LayoutKind.Sequential)]
        private unsafe struct DisplayConfigSourceDeviceName
        {
            public DisplayConfigDeviceInfoHeader Header;
            public fixed char ViewGdiDeviceName[32];

            public string GetViewGdiDeviceName()
            {
                fixed (char* ptr = ViewGdiDeviceName)
                {
                    var span = new ReadOnlySpan<char>(ptr, 32);
                    int nullIdx = span.IndexOf('\0');
                    return new string(nullIdx >= 0 ? span[..nullIdx] : span);
                }
            }
        }

        [LibraryImport("user32.dll", SetLastError = false)]
        private static partial int QueryDisplayConfig(
            uint flags,
            ref uint numPathArrayElements,
            [Out] DisplayConfigPathInfo[] pathArray,
            ref uint numModeInfoArrayElements,
            [Out] DisplayConfigModeInfo[] modeInfoArray,
            out uint currentTopologyId);

        [LibraryImport("user32.dll", EntryPoint = "QueryDisplayConfig", SetLastError = false)]
        private static partial int QueryDisplayConfigActivePaths(
            uint flags,
            ref uint numPathArrayElements,
            [Out] DisplayConfigPathInfo[] pathArray,
            ref uint numModeInfoArrayElements,
            [Out] DisplayConfigModeInfo[] modeInfoArray,
            IntPtr currentTopologyId);

        [LibraryImport("user32.dll", SetLastError = false)]
        private static partial int DisplayConfigGetDeviceInfo(ref DisplayConfigSourceDeviceName requestPacket);

        [LibraryImport("user32.dll", EntryPoint = "SetDisplayConfig", SetLastError = false)]
        private static partial int SetDisplayConfigNative(
            uint numPathArrayElements,
            IntPtr pathArray,
            uint numModeInfoArrayElements,
            IntPtr modeInfoArray,
            uint flags);
    }
}
