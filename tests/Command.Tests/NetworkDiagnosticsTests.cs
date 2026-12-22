using System.Linq;
using System.Net.NetworkInformation;
using System.Threading.Tasks;
using Command.Lib;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class NetworkDiagnosticsTests
    {
        [Fact]
        public void FirewallSetup_BuildAddCommands_IncludesAllFourRequiredPorts()
        {
            var commands = FirewallSetup.BuildAddCommands();

            Assert.Contains($"name=\"{FirewallSetup.TcpRule}\"", commands);
            Assert.Contains($"protocol=TCP localport={PairingInfo.Port}", commands);

            Assert.Contains($"name=\"{FirewallSetup.HttpsRule}\"", commands);
            Assert.Contains($"protocol=TCP localport={PairingInfo.ControlPort}", commands);

            Assert.Contains($"name=\"{FirewallSetup.UdpRule}\"", commands);
            Assert.Contains($"protocol=UDP localport={FirewallSetup.DiscoveryPort}", commands);

            Assert.Contains($"name=\"{FirewallSetup.MdnsRule}\"", commands);
            Assert.Contains($"protocol=UDP localport={FirewallSetup.MdnsPort}", commands);
            Assert.Contains("profile=any", commands);
        }

        [Fact]
        public void FirewallSetup_BuildRemoveCommands_RemovesAllFourRequiredRules()
        {
            var commands = FirewallSetup.BuildRemoveCommands();

            Assert.Contains($"delete rule name=\"{FirewallSetup.TcpRule}\"", commands);
            Assert.Contains($"delete rule name=\"{FirewallSetup.HttpsRule}\"", commands);
            Assert.Contains($"delete rule name=\"{FirewallSetup.UdpRule}\"", commands);
            Assert.Contains($"delete rule name=\"{FirewallSetup.MdnsRule}\"", commands);
        }

        [Fact]
        public void FirewallSetup_GetRuleStatuses_VerifiesAllFourRulesIndividually()
        {
            var statuses = FirewallSetup.GetRuleStatuses(name => name != FirewallSetup.MdnsRule);

            Assert.Equal(4, statuses.Count);
            Assert.True(statuses.Single(r => r.Port == PairingInfo.Port && r.Protocol == "TCP").Present);
            Assert.True(statuses.Single(r => r.Port == PairingInfo.ControlPort && r.Protocol == "TCP").Present);
            Assert.True(statuses.Single(r => r.Port == FirewallSetup.DiscoveryPort && r.Protocol == "UDP").Present);
            Assert.False(statuses.Single(r => r.Port == FirewallSetup.MdnsPort && r.Protocol == "UDP").Present);
        }

        [Theory]
        [InlineData("Wi-Fi", "Intel(R) Wi-Fi 6E AX211", NetworkInterfaceType.Wireless80211, NetworkAdapterCategory.PhysicalLan)]
        [InlineData("Ethernet", "Realtek PCIe GbE Family Controller", NetworkInterfaceType.Ethernet, NetworkAdapterCategory.PhysicalLan)]
        [InlineData("Tailscale", "Tailscale Tunnel", NetworkInterfaceType.Tunnel, NetworkAdapterCategory.Vpn)]
        [InlineData("WireGuard", "WireGuard Tunnel", NetworkInterfaceType.Unknown, NetworkAdapterCategory.Vpn)]
        [InlineData("vEthernet (WSL)", "Hyper-V Virtual Ethernet Adapter", NetworkInterfaceType.Ethernet, NetworkAdapterCategory.Virtual)]
        public void NetworkInfo_ClassifyAdapter_ClassifiesPhysicalVpnAndVirtual(
            string name,
            string description,
            NetworkInterfaceType type,
            NetworkAdapterCategory expected)
        {
            Assert.Equal(expected, NetworkInfo.ClassifyAdapter(name, description, type));
        }

        [Fact]
        public void NetworkInfo_MaskIp_MasksLastTwoOctets()
        {
            Assert.Equal("192.168.*.***", NetworkInfo.MaskIp("192.168.1.42"));
            Assert.Equal("10.0.*.***", NetworkInfo.MaskIp("10.0.12.7"));
            Assert.Equal("N/A", NetworkInfo.MaskIp(null));
        }

        [Theory]
        [InlineData("100.64.0.1", true)]
        [InlineData("100.100.25.10", true)]
        [InlineData("100.127.255.254", true)]
        [InlineData("100.63.255.255", false)]
        [InlineData("100.128.0.1", false)]
        [InlineData("192.168.1.42", false)]
        [InlineData("10.0.0.5", false)]
        [InlineData("not-an-ip", false)]
        [InlineData(null, false)]
        public void NetworkInfo_IsTailscaleIp_ChecksCgnatRange(string? ip, bool expected)
        {
            Assert.Equal(expected, NetworkInfo.IsTailscaleIp(ip));
        }

        [Fact]
        public void NetworkInfo_FindTailscaleIp_DetectsActiveVpnAdapterInCgnatRange()
        {
            var interfaces = new[]
            {
                new NetworkInfo.NetworkInterfaceAddressSnapshot(
                    "Ethernet", "Realtek PCIe GbE", NetworkInterfaceType.Ethernet, OperationalStatus.Up, "192.168.1.42"),
                new NetworkInfo.NetworkInterfaceAddressSnapshot(
                    "WireGuard", "WireGuard Tunnel", NetworkInterfaceType.Tunnel, OperationalStatus.Up, "100.64.0.5"),
                new NetworkInfo.NetworkInterfaceAddressSnapshot(
                    "Tailscale", "Tailscale Tunnel", NetworkInterfaceType.Tunnel, OperationalStatus.Up, "100.90.12.34"),
                new NetworkInfo.NetworkInterfaceAddressSnapshot(
                    "Tailscale-Down", "Tailscale Tunnel", NetworkInterfaceType.Tunnel, OperationalStatus.Down, "100.100.1.1"),
            };

            Assert.Equal("100.90.12.34", NetworkInfo.FindTailscaleIp(interfaces));
        }

        [Fact]
        public void NetworkInfo_FindTailscaleIp_ReturnsNullWhenNoActiveVpnCgnatAdapterExists()
        {
            var interfaces = new[]
            {
                new NetworkInfo.NetworkInterfaceAddressSnapshot(
                    "Wi-Fi", "Intel Wi-Fi 6", NetworkInterfaceType.Wireless80211, OperationalStatus.Up, "100.64.10.20"),
                new NetworkInfo.NetworkInterfaceAddressSnapshot(
                    "Tailscale", "Tailscale Tunnel", NetworkInterfaceType.Tunnel, OperationalStatus.Down, "100.90.12.34"),
                new NetworkInfo.NetworkInterfaceAddressSnapshot(
                    "OpenVPN", "TAP-Windows Adapter V9", NetworkInterfaceType.Tunnel, OperationalStatus.Up, "10.8.0.2"),
            };

            Assert.Null(NetworkInfo.FindTailscaleIp(interfaces));
        }

        [Fact]
        public async Task NetworkDiagnosticsService_AllHealthy_ReportsPassAndSanitizedSummary()
        {
            var service = new NetworkDiagnosticsService(
                tcpListenerCheck: (_, _) => Task.FromResult(true),
                mdnsStatusProvider: () => (true, null),
                adaptersProvider: () => new[]
                {
                    new NetworkAdapterInfo("Wi-Fi", "Intel Wi-Fi 6", NetworkAdapterCategory.PhysicalLan, true, "192.168.*.***", true),
                },
                firewallRulesProvider: () => FirewallSetup.GetRuleStatuses(_ => true));

            var report = await service.RunAsync();

            Assert.Equal("pass", report.OverallStatus);
            Assert.True(report.Firewall.AllRulesPresent);
            Assert.Equal(3, report.Listeners.Count);
            Assert.All(report.Listeners, l => Assert.True(l.Listening));
            Assert.Single(report.Adapters);
            Assert.Equal("physical_lan", report.Adapters[0].Category);
            Assert.Equal("192.168.*.***", report.Adapters[0].MaskedIp);

            var summary = service.FormatSanitizedSupportSummary(report);
            Assert.Contains("Overall: PASS", summary);
            Assert.Contains("192.168.*.***", summary);
            Assert.DoesNotContain("X-API-KEY", summary);
            Assert.DoesNotContain("BEGIN PRIVATE KEY", summary);
        }

        [Fact]
        public async Task NetworkDiagnosticsService_MissingMdnsFirewallRule_ReportsFailWithRemediation()
        {
            var service = new NetworkDiagnosticsService(
                tcpListenerCheck: (_, _) => Task.FromResult(true),
                mdnsStatusProvider: () => (true, null),
                adaptersProvider: () => new[]
                {
                    new NetworkAdapterInfo("Wi-Fi", "Intel Wi-Fi 6", NetworkAdapterCategory.PhysicalLan, true, "192.168.*.***", true),
                    new NetworkAdapterInfo("Tailscale", "Tailscale Tunnel", NetworkAdapterCategory.Vpn, false, "100.64.*.***", false),
                },
                firewallRulesProvider: () => FirewallSetup.GetRuleStatuses(name => name != FirewallSetup.MdnsRule));

            var report = await service.RunAsync();

            Assert.Equal("fail", report.OverallStatus);
            Assert.False(report.Firewall.AllRulesPresent);

            var fwCheck = report.Checks.Single(c => c.Id == "firewall");
            Assert.Equal("fail", fwCheck.Status);
            Assert.Contains("5353", fwCheck.Summary);
            Assert.False(string.IsNullOrWhiteSpace(fwCheck.Remediation));

            var adapterCheck = report.Checks.Single(c => c.Id == "adapters");
            Assert.Equal("warning", adapterCheck.Status);
        }

        [Fact]
        public async Task NetworkDiagnosticsService_FormatSanitizedSupportSummary_IncludesRedactedServerLogTail()
        {
            var tempLog = System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"command-support-summary-{System.Guid.NewGuid():N}.log");
            try
            {
                System.IO.File.WriteAllLines(tempLog, new[]
                {
                    "2026-12-22 10:00:01.0000|INFO|Startup|Bridge started|",
                    "2026-12-22 10:00:02.0000|WARN|Hub|Slow ping from 192.168.1.55 Bearer secret-token-abc X-API-KEY: raw-key-123|",
                    "2026-12-22 10:00:03.0000|ERROR|Audio|Failed to open endpoint /api?access_token=top-secret-999|System.Exception: Device lost",
                });

                var logService = new ServerLogDiagnosticsService(() => tempLog);
                var service = new NetworkDiagnosticsService(
                    tcpListenerCheck: (_, _) => Task.FromResult(true),
                    mdnsStatusProvider: () => (true, null),
                    adaptersProvider: () => new[]
                    {
                        new NetworkAdapterInfo("Wi-Fi", "Intel Wi-Fi 6", NetworkAdapterCategory.PhysicalLan, true, "192.168.*.***", true),
                    },
                    firewallRulesProvider: () => FirewallSetup.GetRuleStatuses(_ => true),
                    serverLogDiagnostics: logService);

                var report = await service.RunAsync();
                var summary = service.FormatSanitizedSupportSummary(report);

                Assert.Contains("Recent Server Logs (Sanitized):", summary);
                Assert.Contains("[WARN]", summary);
                Assert.Contains("[ERROR]", summary);
                Assert.Contains("Failed to open endpoint", summary);
                Assert.DoesNotContain("192.168.1.55", summary);
                Assert.DoesNotContain("secret-token-abc", summary);
                Assert.DoesNotContain("raw-key-123", summary);
                Assert.DoesNotContain("top-secret-999", summary);
            }
            finally
            {
                if (System.IO.File.Exists(tempLog)) System.IO.File.Delete(tempLog);
            }
        }
    }
}
