using System.Threading.Tasks;
using System.Collections.Generic;
using Microsoft.Extensions.Logging;
using Moq;
using Xunit;
using Command.Services;
using Command.Audio;
using Command.Mixer;

namespace Command.Tests
{
    public class MixerServiceTests
    {
        [Fact]
        public void FindAllOutputs_ReturnsList()
        {
            var mockEnum = new Mock<IAudioDeviceEnumerator>();
            var mockLogger = new Mock<ILogger<MixerService>>();

            // Arrange: return a single fake device
            var fakeDevice = new Mock<IAudioDevice>();
            fakeDevice.SetupGet(d => d.Id).Returns("device-1");
            fakeDevice.SetupGet(d => d.FriendlyName).Returns("Device 1 (Test)");
            fakeDevice.SetupGet(d => d.DeviceFriendlyName).Returns("DeviceFriendly");
            fakeDevice.SetupGet(d => d.DataFlow).Returns(NAudio.CoreAudioApi.DataFlow.Render);
            fakeDevice.SetupGet(d => d.MasterVolumeLevelScalar).Returns(1.0f);
            fakeDevice.SetupGet(d => d.Mute).Returns(false);
            fakeDevice.Setup(d => d.Sessions).Returns(new List<IAudioSession>());

            mockEnum.Setup(e => e.EnumerateAudioEndPoints(NAudio.CoreAudioApi.DataFlow.Render, NAudio.CoreAudioApi.DeviceState.Active))
                    .Returns(new List<IAudioDevice> { fakeDevice.Object });

            var svc = new MixerService(mockLogger.Object, mockEnum.Object);

            // Act
            var list = svc.FindAllOutputs();

            // Assert
            Assert.NotNull(list);
            Assert.Single(list);
            Assert.Equal("device-1", list[0].Id);
            Assert.NotNull(list[0].Config);
            Assert.True(list[0].Config.Enabled);
            Assert.Equal("Device 1", list[0].Config.CustomName);
        }

        [Fact]
        public void MixerEntity_NullTitle_UsesEmptyCustomName()
        {
            var master = new MixerMaster
            {
                Id = "device-null-title",
                Title = null
            };

            var entity = new MixerEntity(master);

            Assert.NotNull(entity.Config);
            Assert.True(entity.Config.Enabled);
            Assert.Equal(string.Empty, entity.Config.CustomName);
        }

        [Fact]
        public void FindOne_UsesGetDeviceDirectly_AndDisposesDevice()
        {
            var mockEnum = new Mock<IAudioDeviceEnumerator>();
            var mockLogger = new Mock<ILogger<MixerService>>();

            var fakeDevice = new Mock<IAudioDevice>();
            fakeDevice.SetupGet(d => d.Id).Returns("device-direct");
            fakeDevice.SetupGet(d => d.FriendlyName).Returns("Headset (USB)");
            fakeDevice.SetupGet(d => d.DeviceFriendlyName).Returns("USB Headset");
            fakeDevice.SetupGet(d => d.DataFlow).Returns(NAudio.CoreAudioApi.DataFlow.Render);
            fakeDevice.SetupGet(d => d.MasterVolumeLevelScalar).Returns(0.75f);
            fakeDevice.SetupGet(d => d.Mute).Returns(false);
            fakeDevice.SetupGet(d => d.Sessions).Returns(new List<IAudioSession>());

            mockEnum.Setup(e => e.GetDevice("device-direct")).Returns(fakeDevice.Object);

            var svc = new MixerService(mockLogger.Object, mockEnum.Object);

            var entity = svc.FindOne("device-direct");

            Assert.NotNull(entity);
            Assert.Equal("device-direct", entity.Id);
            Assert.Equal("Headset", entity.Config.CustomName);
            mockEnum.Verify(e => e.GetDevice("device-direct"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<NAudio.CoreAudioApi.DataFlow>(), It.IsAny<NAudio.CoreAudioApi.DeviceState>()), Times.Never);
            fakeDevice.Verify(d => d.Dispose(), Times.Once);
        }

        [Fact]
        public void FindOne_WhenMissing_ReturnsNull_WithoutEnumerating()
        {
            var mockEnum = new Mock<IAudioDeviceEnumerator>();
            var mockLogger = new Mock<ILogger<MixerService>>();
            mockEnum.Setup(e => e.GetDevice("missing")).Returns((IAudioDevice?)null);

            var svc = new MixerService(mockLogger.Object, mockEnum.Object);

            var entity = svc.FindOne("missing");

            Assert.Null(entity);
            mockEnum.Verify(e => e.GetDevice("missing"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<NAudio.CoreAudioApi.DataFlow>(), It.IsAny<NAudio.CoreAudioApi.DeviceState>()), Times.Never);
        }

        [Fact]
        public void DeviceExists_WhenFound_ReturnsTrue_DisposesDevice_AndSkipsSessions()
        {
            var mockEnum = new Mock<IAudioDeviceEnumerator>();
            var mockLogger = new Mock<ILogger<MixerService>>();

            var fakeDevice = new Mock<IAudioDevice>();
            fakeDevice.SetupGet(d => d.Id).Returns("device-exists");
            mockEnum.Setup(e => e.GetDevice("device-exists")).Returns(fakeDevice.Object);

            var svc = new MixerService(mockLogger.Object, mockEnum.Object);

            var exists = svc.DeviceExists("device-exists");

            Assert.True(exists);
            mockEnum.Verify(e => e.GetDevice("device-exists"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<NAudio.CoreAudioApi.DataFlow>(), It.IsAny<NAudio.CoreAudioApi.DeviceState>()), Times.Never);
            fakeDevice.VerifyGet(d => d.Sessions, Times.Never);
            fakeDevice.Verify(d => d.Dispose(), Times.Once);
        }

        [Fact]
        public void DeviceExists_WhenMissing_ReturnsFalse_WithoutEnumerating()
        {
            var mockEnum = new Mock<IAudioDeviceEnumerator>();
            var mockLogger = new Mock<ILogger<MixerService>>();
            mockEnum.Setup(e => e.GetDevice("missing")).Returns((IAudioDevice?)null);

            var svc = new MixerService(mockLogger.Object, mockEnum.Object);

            var exists = svc.DeviceExists("missing");

            Assert.False(exists);
            mockEnum.Verify(e => e.GetDevice("missing"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<NAudio.CoreAudioApi.DataFlow>(), It.IsAny<NAudio.CoreAudioApi.DeviceState>()), Times.Never);
        }
    }
}
