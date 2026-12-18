using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;
using Moq;
using Xunit;
using Command.Controllers;
using Command.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Command.Hubs;
using NAudio.CoreAudioApi;

namespace Command.Tests
{
    public class MixerControllerTests
    {
        [Fact]
        public void GetAllOutputs_ReturnsOk()
        {
            var mockEnum = new Mock<Command.Audio.IAudioDeviceEnumerator>();
            var mockLoggerSvc = new Mock<ILogger<MixerService>>();
            mockEnum.Setup(e => e.EnumerateAudioEndPoints(It.IsAny<DataFlow>(), It.IsAny<DeviceState>()))
                .Returns(new List<Command.Audio.IAudioDevice>());

            var service = new MixerService(mockLoggerSvc.Object, mockEnum.Object);
            var mockLogger = new Mock<ILogger<MixerController>>();
            // O controller passou a emitir eventos pelo hub; o teste so precisa que a
            // dependencia exista (nao verifica broadcast aqui).
            var mockHub = new Mock<IHubContext<DeckHub>>();

            var controller = new MixerController(service, mockLogger.Object, mockHub.Object);
            var result = controller.GetAllOutputs() as OkObjectResult;

            Assert.NotNull(result);
            Assert.Equal(200, result.StatusCode);
        }

        [Fact]
        public void GetDefaultDevices_ReturnsOkWithDefaultOutputAndInput()
        {
            var mockEnum = new Mock<Command.Audio.IAudioDeviceEnumerator>();
            var mockLoggerSvc = new Mock<ILogger<MixerService>>();
            var mockService = new Mock<MixerService>(mockLoggerSvc.Object, mockEnum.Object) { CallBase = true };
            mockService.Setup(s => s.GetDefaultDevice(false)).Returns("out-1");
            mockService.Setup(s => s.GetDefaultDevice(true)).Returns("in-1");

            var mockLogger = new Mock<ILogger<MixerController>>();
            var mockHub = new Mock<IHubContext<DeckHub>>();

            var controller = new MixerController(mockService.Object, mockLogger.Object, mockHub.Object);
            var result = controller.GetDefaultDevices() as OkObjectResult;

            Assert.NotNull(result);
            Assert.Equal(200, result.StatusCode);

            using var doc = JsonDocument.Parse(JsonSerializer.Serialize(result.Value));
            Assert.Equal("out-1", doc.RootElement.GetProperty("defaultOutput").GetString());
            Assert.Equal("in-1", doc.RootElement.GetProperty("defaultInput").GetString());
        }

        [Fact]
        public async Task SetDefaultDevice_ValidDevice_SetsDefaultAndBroadcastsWindowsState()
        {
            var mockEnum = new Mock<Command.Audio.IAudioDeviceEnumerator>();
            var fakeDevice = new Mock<Command.Audio.IAudioDevice>();
            fakeDevice.SetupGet(d => d.Id).Returns("out-2");
            fakeDevice.SetupGet(d => d.FriendlyName).Returns("Headphones (USB)");
            fakeDevice.SetupGet(d => d.DeviceFriendlyName).Returns("USB Audio");
            fakeDevice.SetupGet(d => d.DataFlow).Returns(DataFlow.Render);
            fakeDevice.SetupGet(d => d.MasterVolumeLevelScalar).Returns(0.5f);
            fakeDevice.SetupGet(d => d.Mute).Returns(false);
            fakeDevice.Setup(d => d.Sessions).Returns(new List<Command.Audio.IAudioSession>());

            mockEnum.Setup(e => e.GetDevice("out-2"))
                .Returns(fakeDevice.Object);

            var mockLoggerSvc = new Mock<ILogger<MixerService>>();
            var mockService = new Mock<MixerService>(mockLoggerSvc.Object, mockEnum.Object) { CallBase = true };
            string? currentDefaultOutput = "out-1";
            mockService.Setup(s => s.SetDefaultDevice("out-2")).Callback(() => currentDefaultOutput = "out-2");
            mockService.Setup(s => s.GetDefaultDevice(false)).Returns(() => currentDefaultOutput);
            mockService.Setup(s => s.GetDefaultDevice(true)).Returns("in-1");

            var mockClients = new Mock<IHubClients>();
            var mockClientProxy = new Mock<IClientProxy>();
            object?[]? broadcastArgs = null;
            mockClientProxy
                .Setup(p => p.SendCoreAsync("ReceiveWindowsState", It.IsAny<object?[]>(), It.IsAny<CancellationToken>()))
                .Callback<string, object?[], CancellationToken>((_, args, _) => broadcastArgs = args)
                .Returns(Task.CompletedTask);
            mockClients.Setup(c => c.All).Returns(mockClientProxy.Object);

            var mockHub = new Mock<IHubContext<DeckHub>>();
            mockHub.Setup(h => h.Clients).Returns(mockClients.Object);

            var mockLogger = new Mock<ILogger<MixerController>>();
            var controller = new MixerController(mockService.Object, mockLogger.Object, mockHub.Object);

            var result = await controller.SetDefaultDevice("out-2") as OkObjectResult;

            Assert.NotNull(result);
            Assert.Equal(200, result.StatusCode);
            mockEnum.Verify(e => e.GetDevice("out-2"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<DataFlow>(), It.IsAny<DeviceState>()), Times.Never);
            fakeDevice.VerifyGet(d => d.Sessions, Times.Never);
            fakeDevice.Verify(d => d.Dispose(), Times.Once);
            mockService.Verify(s => s.SetDefaultDevice("out-2"), Times.Once);
            mockClientProxy.Verify(
                p => p.SendCoreAsync("ReceiveWindowsState", It.IsAny<object?[]>(), It.IsAny<CancellationToken>()),
                Times.Once);

            Assert.NotNull(broadcastArgs);
            Assert.Single(broadcastArgs!);
            using var broadcastDoc = JsonDocument.Parse(JsonSerializer.Serialize(broadcastArgs![0]));
            Assert.Equal("out-2", broadcastDoc.RootElement.GetProperty("defaultOutput").GetString());
            Assert.Equal("in-1", broadcastDoc.RootElement.GetProperty("defaultInput").GetString());
        }

        [Fact]
        public async Task SetDefaultDevice_UnknownDevice_ReturnsNotFound()
        {
            var mockEnum = new Mock<Command.Audio.IAudioDeviceEnumerator>();
            mockEnum.Setup(e => e.GetDevice("missing-device"))
                .Returns((Command.Audio.IAudioDevice?)null);

            var mockLoggerSvc = new Mock<ILogger<MixerService>>();
            var mockService = new Mock<MixerService>(mockLoggerSvc.Object, mockEnum.Object) { CallBase = true };

            var mockClients = new Mock<IHubClients>();
            var mockClientProxy = new Mock<IClientProxy>();
            mockClients.Setup(c => c.All).Returns(mockClientProxy.Object);
            var mockHub = new Mock<IHubContext<DeckHub>>();
            mockHub.Setup(h => h.Clients).Returns(mockClients.Object);

            var mockLogger = new Mock<ILogger<MixerController>>();
            var controller = new MixerController(mockService.Object, mockLogger.Object, mockHub.Object);

            var result = await controller.SetDefaultDevice("missing-device");

            Assert.IsType<NotFoundResult>(result);
            mockEnum.Verify(e => e.GetDevice("missing-device"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<DataFlow>(), It.IsAny<DeviceState>()), Times.Never);
            mockService.Verify(s => s.SetDefaultDevice(It.IsAny<string>()), Times.Never);
            mockClientProxy.Verify(
                p => p.SendCoreAsync(It.IsAny<string>(), It.IsAny<object?[]>(), It.IsAny<CancellationToken>()),
                Times.Never);
        }

        [Fact]
        public async Task SetDefaultDevice_WhenComErrorOccurs_ReturnsBadRequest()
        {
            var mockEnum = new Mock<Command.Audio.IAudioDeviceEnumerator>();
            var fakeDevice = new Mock<Command.Audio.IAudioDevice>();
            fakeDevice.SetupGet(d => d.Id).Returns("in-2");
            fakeDevice.SetupGet(d => d.FriendlyName).Returns("USB Mic");
            fakeDevice.SetupGet(d => d.DeviceFriendlyName).Returns("USB Audio");
            fakeDevice.SetupGet(d => d.DataFlow).Returns(DataFlow.Capture);
            fakeDevice.SetupGet(d => d.MasterVolumeLevelScalar).Returns(0.8f);
            fakeDevice.SetupGet(d => d.Mute).Returns(false);
            fakeDevice.Setup(d => d.Sessions).Returns(new List<Command.Audio.IAudioSession>());

            mockEnum.Setup(e => e.GetDevice("in-2"))
                .Returns(fakeDevice.Object);

            var mockLoggerSvc = new Mock<ILogger<MixerService>>();
            var mockService = new Mock<MixerService>(mockLoggerSvc.Object, mockEnum.Object) { CallBase = true };
            mockService.Setup(s => s.SetDefaultDevice("in-2")).Throws(new InvalidOperationException("COM error"));

            var mockClients = new Mock<IHubClients>();
            var mockClientProxy = new Mock<IClientProxy>();
            mockClients.Setup(c => c.All).Returns(mockClientProxy.Object);
            var mockHub = new Mock<IHubContext<DeckHub>>();
            mockHub.Setup(h => h.Clients).Returns(mockClients.Object);

            var mockLogger = new Mock<ILogger<MixerController>>();
            var controller = new MixerController(mockService.Object, mockLogger.Object, mockHub.Object);

            var result = await controller.SetDefaultDevice("in-2");

            Assert.IsType<BadRequestResult>(result);
            mockEnum.Verify(e => e.GetDevice("in-2"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<DataFlow>(), It.IsAny<DeviceState>()), Times.Never);
            fakeDevice.VerifyGet(d => d.Sessions, Times.Never);
            fakeDevice.Verify(d => d.Dispose(), Times.Once);
            mockClientProxy.Verify(
                p => p.SendCoreAsync(It.IsAny<string>(), It.IsAny<object?[]>(), It.IsAny<CancellationToken>()),
                Times.Never);
        }

        [Fact]
        public void GetOutput_UsesDirectDeviceLookup_WithoutEnumerating()
        {
            var mockEnum = new Mock<Command.Audio.IAudioDeviceEnumerator>();
            var fakeDevice = new Mock<Command.Audio.IAudioDevice>();
            fakeDevice.SetupGet(d => d.Id).Returns("out-1");
            fakeDevice.SetupGet(d => d.FriendlyName).Returns("Speakers (USB)");
            fakeDevice.SetupGet(d => d.DeviceFriendlyName).Returns("USB Audio");
            fakeDevice.SetupGet(d => d.DataFlow).Returns(DataFlow.Render);
            fakeDevice.SetupGet(d => d.MasterVolumeLevelScalar).Returns(0.6f);
            fakeDevice.SetupGet(d => d.Mute).Returns(false);
            fakeDevice.SetupGet(d => d.Sessions).Returns(new List<Command.Audio.IAudioSession>());

            mockEnum.Setup(e => e.GetDevice("out-1")).Returns(fakeDevice.Object);

            var service = new MixerService(new Mock<ILogger<MixerService>>().Object, mockEnum.Object);
            var controller = new MixerController(service, new Mock<ILogger<MixerController>>().Object, new Mock<IHubContext<DeckHub>>().Object);

            var result = controller.GetOutput("out-1") as OkObjectResult;

            Assert.NotNull(result);
            Assert.Equal(200, result.StatusCode);
            mockEnum.Verify(e => e.GetDevice("out-1"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<DataFlow>(), It.IsAny<DeviceState>()), Times.Never);
            fakeDevice.Verify(d => d.Dispose(), Times.Once);
        }

        [Fact]
        public void GetInput_WhenMissing_ReturnsBadRequest_WithoutEnumerating()
        {
            var mockEnum = new Mock<Command.Audio.IAudioDeviceEnumerator>();
            mockEnum.Setup(e => e.GetDevice("missing-in")).Returns((Command.Audio.IAudioDevice?)null);

            var service = new MixerService(new Mock<ILogger<MixerService>>().Object, mockEnum.Object);
            var controller = new MixerController(service, new Mock<ILogger<MixerController>>().Object, new Mock<IHubContext<DeckHub>>().Object);

            var result = controller.GetInput("missing-in");

            Assert.IsType<BadRequestResult>(result);
            mockEnum.Verify(e => e.GetDevice("missing-in"), Times.Once);
            mockEnum.Verify(e => e.EnumerateAudioEndPoints(It.IsAny<DataFlow>(), It.IsAny<DeviceState>()), Times.Never);
        }
    }
}
