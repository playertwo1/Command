using System;
using System.Collections.Generic;
using System.Net.NetworkInformation;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class WakeOnLanDiscoveryServiceTests
    {
        [Fact]
        public void MacHelpers_FormatNormalizeAndValidateInIsolation()
        {
            var service = new WakeOnLanDiscoveryService(logger: NullLogger.Instance);

            Assert.Equal("02:1A:2B:3C:4D:5E", service.FormatMacAddress(new byte[] { 0x02, 0x1A, 0x2B, 0x3C, 0x4D, 0x5E }));
            Assert.Equal(string.Empty, service.FormatMacAddress(null));
            Assert.Equal(string.Empty, service.FormatMacAddress(Array.Empty<byte>()));

            Assert.Equal("02:1A:2B:3C:4D:5E", service.NormalizeMacAddress(" 02-1a-2b-3c-4d-5e "));
            Assert.True(service.IsValidMacAddress("02:1A:2B:3C:4D:5E"));
            Assert.False(service.IsValidMacAddress("00:00:00:00:00:00"));
            Assert.False(service.IsValidMacAddress("FF:FF:FF:FF:FF:FF"));
            Assert.False(service.IsValidMacAddress("invalid"));
        }

        [Fact]
        public void StaticNetworkHelpers_ComputeBroadcastAndDetectTailscaleCgnat()
        {
            Assert.Equal("192.168.10.255", WakeOnLanDiscoveryService.CalculateBroadcastIp("192.168.10.7", "255.255.255.0"));
            Assert.Equal("255.255.255.255", WakeOnLanDiscoveryService.CalculateBroadcastIp(null, "255.255.255.0"));
            Assert.Equal("255.255.255.255", WakeOnLanDiscoveryService.CalculateBroadcastIp("::1", "255.255.255.0"));

            Assert.True(WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp("100.64.0.1"));
            Assert.True(WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp("100.127.255.254"));
            Assert.False(WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp("100.63.255.255"));
            Assert.False(WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp("100.128.0.1"));
            Assert.False(WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp("192.168.1.10"));
            Assert.False(WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp("not-an-ip"));

            // Backward-compatible static forwarding on PowerControlService
            Assert.Equal(
                WakeOnLanDiscoveryService.CalculateBroadcastIp("10.1.2.3", "255.255.0.0"),
                PowerControlService.CalculateBroadcastIp("10.1.2.3", "255.255.0.0"));
            Assert.Equal(
                WakeOnLanDiscoveryService.IsTailscaleOrCgnatIp("100.100.100.100"),
                PowerControlService.IsTailscaleOrCgnatIp("100.100.100.100"));
        }

        [Fact]
        public void GetWakeInfo_RanksEthernetWithIpAboveEthernetWithoutIpAndWifi()
        {
            var snapshots = new[]
            {
                new WakeInterfaceSnapshot(
                    Name: "Wi-Fi",
                    Description: "Intel Wi-Fi 6",
                    InterfaceType: NetworkInterfaceType.Wireless80211,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0x00, 0x00, 0x00, 0x00, 0x01 },
                    Ipv4Address: "192.168.1.30",
                    SubnetMask: "255.255.255.0"),
                new WakeInterfaceSnapshot(
                    Name: "Ethernet Offline",
                    Description: "Realtek GbE",
                    InterfaceType: NetworkInterfaceType.Ethernet,
                    OperationalStatus: OperationalStatus.Down,
                    PhysicalAddressBytes: new byte[] { 0x02, 0x00, 0x00, 0x00, 0x00, 0x02 },
                    Ipv4Address: "192.168.1.31",
                    SubnetMask: "255.255.255.0"),
                new WakeInterfaceSnapshot(
                    Name: "Ethernet NoIp",
                    Description: "Intel GbE",
                    InterfaceType: NetworkInterfaceType.Ethernet,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0x00, 0x00, 0x00, 0x00, 0x03 },
                    Ipv4Address: null,
                    SubnetMask: null),
                new WakeInterfaceSnapshot(
                    Name: "Ethernet LAN",
                    Description: "Intel I225-V",
                    InterfaceType: NetworkInterfaceType.Ethernet,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0x00, 0x00, 0x00, 0x00, 0x04 },
                    Ipv4Address: "192.168.1.40",
                    SubnetMask: "255.255.255.0")
            };

            var service = new WakeOnLanDiscoveryService(() => snapshots, NullLogger.Instance);
            var info = service.GetWakeInfo();

            Assert.True(info.SupportsWakeOnLan);
            Assert.Equal("ready", info.Readiness);
            Assert.Equal("Ethernet LAN", info.InterfaceName);
            Assert.Equal("02:00:00:00:00:04", info.MacAddress);
            Assert.Equal("192.168.1.255", info.BroadcastIp);
            Assert.Equal(3, info.CandidateInterfaces.Count);
            Assert.Equal("Ethernet LAN", info.CandidateInterfaces[0].Name);
            Assert.Equal("Ethernet NoIp", info.CandidateInterfaces[1].Name);
            Assert.Equal("Wi-Fi", info.CandidateInterfaces[2].Name);
        }

        [Fact]
        public void GetWakeInfo_WhenProviderThrows_ReturnsUnsupportedSafely()
        {
            var service = new WakeOnLanDiscoveryService(
                networkInterfaceProvider: () => throw new InvalidOperationException("Simulated NIC failure"),
                logger: NullLogger.Instance);

            var info = service.GetWakeInfo();

            Assert.False(info.SupportsWakeOnLan);
            Assert.Equal("unsupported", info.Readiness);
            Assert.Equal(string.Empty, info.MacAddress);
            Assert.Equal("255.255.255.255", info.BroadcastIp);
            Assert.Empty(info.CandidateInterfaces);
        }
    }
}
