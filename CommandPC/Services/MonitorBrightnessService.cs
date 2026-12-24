using System;
using System.Collections.Generic;
using System.Management;
using System.Runtime.InteropServices;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public sealed record MonitorBrightnessInfo(
        string Id,
        string Label,
        string Backend,
        int Brightness,
        bool Supported);

    public interface IMonitorBrightnessService
    {
        IReadOnlyList<MonitorBrightnessInfo> ListMonitors();
        int? GetBrightness(string monitorId);
        bool SetBrightness(string monitorId, int percent);
    }

    /// <summary>
    /// Controle de brilho de monitores via WMI (painéis internos/laptops) e DDC/CI (monitores externos).
    /// Falha de forma graciosa quando o monitor ou driver não expõe brilho por hardware.
    /// </summary>
    public sealed class MonitorBrightnessService : IMonitorBrightnessService
    {
        private readonly ILogger<MonitorBrightnessService> _logger;
        private readonly object _lock = new();

        public MonitorBrightnessService(ILogger<MonitorBrightnessService> logger)
        {
            _logger = logger;
        }

        public IReadOnlyList<MonitorBrightnessInfo> ListMonitors()
        {
            if (!OperatingSystem.IsWindows())
            {
                return Array.Empty<MonitorBrightnessInfo>();
            }

            lock (_lock)
            {
                var list = new List<MonitorBrightnessInfo>();
                TryAddWmiMonitors(list);
                TryAddDdcMonitors(list);
                return list;
            }
        }

        public int? GetBrightness(string monitorId)
        {
            if (!OperatingSystem.IsWindows() || string.IsNullOrWhiteSpace(monitorId))
            {
                return null;
            }

            lock (_lock)
            {
                if (monitorId.StartsWith("wmi:", StringComparison.OrdinalIgnoreCase))
                {
                    return TryGetWmiBrightness(monitorId.Substring(4));
                }

                if (monitorId.StartsWith("ddc:", StringComparison.OrdinalIgnoreCase) &&
                    int.TryParse(monitorId.Substring(4), out var idx))
                {
                    return TryGetDdcBrightness(idx);
                }

                return null;
            }
        }

        public bool SetBrightness(string monitorId, int percent)
        {
            if (!OperatingSystem.IsWindows() || string.IsNullOrWhiteSpace(monitorId))
            {
                return false;
            }

            var clamped = Math.Clamp(percent, 0, 100);
            lock (_lock)
            {
                if (monitorId.StartsWith("wmi:", StringComparison.OrdinalIgnoreCase))
                {
                    return TrySetWmiBrightness(monitorId.Substring(4), clamped);
                }

                if (monitorId.StartsWith("ddc:", StringComparison.OrdinalIgnoreCase) &&
                    int.TryParse(monitorId.Substring(4), out var idx))
                {
                    return TrySetDdcBrightness(idx, clamped);
                }

                return false;
            }
        }

        private void TryAddWmiMonitors(List<MonitorBrightnessInfo> list)
        {
            try
            {
                using var searcher = new ManagementObjectSearcher(
                    @"root\wmi",
                    "SELECT InstanceName, CurrentBrightness FROM WmiMonitorBrightness");
                using var results = searcher.Get();
                var index = 0;
                foreach (ManagementObject obj in results)
                {
                    using (obj)
                    {
                        var instanceName = obj["InstanceName"]?.ToString();
                        if (string.IsNullOrWhiteSpace(instanceName))
                        {
                            continue;
                        }

                        var brightness = Convert.ToInt32(obj["CurrentBrightness"] ?? 0);
                        index++;
                        list.Add(new MonitorBrightnessInfo(
                            Id: $"wmi:{instanceName}",
                            Label: index == 1 ? "Tela interna (WMI)" : $"Tela interna {index} (WMI)",
                            Backend: "wmi",
                            Brightness: Math.Clamp(brightness, 0, 100),
                            Supported: true));
                    }
                }
            }
#pragma warning disable CA1031 // WMI monitor brightness is unavailable on desktops without internal panels
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "MonitorBrightness: WMI indisponivel");
            }
#pragma warning restore CA1031
        }

        private int? TryGetWmiBrightness(string instanceName)
        {
            try
            {
                using var searcher = new ManagementObjectSearcher(
                    @"root\wmi",
                    "SELECT InstanceName, CurrentBrightness FROM WmiMonitorBrightness");
                using var results = searcher.Get();
                foreach (ManagementObject obj in results)
                {
                    using (obj)
                    {
                        var currentInstance = obj["InstanceName"]?.ToString();
                        if (string.Equals(currentInstance, instanceName, StringComparison.OrdinalIgnoreCase))
                        {
                            return Math.Clamp(Convert.ToInt32(obj["CurrentBrightness"] ?? 0), 0, 100);
                        }
                    }
                }
            }
#pragma warning disable CA1031 // WMI query failure translates to unavailable monitor
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "MonitorBrightness: falha ao ler brilho WMI para {Instance}", instanceName);
            }
#pragma warning restore CA1031
            return null;
        }

        private bool TrySetWmiBrightness(string instanceName, int percent)
        {
            try
            {
                using var searcher = new ManagementObjectSearcher(
                    @"root\wmi",
                    "SELECT InstanceName FROM WmiMonitorBrightnessMethods");
                using var results = searcher.Get();
                foreach (ManagementObject obj in results)
                {
                    using (obj)
                    {
                        var currentInstance = obj["InstanceName"]?.ToString();
                        if (string.Equals(currentInstance, instanceName, StringComparison.OrdinalIgnoreCase))
                        {
                            obj.InvokeMethod("WmiSetBrightness", new object[] { (uint)0, (byte)percent });
                            return true;
                        }
                    }
                }
            }
#pragma warning disable CA1031 // WMI write failure translates to unavailable monitor
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "MonitorBrightness: falha ao gravar brilho WMI para {Instance}", instanceName);
            }
#pragma warning restore CA1031
            return false;
        }

        private void TryAddDdcMonitors(List<MonitorBrightnessInfo> list)
        {
            try
            {
                var monitorIndex = 0;
                var hMonitors = EnumerateDisplayMonitors();
                foreach (var hMonitor in hMonitors)
                {
                    if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out var count) || count == 0)
                    {
                        continue;
                    }

                    var physical = new PHYSICAL_MONITOR[count];
                    if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physical))
                    {
                        continue;
                    }

                    try
                    {
                        for (int i = 0; i < count; i++)
                        {
                            var idx = monitorIndex++;
                            if (GetMonitorBrightness(physical[i].hPhysicalMonitor, out var min, out var current, out var max) && max > min)
                            {
                                var pct = (int)Math.Round((current - min) * 100.0 / (max - min));
                                var desc = string.IsNullOrWhiteSpace(physical[i].szPhysicalMonitorDescription)
                                    ? $"Monitor {idx + 1}"
                                    : physical[i].szPhysicalMonitorDescription.Trim();
                                list.Add(new MonitorBrightnessInfo(
                                    Id: $"ddc:{idx}",
                                    Label: $"{desc} (DDC/CI)",
                                    Backend: "ddc",
                                    Brightness: Math.Clamp(pct, 0, 100),
                                    Supported: true));
                            }
                        }
                    }
                    finally
                    {
                        DestroyPhysicalMonitors(count, physical);
                    }
                }
            }
#pragma warning disable CA1031 // DDC/CI failures are expected when displays or drivers do not support VCP brightness
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "MonitorBrightness: DDC/CI indisponivel");
            }
#pragma warning restore CA1031
        }

        private int? TryGetDdcBrightness(int targetIndex)
        {
            if (targetIndex < 0) return null;
            try
            {
                var monitorIndex = 0;
                foreach (var hMonitor in EnumerateDisplayMonitors())
                {
                    if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out var count) || count == 0)
                    {
                        continue;
                    }

                    var physical = new PHYSICAL_MONITOR[count];
                    if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physical))
                    {
                        continue;
                    }

                    try
                    {
                        for (int i = 0; i < count; i++)
                        {
                            var idx = monitorIndex++;
                            if (idx == targetIndex)
                            {
                                if (GetMonitorBrightness(physical[i].hPhysicalMonitor, out var min, out var current, out var max) && max > min)
                                {
                                    return Math.Clamp((int)Math.Round((current - min) * 100.0 / (max - min)), 0, 100);
                                }
                                return null;
                            }
                        }
                    }
                    finally
                    {
                        DestroyPhysicalMonitors(count, physical);
                    }
                }
            }
#pragma warning disable CA1031 // DDC/CI read failure translates to unavailable monitor
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "MonitorBrightness: falha ao ler brilho DDC/CI para indice {Index}", targetIndex);
            }
#pragma warning restore CA1031
            return null;
        }

        private bool TrySetDdcBrightness(int targetIndex, int percent)
        {
            if (targetIndex < 0) return false;
            try
            {
                var monitorIndex = 0;
                foreach (var hMonitor in EnumerateDisplayMonitors())
                {
                    if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out var count) || count == 0)
                    {
                        continue;
                    }

                    var physical = new PHYSICAL_MONITOR[count];
                    if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physical))
                    {
                        continue;
                    }

                    try
                    {
                        for (int i = 0; i < count; i++)
                        {
                            var idx = monitorIndex++;
                            if (idx == targetIndex)
                            {
                                if (!GetMonitorBrightness(physical[i].hPhysicalMonitor, out var min, out _, out var max) || max <= min)
                                {
                                    return false;
                                }

                                var raw = (uint)Math.Clamp(Math.Round(min + (percent / 100.0) * (max - min)), min, max);
                                return SetMonitorBrightness(physical[i].hPhysicalMonitor, raw);
                            }
                        }
                    }
                    finally
                    {
                        DestroyPhysicalMonitors(count, physical);
                    }
                }
            }
#pragma warning disable CA1031 // DDC/CI write failure translates to unavailable monitor
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "MonitorBrightness: falha ao gravar brilho DDC/CI para indice {Index}", targetIndex);
            }
#pragma warning restore CA1031
            return false;
        }

        private static List<IntPtr> EnumerateDisplayMonitors()
        {
            var handles = new List<IntPtr>();
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (hMonitor, _, _, _) =>
            {
                handles.Add(hMonitor);
                return true;
            }, IntPtr.Zero);
            return handles;
        }

        private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, IntPtr lprcMonitor, IntPtr dwData);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        private struct PHYSICAL_MONITOR
        {
            public IntPtr hPhysicalMonitor;

            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string szPhysicalMonitorDescription;
        }

        [DllImport("user32.dll")]
        private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint pdwNumberOfPhysicalMonitors);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint dwPhysicalMonitorArraySize, [Out] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool DestroyPhysicalMonitors(uint dwPhysicalMonitorArraySize, [In] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetMonitorBrightness(IntPtr hMonitor, out uint pdwMinimumBrightness, out uint pdwCurrentBrightness, out uint pdwMaximumBrightness);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool SetMonitorBrightness(IntPtr hMonitor, uint dwNewBrightness);
    }
}
