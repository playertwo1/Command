using System;
using System.Collections.Generic;
using System.IO;
using System.Net.NetworkInformation;
using System.Threading;
using System.Threading.Tasks;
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

            foreach (var action in new[] { "cmd", "shell", "shutdown.exe", " ", "" })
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
        public void ExecutePowerAction_WhenJobHistoryThrows_StillExecutesActionAndReturnsSuccess()
        {
            bool lockCalled = false;
            var failingCreateHistory = new Mock<IJobHistoryService>();
            bool isNew = true;
            failingCreateHistory
                .Setup(j => j.GetOrCreateJob(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string?>(), out isNew))
                .Throws(new InvalidOperationException("Simulated job storage failure"));

            var serviceOnCreateFailure = new PowerControlService(
                jobHistory: failingCreateHistory.Object,
                lockWorkstationInvoker: () => { lockCalled = true; return true; });

            var createFailureResult = serviceOnCreateFailure.ExecutePowerAction(new PowerActionRequest
            {
                Action = "lock",
                Confirmed = true,
                RequestId = "req_job_create_fail"
            }, deviceId: "device_x");

            Assert.True(lockCalled);
            Assert.True(createFailureResult.Success);
            Assert.Equal("succeeded", createFailureResult.Status);
            Assert.Equal("lock", createFailureResult.Action);
            Assert.Null(createFailureResult.JobId);

            bool sleepCalled = false;
            var failingUpdateHistory = new Mock<IJobHistoryService>();
            failingUpdateHistory
                .Setup(j => j.GetOrCreateJob(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string?>(), out isNew))
                .Returns(new CommandJob { Id = "job-1", Status = "running" });
            failingUpdateHistory
                .Setup(j => j.UpdateJob(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string?>()))
                .Throws(new IOException("Simulated job update failure"));

            var serviceOnUpdateFailure = new PowerControlService(
                jobHistory: failingUpdateHistory.Object,
                suspendStateInvoker: () => { sleepCalled = true; return true; });

            var updateFailureResult = serviceOnUpdateFailure.ExecutePowerAction(new PowerActionRequest
            {
                Action = "sleep",
                Confirmed = true,
                RequestId = "req_job_update_fail"
            }, deviceId: "device_y");

            Assert.True(sleepCalled);
            Assert.True(updateFailureResult.Success);
            Assert.Equal("succeeded", updateFailureResult.Status);
            Assert.Equal("sleep", updateFailureResult.Action);
            Assert.Equal("job-1", updateFailureResult.JobId);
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

        [Fact]
        public void ExecutePowerAction_DisplayOff_RequiresConfirmation_AndCallsOnlyDisplayAdapter()
        {
            bool lockCalled = false;
            bool sleepCalled = false;
            bool exitCalled = false;
            var displayAdapter = new FakeDisplayPowerAdapter { HasSession = true, TurnOffResult = true };
            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);

            var service = new PowerControlService(
                jobHistory: jobHistory,
                lockWorkstationInvoker: () => { lockCalled = true; return true; },
                suspendStateInvoker: () => { sleepCalled = true; return true; },
                exitWindowsInvoker: _ => { exitCalled = true; return true; },
                displayPowerAdapter: displayAdapter);

            var unconfirmed = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "display_off",
                Confirmed = false
            });
            Assert.False(unconfirmed.Success);
            Assert.Equal("CONFIRMATION_REQUIRED", unconfirmed.ErrorCode);
            Assert.Equal(0, displayAdapter.TurnOffCalls);

            var ok = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "display_off",
                Confirmed = true,
                RequestId = "req_display_1"
            }, deviceId: "phone_1");

            Assert.True(ok.Success);
            Assert.Equal("display_off", ok.Action);
            Assert.Equal("succeeded", ok.Status);
            Assert.Contains("enviado", ok.Message, StringComparison.OrdinalIgnoreCase);
            Assert.Equal(1, displayAdapter.TurnOffCalls);
            Assert.False(lockCalled);
            Assert.False(sleepCalled);
            Assert.False(exitCalled);

            var job = jobHistory.GetJob(ok.JobId!);
            Assert.NotNull(job);
            Assert.Equal("system.display_off", job.ActionType);
            Assert.Equal("succeeded", job.Status);
        }

        [Fact]
        public void ExecutePowerAction_DisplayOff_NoSessionOrNativeError_NeverReportsSuccess()
        {
            var noSessionAdapter = new FakeDisplayPowerAdapter { HasSession = false, TurnOffResult = true };
            var serviceNoSession = new PowerControlService(displayPowerAdapter: noSessionAdapter);

            var noSessionRes = serviceNoSession.ExecutePowerAction(new PowerActionRequest
            {
                Action = "display_off",
                Confirmed = true
            });
            Assert.False(noSessionRes.Success);
            Assert.Equal("NO_INTERACTIVE_SESSION", noSessionRes.ErrorCode);
            Assert.Equal(0, noSessionAdapter.TurnOffCalls);

            var failAdapter = new FakeDisplayPowerAdapter
            {
                HasSession = true,
                TurnOffResult = false,
                ErrorMessage = "SendMessageTimeout falhou."
            };
            var serviceFail = new PowerControlService(displayPowerAdapter: failAdapter);
            var controller = new PowerController(serviceFail);

            var failRes = controller.DisplayOff(confirmed: true);
            var badReq = Assert.IsType<BadRequestObjectResult>(failRes.Result);
            var dto = Assert.IsType<PowerActionResultDto>(badReq.Value);
            Assert.False(dto.Success);
            Assert.Equal("EXECUTION_FAILED", dto.ErrorCode);
            Assert.Equal("SendMessageTimeout falhou.", dto.ErrorMessage);
        }

        [Fact]
        public void LidPolicy_DesktopNoLid_PolicyBlocked_PermissionDenied_ReturnDistinctStates()
        {
            var desktop = new FakeLidPowerAdapter { LidPresent = false };
            var svcDesktop = new PowerControlService(lidPowerAdapter: desktop, lidStateFilePath: CreateTempLidPath());
            var desktopStatus = svcDesktop.GetLidPolicyStatus();
            Assert.False(desktopStatus.LidPresent);
            Assert.False(desktopStatus.CanModify);
            Assert.Equal("unsupported_no_lid", desktopStatus.State);

            var blocked = new FakeLidPowerAdapter { LidPresent = true, BlockedByPolicy = true };
            var svcBlocked = new PowerControlService(lidPowerAdapter: blocked, lidStateFilePath: CreateTempLidPath());
            var blockedStatus = svcBlocked.GetLidPolicyStatus();
            Assert.Equal("blocked_by_policy", blockedStatus.State);
            Assert.Equal("BLOCKED_BY_POLICY", blockedStatus.ErrorCode);
            Assert.False(blockedStatus.CanModify);

            var denied = new FakeLidPowerAdapter { LidPresent = true, PermissionDenied = true };
            var svcDenied = new PowerControlService(lidPowerAdapter: denied, lidStateFilePath: CreateTempLidPath());
            var deniedStatus = svcDenied.GetLidPolicyStatus();
            Assert.Equal("permission_denied", deniedStatus.State);
            Assert.Equal("PERMISSION_DENIED", deniedStatus.ErrorCode);
            Assert.False(deniedStatus.CanModify);
        }

        [Fact]
        public void LidPolicy_EnableAndUndo_RestoresExactPreviousAc_WithoutTouchingDc_AndPersistsAcrossRestart()
        {
            string statePath = CreateTempLidPath();
            var adapter = new FakeLidPowerAdapter
            {
                LidPresent = true,
                ActiveSchemeGuid = Guid.Parse("381b4222-f694-41f0-9685-ff5bb260df2e"),
                ActiveSchemeName = "Equilibrado",
                AcIndex = 2, // Hibernar na tomada
                DcIndex = 1  // Suspender na bateria (invariável)
            };

            var svc1 = new PowerControlService(lidPowerAdapter: adapter, lidStateFilePath: statePath);

            // Sem confirmação -> recusa
            var unconfirmed = svc1.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = false });
            Assert.Equal("CONFIRMATION_REQUIRED", unconfirmed.ErrorCode);
            Assert.Equal(2u, adapter.AcIndex);

            // Ativar (primeira vez)
            var enabled = svc1.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.Null(enabled.ErrorCode);
            Assert.Equal("active_by_command", enabled.State);
            Assert.True(enabled.KeepAwakeOnAc);
            Assert.True(enabled.ManagedByCommand);
            Assert.True(enabled.CanUndo);
            Assert.Equal(0, enabled.AcActionIndex);
            Assert.Equal(1, enabled.DcActionIndex);
            Assert.Equal(2, enabled.PreviousAcActionIndex);
            Assert.Equal(0u, adapter.AcIndex);
            Assert.Equal(1u, adapter.DcIndex); // DC nunca alterado

            // Idempotência: ativar novamente não sobrescreve PreviousAcActionIndex
            var idempotent = svc1.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.Equal("active_by_command", idempotent.State);
            Assert.Equal(2, idempotent.PreviousAcActionIndex);

            // Simula reinício do serviço com nova instância lendo o mesmo arquivo
            var svc2 = new PowerControlService(lidPowerAdapter: adapter, lidStateFilePath: statePath);
            var statusAfterRestart = svc2.GetLidPolicyStatus();
            Assert.Equal("active_by_command", statusAfterRestart.State);
            Assert.True(statusAfterRestart.CanUndo);
            Assert.Equal(2, statusAfterRestart.PreviousAcActionIndex);

            // Desfazer restaura exatamente 2 (Hibernar) sem tocar no DC (1)
            var restored = svc2.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = false, Confirmed = true });
            Assert.Null(restored.ErrorCode);
            Assert.Equal("inactive", restored.State);
            Assert.False(restored.KeepAwakeOnAc);
            Assert.False(restored.ManagedByCommand);
            Assert.Equal(2, restored.AcActionIndex);
            Assert.Equal(1, restored.DcActionIndex);
            Assert.Equal(2u, adapter.AcIndex);
            Assert.Equal(1u, adapter.DcIndex);
        }

        [Fact]
        public void LidPolicy_ConfiguredExternally_SchemeChanged_AndExternalEdit_NeverOverwrite()
        {
            string statePath = CreateTempLidPath();
            var schemeA = Guid.NewGuid();
            var schemeB = Guid.NewGuid();
            var adapter = new FakeLidPowerAdapter
            {
                LidPresent = true,
                ActiveSchemeGuid = schemeA,
                AcIndex = 0, // Já estava "Não fazer nada" externamente
                DcIndex = 1
            };

            var svc = new PowerControlService(lidPowerAdapter: adapter, lidStateFilePath: statePath);
            var status = svc.GetLidPolicyStatus();
            Assert.Equal("configured_externally", status.State);
            Assert.False(status.CanUndo);

            // Tentar desativar o que não foi alterado pelo Command -> recusa
            var undoExternal = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = false, Confirmed = true });
            Assert.Equal("NOT_MANAGED_BY_COMMAND", undoExternal.ErrorCode);
            Assert.Equal(0, adapter.WriteCalls);

            // Agora volta para 1 (Suspender), Command ativa e depois plano muda para B
            adapter.AcIndex = 1;
            var enabled = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.Equal("active_by_command", enabled.State);

            adapter.ActiveSchemeGuid = schemeB;
            adapter.AcIndex = 1;
            var changedStatus = svc.GetLidPolicyStatus();
            Assert.Equal("scheme_changed", changedStatus.State);
            Assert.False(changedStatus.CanUndo);

            var undoWrongScheme = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = false, Confirmed = true });
            Assert.Equal("SCHEME_CHANGED", undoWrongScheme.ErrorCode);
            Assert.Equal(1u, adapter.AcIndex);

            // Volta para plano A, mas usuário editou externamente para 3 (Desligar)
            adapter.ActiveSchemeGuid = schemeA;
            adapter.AcIndex = 3;
            var modifiedStatus = svc.GetLidPolicyStatus();
            Assert.Equal("modified_externally", modifiedStatus.State);

            var undoModified = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = false, Confirmed = true });
            Assert.Equal("MODIFIED_EXTERNALLY", undoModified.ErrorCode);
            Assert.Equal(3u, adapter.AcIndex); // Não sobrescreve valor externo
        }

        [Fact]
        public async Task LidPolicy_FailuresAndConcurrency_RollbackOrFlagLocalIntervention()
        {
            string statePath = CreateTempLidPath();
            var adapter = new FakeLidPowerAdapter
            {
                LidPresent = true,
                ActiveSchemeGuid = Guid.NewGuid(),
                AcIndex = 1,
                DcIndex = 2,
                FailApplyRemaining = 1 // Falha na primeira aplicação, sucesso no rollback
            };

            var svc = new PowerControlService(lidPowerAdapter: adapter, lidStateFilePath: statePath);
            var failedApply = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.Equal("EXECUTION_FAILED", failedApply.ErrorCode);
            Assert.Equal(1u, adapter.AcIndex); // Rollback restaurou AC=1
            Assert.False(failedApply.RequiresLocalIntervention);

            // Agora falha na aplicação após gravar 0 e falha ao restaurar 1 -> intervenção local
            adapter.FailApplyRemaining = 1;
            adapter.FailWriteOnValue = 1;
            var failedRollback = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.True(failedRollback.RequiresLocalIntervention);
            Assert.Equal("RESTORE_FAILED_LOCAL_INTERVENTION", failedRollback.ErrorCode);

            // Concorrência: múltiplas chamadas paralelas não corrompem estado
            string concurrentPath = CreateTempLidPath();
            var concurrentAdapter = new FakeLidPowerAdapter
            {
                LidPresent = true,
                ActiveSchemeGuid = Guid.NewGuid(),
                AcIndex = 1,
                DcIndex = 1
            };
            var concurrentSvc = new PowerControlService(lidPowerAdapter: concurrentAdapter, lidStateFilePath: concurrentPath);
            var tasks = new List<Task<LidPowerPolicyStatusDto>>();
            for (int i = 0; i < 6; i++)
            {
                bool enable = i % 2 == 0;
                tasks.Add(Task.Run(() => concurrentSvc.SetLidPolicy(new LidPowerPolicyUpdateRequest
                {
                    KeepAwakeOnAc = enable,
                    Confirmed = true
                })));
            }
            await Task.WhenAll(tasks);
            Assert.Equal(1u, concurrentAdapter.DcIndex);
        }

        [Fact]
        public void LidPolicy_ReadAndUpdatePreflightAndWriteFailures_PreserveExactContracts()
        {
            // No adapter configured: read leaves ErrorCode null, update sets UNSUPPORTED_NO_LID
            var svcNoAdapter = new PowerControlService(lidPowerAdapter: null, lidStateFilePath: CreateTempLidPath())
            {
                AllowNativeExecution = false
            };
            var noAdapterRead = svcNoAdapter.GetLidPolicyStatus();
            Assert.Equal("unsupported_no_lid", noAdapterRead.State);
            Assert.Null(noAdapterRead.ErrorCode);
            Assert.Equal("Simulação segura ativa sem adaptador de tampa configurado.", noAdapterRead.ErrorMessage);

            var noAdapterUpdate = svcNoAdapter.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.Equal("unsupported_no_lid", noAdapterUpdate.State);
            Assert.Equal("UNSUPPORTED_NO_LID", noAdapterUpdate.ErrorCode);
            Assert.Equal("Recurso indisponível sem adaptador de energia de tampa.", noAdapterUpdate.ErrorMessage);

            // Desktop (no lid): read leaves ErrorCode null, update sets UNSUPPORTED_NO_LID
            var desktop = new FakeLidPowerAdapter { LidPresent = false };
            var svcDesktop = new PowerControlService(lidPowerAdapter: desktop, lidStateFilePath: CreateTempLidPath());
            var desktopRead = svcDesktop.GetLidPolicyStatus();
            Assert.Equal("unsupported_no_lid", desktopRead.State);
            Assert.Null(desktopRead.ErrorCode);
            Assert.Equal("Este computador não possui tampa (desktop ou hardware incompatível).", desktopRead.ErrorMessage);

            var desktopUpdate = svcDesktop.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.Equal("unsupported_no_lid", desktopUpdate.State);
            Assert.Equal("UNSUPPORTED_NO_LID", desktopUpdate.ErrorCode);
            Assert.Equal("Este computador não possui tampa.", desktopUpdate.ErrorMessage);

            // Write failure on enable and on undo preserve scheme-populated DTO properties
            string statePath = CreateTempLidPath();
            var schemeGuid = Guid.NewGuid();
            var adapter = new FakeLidPowerAdapter
            {
                LidPresent = true,
                ActiveSchemeGuid = schemeGuid,
                ActiveSchemeName = "Alto desempenho",
                AcIndex = 2,
                DcIndex = 1,
                FailWriteOnValue = 0
            };
            var svc = new PowerControlService(lidPowerAdapter: adapter, lidStateFilePath: statePath);
            var enableWriteFail = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.Equal("error", enableWriteFail.State);
            Assert.Equal("EXECUTION_FAILED", enableWriteFail.ErrorCode);
            Assert.True(enableWriteFail.CanModify);
            Assert.Equal(schemeGuid.ToString("D"), enableWriteFail.ActiveSchemeGuid);
            Assert.Equal("Alto desempenho", enableWriteFail.ActiveSchemeName);
            Assert.Equal(2, enableWriteFail.AcActionIndex);
            Assert.Equal(1, enableWriteFail.DcActionIndex);
            Assert.Equal("Hibernar", enableWriteFail.AcActionLabel);
            Assert.Equal("Suspender", enableWriteFail.DcActionLabel);
            Assert.False(enableWriteFail.KeepAwakeOnAc);
            Assert.False(enableWriteFail.ManagedByCommand);
            Assert.False(enableWriteFail.CanUndo);
            Assert.Null(enableWriteFail.PreviousAcActionIndex);

            // Enable succeeds, then write fails on undo
            adapter.FailWriteOnValue = null;
            var enabled = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = true, Confirmed = true });
            Assert.Equal("active_by_command", enabled.State);

            adapter.FailWriteOnValue = 2;
            var undoWriteFail = svc.SetLidPolicy(new LidPowerPolicyUpdateRequest { KeepAwakeOnAc = false, Confirmed = true });
            Assert.Equal("error", undoWriteFail.State);
            Assert.Equal("EXECUTION_FAILED", undoWriteFail.ErrorCode);
            Assert.True(undoWriteFail.CanModify);
            Assert.Equal(schemeGuid.ToString("D"), undoWriteFail.ActiveSchemeGuid);
            Assert.Equal(0, undoWriteFail.AcActionIndex);
            Assert.Equal(1, undoWriteFail.DcActionIndex);
            Assert.Equal("Não fazer nada", undoWriteFail.AcActionLabel);
            Assert.Equal("Suspender", undoWriteFail.DcActionLabel);
            Assert.True(undoWriteFail.KeepAwakeOnAc);
            Assert.True(undoWriteFail.ManagedByCommand);
            Assert.True(undoWriteFail.CanUndo);
            Assert.Equal(2, undoWriteFail.PreviousAcActionIndex);
            Assert.Equal("Hibernar", undoWriteFail.PreviousAcActionLabel);
        }

        private static string CreateTempLidPath() =>
            Path.Combine(Path.GetTempPath(), $"command-lid-test-{Guid.NewGuid():N}.json");

        private sealed class FakeDisplayPowerAdapter : IDisplayPowerAdapter
        {
            public bool HasSession { get; set; } = true;
            public bool TurnOffResult { get; set; } = true;
            public string? ErrorMessage { get; set; }
            public int TurnOffCalls { get; private set; }

            public bool HasValidInteractiveSession() => HasSession;

            public bool TryTurnOffDisplays(out string? errorMessage)
            {
                TurnOffCalls++;
                errorMessage = ErrorMessage;
                return TurnOffResult;
            }
        }

        private sealed class FakeLidPowerAdapter : ILidPowerAdapter
        {
            public bool LidPresent { get; set; } = true;
            public bool BlockedByPolicy { get; set; }
            public bool PermissionDenied { get; set; }
            public Guid ActiveSchemeGuid { get; set; } = Guid.NewGuid();
            public string ActiveSchemeName { get; set; } = "Equilibrado";
            public uint AcIndex { get; set; } = 1;
            public uint DcIndex { get; set; } = 1;
            public int FailApplyRemaining { get; set; }
            public uint? FailWriteOnValue { get; set; }
            public int WriteCalls { get; private set; }

            public LidCapabilitiesSnapshot GetCapabilities() =>
                new(LidPresent, BlockedByPolicy, PermissionDenied);

            public bool TryReadActiveScheme(
                out LidSchemeSnapshot? snapshot,
                out bool isPermissionDenied,
                out bool isBlockedByPolicy,
                out string? errorMessage)
            {
                isPermissionDenied = PermissionDenied;
                isBlockedByPolicy = BlockedByPolicy;
                errorMessage = null;
                if (PermissionDenied || BlockedByPolicy)
                {
                    snapshot = null;
                    return false;
                }

                snapshot = new LidSchemeSnapshot(ActiveSchemeGuid, ActiveSchemeName, AcIndex, DcIndex);
                return true;
            }

            public bool TryWriteAcLidAction(
                Guid schemeGuid,
                uint acActionIndex,
                out bool isPermissionDenied,
                out bool isBlockedByPolicy,
                out string? errorMessage)
            {
                WriteCalls++;
                isPermissionDenied = PermissionDenied;
                isBlockedByPolicy = BlockedByPolicy;
                errorMessage = null;
                if (PermissionDenied || BlockedByPolicy || FailWriteOnValue == acActionIndex)
                {
                    errorMessage = "Falha simulada na gravação.";
                    return false;
                }

                AcIndex = acActionIndex;
                return true;
            }

            public bool TryApplyScheme(
                Guid schemeGuid,
                out bool isPermissionDenied,
                out bool isBlockedByPolicy,
                out string? errorMessage)
            {
                isPermissionDenied = PermissionDenied;
                isBlockedByPolicy = BlockedByPolicy;
                bool shouldFail = FailApplyRemaining > 0;
                if (shouldFail)
                {
                    FailApplyRemaining--;
                }
                errorMessage = shouldFail ? "Falha simulada ao aplicar plano." : null;
                return !shouldFail && !PermissionDenied && !BlockedByPolicy;
            }
        }

        private sealed class ControllableTimeProvider : TimeProvider
        {
            private DateTimeOffset _now;
            private readonly List<ControllableTimer> _timers = new();

            public ControllableTimeProvider(DateTimeOffset startUtc) => _now = startUtc;

            public override DateTimeOffset GetUtcNow() => _now;

            public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
            {
                var timer = new ControllableTimer(callback, state, _now + dueTime);
                lock (_timers) _timers.Add(timer);
                return timer;
            }

            public void Advance(TimeSpan delta)
            {
                _now += delta;
                List<ControllableTimer> due;
                lock (_timers)
                {
                    due = _timers.FindAll(t => !t.Disposed && !t.Fired && t.FireAt <= _now);
                }
                foreach (var timer in due)
                {
                    timer.Fire();
                }
            }

            private sealed class ControllableTimer : ITimer
            {
                private readonly TimerCallback _callback;
                private readonly object? _state;
                public DateTimeOffset FireAt { get; private set; }
                public bool Disposed { get; private set; }
                public bool Fired { get; private set; }

                public ControllableTimer(TimerCallback callback, object? state, DateTimeOffset fireAt)
                {
                    _callback = callback;
                    _state = state;
                    FireAt = fireAt;
                }

                public bool Change(TimeSpan dueTime, TimeSpan period)
                {
                    if (Disposed) return false;
                    FireAt = DateTimeOffset.UtcNow + dueTime;
                    return true;
                }

                public void Fire()
                {
                    if (Disposed || Fired) return;
                    Fired = true;
                    _callback(_state);
                }

                public void Dispose() => Disposed = true;
                public ValueTask DisposeAsync()
                {
                    Disposed = true;
                    return ValueTask.CompletedTask;
                }
            }
        }

        [Fact]
        public void PowerController_HibernateAndLogoffShortcuts_ExecuteThroughService()
        {
            bool hibernateCalled = false;
            bool logoffCalled = false;
            using var service = new PowerControlService(
                hibernateInvoker: () => { hibernateCalled = true; return true; },
                logoffInvoker: () => { logoffCalled = true; return true; });
            var controller = new PowerController(service);

            var hibResult = controller.Hibernate(confirmed: true);
            var hibOk = Assert.IsType<OkObjectResult>(hibResult.Result);
            var hibDto = Assert.IsType<PowerActionResultDto>(hibOk.Value);
            Assert.True(hibDto.Success);
            Assert.Equal("hibernate", hibDto.Action);
            Assert.True(hibernateCalled);

            var logoffResult = controller.Logoff(confirmed: true);
            var logoffOk = Assert.IsType<OkObjectResult>(logoffResult.Result);
            var logoffDto = Assert.IsType<PowerActionResultDto>(logoffOk.Value);
            Assert.True(logoffDto.Success);
            Assert.Equal("logoff", logoffDto.Action);
            Assert.True(logoffCalled);
        }

        [Fact]
        public void PowerTimer_SchedulesExecutesOnExpiryAndUpdatesJobHistory()
        {
            var clock = new ControllableTimeProvider(new DateTimeOffset(2026, 6, 1, 12, 0, 0, TimeSpan.Zero));
            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);
            int shutdownCount = 0;
            using var service = new PowerControlService(
                jobHistory: jobHistory,
                exitWindowsInvoker: restart => { if (!restart) shutdownCount++; return true; },
                timeProvider: clock);

            var unconfirmed = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "shutdown",
                Confirmed = false,
                DelaySeconds = 600
            });
            Assert.False(unconfirmed.Success);
            Assert.Equal("CONFIRMATION_REQUIRED", unconfirmed.ErrorCode);

            var scheduled = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "shutdown",
                Confirmed = true,
                DelaySeconds = 600,
                RequestId = "timer_shutdown_1"
            }, deviceId: "phone_1");

            Assert.True(scheduled.Success);
            Assert.Equal("scheduled", scheduled.Status);
            Assert.NotNull(scheduled.ScheduledAction);
            Assert.True(scheduled.ScheduledAction!.Active);
            Assert.Equal(600, scheduled.ScheduledAction.RemainingSeconds);
            Assert.Equal("scheduled", jobHistory.GetJob(scheduled.JobId!)?.Status);
            Assert.Equal(0, shutdownCount);

            // Conflict rejected unless replaceExisting=true
            var conflict = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "sleep",
                Confirmed = true,
                DelaySeconds = 300
            });
            Assert.False(conflict.Success);
            Assert.Equal("TIMER_ALREADY_ACTIVE", conflict.ErrorCode);

            clock.Advance(TimeSpan.FromSeconds(200));
            var activeState = service.GetScheduledPowerAction();
            Assert.True(activeState.Active);
            Assert.Equal(400, activeState.RemainingSeconds);
            Assert.Equal(0, shutdownCount);

            clock.Advance(TimeSpan.FromSeconds(400));
            Assert.Equal(1, shutdownCount);
            Assert.False(service.GetScheduledPowerAction().Active);
            Assert.Equal("succeeded", jobHistory.GetJob(scheduled.JobId!)?.Status);
        }

        [Fact]
        public void PowerTimer_CancelBeforeExpiryPreventsExecutionAndMarksJobCancelled()
        {
            var clock = new ControllableTimeProvider(new DateTimeOffset(2026, 6, 1, 12, 0, 0, TimeSpan.Zero));
            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);
            int sleepCount = 0;
            using var service = new PowerControlService(
                jobHistory: jobHistory,
                suspendStateInvoker: () => { sleepCount++; return true; },
                timeProvider: clock);
            var controller = new PowerController(service);

            var scheduled = service.ExecutePowerAction(new PowerActionRequest
            {
                Action = "sleep",
                Confirmed = true,
                DelaySeconds = 900,
                RequestId = "timer_sleep_cancel"
            }, deviceId: "phone_2");

            Assert.True(scheduled.Success);
            Assert.True(service.GetScheduledPowerAction().Active);

            var cancelRes = controller.CancelSchedule();
            var cancelOk = Assert.IsType<OkObjectResult>(cancelRes.Result);
            var cancelDto = Assert.IsType<CancelScheduledPowerActionResultDto>(cancelOk.Value);
            Assert.True(cancelDto.Success);
            Assert.True(cancelDto.Cancelled);
            Assert.False(service.GetScheduledPowerAction().Active);
            Assert.Equal("cancelled", jobHistory.GetJob(scheduled.JobId!)?.Status);

            clock.Advance(TimeSpan.FromSeconds(1000));
            Assert.Equal(0, sleepCount);
        }
    }
}
