using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using Command.Audio;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using NAudio.CoreAudioApi;
using Xunit;

namespace Command.Tests
{
    public class MixerAppRoutingTests
    {
        [Fact]
        public void AudioPolicyConfigService_BuildsAndExtractsMmDeviceId()
        {
            const string mmId = "{0.0.0.00000000}.{12345678-1234-1234-1234-1234567890ab}";
            var full = AudioPolicyConfigService.BuildDeviceInterfaceId(mmId);
            Assert.StartsWith(@"\\?\SWD#MMDEVAPI#", full, StringComparison.OrdinalIgnoreCase);
            Assert.Equal(mmId, AudioPolicyConfigService.ExtractMmDeviceId(full));
        }

        [Fact]
        public void AudioPolicyConfigService_DoesNotDeclareWinRtComImportInterfaces()
        {
            var nestedTypes = typeof(AudioPolicyConfigService).GetNestedTypes(
                BindingFlags.Public | BindingFlags.NonPublic);

            foreach (var type in nestedTypes)
            {
                Assert.Null(type.GetCustomAttribute<ComImportAttribute>());
                var ifaceType = type.GetCustomAttribute<InterfaceTypeAttribute>();
                if (ifaceType is not null)
                {
                    Assert.NotEqual(ComInterfaceType.InterfaceIsIInspectable, ifaceType.Value);
                }
            }
        }

        [Fact]
        public void AudioPolicyConfigService_DispatchesVtableSlot25_ForSetAndReset()
        {
            const string mmId = "{0.0.0.00000000}.{12345678-1234-1234-1234-1234567890ab}";
            using var native = new SyntheticVtableNative();
            var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, native, isSupportedOverride: true);

            var setResult = service.SetPersistedDefaultAudioEndpoint(4242, mmId);
            Assert.True(setResult.Success);
            Assert.Equal(2, native.SetCalls.Count);
            Assert.Equal(
                new[] { AudioPolicyConfigService.ERoleMultimedia, AudioPolicyConfigService.ERoleConsole },
                native.SetCalls.Select(c => c.Role).ToArray());
            Assert.All(native.SetCalls, call =>
            {
                Assert.Equal(native.FactoryPtr, call.ThisPtr);
                Assert.Equal(4242u, call.Pid);
                Assert.Equal(AudioPolicyConfigService.EDataFlowRender, call.Flow);
                Assert.NotEqual(IntPtr.Zero, call.HDeviceId);
                Assert.Equal(AudioPolicyConfigService.BuildDeviceInterfaceId(mmId), native.CreatedStrings[call.HDeviceId]);
            });
            Assert.Equal(1, native.CreateHStringCalls);
            Assert.Single(native.DeletedHStrings);
            Assert.Equal(1, native.ReleaseFactoryCalls);

            // Reset with null/whitespace passes IntPtr.Zero without creating an HSTRING
            native.SetCalls.Clear();
            var resetResult = service.SetPersistedDefaultAudioEndpoint(4242, "   ");
            Assert.True(resetResult.Success);
            Assert.Equal(2, native.SetCalls.Count);
            Assert.All(native.SetCalls, call => Assert.Equal(IntPtr.Zero, call.HDeviceId));
            Assert.Equal(1, native.CreateHStringCalls);
            Assert.Equal(2, native.ReleaseFactoryCalls);
        }

        [Fact]
        public void AudioPolicyConfigService_DispatchesVtableSlot26_ReadsAndDeletesHString()
        {
            const string mmId = "{0.0.0.00000000}.{aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee}";
            using var native = new SyntheticVtableNative
            {
                GetReturnValue = AudioPolicyConfigService.BuildDeviceInterfaceId(mmId),
            };
            var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, native, isSupportedOverride: true);

            var actual = service.GetPersistedDefaultAudioEndpoint(777);
            Assert.Equal(mmId, actual);
            Assert.Single(native.GetCalls);
            Assert.Equal(777u, native.GetCalls[0].Pid);
            Assert.Equal(AudioPolicyConfigService.EDataFlowRender, native.GetCalls[0].Flow);
            Assert.Equal(AudioPolicyConfigService.ERoleMultimedia, native.GetCalls[0].Role);
            Assert.Single(native.DeletedHStrings);
            Assert.Equal(1, native.ReleaseFactoryCalls);
        }

        [Fact]
        public void AudioPolicyConfigService_GetEndpoint_HandlesZeroAndEmptyAndDeletesOnDecodeThrow()
        {
            // Zero HSTRING -> null, no delete
            using (var zeroNative = new SyntheticVtableNative { GetReturnValue = null })
            {
                var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, zeroNative, isSupportedOverride: true);
                Assert.Null(service.GetPersistedDefaultAudioEndpoint(100));
                Assert.Empty(zeroNative.DeletedHStrings);
                Assert.Equal(1, zeroNative.ReleaseFactoryCalls);
            }

            // Empty HSTRING -> null, still deleted
            using (var emptyNative = new SyntheticVtableNative { GetReturnValue = string.Empty })
            {
                var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, emptyNative, isSupportedOverride: true);
                Assert.Null(service.GetPersistedDefaultAudioEndpoint(100));
                Assert.Single(emptyNative.DeletedHStrings);
                Assert.Equal(1, emptyNative.ReleaseFactoryCalls);
            }

            // ReadHString throws -> returns null, still deletes HSTRING and releases factory
            using (var throwingNative = new SyntheticVtableNative
            {
                GetReturnValue = AudioPolicyConfigService.BuildDeviceInterfaceId("dev-1"),
                ThrowOnReadHString = true,
            })
            {
                var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, throwingNative, isSupportedOverride: true);
                Assert.Null(service.GetPersistedDefaultAudioEndpoint(100));
                Assert.Single(throwingNative.DeletedHStrings);
                Assert.Equal(1, throwingNative.ReleaseFactoryCalls);
            }
        }

        [Fact]
        public void AudioPolicyConfigService_PropagatesErrorCodes()
        {
            // AUDIO_POLICY_UNAVAILABLE
            using (var unavailable = new SyntheticVtableNative { CreateFactoryHr = unchecked((int)0x80040154) })
            {
                var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, unavailable, isSupportedOverride: true);
                var res = service.SetPersistedDefaultAudioEndpoint(123, "dev-1");
                Assert.False(res.Success);
                Assert.Equal("AUDIO_POLICY_UNAVAILABLE", res.ErrorCode);
                Assert.Equal(0, unavailable.ReleaseFactoryCalls);
            }

            // HSTRING_FAILED
            using (var hstringFail = new SyntheticVtableNative { CreateHStringHr = unchecked((int)0x8007000E) })
            {
                var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, hstringFail, isSupportedOverride: true);
                var res = service.SetPersistedDefaultAudioEndpoint(123, "dev-1");
                Assert.False(res.Success);
                Assert.Equal("HSTRING_FAILED", res.ErrorCode);
                Assert.Equal(1, hstringFail.ReleaseFactoryCalls);
            }

            // ROUTE_FAILED when both roles fail
            using (var routeFail = new SyntheticVtableNative { SetEndpointHr = unchecked((int)0x80004005) })
            {
                var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, routeFail, isSupportedOverride: true);
                var res = service.SetPersistedDefaultAudioEndpoint(123, "dev-1");
                Assert.False(res.Success);
                Assert.Equal("ROUTE_FAILED", res.ErrorCode);
                Assert.Single(routeFail.DeletedHStrings);
                Assert.Equal(1, routeFail.ReleaseFactoryCalls);
            }

            // COM_ERROR when unexpected exception is thrown
            using (var comError = new SyntheticVtableNative { ThrowOnCreateFactory = true })
            {
                var service = new AudioPolicyConfigService(NullLogger<AudioPolicyConfigService>.Instance, comError, isSupportedOverride: true);
                var res = service.SetPersistedDefaultAudioEndpoint(123, "dev-1");
                Assert.False(res.Success);
                Assert.Equal("COM_ERROR", res.ErrorCode);
            }
        }

        [Fact]
        public void MixerService_SetAppOutputDevice_ValidatesDeviceAndDelegatesToPolicy()
        {
            var fakePolicy = new FakeAudioPolicyConfigService();
            var fakeEnum = new FakeAudioDeviceEnumerator(new[] { "dev-headphones" });
            var service = new MixerService(NullLogger<MixerService>.Instance, fakeEnum, fakePolicy);

            var ok = service.SetAppOutputDevice(4242, "dev-headphones");
            Assert.True(ok.Success);
            Assert.Equal(4242u, fakePolicy.LastPid);
            Assert.Equal("dev-headphones", fakePolicy.LastDeviceId);

            // Reset to system default
            var reset = service.SetAppOutputDevice(4242, null);
            Assert.True(reset.Success);
            Assert.Null(fakePolicy.LastDeviceId);

            // Unknown device rejected
            var missing = service.SetAppOutputDevice(4242, "dev-missing");
            Assert.False(missing.Success);
            Assert.Equal("DEVICE_NOT_FOUND", missing.ErrorCode);

            // Invalid PID rejected
            var invalidPid = service.SetAppOutputDevice(0, "dev-headphones");
            Assert.False(invalidPid.Success);
            Assert.Equal("INVALID_PID", invalidPid.ErrorCode);
        }

        private sealed class SyntheticVtableNative : IAudioPolicyConfigNative, IDisposable
        {
            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int SetEndpointFn(IntPtr thisPtr, uint processId, int flow, int role, IntPtr hDeviceId);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int GetEndpointFn(IntPtr thisPtr, uint processId, int flow, int role, out IntPtr hDeviceId);

            private readonly SetEndpointFn _setDelegate;
            private readonly GetEndpointFn _getDelegate;
            private readonly IntPtr _vtablePtr;
            private readonly IntPtr _objectPtr;
            private int _nextHStringToken = 0x1000;

            public SyntheticVtableNative()
            {
                _setDelegate = HandleSetEndpoint;
                _getDelegate = HandleGetEndpoint;

                const int slotCount = 27;
                _vtablePtr = Marshal.AllocHGlobal(slotCount * IntPtr.Size);
                for (var i = 0; i < slotCount; i++)
                {
                    Marshal.WriteIntPtr(_vtablePtr, i * IntPtr.Size, IntPtr.Zero);
                }

                Marshal.WriteIntPtr(
                    _vtablePtr,
                    AudioPolicyConfigService.SetPersistedDefaultAudioEndpointSlot * IntPtr.Size,
                    Marshal.GetFunctionPointerForDelegate(_setDelegate));
                Marshal.WriteIntPtr(
                    _vtablePtr,
                    AudioPolicyConfigService.GetPersistedDefaultAudioEndpointSlot * IntPtr.Size,
                    Marshal.GetFunctionPointerForDelegate(_getDelegate));

                _objectPtr = Marshal.AllocHGlobal(IntPtr.Size);
                Marshal.WriteIntPtr(_objectPtr, _vtablePtr);
            }

            public IntPtr FactoryPtr => _objectPtr;
            public int CreateFactoryHr { get; set; }
            public int CreateHStringHr { get; set; }
            public int SetEndpointHr { get; set; }
            public int GetEndpointHr { get; set; }
            public string? GetReturnValue { get; set; }
            public bool ThrowOnCreateFactory { get; set; }
            public bool ThrowOnReadHString { get; set; }

            public List<(IntPtr ThisPtr, uint Pid, int Flow, int Role, IntPtr HDeviceId)> SetCalls { get; } = new();
            public List<(IntPtr ThisPtr, uint Pid, int Flow, int Role)> GetCalls { get; } = new();
            public Dictionary<IntPtr, string> CreatedStrings { get; } = new();
            public List<IntPtr> DeletedHStrings { get; } = new();
            public int CreateHStringCalls { get; private set; }
            public int ReleaseFactoryCalls { get; private set; }

            public (int Hr, IntPtr FactoryPtr) TryCreateFactory()
            {
                if (ThrowOnCreateFactory)
                {
                    throw new COMException("Simulated COM failure");
                }

                return CreateFactoryHr < 0 ? (CreateFactoryHr, IntPtr.Zero) : (0, _objectPtr);
            }

            public int CreateHString(string value, out IntPtr hstring)
            {
                CreateHStringCalls++;
                if (CreateHStringHr < 0)
                {
                    hstring = IntPtr.Zero;
                    return CreateHStringHr;
                }

                hstring = new IntPtr(++_nextHStringToken);
                CreatedStrings[hstring] = value;
                return 0;
            }

            public string? ReadHString(IntPtr hstring)
            {
                if (ThrowOnReadHString)
                {
                    throw new InvalidOperationException("Simulated decode failure");
                }

                if (!CreatedStrings.TryGetValue(hstring, out var value) || value.Length == 0)
                {
                    return null;
                }

                return value;
            }

            public void DeleteHString(IntPtr hstring) => DeletedHStrings.Add(hstring);

            public void ReleaseFactory(IntPtr factoryPtr)
            {
                if (factoryPtr == _objectPtr)
                {
                    ReleaseFactoryCalls++;
                }
            }

            public int SetPersistedDefaultAudioEndpoint(IntPtr factoryPtr, uint processId, int flow, int role, IntPtr hDeviceId) =>
                AudioPolicyConfigService.InvokeSetPersistedDefaultAudioEndpoint(factoryPtr, processId, flow, role, hDeviceId);

            public int GetPersistedDefaultAudioEndpoint(IntPtr factoryPtr, uint processId, int flow, int role, out IntPtr hDeviceId) =>
                AudioPolicyConfigService.InvokeGetPersistedDefaultAudioEndpoint(factoryPtr, processId, flow, role, out hDeviceId);

            private int HandleSetEndpoint(IntPtr thisPtr, uint processId, int flow, int role, IntPtr hDeviceId)
            {
                SetCalls.Add((thisPtr, processId, flow, role, hDeviceId));
                return SetEndpointHr;
            }

            private int HandleGetEndpoint(IntPtr thisPtr, uint processId, int flow, int role, out IntPtr hDeviceId)
            {
                GetCalls.Add((thisPtr, processId, flow, role));
                if (GetEndpointHr < 0 || GetReturnValue is null)
                {
                    hDeviceId = IntPtr.Zero;
                    return GetEndpointHr;
                }

                hDeviceId = new IntPtr(++_nextHStringToken);
                CreatedStrings[hDeviceId] = GetReturnValue;
                return 0;
            }

            public void Dispose()
            {
                Marshal.FreeHGlobal(_objectPtr);
                Marshal.FreeHGlobal(_vtablePtr);
                GC.KeepAlive(_setDelegate);
                GC.KeepAlive(_getDelegate);
            }
        }

        private sealed class FakeAudioPolicyConfigService : IAudioPolicyConfigService
        {
            public bool IsSupported => true;
            public uint LastPid { get; private set; }
            public string? LastDeviceId { get; private set; }

            public AppAudioRouteResult SetPersistedDefaultAudioEndpoint(uint processId, string? renderDeviceId)
            {
                LastPid = processId;
                LastDeviceId = renderDeviceId;
                return new AppAudioRouteResult(true);
            }

            public string? GetPersistedDefaultAudioEndpoint(uint processId) => LastDeviceId;
        }

        private sealed class FakeAudioDeviceEnumerator : IAudioDeviceEnumerator
        {
            private readonly HashSet<string> _ids;
            public FakeAudioDeviceEnumerator(IEnumerable<string> ids) => _ids = new HashSet<string>(ids, StringComparer.OrdinalIgnoreCase);

            public IEnumerable<IAudioDevice> EnumerateAudioEndPoints(DataFlow dataFlow, DeviceState dwStateMask) =>
                Array.Empty<IAudioDevice>();

            public IAudioDevice? GetDevice(string id) => _ids.Contains(id) ? new FakeAudioDevice(id) : null;
        }

        private sealed class FakeAudioDevice : IAudioDevice
        {
            public FakeAudioDevice(string id) => Id = id;
            public string Id { get; }
            public string FriendlyName => Id;
            public string DeviceFriendlyName => Id;
            public DataFlow DataFlow => DataFlow.Render;
            public float MasterVolumeLevelScalar => 1f;
            public bool Mute => false;
            public IEnumerable<IAudioSession> Sessions => Array.Empty<IAudioSession>();
            public void Dispose() { }
        }
    }
}
