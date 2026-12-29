using System;
using System.Runtime.InteropServices;

namespace Command.Interop
{
    internal static partial class DisplayConfigNativeMethods
    {
        // QueryDisplayConfig / SetDisplayConfig constants
        internal const uint QdcOnlyActivePaths = 0x00000002;
        internal const uint QdcDatabaseCurrent = 0x00000004;
        internal const uint SdcTopologyInternal = 0x00000001;
        internal const uint SdcTopologyClone = 0x00000002;
        internal const uint SdcTopologyExtend = 0x00000004;
        internal const uint SdcTopologyExternal = 0x00000008;
        internal const uint SdcApply = 0x00000080;
        internal const uint SdcAllowChanges = 0x00000400;
        internal const int ErrorSuccess = 0;

        // DISPLAYCONFIG_VIDEO_OUTPUT_TECHNOLOGY internal panel values
        internal const uint OutputTechLvds = 6u;
        internal const uint OutputTechDisplayPortEmbedded = 11u;
        internal const uint OutputTechUdiEmbedded = 13u;
        internal const uint OutputTechInternal = 0x80000000u;

        // DISPLAYCONFIG_DEVICE_INFO_TYPE
        internal const uint DisplayConfigDeviceInfoGetSourceName = 1u;

        [StructLayout(LayoutKind.Sequential)]
        internal struct DisplayConfigRational
        {
            public uint Numerator;
            public uint Denominator;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DisplayConfigPathSourceInfo
        {
            public Luid AdapterId;
            public uint Id;
            public uint ModeInfoIdx;
            public uint StatusFlags;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DisplayConfigPathTargetInfo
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
        internal struct DisplayConfigPathInfo
        {
            public DisplayConfigPathSourceInfo SourceInfo;
            public DisplayConfigPathTargetInfo TargetInfo;
            public uint Flags;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal unsafe struct DisplayConfigModeInfo
        {
            public uint InfoType;
            public uint Id;
            public Luid AdapterId;
            public fixed byte ModeData[48];
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DisplayConfigDeviceInfoHeader
        {
            public uint Type;
            public uint Size;
            public Luid AdapterId;
            public uint Id;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal unsafe struct DisplayConfigSourceDeviceName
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
        internal static partial int GetDisplayConfigBufferSizes(
            uint flags,
            out uint numPathArrayElements,
            out uint numModeInfoArrayElements);

        internal static unsafe int QueryDisplayConfig(
            uint flags,
            ref uint numPathArrayElements,
            DisplayConfigPathInfo[] pathArray,
            ref uint numModeInfoArrayElements,
            DisplayConfigModeInfo[] modeInfoArray,
            out uint currentTopologyId)
        {
            uint topologyId = 0;
            int result = QueryDisplayConfigNative(
                flags,
                ref numPathArrayElements,
                pathArray,
                ref numModeInfoArrayElements,
                modeInfoArray,
                &topologyId);
            currentTopologyId = topologyId;
            return result;
        }

        internal static unsafe int QueryDisplayConfigActivePaths(
            uint flags,
            ref uint numPathArrayElements,
            DisplayConfigPathInfo[] pathArray,
            ref uint numModeInfoArrayElements,
            DisplayConfigModeInfo[] modeInfoArray,
            IntPtr currentTopologyId)
        {
            return QueryDisplayConfigNative(
                flags,
                ref numPathArrayElements,
                pathArray,
                ref numModeInfoArrayElements,
                modeInfoArray,
                (uint*)currentTopologyId);
        }

        [LibraryImport("user32.dll", EntryPoint = "QueryDisplayConfig", SetLastError = false)]
        private static unsafe partial int QueryDisplayConfigNative(
            uint flags,
            ref uint numPathArrayElements,
            [Out] DisplayConfigPathInfo[] pathArray,
            ref uint numModeInfoArrayElements,
            [Out] DisplayConfigModeInfo[] modeInfoArray,
            uint* currentTopologyId);

        [LibraryImport("user32.dll", SetLastError = false)]
        internal static partial int DisplayConfigGetDeviceInfo(ref DisplayConfigSourceDeviceName requestPacket);

        [LibraryImport("user32.dll", EntryPoint = "SetDisplayConfig", SetLastError = false)]
        internal static partial int SetDisplayConfigNative(
            uint numPathArrayElements,
            IntPtr pathArray,
            uint numModeInfoArrayElements,
            IntPtr modeInfoArray,
            uint flags);
    }
}
