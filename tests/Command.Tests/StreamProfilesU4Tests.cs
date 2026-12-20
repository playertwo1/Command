using Command.Models;
using Xunit;

namespace Command.Tests
{
    public sealed class StreamProfilesU4Tests
    {
        [Fact]
        public void Profiles_AreOrderedFromEconomyToCrisp()
        {
            Assert.True(StreamProfileCatalog.Economy.Fps < StreamProfileCatalog.Balanced.Fps);
            Assert.True(StreamProfileCatalog.Balanced.Fps < StreamProfileCatalog.Crisp.Fps);
            Assert.True(StreamProfileCatalog.Economy.Quality < StreamProfileCatalog.Balanced.Quality);
            Assert.True(StreamProfileCatalog.Balanced.Quality < StreamProfileCatalog.Crisp.Quality);
        }

        [Fact]
        public void Negotiate_WebRtcFallsBackSafelyToMjpegWithoutBenchmark()
        {
            var result = StreamProfileCatalog.Negotiate(
                StreamQualityProfile.Crisp,
                clientRequestsWebRtc: true,
                hostWebRtcBenchmarked: false);

            Assert.Equal("mjpeg", result.SelectedTransport);
            Assert.False(result.WebRtcEnabled);
            Assert.Equal("WEBRTC_BENCHMARK_NOT_RUN", result.FallbackReason);
            Assert.Equal(StreamQualityProfile.Crisp, result.ActiveProfile.Id);
        }
    }
}
