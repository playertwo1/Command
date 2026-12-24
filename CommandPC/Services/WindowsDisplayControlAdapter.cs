using System;
using System.Collections.Generic;
using System.Management;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public sealed record DisplayBrightnessMonitorDto(
        string Id,
        string Name,
        string Method,
        int Brightness,
        bool Supported);

    public sealed record DisplayCapabilitiesDto(
        IReadOnlyList<DisplayBrightnessMonitorDto> Monitors,
        bool ProjectionSupported,
        IReadOnlyList<string> SupportedProjectionModes);

    public interface IDisplayControlAdapter
    {
        DisplayCapabilitiesDto GetCapabilities();
        int? GetBrightness(string monitorId);
        bool SetBrightness(string monitorId, int brightness);
        bool SetProjectionMode(string mode);
    }

    /// <summary>
    /// Adaptador nativo de controle de monitores no Windows:
    /// - Brilho interno via WMI (`WmiMonitorBrightness` / `WmiMonitorBrightnessMethods`).
    /// - Brilho externo via DXVA2 DDC/CI (`GetMonitorBrightness` / `SetMonitorBrightness`).
    /// - Modo de projeção via `SetDisplayConfig` (`internal`, `clone`, `extend`, `external`).
    /// </summary>
    public sealed class WindowsDisplayControlAdapter : IDisplayControlAdapter
    {
        public static readonly IReadOnlyList<string> AllProjectionModes =
            new[] { "internal", "clone", "extend", "external" };

        private const uint SdcApply = 0x00000080;
        private const uint SdcTopologyInternal = 0x00000001;
        private const uint SdcTopologyClone = 0x00000002;
        private const uint SdcTopologyExtend = 0x00000004;
        private const uint SdcTopologyExternal = 0x00000008;

        private readonly ILogger<WindowsDisplayControlAdapter>? _logger;

        public WindowsDisplayControlAdapter(ILogger<WindowsDisplayControlAdapter>? logger = null)
        {
            _logger = logger;
        }

        public DisplayCapabilitiesDto GetCapabilities()
        {
            if (!OperatingSystem.IsWindows())
            {
                return new DisplayCapabilitiesDto(
                    Array.Empty<DisplayBrightnessMonitorDto>(),
                    ProjectionSupported: false,
                    SupportedProjectionModes: Array.Empty<string>());
            }

            var monitors = new List<DisplayBrightnessMonitorDto>();
            DiscoverWmiMonitors(monitors);
            DiscoverDdcMonitors(monitors);

            return new DisplayCapabilitiesDto(
                monitors,
                ProjectionSupported: true,
                SupportedProjectionModes: AllProjectionModes);
        }

        public int? GetBrightness(string monitorId)
        {
            if (string.IsNullOrWhiteSpace(monitorId) || !OperatingSystem.IsWindows())
                return null;

            var caps = GetCapabilities();
            foreach (var m in caps.Monitors)
            {
                if (string.Equals(m.Id, monitorId.Trim(), StringComparison.OrdinalIgnoreCase))
                    return m.Brightness;
            }
            return null;
        }

        public bool SetBrightness(string monitorId, int brightness)
        {
            if (string.IsNullOrWhiteSpace(monitorId) || brightness < 0 || brightness > 100 || !OperatingSystem.IsWindows())
                return false;

            var id = monitorId.Trim();
            if (id.StartsWith("wmi:", StringComparison.OrdinalIgnoreCase))
                return SetWmiBrightness(id[4..], (byte)brightness);

            if (id.StartsWith("ddc:", StringComparison.OrdinalIgnoreCase))
                return SetDdcBrightness(id, (uint)brightness);

            return false;
        }

        public bool SetProjectionMode(string mode)
        {
            if (string.IsNullOrWhiteSpace(mode) || !OperatingSystem.IsWindows())
                return false;

            uint topologyFlag = mode.Trim().ToLowerInvariant() switch
            {
                "internal" => SdcTopologyInternal,
                "clone" => SdcTopologyClone,
                "extend" => SdcTopologyExtend,
                "external" => SdcTopologyExternal,
                _ => 0,
            };

            if (topologyFlag == 0) return false;
            var status = SetDisplayConfig(0, IntPtr.Zero, 0, IntPtr.Zero, topologyFlag | SdcApply);
            return status == 0;
        }

        [SupportedOSPlatform("windows")]
        private void DiscoverWmiMonitors(List<DisplayBrightnessMonitorDto> output)
        {
            try
            {
                var scope = new ManagementScope(@"\\.\root\WMI");
                using var searcher = new ManagementObjectSearcher(scope, new ObjectQuery("SELECT InstanceName, CurrentBrightness FROM WmiMonitorBrightness"));
                using var results = searcher.Get();
                int idx = 0;
                foreach (ManagementObject obj in results)
                {
                    using (obj)
                    {
                        var instanceName = obj["InstanceName"]?.ToString() ?? $"panel_{idx}";
                        var brightness = Convert.ToInt32(obj["CurrentBrightness"] ?? 50);
                        output.Add(new DisplayBrightnessMonitorDto(
                            Id: $"wmi:{instanceName}",
                            Name: idx == 0 ? "Tela interna (WMI)" : $"Tela interna {idx + 1} (WMI)",
                            Method: "wmi",
                            Brightness: Math.Clamp(brightness, 0, 100),
                            Supported: true));
                        idx++;
                    }
                }
            }
#pragma warning disable CA1031 // Desktops without laptop backlight return WMI unsupported
            catch (Exception ex)
            {
                _logger?.LogDebug(ex, "WMI monitor brightness discovery unavailable");
            }
#pragma warning restore CA1031
        }

        [SupportedOSPlatform("windows")]
        private bool SetWmiBrightness(string instanceName, byte brightness)
        {
            try
            {
                var scope = new ManagementScope(@"\\.\root\WMI");
                using var searcher = new ManagementObjectSearcher(scope, new ObjectQuery("SELECT * FROM WmiMonitorBrightnessMethods"));
                using var results = searcher.Get();
                foreach (ManagementObject obj in results)
                {
                    using (obj)
                    {
                        var current = obj["InstanceName"]?.ToString() ?? string.Empty;
                        if (string.IsNullOrEmpty(instanceName) ||
                            string.Equals(current, instanceName, StringComparison.OrdinalIgnoreCase))
                        {
                            obj.InvokeMethod("WmiSetBrightness", new object[] { 1u, brightness });
                            return true;
                        }
                    }
                }
            }
#pragma warning disable CA1031 // WMI write failure translates to false
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Failed to set WMI brightness");
            }
#pragma warning restore CA1031
            return false;
        }

        [SupportedOSPlatform("windows")]
        private void DiscoverDdcMonitors(List<DisplayBrightnessMonitorDto> output)
        {
            try
            {
                int index = 0;
                EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (hMonitor, _, _, _) =>
                {
                    if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out var count) || count == 0)
                        return true;

                    var physical = new PhysicalMonitor[count];
                    if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physical))
                        return true;

                    try
                    {
                        for (int i = 0; i < count; i++)
                        {
                            index++;
                            if (GetMonitorBrightness(physical[i].hPhysicalMonitor, out var min, out var current, out var max) && max > min)
                            {
                                var pct = (int)Math.Round(((current - min) * 100.0) / (max - min));
                                var desc = string.IsNullOrWhiteSpace(physical[i].szPhysicalMonitorDescription)
                                    ? $"Monitor {index} (DDC/CI)"
                                    : physical[i].szPhysicalMonitorDescription.Trim();
                                output.Add(new DisplayBrightnessMonitorDto(
                                    Id: $"ddc:{index}",
                                    Name: desc,
                                    Method: "ddc_ci",
                                    Brightness: Math.Clamp(pct, 0, 100),
                                    Supported: true));
                            }
                        }
                    }
                    finally
                    {
                        _ = DestroyPhysicalMonitors(count, physical);
                    }
                    return true;
                }, IntPtr.Zero);
            }
#pragma warning disable CA1031 // Best-effort DDC/CI discovery
            catch (Exception ex)
            {
                _logger?.LogDebug(ex, "DXVA2 DDC/CI discovery failed");
            }
#pragma warning restore CA1031
        }

        [SupportedOSPlatform("windows")]
        private bool SetDdcBrightness(string targetId, uint pct)
        {
            bool updated = false;
            try
            {
                int index = 0;
                EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (hMonitor, _, _, _) =>
                {
                    if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out var count) || count == 0)
                        return true;

                    var physical = new PhysicalMonitor[count];
                    if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physical))
                        return true;

                    try
                    {
                        for (int i = 0; i < count; i++)
                        {
                            index++;
                            if (!string.Equals($"ddc:{index}", targetId, StringComparison.OrdinalIgnoreCase))
                                continue;

                            if (GetMonitorBrightness(physical[i].hPhysicalMonitor, out var min, out _, out var max) && max > min)
                            {
                                var raw = min + (uint)Math.Round((pct / 100.0) * (max - min));
                                updated = SetMonitorBrightness(physical[i].hPhysicalMonitor, raw);
                                return false;
                            }
                        }
                    }
                    finally
                    {
                        _ = DestroyPhysicalMonitors(count, physical);
                    }
                    return true;
                }, IntPtr.Zero);
            }
#pragma warning disable CA1031 // DDC/CI write failure returns false
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Failed to set DXVA2 DDC/CI brightness for {Monitor}", targetId);
            }
#pragma warning restore CA1031
            return updated;
        }

        private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, IntPtr lprcMonitor, IntPtr dwData);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        private struct PhysicalMonitor
        {
            public IntPtr hPhysicalMonitor;

            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string szPhysicalMonitorDescription;
        }

        [DllImport("user32.dll")]
        private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

        [DllImport("user32.dll")]
        private static extern int SetDisplayConfig(uint numPathArrayElements, IntPtr pathArray, uint numModeInfoArrayElements, IntPtr modeInfoArray, uint flags);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint pdwNumberOfPhysicalMonitors);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint dwPhysicalMonitorArraySize, [Out] PhysicalMonitor[] pPhysicalMonitorArray);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool DestroyPhysicalMonitors(uint dwPhysicalMonitorArraySize, [In] PhysicalMonitor[] pPhysicalMonitorArray);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetMonitorBrightness(IntPtr hMonitor, out uint pdwMinimumBrightness, out uint pdwCurrentBrightness, out uint pdwMaximumBrightness);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool SetMonitorBrightness(IntPtr hMonitor, uint dwNewBrightness);
    }
}
