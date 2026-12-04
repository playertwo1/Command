using System;
using System.Collections.Generic;
using System.Net.NetworkInformation;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class PowerControlTests
    {
        [Fact]
        public void FormatMacAddress_ConvertsByteArrayToColonSeparatedUpperHex()
        {
            var service = new PowerControlService();
            var bytes = new byte[] { 0x00, 0x1A, 0x2B, 0x3C, 0x4D, 0x5E };

            string mac = service.FormatMacAddress(bytes);

            Assert.Equal("00:1A:2B:3C:4D:5E", mac);
        }

        [Fact]
        public void FormatMacAddress_NullOrEmpty_ReturnsEmptyString()
        {
            var service = new PowerControlService();

            Assert.Equal(string.Empty, service.FormatMacAddress(null));
            Assert.Equal(string.Empty, service.FormatMacAddress(Array.Empty<byte>()));
        }

        [Fact]
        public void GetWakeInfo_ReturnsValidHostAndNetworkInfo()
        {
            var service = new PowerControlService();
            var wakeInfo = service.GetWakeInfo();

            Assert.NotNull(wakeInfo);
            Assert.False(string.IsNullOrWhiteSpace(wakeInfo.HostName));
            Assert.Equal(Environment.MachineName, wakeInfo.HostName);
            Assert.Equal(9, wakeInfo.WolPort);
            // MAC address se encontrado deve ter formato AA:BB:CC:DD:EE:FF
            if (wakeInfo.SupportsWakeOnLan)
            {
                Assert.Matches(@"^([0-9A-Fa-f]{2}[:-]){5}([0-9A-Fa-f]{2})$", wakeInfo.MacAddress);
            }
        }

        [Fact]
        public void ExecutePowerAction_RequiresExplicitConfirmation()
        {
            var service = new PowerControlService();

            // Lock sem confirmação
            var lockResult = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "lock",
                Confirmed = false
            });

            Assert.False(lockResult.Success);
            Assert.Equal("aborted", lockResult.Status);
            Assert.Equal("CONFIRMATION_REQUIRED", lockResult.ErrorCode);
            Assert.Contains("obrigatória", lockResult.ErrorMessage);

            // Sleep sem confirmação
            var sleepResult = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "sleep",
                Confirmed = false
            });

            Assert.False(sleepResult.Success);
            Assert.Equal("aborted", sleepResult.Status);
            Assert.Equal("CONFIRMATION_REQUIRED", sleepResult.ErrorCode);

            foreach (var action in new[] { "shutdown", "restart" })
            {
                var result = service.ExecutePowerAction(new PowerActionRequest
                {
                    Action = action,
                    Confirmed = false
                });
                Assert.False(result.Success);
                Assert.Equal("aborted", result.Status);
                Assert.Equal("CONFIRMATION_REQUIRED", result.ErrorCode);
            }
        }

        [Fact]
        public void ExecutePowerAction_RejectsActionsOutsideAllowlist()
        {
            var service = new PowerControlService();

            foreach (var action in new[] { "cmd", "hibernate", "shutdown.exe", " ", "" })
            {
                var result = service.ExecutePowerAction(new PowerActionRequest
                {
                    Action = action,
                    Confirmed = true
                });

                Assert.False(result.Success);
                Assert.Equal("failed", result.Status);
                Assert.Equal("ACTION_NOT_ALLOWED", result.ErrorCode);
            }
        }

        [Fact]
        public void ExecutePowerAction_ShutdownAndRestart_UseInvokerAndAudit()
        {
            var calls = new List<bool>();
            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);
            var service = new PowerControlService(
                jobHistory: jobHistory,
                exitWindowsInvoker: restart =>
                {
                    calls.Add(restart);
                    return true;
                });

            var shutdown = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "shutdown",
                Confirmed = true,
                RequestId = "req_shutdown_1"
            }, deviceId: "device_a");

            Assert.True(shutdown.Success);
            Assert.Equal("shutdown", shutdown.Action);
            Assert.Equal("succeeded", shutdown.Status);
            Assert.Equal(new[] { false }, calls);
            var shutdownJob = jobHistory.GetJob(shutdown.JobId!);
            Assert.NotNull(shutdownJob);
            Assert.Equal("system.shutdown", shutdownJob.ActionType);
            Assert.Equal("succeeded", shutdownJob.Status);
            Assert.DoesNotContain("shutdown.exe", shutdownJob.ActionType, StringComparison.OrdinalIgnoreCase);

            var restart = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = " RESTART ",
                Confirmed = true,
                RequestId = "req_restart_1"
            }, deviceId: "device_b");

            Assert.True(restart.Success);
            Assert.Equal("restart", restart.Action);
            Assert.Equal(new[] { false, true }, calls);
            var restartJob = jobHistory.GetJob(restart.JobId!);
            Assert.NotNull(restartJob);
            Assert.Equal("system.restart", restartJob.ActionType);
        }

        [Fact]
        public void ExecutePowerAction_ShutdownFailure_RecordsFailedJob()
        {
            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);
            var service = new PowerControlService(
                jobHistory: jobHistory,
                exitWindowsInvoker: _ => false);

            var result = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "shutdown",
                Confirmed = true,
                RequestId = "req_shutdown_fail"
            });

            Assert.False(result.Success);
            Assert.Equal("EXECUTION_FAILED", result.ErrorCode);
            var job = jobHistory.GetJob(result.JobId!);
            Assert.NotNull(job);
            Assert.Equal("failed", job.Status);
        }

        [Fact]
        public void ExecutePowerAction_InvokesInjectedDelegates_AndRecordsJobHistory()
        {
            bool lockCalled = false;
            bool sleepCalled = false;

            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);

            var service = new PowerControlService(
                jobHistory: jobHistory,
                lockWorkstationInvoker: () => { lockCalled = true; return true; },
                suspendStateInvoker: () => { sleepCalled = true; return true; }
            );

            // 1. Testa Lock com confirmação
            var lockResult = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "lock",
                Confirmed = true,
                RequestId = "req_lock_1"
            }, deviceId: "device_a");

            Assert.True(lockResult.Success);
            Assert.Equal("succeeded", lockResult.Status);
            Assert.Equal("lock", lockResult.Action);
            Assert.True(lockCalled);
            Assert.NotNull(lockResult.JobId);

            var lockJob = jobHistory.GetJob(lockResult.JobId!);
            Assert.NotNull(lockJob);
            Assert.Equal("succeeded", lockJob.Status);
            Assert.Equal("system.lock_workstation", lockJob.ActionType);

            // 2. Testa Sleep com confirmação
            var sleepResult = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "sleep",
                Confirmed = true,
                RequestId = "req_sleep_1"
            }, deviceId: "device_b");

            Assert.True(sleepResult.Success);
            Assert.Equal("succeeded", sleepResult.Status);
            Assert.Equal("sleep", sleepResult.Action);
            Assert.True(sleepCalled);
            Assert.NotNull(sleepResult.JobId);

            var sleepJob = jobHistory.GetJob(sleepResult.JobId!);
            Assert.NotNull(sleepJob);
            Assert.Equal("succeeded", sleepJob.Status);
            Assert.Equal("system.sleep", sleepJob.ActionType);
        }

        [Fact]
        public void PowerController_EndpointsWorkProperly()
        {
            var service = new PowerControlService(
                lockWorkstationInvoker: () => true,
                suspendStateInvoker: () => true
            );

            var controller = new PowerController(service);

            // GET wake-info
            var wakeRes = controller.GetWakeInfo();
            var okWake = Assert.IsType<OkObjectResult>(wakeRes.Result);
            var wakeDto = Assert.IsType<NetworkWakeInfoDto>(okWake.Value);
            Assert.Equal(Environment.MachineName, wakeDto.HostName);

            // POST lock sem confirmação -> 400 BadRequest
            var unconfirmedRes = controller.Lock(confirmed: false);
            var badReq = Assert.IsType<BadRequestObjectResult>(unconfirmedRes.Result);
            var badDto = Assert.IsType<PowerActionResultDto>(badReq.Value);
            Assert.False(badDto.Success);
            Assert.Equal("CONFIRMATION_REQUIRED", badDto.ErrorCode);

            // POST lock com confirmação -> 200 OK
            var confirmedLock = controller.Lock(confirmed: true);
            var okLock = Assert.IsType<OkObjectResult>(confirmedLock.Result);
            var lockDto = Assert.IsType<PowerActionResultDto>(okLock.Value);
            Assert.True(lockDto.Success);
            Assert.Equal("lock", lockDto.Action);

            // POST sleep com confirmação -> 200 OK
            var confirmedSleep = controller.Sleep(confirmed: true);
            var okSleep = Assert.IsType<OkObjectResult>(confirmedSleep.Result);
            var sleepDto = Assert.IsType<PowerActionResultDto>(okSleep.Value);
            Assert.True(sleepDto.Success);
            Assert.Equal("sleep", sleepDto.Action);

            var nativeCalls = new List<bool>();
            var nativeService = new PowerControlService(exitWindowsInvoker: restart =>
            {
                nativeCalls.Add(restart);
                return true;
            });
            var nativeController = new PowerController(nativeService);

            var deniedShutdown = nativeController.Shutdown(confirmed: false);
            var badShutdown = Assert.IsType<BadRequestObjectResult>(deniedShutdown.Result);
            var deniedDto = Assert.IsType<PowerActionResultDto>(badShutdown.Value);
            Assert.Equal("CONFIRMATION_REQUIRED", deniedDto.ErrorCode);
            Assert.Empty(nativeCalls);

            var okShutdown = nativeController.Shutdown(confirmed: true);
            var shutdownResult = Assert.IsType<OkObjectResult>(okShutdown.Result);
            var shutdownDto = Assert.IsType<PowerActionResultDto>(shutdownResult.Value);
            Assert.True(shutdownDto.Success);
            Assert.Equal("shutdown", shutdownDto.Action);

            var okRestart = nativeController.Restart(confirmed: true);
            var restartResult = Assert.IsType<OkObjectResult>(okRestart.Result);
            var restartDto = Assert.IsType<PowerActionResultDto>(restartResult.Value);
            Assert.True(restartDto.Success);
            Assert.Equal("restart", restartDto.Action);
            Assert.Equal(new[] { false, true }, nativeCalls);
        }

        [Fact]
        public void NormalizeAndValidateMacAddress_HandlesValidAndInvalidCases()
        {
            var service = new PowerControlService();

            Assert.True(service.IsValidMacAddress("02:1A:2B:3C:4D:5E"));
            Assert.Equal("02:1A:2B:3C:4D:5E", service.NormalizeMacAddress("02-1a-2b-3c-4d-5e"));

            Assert.False(service.IsValidMacAddress(null));
            Assert.False(service.IsValidMacAddress(""));
            Assert.False(service.IsValidMacAddress("00:00:00:00:00:00"));
            Assert.False(service.IsValidMacAddress("FF:FF:FF:FF:FF:FF"));
            Assert.False(service.IsValidMacAddress("02:1A:2B:3C:4D"));
            Assert.False(service.IsValidMacAddress("GG:1A:2B:3C:4D:5E"));
        }

        [Fact]
        public void CalculateBroadcastIp_ComputesDirectedBroadcastOrFallback()
        {
            Assert.Equal("192.168.1.255", PowerControlService.CalculateBroadcastIp("192.168.1.42", "255.255.255.0"));
            Assert.Equal("10.0.255.255", PowerControlService.CalculateBroadcastIp("10.0.5.10", "255.255.0.0"));
            Assert.Equal("255.255.255.255", PowerControlService.CalculateBroadcastIp("192.168.1.42", null));
            Assert.Equal("255.255.255.255", PowerControlService.CalculateBroadcastIp("invalid", "255.255.255.0"));
        }

        [Fact]
        public void GetWakeInfo_PrefersEthernetOverWifiAndVirtualInterfaces()
        {
            var snapshots = new[]
            {
                new WakeInterfaceSnapshot(
                    Name: "Tailscale",
                    Description: "Tailscale Tunnel",
                    InterfaceType: NetworkInterfaceType.Tunnel,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0xAA, 0xBB, 0xCC, 0xDD, 0x01 },
                    Ipv4Address: "100.88.10.2",
                    SubnetMask: "255.255.255.255"),
                new WakeInterfaceSnapshot(
                    Name: "Wi-Fi",
                    Description: "Intel Wi-Fi 6",
                    InterfaceType: NetworkInterfaceType.Wireless80211,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0x11, 0x22, 0x33, 0x44, 0x55 },
                    Ipv4Address: "192.168.1.80",
                    SubnetMask: "255.255.255.0"),
                new WakeInterfaceSnapshot(
                    Name: "Ethernet",
                    Description: "Realtek PCIe GbE",
                    InterfaceType: NetworkInterfaceType.Ethernet,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0xDE, 0xAD, 0xBE, 0xEF, 0x01 },
                    Ipv4Address: "192.168.1.50",
                    SubnetMask: "255.255.255.0"),
                new WakeInterfaceSnapshot(
                    Name: "vEthernet (WSL)",
                    Description: "Hyper-V Virtual Ethernet Adapter",
                    InterfaceType: NetworkInterfaceType.Ethernet,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0x00, 0x15, 0x5D, 0x00, 0x01 },
                    Ipv4Address: "172.25.0.1",
                    SubnetMask: "255.255.240.0")
            };

            var service = new PowerControlService(networkInterfaceProvider: () => snapshots);
            var info = service.GetWakeInfo();

            Assert.True(info.SupportsWakeOnLan);
            Assert.Equal("ready", info.Readiness);
            Assert.True(info.IsEthernet);
            Assert.False(info.IsTailscaleOrVpn);
            Assert.Equal("Ethernet", info.InterfaceName);
            Assert.Equal("ethernet", info.InterfaceType);
            Assert.Equal("02:DE:AD:BE:EF:01", info.MacAddress);
            Assert.Equal("192.168.1.50", info.LocalIp);
            Assert.Equal("192.168.1.255", info.BroadcastIp);
            Assert.True(info.CandidateInterfaces.Count >= 3);
            Assert.Equal("Ethernet", info.CandidateInterfaces[0].Name);
            Assert.True(info.CandidateInterfaces[0].Recommended);
        }

        [Fact]
        public void GetWakeInfo_WifiOnly_ReturnsWarningWithHelpfulSteps()
        {
            var snapshots = new[]
            {
                new WakeInterfaceSnapshot(
                    Name: "Wi-Fi",
                    Description: "Intel Wi-Fi 6E",
                    InterfaceType: NetworkInterfaceType.Wireless80211,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0x11, 0x22, 0x33, 0x44, 0x66 },
                    Ipv4Address: "192.168.0.25",
                    SubnetMask: "255.255.255.0")
            };

            var service = new PowerControlService(networkInterfaceProvider: () => snapshots);
            var info = service.GetWakeInfo();

            Assert.True(info.SupportsWakeOnLan);
            Assert.Equal("warning", info.Readiness);
            Assert.False(info.IsEthernet);
            Assert.Equal("wifi", info.InterfaceType);
            Assert.Equal("192.168.0.255", info.BroadcastIp);
            Assert.Contains("Wi-Fi", info.DiagnosticMessage);
            Assert.Contains(info.DiagnosticSteps, s => s.Contains("BIOS/UEFI", StringComparison.OrdinalIgnoreCase));
            Assert.Contains(info.DiagnosticSteps, s => s.Contains("Ethernet", StringComparison.OrdinalIgnoreCase));
        }

        [Fact]
        public void GetWakeInfo_TailscaleOnly_ReturnsUnsupportedAndExplainsLimitation()
        {
            var snapshots = new[]
            {
                new WakeInterfaceSnapshot(
                    Name: "Tailscale",
                    Description: "Tailscale Tunnel",
                    InterfaceType: NetworkInterfaceType.Tunnel,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x02, 0xAA, 0xBB, 0xCC, 0xDD, 0x09 },
                    Ipv4Address: "100.101.102.103",
                    SubnetMask: "255.255.255.255")
            };

            var service = new PowerControlService(networkInterfaceProvider: () => snapshots);
            var info = service.GetWakeInfo();

            Assert.False(info.SupportsWakeOnLan);
            Assert.Equal("unsupported", info.Readiness);
            Assert.True(info.IsTailscaleOrVpn);
            Assert.Equal(string.Empty, info.MacAddress);
            Assert.Contains("Tailscale", info.DiagnosticMessage);
            Assert.Contains(info.DiagnosticSteps, s => s.Contains("Tailscale", StringComparison.OrdinalIgnoreCase));
        }

        [Fact]
        public void GetWakeInfo_ZeroMacOrNoPhysicalInterface_ReturnsUnsupported()
        {
            var snapshots = new[]
            {
                new WakeInterfaceSnapshot(
                    Name: "Ethernet",
                    Description: "Invalid NIC",
                    InterfaceType: NetworkInterfaceType.Ethernet,
                    OperationalStatus: OperationalStatus.Up,
                    PhysicalAddressBytes: new byte[] { 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 },
                    Ipv4Address: "192.168.1.99",
                    SubnetMask: "255.255.255.0")
            };

            var service = new PowerControlService(networkInterfaceProvider: () => snapshots);
            var info = service.GetWakeInfo();

            Assert.False(info.SupportsWakeOnLan);
            Assert.Equal("unsupported", info.Readiness);
            Assert.Equal(string.Empty, info.MacAddress);
            Assert.NotEmpty(info.DiagnosticSteps);
        }
    }
}
