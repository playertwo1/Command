using System;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using Microsoft.Extensions.Logging;

namespace Command.Audio
{
    public sealed record AppAudioRouteResult(bool Success, string? ErrorCode = null, string? ErrorMessage = null);

    public interface IAudioPolicyConfigService
    {
        bool IsSupported { get; }
        AppAudioRouteResult SetPersistedDefaultAudioEndpoint(uint processId, string? renderDeviceId);
        string? GetPersistedDefaultAudioEndpoint(uint processId);
    }

    /// <summary>
    /// Per-application audio output routing via Windows' undocumented IAudioPolicyConfigFactory
    /// (Windows 10 1809+ / Windows 11, same WinRT COM mechanism used by EarTrumpet).
    /// Always releases COM interfaces immediately and degrades cleanly on unsupported builds.
    /// </summary>
    public sealed class AudioPolicyConfigService : IAudioPolicyConfigService
    {
        private const int EDataFlowRender = 0;
        private const int ERoleMultimedia = 1;
        private const int ERoleConsole = 0;
        private const string DevInterfaceAudioRender = "{e6327cad-dcec-4949-ae8a-991e976a79d2}";
        private const string MmDevicePrefix = @"\\?\SWD#MMDEVAPI#";

        private static readonly Guid IidAudioPolicyConfigWin10 = new("2a59116d-6c4f-45e0-a74f-707e3fef9258");
        private static readonly Guid IidAudioPolicyConfigWin11 = new("ab3d4648-e242-459f-b02f-541c70306324");

        private readonly ILogger<AudioPolicyConfigService>? _logger;

        public AudioPolicyConfigService(ILogger<AudioPolicyConfigService>? logger = null)
        {
            _logger = logger;
        }

        public bool IsSupported =>
            OperatingSystem.IsWindows() && OperatingSystem.IsWindowsVersionAtLeast(10, 0, 17763);

        public AppAudioRouteResult SetPersistedDefaultAudioEndpoint(uint processId, string? renderDeviceId)
        {
            if (processId == 0)
            {
                return new AppAudioRouteResult(false, "INVALID_PID", "PID inválido.");
            }

            if (!IsSupported)
            {
                return new AppAudioRouteResult(
                    false,
                    "UNSUPPORTED_OS",
                    "O roteamento de áudio por aplicativo requer Windows 10 (1809+) ou Windows 11.");
            }

            return SetPersistedDefaultAudioEndpointWindows(processId, renderDeviceId);
        }

        public string? GetPersistedDefaultAudioEndpoint(uint processId)
        {
            if (processId == 0 || !IsSupported)
            {
                return null;
            }
            return GetPersistedDefaultAudioEndpointWindows(processId);
        }

        [SupportedOSPlatform("windows")]
        private AppAudioRouteResult SetPersistedDefaultAudioEndpointWindows(uint processId, string? renderDeviceId)
        {
            IntPtr hDeviceId = IntPtr.Zero;
            IntPtr factoryPtr = IntPtr.Zero;
            try
            {
                var (hrFactory, ptr, isWin11) = TryCreateFactory();
                factoryPtr = ptr;
                if (hrFactory < 0 || factoryPtr == IntPtr.Zero)
                {
                    _logger?.LogWarning("AudioPolicyConfigFactory indisponível (HR=0x{Hr:X8})", hrFactory);
                    return new AppAudioRouteResult(
                        false,
                        "AUDIO_POLICY_UNAVAILABLE",
                        "Interface de roteamento de áudio do Windows indisponível nesta versão.");
                }

                if (!string.IsNullOrWhiteSpace(renderDeviceId))
                {
                    var fullId = BuildDeviceInterfaceId(renderDeviceId.Trim());
                    var hrStr = WindowsCreateString(fullId, (uint)fullId.Length, out hDeviceId);
                    if (hrStr < 0)
                    {
                        return new AppAudioRouteResult(false, "HSTRING_FAILED", "Falha ao preparar identificador do dispositivo.");
                    }
                }

                int hr1;
                int hr2;
                if (isWin11)
                {
                    var factory = (IAudioPolicyConfigFactoryWin11)Marshal.GetObjectForIUnknown(factoryPtr);
                    try
                    {
                        hr1 = factory.SetPersistedDefaultAudioEndpoint(processId, EDataFlowRender, ERoleMultimedia, hDeviceId);
                        hr2 = factory.SetPersistedDefaultAudioEndpoint(processId, EDataFlowRender, ERoleConsole, hDeviceId);
                    }
                    finally
                    {
                        Marshal.ReleaseComObject(factory);
                    }
                }
                else
                {
                    var factory = (IAudioPolicyConfigFactoryWin10)Marshal.GetObjectForIUnknown(factoryPtr);
                    try
                    {
                        hr1 = factory.SetPersistedDefaultAudioEndpoint(processId, EDataFlowRender, ERoleMultimedia, hDeviceId);
                        hr2 = factory.SetPersistedDefaultAudioEndpoint(processId, EDataFlowRender, ERoleConsole, hDeviceId);
                    }
                    finally
                    {
                        Marshal.ReleaseComObject(factory);
                    }
                }

                if (hr1 < 0 && hr2 < 0)
                {
                    _logger?.LogWarning("SetPersistedDefaultAudioEndpoint falhou para PID {Pid}: HR1=0x{Hr1:X8}, HR2=0x{Hr2:X8}", processId, hr1, hr2);
                    return new AppAudioRouteResult(false, "ROUTE_FAILED", "Não foi possível alterar a saída de áudio do aplicativo.");
                }

                return new AppAudioRouteResult(true);
            }
#pragma warning disable CA1031 // COM/WinRT interop boundary returns structured failure
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "Erro COM ao rotear áudio do PID {Pid}", processId);
                return new AppAudioRouteResult(false, "COM_ERROR", "Falha ao comunicar com o serviço de áudio do Windows.");
            }
#pragma warning restore CA1031
            finally
            {
                if (hDeviceId != IntPtr.Zero)
                    _ = WindowsDeleteString(hDeviceId);
                if (factoryPtr != IntPtr.Zero)
                    Marshal.Release(factoryPtr);
            }
        }

        [SupportedOSPlatform("windows")]
        private string? GetPersistedDefaultAudioEndpointWindows(uint processId)
        {
            IntPtr factoryPtr = IntPtr.Zero;
            try
            {
                var (hrFactory, ptr, isWin11) = TryCreateFactory();
                factoryPtr = ptr;
                if (hrFactory < 0 || factoryPtr == IntPtr.Zero)
                    return null;

                string? raw;
                int hr;
                if (isWin11)
                {
                    var factory = (IAudioPolicyConfigFactoryWin11)Marshal.GetObjectForIUnknown(factoryPtr);
                    try
                    {
                        hr = factory.GetPersistedDefaultAudioEndpoint(processId, EDataFlowRender, ERoleMultimedia, out raw);
                    }
                    finally
                    {
                        Marshal.ReleaseComObject(factory);
                    }
                }
                else
                {
                    var factory = (IAudioPolicyConfigFactoryWin10)Marshal.GetObjectForIUnknown(factoryPtr);
                    try
                    {
                        hr = factory.GetPersistedDefaultAudioEndpoint(processId, EDataFlowRender, ERoleMultimedia, out raw);
                    }
                    finally
                    {
                        Marshal.ReleaseComObject(factory);
                    }
                }

                return hr >= 0 ? ExtractMmDeviceId(raw) : null;
            }
#pragma warning disable CA1031 // Best-effort COM query
            catch (Exception)
            {
                return null;
            }
#pragma warning restore CA1031
            finally
            {
                if (factoryPtr != IntPtr.Zero)
                    Marshal.Release(factoryPtr);
            }
        }

        [SupportedOSPlatform("windows")]
        private static (int Hr, IntPtr FactoryPtr, bool IsWin11) TryCreateFactory()
        {
            const string classId = "Windows.Media.Internal.AudioPolicyConfig";
            var hrStr = WindowsCreateString(classId, (uint)classId.Length, out var hClassId);
            if (hrStr < 0)
                return (hrStr, IntPtr.Zero, false);

            try
            {
                var iid11 = IidAudioPolicyConfigWin11;
                var hr11 = RoGetActivationFactory(hClassId, ref iid11, out var ptr11);
                if (hr11 >= 0 && ptr11 != IntPtr.Zero)
                    return (hr11, ptr11, true);

                var iid10 = IidAudioPolicyConfigWin10;
                var hr10 = RoGetActivationFactory(hClassId, ref iid10, out var ptr10);
                if (hr10 >= 0 && ptr10 != IntPtr.Zero)
                    return (hr10, ptr10, false);

                return (hr10, IntPtr.Zero, false);
            }
            finally
            {
                _ = WindowsDeleteString(hClassId);
            }
        }

        internal static string BuildDeviceInterfaceId(string mmDeviceId)
        {
            if (mmDeviceId.StartsWith(MmDevicePrefix, StringComparison.OrdinalIgnoreCase))
                return mmDeviceId;
            return $"{MmDevicePrefix}{mmDeviceId}#{DevInterfaceAudioRender}";
        }

        internal static string? ExtractMmDeviceId(string? deviceInterfaceId)
        {
            if (string.IsNullOrWhiteSpace(deviceInterfaceId))
                return null;
            if (!deviceInterfaceId.StartsWith(MmDevicePrefix, StringComparison.OrdinalIgnoreCase))
                return deviceInterfaceId;
            var rest = deviceInterfaceId[MmDevicePrefix.Length..];
            var hash = rest.IndexOf('#');
            return hash > 0 ? rest[..hash] : rest;
        }

        [DllImport("combase.dll", PreserveSig = true)]
        private static extern int RoGetActivationFactory(IntPtr activatableClassId, ref Guid iid, out IntPtr factory);

        [DllImport("combase.dll", PreserveSig = true)]
        private static extern int WindowsCreateString([MarshalAs(UnmanagedType.LPWStr)] string sourceString, uint length, out IntPtr hstring);

        [DllImport("combase.dll", PreserveSig = true)]
        private static extern int WindowsDeleteString(IntPtr hstring);

        [ComImport, Guid("2a59116d-6c4f-45e0-a74f-707e3fef9258"), InterfaceType(ComInterfaceType.InterfaceIsIInspectable)]
        private interface IAudioPolicyConfigFactoryWin10
        {
            int __incomplete__add_CtxVolumeChange();
            int __incomplete__remove_CtxVolumeChanged();
            int __incomplete__add_RingerVibrateStateChanged();
            int __incomplete__remove_RingerVibrateStateChange();
            int __incomplete__SetVolumeGroupGainForId();
            int __incomplete__GetVolumeGroupGainForId();
            int __incomplete__GetActiveVolumeGroupForEndpointId();
            int __incomplete__GetVolumeGroupsForEndpoint();
            int __incomplete__GetCurrentVolumeContext();
            int __incomplete__SetVolumeGroupMuteForId();
            int __incomplete__GetVolumeGroupMuteForId();
            int __incomplete__SetRingerVibrateState();
            int __incomplete__GetRingerVibrateState();
            int __incomplete__SetPreferredChatApplication();
            int __incomplete__ResetPreferredChatApplication();
            int __incomplete__GetPreferredChatApplication();
            int __incomplete__GetCurrentChatApplications();
            int __incomplete__add_ChatContextChanged();
            int __incomplete__remove_ChatContextChanged();
            [PreserveSig]
            int SetPersistedDefaultAudioEndpoint(uint processId, int flow, int role, IntPtr deviceId);
            [PreserveSig]
            int GetPersistedDefaultAudioEndpoint(uint processId, int flow, int role, [MarshalAs(UnmanagedType.HString)] out string? deviceId);
            [PreserveSig]
            int ClearAllPersistedApplicationDefaultEndpoints();
        }

        [ComImport, Guid("ab3d4648-e242-459f-b02f-541c70306324"), InterfaceType(ComInterfaceType.InterfaceIsIInspectable)]
        private interface IAudioPolicyConfigFactoryWin11
        {
            int __incomplete__add_CtxVolumeChange();
            int __incomplete__remove_CtxVolumeChanged();
            int __incomplete__add_RingerVibrateStateChanged();
            int __incomplete__remove_RingerVibrateStateChange();
            int __incomplete__SetVolumeGroupGainForId();
            int __incomplete__GetVolumeGroupGainForId();
            int __incomplete__GetActiveVolumeGroupForEndpointId();
            int __incomplete__GetVolumeGroupsForEndpoint();
            int __incomplete__GetCurrentVolumeContext();
            int __incomplete__SetVolumeGroupMuteForId();
            int __incomplete__GetVolumeGroupMuteForId();
            int __incomplete__SetRingerVibrateState();
            int __incomplete__GetRingerVibrateState();
            int __incomplete__SetPreferredChatApplication();
            int __incomplete__ResetPreferredChatApplication();
            int __incomplete__GetPreferredChatApplication();
            int __incomplete__GetCurrentChatApplications();
            int __incomplete__add_ChatContextChanged();
            int __incomplete__remove_ChatContextChanged();
            [PreserveSig]
            int SetPersistedDefaultAudioEndpoint(uint processId, int flow, int role, IntPtr deviceId);
            [PreserveSig]
            int GetPersistedDefaultAudioEndpoint(uint processId, int flow, int role, [MarshalAs(UnmanagedType.HString)] out string? deviceId);
            [PreserveSig]
            int ClearAllPersistedApplicationDefaultEndpoints();
        }
    }
}
