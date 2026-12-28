using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public sealed class PhoneMediaBridgeTests
    {
        [Fact]
        public async Task UpdateStateAsync_TracksActivePhoneMediaAndClearsOnDisconnect()
        {
            var svc = new PhoneMediaBridgeService(NullLogger<PhoneMediaBridgeService>.Instance);
            PhoneMediaStateDto? lastEvent = null;
            svc.StateChanged += s => lastEvent = s;

            await svc.UpdateStateAsync(
                "conn-1",
                "pixel-8",
                new PhoneMediaStateDto(null, "Spotify", "com.spotify.music", "Song A", "Artist A", "Album A", true, 12000, 180000));

            var current = svc.GetCurrentState();
            Assert.NotNull(current);
            Assert.Equal("pixel-8", current!.DeviceId);
            Assert.Equal("Song A", current.Title);
            Assert.True(current.Playing);
            Assert.Equal(current, lastEvent);

            await svc.ClearConnectionAsync("conn-1");
            Assert.Null(svc.GetCurrentState());
            Assert.Null(lastEvent);
        }

        [Fact]
        public async Task SendCommandAsync_ValidatesCommandAndActiveSession()
        {
            var svc = new PhoneMediaBridgeService(NullLogger<PhoneMediaBridgeService>.Instance);

            var invalid = await svc.SendCommandAsync("explode");
            Assert.False(invalid.Dispatched);
            Assert.Equal("UNKNOWN_COMMAND", invalid.Error);

            var offline = await svc.SendCommandAsync("play_pause");
            Assert.False(offline.Dispatched);
            Assert.Equal("PHONE_MEDIA_UNAVAILABLE", offline.Error);

            await svc.UpdateStateAsync(
                "conn-2",
                "phone-2",
                new PhoneMediaStateDto("phone-2", "YouTube Music", "com.google.android.apps.youtube.music", "Track B", "Artist B", null, true));

            var ok = await svc.SendCommandAsync("playpause");
            Assert.True(ok.Dispatched);
            Assert.Equal("phone-2", ok.DeviceId);

            var mismatch = await svc.SendCommandAsync("next", "other-phone");
            Assert.False(mismatch.Dispatched);
            Assert.Equal("PHONE_DEVICE_MISMATCH", mismatch.Error);
        }
    }
}
