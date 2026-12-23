using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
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
    public class LocalBackupAndStagedRestoreTests : IDisposable
    {
        private readonly AppCatalogService _appCatalog;
        private readonly List<string> _tempDirs = new();

        public LocalBackupAndStagedRestoreTests()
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
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    // Ignore temp cleanup errors
                }
            }
        }

        private string CreateTempDir(string prefix)
        {
            var dir = Path.Combine(Path.GetTempPath(), prefix + "-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            _tempDirs.Add(dir);
            return dir;
        }

        private (StreamDeckConfigService Deck, RoutineService Routines, SecurityPolicyService Security, LocalBackupCatalogService Catalog, StagedRestoreCoordinator Coordinator, string BackupDir)
            CreateHarness(Func<DateTime>? utcNow = null, Func<string, long?>? freeSpaceProvider = null)
        {
            var deckDir = CreateTempDir("cmd-deck");
            var backupDir = CreateTempDir("cmd-backups");
            var deck = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance, deckDir);
            var routines = new RoutineService(_appCatalog);
            var security = new SecurityPolicyService();
            var catalog = new LocalBackupCatalogService(
                deck,
                routines,
                security,
                NullLogger<LocalBackupCatalogService>.Instance,
                backupDir,
                utcNow: utcNow,
                freeSpaceProvider: freeSpaceProvider ?? (_ => 10L * 1024 * 1024 * 1024));
            var coordinator = new StagedRestoreCoordinator(
                deck,
                routines,
                security,
                catalog,
                NullLogger<StagedRestoreCoordinator>.Instance);
            return (deck, routines, security, catalog, coordinator, backupDir);
        }

        [Fact]
        public void ScheduledBackup_RunsAtConfiguredInterval_AndEnforcesKeepLatestRetentionProtectingPinnedAndSafety()
        {
            var now = new DateTime(2026, 12, 1, 10, 0, 0, DateTimeKind.Utc);
            var (deck, routines, security, catalog, _, backupDir) = CreateHarness(utcNow: () => now);

            deck.SaveProfile(new DeckProfile { Id = "p1", Name = "Main" });
            routines.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "r1",
                Name = "Morning",
                Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 10 } }
            });
            security.SetDeviceRole("phone-1", "FullControl");

            // Configure daily cadence, KeepLatest = 3, RunOnStartup = true
            catalog.UpdateSettings(new LocalBackupScheduleUpdateRequest
            {
                Cadence = LocalBackupCadence.Daily,
                KeepLatest = 3,
                RunOnStartup = true,
            });

            var worker = new BackupScheduleBackgroundService(
                catalog,
                NullLogger<BackupScheduleBackgroundService>.Instance,
                utcNow: () => now,
                pollInterval: TimeSpan.FromMinutes(1));

            // Startup backup runs
            var startupSnap = worker.TryRunStartupBackup();
            Assert.NotNull(startupSnap);
            Assert.Equal(LocalBackupKind.Startup, startupSnap!.Kind);

            // Pin the startup snapshot so retention must protect it
            Assert.True(catalog.TrySetPinned(startupSnap.Id, true, out var pinnedMeta));
            Assert.True(pinnedMeta!.IsPinned);

            // Create a pre-restore safety snapshot that must also be protected
            now = now.AddHours(1);
            var safetySnap = catalog.CreateSnapshot(LocalBackupKind.PreRestore, "Safety before restore");
            Assert.NotNull(safetySnap);

            // Not yet due (less than 24h after startup backup)
            now = now.AddHours(10);
            Assert.Null(worker.TryRunScheduledBackupIfDue());

            // Advance 5 days, running scheduled backup each day
            for (int day = 1; day <= 5; day++)
            {
                now = now.AddDays(1);
                var scheduled = worker.TryRunScheduledBackupIfDue();
                Assert.NotNull(scheduled);
                Assert.Equal(LocalBackupKind.Scheduled, scheduled!.Kind);
            }

            var finalCatalog = catalog.GetCatalog();
            // 3 unpinned automatic snapshots + 1 pinned startup snapshot + 1 latest safety snapshot = 5
            var unpinnedAuto = finalCatalog.Snapshots.Where(s =>
                !s.IsPinned && (s.Kind == LocalBackupKind.Scheduled || s.Kind == LocalBackupKind.Startup)).ToList();
            Assert.Equal(3, unpinnedAuto.Count);
            Assert.Contains(finalCatalog.Snapshots, s => s.Id == startupSnap.Id && s.IsPinned);
            Assert.Contains(finalCatalog.Snapshots, s => s.Id == safetySnap!.Id && s.Kind == LocalBackupKind.PreRestore);
            Assert.Equal(safetySnap!.Id, finalCatalog.LatestSafetySnapshotId);

            // Verify catalog persists across reload
            var reloaded = new LocalBackupCatalogService(
                deck,
                routines,
                security,
                NullLogger<LocalBackupCatalogService>.Instance,
                backupDir,
                utcNow: () => now);
            Assert.Equal(finalCatalog.Snapshots.Count, reloaded.GetCatalog().Snapshots.Count);
            Assert.Equal(3, reloaded.GetSettings().KeepLatest);
            Assert.Equal(LocalBackupCadence.Daily, reloaded.GetSettings().Cadence);
        }

        [Fact]
        public void ScheduledBackup_SkipsWhenDiskSpaceBelowThreshold_AndNeverCrashes()
        {
            var now = new DateTime(2026, 12, 1, 10, 0, 0, DateTimeKind.Utc);
            var (_, _, _, catalog, _, _) = CreateHarness(
                utcNow: () => now,
                freeSpaceProvider: _ => 10L * 1024 * 1024); // 10 MB < 100 MB threshold

            catalog.UpdateSettings(new LocalBackupScheduleUpdateRequest
            {
                Cadence = LocalBackupCadence.Daily,
                RunOnStartup = true,
            });

            var worker = new BackupScheduleBackgroundService(
                catalog,
                NullLogger<BackupScheduleBackgroundService>.Instance,
                utcNow: () => now,
                pollInterval: TimeSpan.FromMinutes(1));

            var skipped = worker.TryRunScheduledBackupIfDue();
            Assert.Null(skipped);
            Assert.Empty(catalog.GetCatalog().Snapshots);
            Assert.False(string.IsNullOrWhiteSpace(catalog.GetSettings().LastError));
        }

        [Fact]
        public void DryRunPreview_ReturnsAddedAndReplacedCounts_WithoutMutatingLiveState()
        {
            var (deck, routines, security, _, coordinator, _) = CreateHarness();

            deck.SaveProfile(new DeckProfile { Id = "existing-profile", Name = "Original" });
            routines.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "existing-routine",
                Name = "Existing Routine",
                Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 10 } }
            });
            security.SetDeviceRole("dev-1", "FullControl");

            // Build an encrypted backup containing 1 replaced + 1 new profile, 1 replaced + 1 new routine, 1 replaced + 1 new permission
            var srcDeck = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance, CreateTempDir("src-deck"));
            srcDeck.SaveProfile(new DeckProfile { Id = "existing-profile", Name = "Updated Original" });
            srcDeck.SaveProfile(new DeckProfile { Id = "brand-new-profile", Name = "Brand New" });
            var srcRoutines = new RoutineService(_appCatalog);
            srcRoutines.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "existing-routine",
                Name = "Updated Routine",
                Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 20 } }
            });
            srcRoutines.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "new-routine",
                Name = "New Routine",
                Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 30 } }
            });
            var srcSecurity = new SecurityPolicyService();
            srcSecurity.SetDeviceRole("dev-1", "ViewerOnly");
            srcSecurity.SetDeviceRole("dev-2", "FullControl");

            var srcEncrypted = new EncryptedBackupService(srcRoutines, srcSecurity, srcDeck);
            var envelope = srcEncrypted.ExportEncrypted("PreviewPass123!");

            var dstEncrypted = new EncryptedBackupService(routines, security, deck, coordinator);
            var preview = dstEncrypted.PreviewRestoreEncrypted(envelope, "PreviewPass123!", isLocalRequest: true);

            Assert.True(preview.Success);
            Assert.Equal(1, preview.ProfilesReplaced);
            Assert.True(preview.ProfilesAdded >= 1);
            Assert.Equal(1, preview.RoutinesReplaced);
            Assert.Equal(1, preview.RoutinesAdded);
            Assert.Equal(1, preview.PermissionsReplaced);
            Assert.Equal(1, preview.PermissionsAdded);

            // Live state must be completely untouched by preview
            Assert.Equal("Original", deck.GetProfile("existing-profile")!.Name);
            Assert.Null(deck.GetProfile("brand-new-profile"));
            Assert.Equal("Existing Routine", routines.GetRoutine("existing-routine")!.Name);
            Assert.Null(routines.GetRoutine("new-routine"));
            Assert.DoesNotContain(security.GetDevicePermissions(), p => p.DeviceId == "dev-2");

            // Also verify .command archive preview via BackupService
            var srcBackupSvc = new BackupService(srcDeck);
            var zipBytes = srcBackupSvc.Export();
            using var ms = new MemoryStream(zipBytes);
            var parsed = BackupService.ReadWithReport(ms);

            var dstBackupSvc = new BackupService(deck, coordinator);
            var zipPreview = dstBackupSvc.PreviewImport(parsed, isLocalRequest: true);
            Assert.True(zipPreview.Success);
            Assert.Equal(1, zipPreview.ProfilesReplaced);
            Assert.True(zipPreview.ProfilesAdded >= 1);
            Assert.Null(deck.GetProfile("brand-new-profile"));
        }

        [Fact]
        public void StagedRestore_CreatesPreRestoreSafetySnapshotBeforeWrites_AndRollsBackCleanlyOnInducedWriteError()
        {
            var deckDir = CreateTempDir("rollback-deck");
            var backupDir = CreateTempDir("rollback-backups");
            var deck = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance, deckDir);
            var realRoutines = new RoutineService(_appCatalog);
            var security = new SecurityPolicyService();

            // Seed initial working live state
            deck.SaveProfile(new DeckProfile { Id = "live-profile", Name = "Working Deck" });
            realRoutines.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "live-routine",
                Name = "Working Routine",
                Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 15 } }
            });
            security.SetDeviceRole("live-device", "FullControl");

            // Wrap routine service so the second routine write throws an induced error,
            // while recording whether the pre-restore safety snapshot already existed before writes.
            var safetyExistedBeforeWrite = false;
            LocalBackupCatalogService? catalogRef = null;
            var failingRoutines = new Mock<IRoutineService>();
            failingRoutines.Setup(r => r.GetCustomRoutines()).Returns(() => realRoutines.GetCustomRoutines());
            failingRoutines.Setup(r => r.DeleteCustomRoutine(It.IsAny<string>())).Returns((string id) => realRoutines.DeleteCustomRoutine(id));
            failingRoutines.Setup(r => r.SaveCustomRoutine(It.IsAny<RoutineDefinitionDto>()))
                .Returns((RoutineDefinitionDto dto) =>
                {
                    if (dto.Id == "incoming-routine-ok")
                    {
                        safetyExistedBeforeWrite = catalogRef!.GetCatalog().LatestSafetySnapshotId != null;
                        return realRoutines.SaveCustomRoutine(dto);
                    }
                    if (dto.Id == "incoming-routine-boom")
                    {
                        throw new IOException("Induced disk write error during restore");
                    }
                    return realRoutines.SaveCustomRoutine(dto);
                });

            catalogRef = new LocalBackupCatalogService(
                deck,
                failingRoutines.Object,
                security,
                NullLogger<LocalBackupCatalogService>.Instance,
                backupDir);
            var coordinator = new StagedRestoreCoordinator(
                deck,
                failingRoutines.Object,
                security,
                catalogRef,
                NullLogger<StagedRestoreCoordinator>.Instance);

            var incomingProfiles = new List<DeckProfile>
            {
                new() { Id = "live-profile", Name = "OVERWRITTEN" },
                new() { Id = "added-during-failed-restore", Name = "Temp Profile" },
            };
            var incomingRoutines = new List<RoutineDefinitionDto>
            {
                new()
                {
                    Id = "incoming-routine-ok",
                    Name = "Partial Routine",
                    Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 10 } }
                },
                new()
                {
                    Id = "incoming-routine-boom",
                    Name = "Boom Routine",
                    Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 10 } }
                },
            };
            var incomingPermissions = new List<DevicePermissionDto>
            {
                new("live-device", "ViewerOnly", DateTime.UtcNow),
                new("new-device", "FullControl", DateTime.UtcNow),
            };

            var result = coordinator.ApplyRestore(
                incomingProfiles,
                incomingRoutines,
                incomingPermissions,
                isLocalRequest: true,
                stripPrivileged: false);

            Assert.False(result.Success);
            Assert.True(result.RolledBack);
            Assert.Equal("RESTORE_FAILED_ROLLED_BACK", result.ErrorCode);
            Assert.NotNull(result.SafetySnapshotId);
            Assert.True(safetyExistedBeforeWrite);

            // Live profiles, routines, and permissions must be completely restored to pre-restore state
            Assert.Equal("Working Deck", deck.GetProfile("live-profile")!.Name);
            Assert.Null(deck.GetProfile("added-during-failed-restore"));
            Assert.NotNull(realRoutines.GetRoutine("live-routine"));
            Assert.Null(realRoutines.GetRoutine("incoming-routine-ok"));
            Assert.Contains(security.GetDevicePermissions(), p => p.DeviceId == "live-device" && p.Role == "FullControl");
            Assert.DoesNotContain(security.GetDevicePermissions(), p => p.DeviceId == "new-device");
        }

        [Fact]
        public async Task ManualRollback_RevertsSuccessfulRestore_AndEnforcesRemoteActionPolicy()
        {
            var (deck, routines, security, catalog, coordinator, _) = CreateHarness();

            deck.SaveProfile(new DeckProfile
            {
                Id = "orig",
                Name = "Original Safe",
                Buttons = new List<DeckButton>
                {
                    new()
                    {
                        Id = "b-priv",
                        Label = "Run Shell",
                        Action = new DeckAction { Type = "launchapp", Parameters = new() { ["path"] = "cmd.exe" } }
                    }
                }
            });
            routines.SaveCustomRoutine(new RoutineDefinitionDto
            {
                Id = "orig-r",
                Name = "Original Routine",
                Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 10 } }
            });
            security.SetDeviceRole("dev-a", "FullControl");

            // Apply a new restore that replaces 'orig' (removing the privileged button) and adds 'extra'
            var applied = coordinator.ApplyRestore(
                new List<DeckProfile>
                {
                    new() { Id = "orig", Name = "Replaced" },
                    new() { Id = "extra", Name = "Extra Profile" }
                },
                new List<RoutineDefinitionDto>
                {
                    new()
                    {
                        Id = "extra-r",
                        Name = "Extra Routine",
                        Steps = new List<RoutineStepDto> { new() { StepId = "s1", ActionType = "delay", DelayMs = 10 } }
                    }
                },
                new List<DevicePermissionDto>
                {
                    new("dev-a", "ViewerOnly", DateTime.UtcNow),
                    new("dev-extra", "FullControl", DateTime.UtcNow)
                },
                isLocalRequest: true,
                stripPrivileged: false);

            Assert.True(applied.Success);
            Assert.NotNull(applied.SafetySnapshotId);
            Assert.Equal("Replaced", deck.GetProfile("orig")!.Name);
            Assert.NotNull(deck.GetProfile("extra"));

            var clientProxy = new Mock<IClientProxy>();
            var hubClients = new Mock<IHubClients>();
            hubClients.Setup(c => c.All).Returns(clientProxy.Object);
            var hubContext = new Mock<IHubContext<DeckHub>>();
            hubContext.Setup(h => h.Clients).Returns(hubClients.Object);

            // Remote rollback trying to re-introduce privileged button must be blocked (403)
            var remoteController = new LocalBackupsController(catalog, coordinator, hubContext.Object)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        Connection = { RemoteIpAddress = IPAddress.Parse("192.168.1.50") }
                    }
                }
            };
            var remoteRollback = await remoteController.Rollback(new LocalBackupRollbackRequest
            {
                SnapshotId = applied.SafetySnapshotId,
                StripPrivileged = false,
            });
            var forbidden = Assert.IsType<ObjectResult>(remoteRollback.Result);
            Assert.Equal(StatusCodes.Status403Forbidden, forbidden.StatusCode);

            // Local rollback succeeds, restores Original Safe & Original Routine & dev-a=FullControl, and removes extra items
            var localController = new LocalBackupsController(catalog, coordinator, hubContext.Object)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        Connection = { RemoteIpAddress = IPAddress.Loopback }
                    }
                }
            };
            var localRollback = await localController.Rollback(new LocalBackupRollbackRequest
            {
                SnapshotId = applied.SafetySnapshotId,
            });
            var ok = Assert.IsType<OkObjectResult>(localRollback.Result);
            var rollbackResult = Assert.IsType<StagedRestoreResult>(ok.Value);
            Assert.True(rollbackResult.Success);

            Assert.Equal("Original Safe", deck.GetProfile("orig")!.Name);
            Assert.Null(deck.GetProfile("extra"));
            Assert.NotNull(routines.GetRoutine("orig-r"));
            Assert.Null(routines.GetRoutine("extra-r"));
            Assert.Contains(security.GetDevicePermissions(), p => p.DeviceId == "dev-a" && p.Role == "FullControl");
            Assert.DoesNotContain(security.GetDevicePermissions(), p => p.DeviceId == "dev-extra");
        }
    }
}
