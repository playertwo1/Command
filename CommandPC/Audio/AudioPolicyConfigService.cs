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

    internal interface IAudioPolicyConfigNative
    {
        (int Hr, IntPtr FactoryPtr) TryCreateFactory();
        int CreateHString(string value, out IntPtr hstring);
        string? ReadHString(IntPtr hstring);
        void DeleteHString(IntPtr hstring);
        void ReleaseFactory(IntPtr factoryPtr);
        int SetPersistedDefaultAudioEndpoint(IntPtr factoryPtr, uint processId, int flow, int role, IntPtr hDeviceId);
        int GetPersistedDefaultAudioEndpoint(IntPtr factoryPtr, uint processId, int flow, int role, out IntPtr hDeviceId);
    }

    /// <summary>
    /// Per-application audio output routing via Windows' undocumented IAudioPolicyConfigFactory
    /// (Windows 10 1809+ / Windows 11, same WinRT COM mechanism used by EarTrumpet).
    /// Uses direct vtable dispatch and manual HSTRING marshaling for .NET 8 compatibility.
    /// Always releases COM interfaces immediately and degrades cleanly on unsupported builds.
    /// </summary>
    public sealed partial class AudioPolicyConfigService : IAudioPolicyConfigService
    {
        internal const int EDataFlowRender = 0;
        internal const int ERoleConsole = 0;
        internal const int ERoleMultimedia = 1;
        internal const int SetPersistedDefaultAudioEndpointSlot = 25;
        internal const int GetPersistedDefaultAudioEndpointSlot = 26;

        private const string DevInterfaceAudioRender = "{e6327cad-dcec-4949-ae8a-991e976a79d2}";
        private const string MmDevicePrefix = @"\\?\SWD#MMDEVAPI#";

        private static readonly Guid IidAudioPolicyConfigWin10 = new("2a59116d-6c4f-45e0-a74f-707e3fef9258");
        private static readonly Guid IidAudioPolicyConfigWin11 = new("ab3d4648-e242-459f-b02f-541c70306324");

        private readonly ILogger<AudioPolicyConfigService>? _logger;
        private readonly IAudioPolicyConfigNative _native;
        private readonly bool? _isSupportedOverride;

        public AudioPolicyConfigService(ILogger<AudioPolicyConfigService>? logger = null)
            : this(logger, WindowsAudioPolicyConfigNative.Instance, isSupportedOverride: null)
        {
        }

        internal AudioPolicyConfigService(
            ILogger<AudioPolicyConfigService>? logger,
            IAudioPolicyConfigNative native,
            bool? isSupportedOverride = null)
        {
            _logger = logger;
            _native = native;
            _isSupportedOverride = isSupportedOverride;
        }

        public bool IsSupported =>
            _isSupportedOverride ?? (OperatingSystem.IsWindows() && OperatingSystem.IsWindowsVersionAtLeast(10, 0, 17763));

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

            return SetPersistedDefaultAudioEndpointCore(processId, renderDeviceId);
        }

        public string? GetPersistedDefaultAudioEndpoint(uint processId)
        {
            if (processId == 0 || !IsSupported)
            {
                return null;
            }

            return GetPersistedDefaultAudioEndpointCore(processId);
        }

        private AppAudioRouteResult SetPersistedDefaultAudioEndpointCore(uint processId, string? renderDeviceId)
        {
            IntPtr hDeviceId = IntPtr.Zero;
            IntPtr factoryPtr = IntPtr.Zero;
            try
            {
                var (hrFactory, ptr) = _native.TryCreateFactory();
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
                    var hrStr = _native.CreateHString(fullId, out hDeviceId);
                    if (hrStr < 0)
                    {
                        return new AppAudioRouteResult(false, "HSTRING_FAILED", "Falha ao preparar identificador do dispositivo.");
                    }
                }

                var hr1 = _native.SetPersistedDefaultAudioEndpoint(factoryPtr, processId, EDataFlowRender, ERoleMultimedia, hDeviceId);
                var hr2 = _native.SetPersistedDefaultAudioEndpoint(factoryPtr, processId, EDataFlowRender, ERoleConsole, hDeviceId);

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
                {
                    _native.DeleteHString(hDeviceId);
                }

                if (factoryPtr != IntPtr.Zero)
                {
                    _native.ReleaseFactory(factoryPtr);
                }
            }
        }

        private string? GetPersistedDefaultAudioEndpointCore(uint processId)
        {
            IntPtr factoryPtr = IntPtr.Zero;
            IntPtr hDeviceId = IntPtr.Zero;
            try
            {
                var (hrFactory, ptr) = _native.TryCreateFactory();
                factoryPtr = ptr;
                if (hrFactory < 0 || factoryPtr == IntPtr.Zero)
                {
                    return null;
                }

                var hr = _native.GetPersistedDefaultAudioEndpoint(factoryPtr, processId, EDataFlowRender, ERoleMultimedia, out hDeviceId);
                if (hr < 0 || hDeviceId == IntPtr.Zero)
                {
                    return null;
                }

                var raw = _native.ReadHString(hDeviceId);
                return ExtractMmDeviceId(raw);
            }
#pragma warning disable CA1031 // Best-effort COM query
            catch (Exception)
            {
                return null;
            }
#pragma warning restore CA1031
            finally
            {
                if (hDeviceId != IntPtr.Zero)
                {
                    _native.DeleteHString(hDeviceId);
                }

                if (factoryPtr != IntPtr.Zero)
                {
                    _native.ReleaseFactory(factoryPtr);
                }
            }
        }

        internal static unsafe int InvokeSetPersistedDefaultAudioEndpoint(
            IntPtr factoryPtr,
            uint processId,
            int flow,
            int role,
            IntPtr hDeviceId)
        {
            var vtable = *(IntPtr**)factoryPtr;
            var fn = (delegate* unmanaged[Stdcall]<IntPtr, uint, int, int, IntPtr, int>)vtable[SetPersistedDefaultAudioEndpointSlot];
            return fn(factoryPtr, processId, flow, role, hDeviceId);
        }

        internal static unsafe int InvokeGetPersistedDefaultAudioEndpoint(
            IntPtr factoryPtr,
            uint processId,
            int flow,
            int role,
            out IntPtr hDeviceId)
        {
            IntPtr result = IntPtr.Zero;
            var vtable = *(IntPtr**)factoryPtr;
            var fn = (delegate* unmanaged[Stdcall]<IntPtr, uint, int, int, IntPtr*, int>)vtable[GetPersistedDefaultAudioEndpointSlot];
            var hr = fn(factoryPtr, processId, flow, role, &result);
            hDeviceId = result;
            return hr;
        }

        [SupportedOSPlatform("windows")]
        private static (int Hr, IntPtr FactoryPtr) TryCreateFactoryWindows()
        {
            const string classId = "Windows.Media.Internal.AudioPolicyConfig";
            var hrStr = WindowsCreateString(classId, (uint)classId.Length, out var hClassId);
            if (hrStr < 0)
            {
                return (hrStr, IntPtr.Zero);
            }

            try
            {
                var iid11 = IidAudioPolicyConfigWin11;
                var hr11 = RoGetActivationFactory(hClassId, ref iid11, out var ptr11);
                if (hr11 >= 0 && ptr11 != IntPtr.Zero)
                {
                    return (hr11, ptr11);
                }

                var iid10 = IidAudioPolicyConfigWin10;
                var hr10 = RoGetActivationFactory(hClassId, ref iid10, out var ptr10);
                if (hr10 >= 0 && ptr10 != IntPtr.Zero)
                {
                    return (hr10, ptr10);
                }

                return (hr10, IntPtr.Zero);
            }
            finally
            {
                _ = WindowsDeleteString(hClassId);
            }
        }

        internal static string BuildDeviceInterfaceId(string mmDeviceId)
        {
            if (mmDeviceId.StartsWith(MmDevicePrefix, StringComparison.OrdinalIgnoreCase))
            {
                return mmDeviceId;
            }

            return $"{MmDevicePrefix}{mmDeviceId}#{DevInterfaceAudioRender}";
        }

        internal static string? ExtractMmDeviceId(string? deviceInterfaceId)
        {
            if (string.IsNullOrWhiteSpace(deviceInterfaceId))
            {
                return null;
            }

            if (!deviceInterfaceId.StartsWith(MmDevicePrefix, StringComparison.OrdinalIgnoreCase))
            {
                return deviceInterfaceId;
            }

            var rest = deviceInterfaceId[MmDevicePrefix.Length..];
            var hash = rest.IndexOf('#');
            return hash > 0 ? rest[..hash] : rest;
        }

        [LibraryImport("combase.dll")]
        private static partial int RoGetActivationFactory(IntPtr activatableClassId, ref Guid iid, out IntPtr factory);

        [LibraryImport("combase.dll", StringMarshalling = StringMarshalling.Utf16)]
        private static partial int WindowsCreateString(string sourceString, uint length, out IntPtr hstring);

        [LibraryImport("combase.dll")]
        private static partial IntPtr WindowsGetStringRawBuffer(IntPtr hstring, out uint length);

        [LibraryImport("combase.dll")]
        private static partial int WindowsDeleteString(IntPtr hstring);

        private sealed class WindowsAudioPolicyConfigNative : IAudioPolicyConfigNative
        {
            public static readonly WindowsAudioPolicyConfigNative Instance = new();

            public (int Hr, IntPtr FactoryPtr) TryCreateFactory() => TryCreateFactoryWindows();

            public int CreateHString(string value, out IntPtr hstring) =>
                WindowsCreateString(value, (uint)value.Length, out hstring);

            public string? ReadHString(IntPtr hstring)
            {
                if (hstring == IntPtr.Zero)
                {
                    return null;
                }

                var rawBuffer = WindowsGetStringRawBuffer(hstring, out var length);
                if (rawBuffer == IntPtr.Zero || length == 0)
                {
                    return null;
                }

                return Marshal.PtrToStringUni(rawBuffer, checked((int)length));
            }

            public void DeleteHString(IntPtr hstring) => _ = WindowsDeleteString(hstring);

            public void ReleaseFactory(IntPtr factoryPtr) => Marshal.Release(factoryPtr);

            public int SetPersistedDefaultAudioEndpoint(IntPtr factoryPtr, uint processId, int flow, int role, IntPtr hDeviceId) =>
                InvokeSetPersistedDefaultAudioEndpoint(factoryPtr, processId, flow, role, hDeviceId);

            public int GetPersistedDefaultAudioEndpoint(IntPtr factoryPtr, uint processId, int flow, int role, out IntPtr hDeviceId) =>
                InvokeGetPersistedDefaultAudioEndpoint(factoryPtr, processId, flow, role, out hDeviceId);
        }
    }
}
