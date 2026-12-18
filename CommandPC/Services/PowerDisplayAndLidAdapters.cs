using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Command.Services
{
    public interface IDisplayPowerAdapter
    {
        bool HasValidInteractiveSession();
        bool TryTurnOffDisplays(out string? errorMessage);
    }

    public sealed record LidCapabilitiesSnapshot(
        bool LidPresent,
        bool IsBlockedByPolicy = false,
        bool IsPermissionDenied = false,
        string? ErrorMessage = null);

    public sealed record LidSchemeSnapshot(
        Guid SchemeGuid,
        string SchemeName,
        uint AcLidActionIndex,
        uint DcLidActionIndex);

    public interface ILidPowerAdapter
    {
        LidCapabilitiesSnapshot GetCapabilities();
        bool TryReadActiveScheme(
            out LidSchemeSnapshot? snapshot,
            out bool isPermissionDenied,
            out bool isBlockedByPolicy,
            out string? errorMessage);
        bool TryWriteAcLidAction(
            Guid schemeGuid,
            uint acActionIndex,
            out bool isPermissionDenied,
            out bool isBlockedByPolicy,
            out string? errorMessage);
        bool TryApplyScheme(
            Guid schemeGuid,
            out bool isPermissionDenied,
            out bool isBlockedByPolicy,
            out string? errorMessage);
    }

    public sealed class WindowsDisplayPowerAdapter : IDisplayPowerAdapter
    {
        private static readonly IntPtr HwndBroadcast = new(0xffff);
        private const uint WmSysCommand = 0x0112;
        private static readonly UIntPtr ScMonitorPower = new(0xF170);
        private static readonly IntPtr MonitorPowerOff = new(2);
        private const uint SmtoAbortIfHung = 0x0002;
        private const uint TimeoutMs = 2000;
        private const uint InvalidSessionId = 0xFFFFFFFF;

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
#pragma warning disable CA1031 // Best-effort powercfg process probe
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "PowerLidAdapter: falha ao executar powercfg");
                return false;
            }
#pragma warning restore CA1031
        }

        public bool TryTurnOffDisplays(out string? errorMessage)
        {
            errorMessage = null;
            if (!HasValidInteractiveSession())
            {
                errorMessage = "Nenhuma sessão interativa válida disponível para desligar a tela.";
                return false;
            }

            IntPtr result = SendMessageTimeoutNative(
                HwndBroadcast,
                WmSysCommand,
                ScMonitorPower,
                MonitorPowerOff,
                SmtoAbortIfHung,
                TimeoutMs,
                out _);

            if (result == IntPtr.Zero)
            {
                int err = Marshal.GetLastWin32Error();
                errorMessage = err != 0
                    ? $"Falha nativa ao enviar SC_MONITORPOWER (Win32={err})."
                    : "Tempo esgotado ou falha ao enviar comando para desligar a tela.";
                return false;
            }

            return true;
        }

        [DllImport("kernel32.dll", SetLastError = false)]
        private static extern uint WTSGetActiveConsoleSessionId();

        [DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern IntPtr SendMessageTimeoutNative(
            IntPtr hWnd,
            uint msg,
            UIntPtr wParam,
            IntPtr lParam,
            uint fuFlags,
            uint uTimeout,
            out UIntPtr lpdwResult);
    }

    public sealed class WindowsLidPowerAdapter : ILidPowerAdapter
    {
        // GUID_SYSTEM_BUTTON_SUBGROUP = 4f971e89-eebd-4455-a8de-9e59040e7347
        private static Guid SubgroupSystemButtons = new("4f971e89-eebd-4455-a8de-9e59040e7347");

        // GUID_LIDCLOSE_ACTION = 5ca83367-6e45-459f-a27b-476b1d01c936
        private static Guid SettingLidCloseAction = new("5ca83367-6e45-459f-a27b-476b1d01c936");

        private const uint ErrorSuccess = 0;
        private const uint ErrorAccessDenied = 5;
        private const uint ErrorAccessDisabledByPolicy = 1260;

        public LidCapabilitiesSnapshot GetCapabilities()
        {
            if (!OperatingSystem.IsWindows())
            {
                return new LidCapabilitiesSnapshot(false, ErrorMessage: "Recurso suportado apenas no Windows.");
            }

            if (!GetPwrCapabilitiesNative(out var caps))
            {
                int err = Marshal.GetLastWin32Error();
                return new LidCapabilitiesSnapshot(
                    LidPresent: false,
                    IsPermissionDenied: err == ErrorAccessDenied,
                    IsBlockedByPolicy: err == ErrorAccessDisabledByPolicy,
                    ErrorMessage: $"Falha ao consultar capacidades de energia (Win32={err}).");
            }

            return new LidCapabilitiesSnapshot(LidPresent: caps.LidPresent != 0);
        }

        public bool TryReadActiveScheme(
            out LidSchemeSnapshot? snapshot,
            out bool isPermissionDenied,
            out bool isBlockedByPolicy,
            out string? errorMessage)
        {
            snapshot = null;
            isPermissionDenied = false;
            isBlockedByPolicy = false;
            errorMessage = null;

            if (!OperatingSystem.IsWindows())
            {
                errorMessage = "Recurso suportado apenas no Windows.";
                return false;
            }

            IntPtr activePolicyPtr = IntPtr.Zero;
            try
            {
                uint res = PowerGetActiveSchemeNative(IntPtr.Zero, out activePolicyPtr);
                if (res != ErrorSuccess || activePolicyPtr == IntPtr.Zero)
                {
                    ClassifyWin32Error(res, out isPermissionDenied, out isBlockedByPolicy);
                    errorMessage = $"Falha ao ler plano de energia ativo (Win32={res}).";
                    return false;
                }

                var schemeGuid = Marshal.PtrToStructure<Guid>(activePolicyPtr);
                uint acRes = PowerReadACValueIndexNative(
                    IntPtr.Zero,
                    ref schemeGuid,
                    ref SubgroupSystemButtons,
                    ref SettingLidCloseAction,
                    out uint acValue);

                if (acRes != ErrorSuccess)
                {
                    ClassifyWin32Error(acRes, out isPermissionDenied, out isBlockedByPolicy);
                    errorMessage = $"Falha ao ler ação da tampa na tomada (Win32={acRes}).";
                    return false;
                }

                uint dcRes = PowerReadDCValueIndexNative(
                    IntPtr.Zero,
                    ref schemeGuid,
                    ref SubgroupSystemButtons,
                    ref SettingLidCloseAction,
                    out uint dcValue);

                if (dcRes != ErrorSuccess)
                {
                    ClassifyWin32Error(dcRes, out isPermissionDenied, out isBlockedByPolicy);
                    errorMessage = $"Falha ao ler ação da tampa na bateria (Win32={dcRes}).";
                    return false;
                }

                string schemeName = ReadFriendlyNameOrFallback(schemeGuid);
                snapshot = new LidSchemeSnapshot(schemeGuid, schemeName, acValue, dcValue);
                return true;
            }
            finally
            {
                if (activePolicyPtr != IntPtr.Zero)
                {
                    LocalFreeNative(activePolicyPtr);
                }
            }
        }

        public bool TryWriteAcLidAction(
            Guid schemeGuid,
            uint acActionIndex,
            out bool isPermissionDenied,
            out bool isBlockedByPolicy,
            out string? errorMessage)
        {
            isPermissionDenied = false;
            isBlockedByPolicy = false;
            errorMessage = null;

            if (!OperatingSystem.IsWindows())
            {
                errorMessage = "Recurso suportado apenas no Windows.";
                return false;
            }

            uint res = PowerWriteACValueIndexNative(
                IntPtr.Zero,
                ref schemeGuid,
                ref SubgroupSystemButtons,
                ref SettingLidCloseAction,
                acActionIndex);

            if (res != ErrorSuccess)
            {
                ClassifyWin32Error(res, out isPermissionDenied, out isBlockedByPolicy);
                errorMessage = $"Falha ao gravar política da tampa na tomada (Win32={res}).";
                return false;
            }

            return true;
        }

        public bool TryApplyScheme(
            Guid schemeGuid,
            out bool isPermissionDenied,
            out bool isBlockedByPolicy,
            out string? errorMessage)
        {
            isPermissionDenied = false;
            isBlockedByPolicy = false;
            errorMessage = null;

            if (!OperatingSystem.IsWindows())
            {
                errorMessage = "Recurso suportado apenas no Windows.";
                return false;
            }

            uint res = PowerSetActiveSchemeNative(IntPtr.Zero, ref schemeGuid);
            if (res != ErrorSuccess)
            {
                ClassifyWin32Error(res, out isPermissionDenied, out isBlockedByPolicy);
                errorMessage = $"Falha ao reaplicar plano de energia ativo (Win32={res}).";
                return false;
            }

            return true;
        }

        private static string ReadFriendlyNameOrFallback(Guid schemeGuid)
        {
            uint size = 0;
            uint probe = PowerReadFriendlyNameNative(
                IntPtr.Zero,
                ref schemeGuid,
                IntPtr.Zero,
                IntPtr.Zero,
                IntPtr.Zero,
                ref size);

            if (size == 0 || (probe != ErrorSuccess && probe != 234)) // 234 = ERROR_MORE_DATA
            {
                return schemeGuid.ToString("D");
            }

            IntPtr buffer = Marshal.AllocHGlobal((int)size);
            try
            {
                uint read = PowerReadFriendlyNameNative(
                    IntPtr.Zero,
                    ref schemeGuid,
                    IntPtr.Zero,
                    IntPtr.Zero,
                    buffer,
                    ref size);

                if (read == ErrorSuccess)
                {
                    return Marshal.PtrToStringUni(buffer) ?? schemeGuid.ToString("D");
                }
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
            }

            return schemeGuid.ToString("D");
        }

        private static void ClassifyWin32Error(uint code, out bool isPermissionDenied, out bool isBlockedByPolicy)
        {
            isPermissionDenied = code == ErrorAccessDenied;
            isBlockedByPolicy = code == ErrorAccessDisabledByPolicy;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SystemPowerCapabilities
        {
            public byte PowerButtonPresent;
            public byte SleepButtonPresent;
            public byte LidPresent;
            public byte SystemS1;
            public byte SystemS2;
            public byte SystemS3;
            public byte SystemS4;
            public byte SystemS5;
            public byte HiberFilePresent;
            public byte FullWake;
            public byte VideoDimPresent;
            public byte ApmPresent;
            public byte UpsPresent;
            public byte ThermalControl;
            public byte ProcessorThrottle;
            public byte ProcessorMinThrottle;
            public byte ProcessorMaxThrottle;
            public byte FastSystemS4;
            public byte Hiberboot;
            public byte WakeOnAc;
            public byte WakeOnDc;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 3)]
            public byte[] Spare2;
            public byte DiskSpinDown;
            public byte HiberFileType;
            public byte AoAc;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 6)]
            public byte[] Spare3;
            public byte SystemBatteriesPresent;
            public byte BatteriesAreShortTerm;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 3 * 12)]
            public byte[] BatteryScale;
            public uint AcOnLineWake;
            public uint SoftLidWake;
            public uint RtcWake;
            public uint MinDeviceWakeState;
            public uint DefaultLowLatencyWake;
        }

        [DllImport("PowrProf.dll", EntryPoint = "GetPwrCapabilities", SetLastError = true)]
        private static extern bool GetPwrCapabilitiesNative(out SystemPowerCapabilities lpSystemPowerCapabilities);

        [DllImport("PowrProf.dll", EntryPoint = "PowerGetActiveScheme", SetLastError = false)]
        private static extern uint PowerGetActiveSchemeNative(IntPtr userRootPowerKey, out IntPtr activePolicyGuid);

        [DllImport("PowrProf.dll", EntryPoint = "PowerSetActiveScheme", SetLastError = false)]
        private static extern uint PowerSetActiveSchemeNative(IntPtr userRootPowerKey, ref Guid schemeGuid);

        [DllImport("PowrProf.dll", EntryPoint = "PowerReadACValueIndex", SetLastError = false)]
        private static extern uint PowerReadACValueIndexNative(
            IntPtr rootPowerKey,
            ref Guid schemeGuid,
            ref Guid subGroupOfPowerSettingsGuid,
            ref Guid powerSettingGuid,
            out uint acValueIndex);

        [DllImport("PowrProf.dll", EntryPoint = "PowerReadDCValueIndex", SetLastError = false)]
        private static extern uint PowerReadDCValueIndexNative(
            IntPtr rootPowerKey,
            ref Guid schemeGuid,
            ref Guid subGroupOfPowerSettingsGuid,
            ref Guid powerSettingGuid,
            out uint dcValueIndex);

        [DllImport("PowrProf.dll", EntryPoint = "PowerWriteACValueIndex", SetLastError = false)]
        private static extern uint PowerWriteACValueIndexNative(
            IntPtr rootPowerKey,
            ref Guid schemeGuid,
            ref Guid subGroupOfPowerSettingsGuid,
            ref Guid powerSettingGuid,
            uint acValueIndex);

        [DllImport("PowrProf.dll", EntryPoint = "PowerReadFriendlyName", SetLastError = false, CharSet = CharSet.Unicode)]
        private static extern uint PowerReadFriendlyNameNative(
            IntPtr rootPowerKey,
            ref Guid schemeGuid,
            IntPtr subGroupOfPowerSettingsGuid,
            IntPtr powerSettingGuid,
            IntPtr buffer,
            ref uint bufferSize);

        [DllImport("kernel32.dll", EntryPoint = "LocalFree", SetLastError = true)]
        private static extern IntPtr LocalFreeNative(IntPtr hMem);
    }
}
