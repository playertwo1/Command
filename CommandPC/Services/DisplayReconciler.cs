using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Interop;
using Command.Models;

namespace Command.Services
{
    internal static class DisplayReconciler
    {
        internal sealed record EnumeratedMonitorInfo(
            string DeviceId,
            string? FriendlyName,
            bool IsPrimary,
            bool DdcciProbed,
            bool DdcciSupported,
            int DdcciBrightness);

        internal static bool IsInternalOutputTechnology(uint outputTechnology)
        {
            return outputTechnology == DisplayConfigNativeMethods.OutputTechInternal ||
                   outputTechnology == DisplayConfigNativeMethods.OutputTechDisplayPortEmbedded ||
                   outputTechnology == DisplayConfigNativeMethods.OutputTechUdiEmbedded ||
                   outputTechnology == DisplayConfigNativeMethods.OutputTechLvds;
        }

        internal static string NormalizeDeviceName(string? deviceName, int fallbackIndex)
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

        internal static bool ShouldSkipDdcciProbe(
            string deviceId,
            bool hasWmiInternal,
            IReadOnlyDictionary<string, bool> deviceIsInternalMap)
        {
            return hasWmiInternal &&
                   deviceIsInternalMap.Count > 0 &&
                   deviceIsInternalMap.TryGetValue(deviceId, out bool isInternal) &&
                   isInternal;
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

        internal static async Task<IReadOnlyList<DisplayMonitorStateDto>> ProbeAndReconcileAsync(
            IReadOnlyList<DisplayMonitorStateDto> wmiDisplays,
            IReadOnlyList<(IntPtr Handle, string DeviceName, bool IsPrimary)> monitors,
            IReadOnlyDictionary<string, bool> deviceInternalMap,
            Func<IntPtr, CancellationToken, Task<(bool Probed, bool Supported, int Brightness, string? FriendlyName)>> probeMonitorAsync,
            CancellationToken cancellationToken = default)
        {
            bool hasWmiInternal = wmiDisplays.Count > 0;
            var probeTasks = new Task<EnumeratedMonitorInfo>[monitors.Count];

            for (int i = 0; i < monitors.Count; i++)
            {
                var mon = monitors[i];
                string deviceId = NormalizeDeviceName(mon.DeviceName, i + 1);

                if (ShouldSkipDdcciProbe(deviceId, hasWmiInternal, deviceInternalMap))
                {
                    probeTasks[i] = Task.FromResult(new EnumeratedMonitorInfo(
                        deviceId,
                        null,
                        mon.IsPrimary,
                        DdcciProbed: false,
                        DdcciSupported: false,
                        DdcciBrightness: 0));
                }
                else
                {
                    probeTasks[i] = ProbeSingleMonitorAsync(mon.Handle, deviceId, mon.IsPrimary, probeMonitorAsync, cancellationToken);
                }
            }

            var enumerated = await Task.WhenAll(probeTasks).ConfigureAwait(false);
            return ReconcileDisplays(wmiDisplays, enumerated, deviceInternalMap);
        }

        private static async Task<EnumeratedMonitorInfo> ProbeSingleMonitorAsync(
            IntPtr handle,
            string deviceId,
            bool isPrimary,
            Func<IntPtr, CancellationToken, Task<(bool Probed, bool Supported, int Brightness, string? FriendlyName)>> probeMonitorAsync,
            CancellationToken cancellationToken)
        {
            var probe = await probeMonitorAsync(handle, cancellationToken).ConfigureAwait(false);
            return new EnumeratedMonitorInfo(
                deviceId,
                probe.FriendlyName,
                isPrimary,
                probe.Probed,
                probe.Supported,
                probe.Brightness);
        }
    }
}
