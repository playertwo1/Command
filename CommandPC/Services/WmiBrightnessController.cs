using System;
using System.Collections.Generic;
using System.Globalization;
using System.Management;
using System.Runtime.Versioning;
using Command.Models;

namespace Command.Services
{
    internal sealed class WmiBrightnessController
    {
        [SupportedOSPlatform("windows")]
        internal List<DisplayMonitorStateDto> ReadWmiDisplaysWindows()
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
        internal bool TrySetWmiBrightnessWindows(string monitorId, int brightness, out int appliedBrightness, out string? errorMessage)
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
    }
}
