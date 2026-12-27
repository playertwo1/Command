using System;
using System.Collections.Generic;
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
