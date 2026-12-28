using System;
using System.Runtime.InteropServices;

namespace Command.Interop
{
    internal static partial class Dxva2NativeMethods
    {
        [StructLayout(LayoutKind.Sequential)]
        internal unsafe struct PHYSICAL_MONITOR
        {
            public IntPtr hPhysicalMonitor;

            public fixed char szPhysicalMonitorDescription[128];

            public string GetDescription()
            {
                fixed (char* ptr = szPhysicalMonitorDescription)
                {
                    var span = new ReadOnlySpan<char>(ptr, 128);
                    int nullIdx = span.IndexOf('\0');
                    return new string(nullIdx >= 0 ? span[..nullIdx] : span);
                }
            }
        }

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool GetNumberOfPhysicalMonitorsFromHMONITOR(
            IntPtr hMonitor,
            out uint pdwNumberOfPhysicalMonitors);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool GetPhysicalMonitorsFromHMONITOR(
            IntPtr hMonitor,
            uint dwPhysicalMonitorArraySize,
            [Out] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool DestroyPhysicalMonitors(
            uint dwPhysicalMonitorArraySize,
            [In] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool GetMonitorBrightness(
            IntPtr hMonitor,
            out uint pdwMinimumBrightness,
            out uint pdwCurrentBrightness,
            out uint pdwMaximumBrightness);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool SetMonitorBrightness(
            IntPtr hMonitor,
            uint dwNewBrightness);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool GetMonitorContrast(
            IntPtr hMonitor,
            out uint pdwMinimumContrast,
            out uint pdwCurrentContrast,
            out uint pdwMaximumContrast);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool SetMonitorContrast(
            IntPtr hMonitor,
            uint dwNewContrast);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool GetVCPFeatureAndVCPFeatureReply(
            IntPtr hMonitor,
            byte bVCPCode,
            out uint pvct,
            out uint pdwCurrentValue,
            out uint pdwMaximumValue);

        [LibraryImport("dxva2.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static partial bool SetVCPFeature(
            IntPtr hMonitor,
            byte bVCPCode,
            uint dwNewValue);
    }
}
