using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using Command.Auth;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Xunit;

namespace Command.Tests
{
    public class SecurityPolicyTests
    {
        [Fact]
        public void SetDeviceRole_ValidRoles_StoresAndReturnsPermission()
        {
            var service = new SecurityPolicyService();

            var perm1 = service.SetDeviceRole("pixel-tablet", "FullControl");
            Assert.Equal("pixel-tablet", perm1.DeviceId);
            Assert.Equal("FullControl", perm1.Role);

            var perm2 = service.SetDeviceRole("guest-phone", "ViewerOnly");
            Assert.Equal("guest-phone", perm2.DeviceId);
            Assert.Equal("ViewerOnly", perm2.Role);

            var permissions = service.GetDevicePermissions();
            Assert.Equal(2, permissions.Count);
            Assert.Contains(permissions, p => p.DeviceId == "pixel-tablet" && p.Role == "FullControl");
            Assert.Contains(permissions, p => p.DeviceId == "guest-phone" && p.Role == "ViewerOnly");
        }

        [Theory]
        [InlineData("Admin")]
        [InlineData("Root")]
        [InlineData("ReadOnly")]
        [InlineData("")]
        [InlineData(" ")]
        public void SetDeviceRole_InvalidRole_ThrowsArgumentException(string invalidRole)
        {
            var service = new SecurityPolicyService();
            Assert.Throws<ArgumentException>(() => service.SetDeviceRole("dev-1", invalidRole));
        }

        [Theory]
        [InlineData(null)]
        [InlineData("")]
        [InlineData("   ")]
        public void SetDeviceRole_InvalidDeviceId_ThrowsArgumentException(string? invalidDeviceId)
        {
            var service = new SecurityPolicyService();
            Assert.Throws<ArgumentException>(() => service.SetDeviceRole(invalidDeviceId!, "FullControl"));
        }

        [Fact]
        public void CanExecuteMutation_UnregisteredOrFullControl_ReturnsTrue()
        {
            var service = new SecurityPolicyService();
            service.SetDeviceRole("dev-admin", "FullControl");

            // Dispositivo não registrado
            Assert.True(service.CanExecuteMutation("unknown-device", "app.launch", out var reason1));
            Assert.Null(reason1);

            // Dispositivo nulo
            Assert.True(service.CanExecuteMutation(null, "app.launch", out var reason2));
            Assert.Null(reason2);

            // Dispositivo FullControl
            Assert.True(service.CanExecuteMutation("dev-admin", "app.kill", out var reason3));
            Assert.Null(reason3);
        }

        [Fact]
        public void CanExecuteMutation_ViewerOnly_ReturnsFalseWithReason()
        {
            var service = new SecurityPolicyService();
            service.SetDeviceRole("viewer-tablet", "ViewerOnly");

            bool allowed = service.CanExecuteMutation("viewer-tablet", "routine.execute", out var denialReason);
            Assert.False(allowed);
            Assert.Equal("INSUFFICIENT_DEVICE_ROLE", denialReason);
        }

        [Fact]
        public void CanExecuteMutation_RecordsAuditEntriesCorrectly()
        {
            var service = new SecurityPolicyService();
            service.SetDeviceRole("viewer-1", "ViewerOnly");

            service.CanExecuteMutation("viewer-1", "routine.execute", out _);
            service.CanExecuteMutation("admin-1", "app.launch", out _);

            var auditLog = service.GetAuditLog(10);
            Assert.Equal(2, auditLog.Count);

            // Mais recente primeiro
            var latest = auditLog[0];
            Assert.Equal("admin-1", latest.DeviceId);
            Assert.Equal("app.launch", latest.ActionType);
            Assert.True(latest.Allowed);
            Assert.Equal("OK", latest.Reason);

            var previous = auditLog[1];
            Assert.Equal("viewer-1", previous.DeviceId);
            Assert.Equal("routine.execute", previous.ActionType);
            Assert.False(previous.Allowed);
            Assert.Equal("INSUFFICIENT_DEVICE_ROLE", previous.Reason);
        }

        [Fact]
        public void AuditLog_CapsAtMax500Entries()
        {
            var service = new SecurityPolicyService();

            for (int i = 0; i < 550; i++)
            {
                service.CanExecuteMutation($"dev-{i}", "test.action", out _);
            }

            var fullLog = service.GetAuditLog(1000);
            Assert.Equal(500, fullLog.Count);
        }

        [Fact]
        public void SecurityPolicyController_HandlesGetAndSetCorrectly()
        {
            var service = new SecurityPolicyService();
            var controller = new SecurityPolicyController(service);

            // Set role via controller
            var postResult = controller.SetDeviceRole(new UpdateDeviceRoleRequest("tab-1", "ViewerOnly"));
            var okResult = Assert.IsType<OkObjectResult>(postResult.Result);
            var perm = Assert.IsType<DevicePermissionDto>(okResult.Value);
            Assert.Equal("ViewerOnly", perm.Role);

            // Get devices
            var getResult = controller.GetDevices();
            var okGetResult = Assert.IsType<OkObjectResult>(getResult.Result);
            var list = Assert.IsAssignableFrom<System.Collections.Generic.IReadOnlyList<DevicePermissionDto>>(okGetResult.Value);
            Assert.Single(list);

            // Invalid role
            var badResult = controller.SetDeviceRole(new UpdateDeviceRoleRequest("tab-1", "Superadmin"));
            Assert.IsType<BadRequestObjectResult>(badResult.Result);

            // Audit log query
            service.CanExecuteMutation("tab-1", "action.test", out _);
            var auditResult = controller.GetAudit(10);
            var okAuditResult = Assert.IsType<OkObjectResult>(auditResult.Result);
            var auditList = Assert.IsAssignableFrom<System.Collections.Generic.IReadOnlyList<SecurityAuditEntryDto>>(okAuditResult.Value);
            Assert.Single(auditList);
        }

        [Fact]
        public void SetDeviceRole_BackedByCredentialStore_PersistsAcrossBridgeRestart()
        {
            var path = Path.Combine(Path.GetTempPath(), $"command-policy-persist-{Guid.NewGuid():N}");
            try
            {
                var storeBeforeRestart = new PairedDeviceCredentialStore(path);
                var paired = storeBeforeRestart.Create("Work Phone", "Android");
                var policyBeforeRestart = new SecurityPolicyService(storeBeforeRestart);

                policyBeforeRestart.SetDeviceRole(paired.DeviceId, "ViewerOnly");
                Assert.False(policyBeforeRestart.CanExecuteMutation(paired.DeviceId, "app.launch", out var reasonBefore));
                Assert.Equal("INSUFFICIENT_DEVICE_ROLE", reasonBefore);

                // Simula reinicialização completa da Bridge com novas instâncias apontando para o mesmo arquivo
                var storeAfterRestart = new PairedDeviceCredentialStore(path);
                var policyAfterRestart = new SecurityPolicyService(storeAfterRestart);

                var persistedPermissions = policyAfterRestart.GetDevicePermissions();
                var persisted = Assert.Single(persistedPermissions, p => p.DeviceId == paired.DeviceId);
                Assert.Equal("ViewerOnly", persisted.Role);
                Assert.False(policyAfterRestart.CanExecuteMutation(paired.DeviceId, "app.launch", out var reasonAfter));
                Assert.Equal("INSUFFICIENT_DEVICE_ROLE", reasonAfter);

                // Reverte para FullControl e valida novamente após outro restart
                policyAfterRestart.SetDeviceRole(paired.DeviceId, "FullControl");
                var policyAfterSecondRestart = new SecurityPolicyService(new PairedDeviceCredentialStore(path));
                Assert.True(policyAfterSecondRestart.CanExecuteMutation(paired.DeviceId, "app.launch", out var reasonRestored));
                Assert.Null(reasonRestored);
            }
            finally
            {
                if (File.Exists(path)) File.Delete(path);
            }
        }

        [Fact]
        public void ScriptsPolicy_DefaultsToDisabled_AndPersistsAcrossRestart()
        {
            var policyPath = Path.Combine(Path.GetTempPath(), $"command-script-policy-{Guid.NewGuid():N}.json");
            try
            {
                var beforeRestart = new SecurityPolicyService(credentialStore: null, policyFilePath: policyPath);
                Assert.False(beforeRestart.ScriptsEnabled);

                var observedEvents = new List<bool>();
                beforeRestart.ScriptsEnabledChanged += enabled => observedEvents.Add(enabled);

                beforeRestart.SetScriptsEnabled(true, "tray");
                Assert.True(beforeRestart.ScriptsEnabled);
                Assert.True(File.Exists(policyPath));
                Assert.Equal(new[] { true }, observedEvents);

                var audit = beforeRestart.GetAuditLog(5);
                Assert.Contains(audit, a => a.DeviceId == "tray" && a.ActionType == "script_policy" && a.Allowed && a.Reason == "SCRIPTS_ENABLED");

                // Simula reinicialização do CommandPC com nova instância lendo o mesmo arquivo
                var afterRestart = new SecurityPolicyService(credentialStore: null, policyFilePath: policyPath);
                Assert.True(afterRestart.ScriptsEnabled);

                // Desativa e valida persistência após novo restart
                afterRestart.SetScriptsEnabled(false, "tray");
                Assert.False(afterRestart.ScriptsEnabled);

                var afterSecondRestart = new SecurityPolicyService(credentialStore: null, policyFilePath: policyPath);
                Assert.False(afterSecondRestart.ScriptsEnabled);
            }
            finally
            {
                if (File.Exists(policyPath)) File.Delete(policyPath);
            }
        }

        [Fact]
        public void ScriptsPolicy_CorruptJsonFile_FailsClosedToDisabled()
        {
            var policyPath = Path.Combine(Path.GetTempPath(), $"command-script-policy-corrupt-{Guid.NewGuid():N}.json");
            try
            {
                File.WriteAllText(policyPath, "{not-valid-json");
                var service = new SecurityPolicyService(credentialStore: null, policyFilePath: policyPath);
                Assert.False(service.ScriptsEnabled);
            }
            finally
            {
                if (File.Exists(policyPath)) File.Delete(policyPath);
            }
        }

        [Fact]
        public void SecurityPolicyController_ScriptsEndpoints_EnforceLoopbackAndSyncPolicy()
        {
            var policyPath = Path.Combine(Path.GetTempPath(), $"command-script-ctrl-{Guid.NewGuid():N}.json");
            try
            {
                var service = new SecurityPolicyService(credentialStore: null, policyFilePath: policyPath);
                var observed = new List<bool>();
                service.ScriptsEnabledChanged += enabled => observed.Add(enabled);

                var controller = new SecurityPolicyController(service)
                {
                    ControllerContext = new ControllerContext
                    {
                        HttpContext = new DefaultHttpContext
                        {
                            Connection = { RemoteIpAddress = IPAddress.Parse("192.168.1.50") },
                        },
                    },
                };

                // Remote client cannot toggle scripts
                var remoteResult = Assert.IsType<ObjectResult>(
                    controller.SetScriptsPolicy(new UpdateScriptsPolicyRequest { Enabled = true }));
                Assert.Equal(403, remoteResult.StatusCode);
                Assert.False(service.ScriptsEnabled);
                Assert.Empty(observed);

                // Loopback client can toggle scripts and notifies listeners (e.g. tray menu)
                controller.ControllerContext.HttpContext.Connection.RemoteIpAddress = IPAddress.Loopback;
                var localResult = Assert.IsType<OkObjectResult>(
                    controller.SetScriptsPolicy(new UpdateScriptsPolicyRequest { Enabled = true }));
                Assert.NotNull(localResult.Value);
                Assert.True(service.ScriptsEnabled);
                Assert.Equal(new[] { true }, observed);

                // GET returns current state
                var getResult = Assert.IsType<OkObjectResult>(controller.GetScriptsPolicy());
                Assert.NotNull(getResult.Value);
            }
            finally
            {
                if (File.Exists(policyPath)) File.Delete(policyPath);
            }
        }
    }
}
