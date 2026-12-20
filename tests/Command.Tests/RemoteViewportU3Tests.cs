using Command.Models;
using Xunit;

namespace Command.Tests
{
    public sealed class RemoteViewportU3Tests
    {
        [Fact]
        public void MonitorInfoDto_MapsPrimaryAndNegativeOriginMonitors()
        {
            var primary = new MonitorInfoDto(0, @"\\.\DISPLAY1", 0, 0, 1920, 1080, true, 1.25);
            Assert.Equal((0, 0), primary.MapNormalized(0, 0));
            Assert.Equal((1919, 1079), primary.MapNormalized(1, 1));
            Assert.Equal((960, 540), primary.MapNormalized(0.5, 0.5));

            var left = new MonitorInfoDto(1, @"\\.\DISPLAY2", -2560, -100, 2560, 1440, false, 1.5);
            Assert.Equal((-2560, -100), left.MapNormalized(0, 0));
            Assert.Equal((-1, 1339), left.MapNormalized(1, 1));
        }

        [Fact]
        public void MonitorInfoDto_ClampsOutOfRangeNormalizedCoordinates()
        {
            var monitor = new MonitorInfoDto(0, @"\\.\DISPLAY1", 0, 0, 1920, 1080, true);
            Assert.Equal((0, 0), monitor.MapNormalized(-0.5, -1.0));
            Assert.Equal((1919, 1079), monitor.MapNormalized(1.5, 2.0));
        }
    }
}
