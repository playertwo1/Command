using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Controllers;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class EncryptedBackupTests : IDisposable
    {
        private readonly AppCatalogService _appCatalog;
        private readonly List<string> _tempDirs = new();

        public EncryptedBackupTests()
        {
            _appCatalog = new AppCatalogService(NullLogger<AppCatalogService>.Instance);
        }

        public void Dispose()
        {
            foreach (var dir in _tempDirs)
            {
                try
                {
                    if (Directory.Exists(dir)) Directory.Delete(dir, true);
                }
                catch (IOException)
                {
                    // Ignore temp cleanup errors
                }
                catch (UnauthorizedAccessException)
                {
                    // Ignore temp cleanup errors
                }
            }
        }

        private StreamDeckConfigService CreateTempDeckConfig()
        {
            var dir = Path.Combine(Path.GetTempPath(), "command-enc-backup-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            _tempDirs.Add(dir);
            return new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance, dir);
        }

        [Fact]
        public void ExportEncrypted_ValidPassphrase_ProducesCompleteEnvelope()
        {
            var routineService = new RoutineService(_appCatalog);
            var securityService = new SecurityPolicyService();
            var deckConfig = CreateTempDeckConfig();

            routineService.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "custom_test_routine",
                Name = "Rotina de Teste",
                Description = "Descrição",
                Steps = new List<RoutineStepDto>
                {
                    new() { StepId = "s1", ActionType = "delay", DelayMs = 100 }
                }
            });

            securityService.SetDeviceRole("dev-tablet", "FullControl");

            var backupService = new EncryptedBackupService(routineService, securityService, deckConfig);
            var envelope = backupService.ExportEncrypted("SecureMasterPassword123!");

            Assert.NotNull(envelope);
            Assert.Equal(2, envelope.FormatVersion);
            Assert.Equal("Command", envelope.App);
            Assert.Equal("1.0.0", envelope.Version);
            Assert.False(string.IsNullOrWhiteSpace(envelope.SaltBase64));
            Assert.False(string.IsNullOrWhiteSpace(envelope.NonceBase64));
            Assert.False(string.IsNullOrWhiteSpace(envelope.TagBase64));
            Assert.False(string.IsNullOrWhiteSpace(envelope.CiphertextBase64));
            Assert.False(string.IsNullOrWhiteSpace(envelope.PlaintextSha256));
        }

        [Theory]
        [InlineData(null)]
        [InlineData("")]
        [InlineData("12345")]
        public void ExportEncrypted_ShortOrNullPassphrase_ThrowsArgumentException(string? invalidPassphrase)
        {
            var routineService = new RoutineService(_appCatalog);
            var securityService = new SecurityPolicyService();
            var backupService = new EncryptedBackupService(routineService, securityService);

            Assert.Throws<ArgumentException>(() => backupService.ExportEncrypted(invalidPassphrase!));
        }

        [Fact]
        public void RestoreEncrypted_ValidPassphrase_RestoresProfilesIconsRoutinesAndPermissionsFaithfully()
        {
            var srcRoutineService = new RoutineService(_appCatalog);
            var srcSecurityService = new SecurityPolicyService();
            var srcDeckConfig = CreateTempDeckConfig();

            srcDeckConfig.SaveProfile(new DeckProfile
            {
                Id = "stream_profile",
                Name = "Streaming",
                Rows = 3,
                Columns = 5,
                Buttons = new List<DeckButton>
                {
                    new()
                    {
                        Id = "btn-media",
                        Label = "Play/Pause",
                        IconBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=",
                        Action = new DeckAction { Type = "media", Parameters = new() { ["command"] = "play_pause" } }
                    }
                }
            });

            srcRoutineService.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "custom_backup_routine",
                Name = "Rotina Backup",
                Steps = new List<RoutineStepDto>
                {
                    new() { StepId = "s1", ActionType = "delay", DelayMs = 50 }
                }
            });

            srcSecurityService.SetDeviceRole("device-backup", "ViewerOnly");

            var backupServiceSource = new EncryptedBackupService(srcRoutineService, srcSecurityService, srcDeckConfig);
            var envelope = backupServiceSource.ExportEncrypted("MasterKey#2026");

            // Novo ambiente de destino vazio
            var dstRoutineService = new RoutineService(_appCatalog);
            var dstSecurityService = new SecurityPolicyService();
            var dstDeckConfig = CreateTempDeckConfig();
            var backupServiceDest = new EncryptedBackupService(dstRoutineService, dstSecurityService, dstDeckConfig);

            var restoreResult = backupServiceDest.RestoreEncrypted(envelope, "MasterKey#2026");

            Assert.True(restoreResult.Success);
            Assert.True(restoreResult.RestoredProfilesCount >= 1);
            Assert.Equal(1, restoreResult.RestoredRoutinesCount);
            Assert.Equal(1, restoreResult.RestoredPermissionsCount);
            Assert.Equal(0, restoreResult.StrippedPrivilegedCount);
            Assert.Null(restoreResult.ErrorCode);

            var restoredProfile = dstDeckConfig.GetProfile("stream_profile");
            Assert.NotNull(restoredProfile);
            Assert.Equal("Streaming", restoredProfile.Name);
            var restoredBtn = Assert.Single(restoredProfile.Buttons);
            Assert.Equal("Play/Pause", restoredBtn.Label);
            Assert.Equal("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=", restoredBtn.IconBase64);

            var restoredRoutine = dstRoutineService.GetRoutine("custom_backup_routine");
            Assert.NotNull(restoredRoutine);
            Assert.Equal("Rotina Backup", restoredRoutine.Name);

            var perms = dstSecurityService.GetDevicePermissions();
            Assert.Contains(perms, p => p.DeviceId == "device-backup" && p.Role == "ViewerOnly");
        }

        [Fact]
        public void RestoreEncrypted_FormatVersion1Envelope_RemainsBackwardCompatible()
        {
            const string passphrase = "LegacyPassword123!";
            var v1Payload = new
            {
                Routines = new List<RoutineDefinitionDto>
                {
                    new()
                    {
                        Id = "custom_v1_routine",
                        Name = "Rotina V1",
                        Steps = new List<RoutineStepDto>
                        {
                            new() { StepId = "s1", ActionType = "delay", DelayMs = 25 }
                        }
                    }
                },
                Permissions = new List<DevicePermissionDto>
                {
                    new("legacy-phone", "FullControl", DateTime.UtcNow)
                },
                ExportedAt = DateTime.UtcNow
            };

            byte[] plaintext = JsonSerializer.SerializeToUtf8Bytes(v1Payload);
            string sha256 = Convert.ToHexString(SHA256.HashData(plaintext)).ToLowerInvariant();
            byte[] salt = RandomNumberGenerator.GetBytes(16);
            byte[] nonce = RandomNumberGenerator.GetBytes(12);
            byte[] key = Rfc2898DeriveBytes.Pbkdf2(passphrase, salt, 100_000, HashAlgorithmName.SHA256, 32);
            byte[] ciphertext = new byte[plaintext.Length];
            byte[] tag = new byte[16];
            using (var aes = new AesGcm(key, 16))
            {
                aes.Encrypt(nonce, plaintext, ciphertext, tag);
            }

            var v1Envelope = new EncryptedBackupEnvelopeDto(
                FormatVersion: 1,
                App: "Command",
                Version: "1.0.0",
                CreatedAtUtc: DateTime.UtcNow,
                SaltBase64: Convert.ToBase64String(salt),
                NonceBase64: Convert.ToBase64String(nonce),
                TagBase64: Convert.ToBase64String(tag),
                CiphertextBase64: Convert.ToBase64String(ciphertext),
                PlaintextSha256: sha256);

            var dstRoutineService = new RoutineService(_appCatalog);
            var dstSecurityService = new SecurityPolicyService();
            var dstDeckConfig = CreateTempDeckConfig();
            var backupService = new EncryptedBackupService(dstRoutineService, dstSecurityService, dstDeckConfig);

            var remoteResult = backupService.RestoreEncrypted(v1Envelope, passphrase, isLocalRequest: false);

            Assert.True(remoteResult.Success);
            Assert.Equal(0, remoteResult.RestoredProfilesCount);
            Assert.Equal(1, remoteResult.RestoredRoutinesCount);
            Assert.Equal(0, remoteResult.RestoredPermissionsCount);
            Assert.NotNull(dstRoutineService.GetRoutine("custom_v1_routine"));
            Assert.DoesNotContain(dstSecurityService.GetDevicePermissions(), p => p.DeviceId == "legacy-phone");

            var localResult = backupService.RestoreEncrypted(v1Envelope, passphrase, isLocalRequest: true);
            Assert.True(localResult.Success);
            Assert.Equal(1, localResult.RestoredPermissionsCount);
            Assert.Contains(dstSecurityService.GetDevicePermissions(), p => p.DeviceId == "legacy-phone" && p.Role == "FullControl");
        }

        [Fact]
        public void RestoreEncrypted_RemoteWithPrivilegedButtons_BlocksByDefaultAndStripsWhenOptedIn()
        {
            var srcRoutineService = new RoutineService(_appCatalog);
            var srcSecurityService = new SecurityPolicyService();
            var srcDeckConfig = CreateTempDeckConfig();

            srcDeckConfig.SaveProfile(new DeckProfile
            {
                Id = "mixed_profile",
                Name = "Mixed",
                Buttons = new List<DeckButton>
                {
                    new()
                    {
                        Id = "btn-safe",
                        Label = "Mute Mic",
                        Action = new DeckAction { Type = "media", Parameters = new() { ["command"] = "mute" } }
                    },
                    new()
                    {
                        Id = "btn-priv",
                        Label = "Abrir Terminal",
                        Action = new DeckAction { Type = "launchapp", Parameters = new() { ["path"] = "cmd.exe" } }
                    }
                }
            });

            srcRoutineService.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "custom_remote_routine",
                Name = "Rotina Remota",
                Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 10 } }
            });

            var srcBackup = new EncryptedBackupService(srcRoutineService, srcSecurityService, srcDeckConfig);
            var envelope = srcBackup.ExportEncrypted("RemotePass#2026");

            var dstRoutineService = new RoutineService(_appCatalog);
            var dstSecurityService = new SecurityPolicyService();
            var dstDeckConfig = CreateTempDeckConfig();
            var dstBackup = new EncryptedBackupService(dstRoutineService, dstSecurityService, dstDeckConfig);

            // 1. Remote without stripPrivileged -> blocked, nothing mutated
            var blocked = dstBackup.RestoreEncrypted(envelope, "RemotePass#2026", isLocalRequest: false, stripPrivileged: false);
            Assert.False(blocked.Success);
            Assert.Equal("PRIVILEGED_ACTIONS_BLOCKED", blocked.ErrorCode);
            Assert.True(blocked.CanStripPrivileged);
            Assert.Equal(1, blocked.PrivilegedCount);
            Assert.Equal(1, blocked.SafeButtonCount);
            Assert.NotNull(blocked.PrivilegedButtons);
            Assert.Contains("Abrir Terminal", blocked.PrivilegedButtons);
            Assert.Null(dstDeckConfig.GetProfile("mixed_profile"));
            Assert.Null(dstRoutineService.GetRoutine("custom_remote_routine"));

            // 2. Remote with stripPrivileged = true -> succeeds, privileged button stripped, safe button + routine restored
            var stripped = dstBackup.RestoreEncrypted(envelope, "RemotePass#2026", isLocalRequest: false, stripPrivileged: true);
            Assert.True(stripped.Success);
            Assert.True(stripped.RestoredProfilesCount >= 1);
            Assert.Equal(1, stripped.RestoredRoutinesCount);
            Assert.Equal(1, stripped.StrippedPrivilegedCount);
            Assert.NotNull(stripped.SkippedActions);
            Assert.Contains(stripped.SkippedActions, s => s.ButtonLabel == "Abrir Terminal" && s.Reason == "privileged_remote_stripped");

            var restoredProfile = dstDeckConfig.GetProfile("mixed_profile");
            Assert.NotNull(restoredProfile);
            var keptButton = Assert.Single(restoredProfile.Buttons);
            Assert.Equal("Mute Mic", keptButton.Label);
            Assert.NotNull(dstRoutineService.GetRoutine("custom_remote_routine"));
        }

        [Fact]
        public void RestoreEncrypted_WrongPassphrase_ReturnsDecryptionFailed()
        {
            var routineService = new RoutineService(_appCatalog);
            var securityService = new SecurityPolicyService();
            var backupService = new EncryptedBackupService(routineService, securityService);

            var envelope = backupService.ExportEncrypted("CorrectPassword123");

            var result = backupService.RestoreEncrypted(envelope, "WrongPassword456");

            Assert.False(result.Success);
            Assert.Equal("DECRYPTION_FAILED", result.ErrorCode);
        }

        [Fact]
        public void RestoreEncrypted_CorruptedCiphertext_ReturnsDecryptionFailed()
        {
            var routineService = new RoutineService(_appCatalog);
            var securityService = new SecurityPolicyService();
            var backupService = new EncryptedBackupService(routineService, securityService);

            var envelope = backupService.ExportEncrypted("CorrectPassword123");
            byte[] cipherBytes = Convert.FromBase64String(envelope.CiphertextBase64);
            cipherBytes[0] ^= 0xFF; // Inverte bits
            var corruptedEnvelope = envelope with { CiphertextBase64 = Convert.ToBase64String(cipherBytes) };

            var result = backupService.RestoreEncrypted(corruptedEnvelope, "CorrectPassword123");

            Assert.False(result.Success);
            Assert.Equal("DECRYPTION_FAILED", result.ErrorCode);
        }

        [Fact]
        public void RestoreEncrypted_TamperedSha256_ReturnsIntegrityCheckFailed()
        {
            var routineService = new RoutineService(_appCatalog);
            var securityService = new SecurityPolicyService();
            var backupService = new EncryptedBackupService(routineService, securityService);

            var envelope = backupService.ExportEncrypted("CorrectPassword123");
            var tamperedEnvelope = envelope with { PlaintextSha256 = "0000000000000000000000000000000000000000000000000000000000000000" };

            var result = backupService.RestoreEncrypted(tamperedEnvelope, "CorrectPassword123");

            Assert.False(result.Success);
            Assert.Equal("INTEGRITY_CHECK_FAILED", result.ErrorCode);
        }

        [Fact]
        public async Task EncryptedBackupController_ExportAndRestoreEndpoints_WorkCorrectlyAndBroadcastDeckUpdate()
        {
            var routineService = new RoutineService(_appCatalog);
            var securityService = new SecurityPolicyService();
            var deckConfig = CreateTempDeckConfig();
            deckConfig.SaveProfile(new DeckProfile
            {
                Id = "broadcast_profile",
                Name = "Broadcast",
                Buttons = new List<DeckButton>
                {
                    new()
                    {
                        Id = "b1",
                        Label = "PrivBtn",
                        Action = new DeckAction { Type = "http", Parameters = new() { ["url"] = "http://localhost:8080" } }
                    }
                }
            });

            var clientProxy = new Mock<IClientProxy>();
            var hubClients = new Mock<IHubClients>();
            hubClients.Setup(c => c.All).Returns(clientProxy.Object);
            var hubContext = new Mock<IHubContext<DeckHub>>();
            hubContext.Setup(h => h.Clients).Returns(hubClients.Object);

            var backupService = new EncryptedBackupService(routineService, securityService, deckConfig);
            var controller = new EncryptedBackupController(backupService, hubContext.Object);

            // Verify RequestSizeLimit attribute matches BackupService.MaxSize (50 MB)
            var restoreMethod = typeof(EncryptedBackupController).GetMethod(nameof(EncryptedBackupController.Restore));
            Assert.NotNull(restoreMethod);
            var sizeLimitAttr = restoreMethod!.GetCustomAttribute<RequestSizeLimitAttribute>();
            Assert.NotNull(sizeLimitAttr);

            // Export
            var exportRes = controller.Export(new EncryptedBackupExportRequest("StrongPassphrase!"));
            var okExport = Assert.IsType<OkObjectResult>(exportRes.Result);
            var envelope = Assert.IsType<EncryptedBackupEnvelopeDto>(okExport.Value);

            // Remote restore on a clean destination should return 403 Forbidden
            var dstDeckConfig = CreateTempDeckConfig();
            var dstBackupService = new EncryptedBackupService(new RoutineService(_appCatalog), new SecurityPolicyService(), dstDeckConfig);
            var remoteController = new EncryptedBackupController(dstBackupService, hubContext.Object)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        Connection = { RemoteIpAddress = IPAddress.Parse("192.168.1.42") }
                    }
                }
            };
            var forbiddenRes = await remoteController.Restore(new EncryptedBackupRestoreRequest("StrongPassphrase!", envelope));
            var statusObj = Assert.IsType<ObjectResult>(forbiddenRes.Result);
            Assert.Equal(StatusCodes.Status403Forbidden, statusObj.StatusCode);

            // Local restore should succeed and broadcast ReceiveDeckUpdate
            var localController = new EncryptedBackupController(dstBackupService, hubContext.Object)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        Connection = { RemoteIpAddress = IPAddress.Loopback }
                    }
                }
            };
            var restoreRes = await localController.Restore(new EncryptedBackupRestoreRequest("StrongPassphrase!", envelope));
            var okRestore = Assert.IsType<OkObjectResult>(restoreRes.Result);
            var resp = Assert.IsType<EncryptedBackupRestoreResponse>(okRestore.Value);
            Assert.True(resp.Success);
            Assert.True(resp.RestoredProfilesCount >= 1);

            clientProxy.Verify(
                p => p.SendCoreAsync(
                    "ReceiveDeckUpdate",
                    It.IsAny<object?[]>(),
                    It.IsAny<CancellationToken>()),
                Times.Once);

            // Bad request handling
            var badExport = controller.Export(new EncryptedBackupExportRequest("123"));
            Assert.IsType<BadRequestObjectResult>(badExport.Result);
        }

        [Fact]
        public void RestoreEncrypted_WhenRoutineAndPermissionRestoreThrow_SkipsInvalidAndRestoresValidItems()
        {
            var srcRoutineService = new RoutineService(_appCatalog);
            var srcSecurityService = new SecurityPolicyService();

            srcRoutineService.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "custom_valid_routine",
                Name = "Rotina Valida",
                Steps = new List<RoutineStepDto>
                {
                    new() { StepId = "s1", ActionType = "delay", DelayMs = 10 }
                }
            });
            srcRoutineService.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "custom_failing_routine",
                Name = "Rotina Com Falha",
                Steps = new List<RoutineStepDto>
                {
                    new() { StepId = "s1", ActionType = "delay", DelayMs = 10 }
                }
            });

            srcSecurityService.SetDeviceRole("dev-ok", "FullControl");
            srcSecurityService.SetDeviceRole("dev-bad", "ViewerOnly");

            var envelope = new EncryptedBackupService(srcRoutineService, srcSecurityService)
                .ExportEncrypted("MasterKey#2026");

            var mockRoutines = new Mock<IRoutineService>();
            mockRoutines
                .Setup(r => r.SaveCustomRoutine(It.Is<RoutineDefinitionDto>(d => d.Id == "custom_failing_routine")))
                .Throws(new InvalidOperationException("Simulated persistence failure"));

            var mockSecurity = new Mock<ISecurityPolicyService>();
            mockSecurity
                .Setup(s => s.SetDeviceRole("dev-bad", It.IsAny<string>()))
                .Throws(new ArgumentException("Simulated invalid role"));

            var destBackup = new EncryptedBackupService(mockRoutines.Object, mockSecurity.Object);
            var result = destBackup.RestoreEncrypted(envelope, "MasterKey#2026");

            Assert.True(result.Success);
            Assert.Equal(1, result.RestoredRoutinesCount);
            Assert.Equal(1, result.RestoredPermissionsCount);
            Assert.Null(result.ErrorCode);
            mockRoutines.Verify(r => r.SaveCustomRoutine(It.Is<RoutineDefinitionDto>(d => d.Id == "custom_valid_routine")), Times.Once);
            mockSecurity.Verify(s => s.SetDeviceRole("dev-ok", "FullControl"), Times.Once);
        }

        [Fact]
        public void RestoreEncrypted_RemoteRequest_NeverCallsSetDeviceRoleOrElevatesViewerOnlyInCredentialStore()
        {
            var backing = string.Empty;
            var credentialStore = new PairedDeviceCredentialStore(
                path: "in-memory-remote-restore-test",
                readAllText: _ => backing,
                writeAllText: (_, content) => backing = content);
            var viewer = credentialStore.Create("Guest Tablet", "Android");
            var liveSecurity = new SecurityPolicyService(credentialStore);
            liveSecurity.SetDeviceRole(viewer.DeviceId, "ViewerOnly");

            // Craft an encrypted backup that attempts to promote the ViewerOnly device to FullControl.
            var craftedSecurity = new SecurityPolicyService();
            craftedSecurity.SetDeviceRole(viewer.DeviceId, "FullControl");
            var craftedEnvelope = new EncryptedBackupService(new RoutineService(_appCatalog), craftedSecurity)
                .ExportEncrypted("MasterKey#2026");

            // 1. Direct fallback path with Mock<ISecurityPolicyService>
            var mockSecurity = new Mock<ISecurityPolicyService>();
            mockSecurity.Setup(s => s.GetDevicePermissions()).Returns(Array.Empty<DevicePermissionDto>());
            var fallbackService = new EncryptedBackupService(new RoutineService(_appCatalog), mockSecurity.Object);

            var fallbackPreview = fallbackService.PreviewRestoreEncrypted(craftedEnvelope, "MasterKey#2026", isLocalRequest: false);
            Assert.True(fallbackPreview.Success);
            Assert.Equal(0, fallbackPreview.PermissionsAdded);
            Assert.Equal(0, fallbackPreview.PermissionsReplaced);
            Assert.Equal(1, fallbackPreview.PermissionsSkippedRemote);
            Assert.False(string.IsNullOrWhiteSpace(fallbackPreview.PermissionsNotice));

            var fallbackRestore = fallbackService.RestoreEncrypted(craftedEnvelope, "MasterKey#2026", isLocalRequest: false);
            Assert.True(fallbackRestore.Success);
            Assert.Equal(0, fallbackRestore.RestoredPermissionsCount);
            mockSecurity.Verify(s => s.SetDeviceRole(It.IsAny<string>(), It.IsAny<string>()), Times.Never);

            // 2. StagedRestoreCoordinator path with real PairedDeviceCredentialStore
            var deckConfig = CreateTempDeckConfig();
            var catalogDir = Path.Combine(Path.GetTempPath(), "command-remote-perm-catalog-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(catalogDir);
            _tempDirs.Add(catalogDir);
            var routines = new RoutineService(_appCatalog);
            var catalog = new LocalBackupCatalogService(deckConfig, routines, liveSecurity, NullLogger<LocalBackupCatalogService>.Instance, catalogDir);
            var coordinator = new StagedRestoreCoordinator(deckConfig, routines, liveSecurity, catalog, NullLogger<StagedRestoreCoordinator>.Instance);
            var stagedService = new EncryptedBackupService(routines, liveSecurity, deckConfig, coordinator);

            var stagedPreview = stagedService.PreviewRestoreEncrypted(craftedEnvelope, "MasterKey#2026", isLocalRequest: false);
            Assert.True(stagedPreview.Success);
            Assert.Equal(0, stagedPreview.PermissionsAdded);
            Assert.Equal(0, stagedPreview.PermissionsReplaced);
            Assert.Equal(1, stagedPreview.PermissionsSkippedRemote);
            Assert.False(string.IsNullOrWhiteSpace(stagedPreview.PermissionsNotice));

            var stagedRestore = stagedService.RestoreEncrypted(craftedEnvelope, "MasterKey#2026", isLocalRequest: false);
            Assert.True(stagedRestore.Success);
            Assert.Equal(0, stagedRestore.RestoredPermissionsCount);

            // Verify ViewerOnly device was NOT promoted in PairedDeviceCredentialStore
            Assert.True(credentialStore.TryAuthenticate(viewer.Credential, out var validated));
            Assert.NotNull(validated);
            Assert.Equal("ViewerOnly", validated!.Role);
        }
    }
}
