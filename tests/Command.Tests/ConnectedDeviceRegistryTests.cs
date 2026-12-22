using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Controllers;
using Command.Hubs;
using Command.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Moq;
using Xunit;

namespace Command.Tests
{
    public sealed class ConnectedDeviceRegistryTests
    {
        private static (Mock<IHubContext<DeckHub>> HubContext, Mock<IClientProxy> ClientProxy, List<IReadOnlyList<string>> SentTargets) CreateHubMock()
        {
            var sentTargets = new List<IReadOnlyList<string>>();
            var clientProxy = new Mock<IClientProxy>();
            clientProxy
                .Setup(p => p.SendCoreAsync(
                    ConnectedDeviceRegistry.RingDeviceEvent,
                    It.IsAny<object?[]>(),
                    It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);

            var clients = new Mock<IHubClients>();
            clients
                .Setup(c => c.Clients(It.IsAny<IReadOnlyList<string>>()))
                .Callback<IReadOnlyList<string>>(ids => sentTargets.Add(ids.ToList()))
                .Returns(clientProxy.Object);

            var hubContext = new Mock<IHubContext<DeckHub>>();
            hubContext.SetupGet(h => h.Clients).Returns(clients.Object);

            return (hubContext, clientProxy, sentTargets);
        }

        [Fact]
        public void MultiConnectionTracking_DisconnectCleanupAndBatteryRemoval()
        {
            var registry = new ConnectedDeviceRegistry();
            var stateChangedCount = 0;
            registry.StateChanged += () => stateChangedCount++;

            registry.RegisterConnection("conn-1", "device-a");
            registry.RegisterConnection("conn-2", "device-a");

            Assert.True(registry.IsConnected("device-a"));
            Assert.Equal(2, registry.GetDeviceState("device-a")!.ActiveConnections);
            Assert.True(registry.UpdateBattery("conn-1", 78, isCharging: true));
            Assert.Equal(78, registry.GetBattery("device-a")!.Percent);
            Assert.True(registry.GetBattery("device-a")!.IsCharging);

            // Disconnecting one of two connections keeps device connected and preserves battery snapshot
            registry.UnregisterConnection("conn-1");
            Assert.True(registry.IsConnected("device-a"));
            Assert.Equal(1, registry.GetDeviceState("device-a")!.ActiveConnections);
            Assert.NotNull(registry.GetBattery("device-a"));

            // Disconnecting the last connection removes device and clears stale battery snapshot
            registry.UnregisterConnection("conn-2");
            Assert.False(registry.IsConnected("device-a"));
            Assert.Null(registry.GetDeviceState("device-a"));
            Assert.Null(registry.GetBattery("device-a"));
            Assert.True(stateChangedCount >= 4);
        }

        [Fact]
        public void ConnectionsWithoutDeviceId_AreIgnored()
        {
            var registry = new ConnectedDeviceRegistry();

            registry.RegisterConnection("web-conn-1", null);
            registry.RegisterConnection("web-conn-2", "   ");
            registry.RegisterConnection(null, "device-a");

            Assert.Empty(registry.GetConnectedDevices());
            Assert.False(registry.UpdateBattery("web-conn-1", 50, isCharging: false));
        }

        [Theory]
        [InlineData(-25, 0)]
        [InlineData(0, 0)]
        [InlineData(64, 64)]
        [InlineData(100, 100)]
        [InlineData(180, 100)]
        public void UpdateBattery_ClampsPercentBetweenZeroAndHundred(int inputPercent, int expectedPercent)
        {
            var registry = new ConnectedDeviceRegistry();
            registry.RegisterConnection("conn-1", "device-clamp");

            Assert.True(registry.UpdateBattery("conn-1", inputPercent, isCharging: false));

            var snapshot = registry.GetBattery("device-clamp");
            Assert.NotNull(snapshot);
            Assert.Equal(expectedPercent, snapshot!.Percent);
        }

        [Fact]
        public async Task RingDeviceAsync_SendsToAllActiveConnectionsAndRejectsOfflineDevices()
        {
            var (hubContext, clientProxy, sentTargets) = CreateHubMock();
            var registry = new ConnectedDeviceRegistry(hubContext.Object);

            // Offline device returns false without sending
            Assert.False(await registry.RingDeviceAsync("offline-device"));
            clientProxy.Verify(
                p => p.SendCoreAsync(It.IsAny<string>(), It.IsAny<object?[]>(), It.IsAny<CancellationToken>()),
                Times.Never);

            // Connected device with two active connections receives RingDevice on both
            registry.RegisterConnection("conn-1", "phone-1");
            registry.RegisterConnection("conn-2", "phone-1");

            Assert.True(await registry.RingDeviceAsync("phone-1"));
            Assert.Single(sentTargets);
            Assert.Contains("conn-1", sentTargets[0]);
            Assert.Contains("conn-2", sentTargets[0]);
            clientProxy.Verify(
                p => p.SendCoreAsync(
                    ConnectedDeviceRegistry.RingDeviceEvent,
                    It.IsAny<object?[]>(),
                    It.IsAny<CancellationToken>()),
                Times.Once);
        }

        [Fact]
        public async Task PairingController_ExposesBatteryStateAndRingEndpoint()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-devices-{Guid.NewGuid():N}");
            try
            {
                var (hubContext, _, _) = CreateHubMock();
                var registry = new ConnectedDeviceRegistry(hubContext.Object);
                var tickets = new ControlPairingTicketStore();
                var credentials = new PairedDeviceCredentialStore(path, File.ReadAllText, File.WriteAllText);
                var phone = credentials.Create(deviceName: "Pixel 9", platform: "Android");
                var offlinePhone = credentials.Create(deviceName: "Old Phone", platform: "Android");

                registry.RegisterConnection("conn-pixel", phone.DeviceId);
                registry.UpdateBattery("conn-pixel", 84, isCharging: true);

                var controller = new PairingController(
                    tickets,
                    credentials,
                    () => "api-key",
                    deviceRegistry: registry);

                var listResult = controller.ListDevices();
                var okList = Assert.IsType<OkObjectResult>(listResult.Result);
                var devices = Assert.IsAssignableFrom<IReadOnlyList<PairedDeviceDto>>(okList.Value);

                var pixelDto = devices.Single(d => d.DeviceId == phone.DeviceId);
                Assert.True(pixelDto.IsConnected);
                Assert.Equal(84, pixelDto.BatteryPercent);
                Assert.True(pixelDto.IsCharging);

                var offlineDto = devices.Single(d => d.DeviceId == offlinePhone.DeviceId);
                Assert.False(offlineDto.IsConnected);
                Assert.Null(offlineDto.BatteryPercent);
                Assert.Null(offlineDto.IsCharging);

                // Ring connected device -> 200 OK
                Assert.IsType<OkObjectResult>(await controller.RingDevice(phone.DeviceId));

                // Ring offline paired device -> 409 Conflict
                Assert.IsType<ConflictObjectResult>(await controller.RingDevice(offlinePhone.DeviceId));

                // Ring unknown device -> 404 NotFound
                Assert.IsType<NotFoundResult>(await controller.RingDevice("does-not-exist"));
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void FormatDeviceListItem_AppendsBatteryAndChargingWhenConnected()
        {
            var originalCulture = CultureInfo.CurrentUICulture;
            try
            {
                CultureInfo.CurrentUICulture = new CultureInfo("en-US");
                var record = new DeviceCredentialRecord(
                    "dev-1",
                    "hash",
                    "FullControl",
                    DateTimeOffset.UtcNow,
                    "Pixel 9",
                    "Android",
                    DateTimeOffset.UtcNow);

                var chargingState = new ConnectedDeviceState(
                    "dev-1",
                    1,
                    new PhoneBatterySnapshot(88, IsCharging: true, DateTimeOffset.UtcNow));
                var chargingText = frmPairedDevices.FormatDeviceListItem(record, isSessionActive: false, chargingState);
                Assert.Contains("Battery: 88% (charging)", chargingText);

                var dischargingState = new ConnectedDeviceState(
                    "dev-1",
                    1,
                    new PhoneBatterySnapshot(41, IsCharging: false, DateTimeOffset.UtcNow));
                var dischargingText = frmPairedDevices.FormatDeviceListItem(record, isSessionActive: false, dischargingState);
                Assert.Contains("Battery: 41%", dischargingText);
                Assert.DoesNotContain("charging", dischargingText, StringComparison.OrdinalIgnoreCase);

                var disconnectedText = frmPairedDevices.FormatDeviceListItem(record, isSessionActive: false, connectedState: null);
                Assert.DoesNotContain("Battery:", disconnectedText);
            }
            finally
            {
                CultureInfo.CurrentUICulture = originalCulture;
            }
        }

        [Fact]
        public void FormatTrayTooltip_TruncatesTo63Characters()
        {
            var longName = new string('X', 80);
            var battery = new PhoneBatterySnapshot(95, IsCharging: true, DateTimeOffset.UtcNow);

            var tooltip = frmPrincipal.FormatTrayTooltip(longName, battery);

            Assert.True(tooltip.Length <= 63, $"Tooltip length was {tooltip.Length} (> 63): {tooltip}");
            Assert.EndsWith("…", tooltip, StringComparison.Ordinal);
        }
    }
}
