using System;
using System.IO;
using System.Threading.Tasks;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class LidPolicyServiceTests
    {
        [Fact]
        public void EnablePersistAndUndo_WorksInIsolationWithJobHistoryFaultTolerance()
        {
            string statePath = CreateTempLidPath();
            try
            {
                bool isNew = true;
                var failingUpdateHistory = new Mock<IJobHistoryService>();
                failingUpdateHistory
                    .Setup(h => h.GetOrCreateJob(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string?>(), out isNew))
                    .Returns(new CommandJob { Id = "lid-job-1", Status = "running" });
                failingUpdateHistory
                    .Setup(h => h.UpdateJob(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string?>()))
                    .Throws(new IOException("Simulated job update failure"));

                var adapter = new StubLidPowerAdapter
                {
                    LidPresent = true,
                    ActiveSchemeGuid = Guid.Parse("381b4222-f694-41f0-9685-ff5bb260df2e"),
                    ActiveSchemeName = "Equilibrado",
                    AcIndex = 1,
                    DcIndex = 2
                };

                var service = new LidPolicyService(
                    jobHistory: failingUpdateHistory.Object,
                    lidPowerAdapter: adapter,
                    lidStateFilePath: statePath,
                    logger: NullLogger.Instance);

                var enabled = service.SetLidPolicy(new LidPowerPolicyUpdateRequest
                {
                    KeepAwakeOnAc = true,
                    Confirmed = true,
                    RequestId = "lid_req_1"
                }, deviceId: "phone_1");

                Assert.Null(enabled.ErrorCode);
                Assert.Equal("active_by_command", enabled.State);
                Assert.Equal("lid-job-1", enabled.JobId);
                Assert.True(enabled.CanUndo);
                Assert.Equal(0u, adapter.AcIndex);
                Assert.Equal(2u, adapter.DcIndex);
                Assert.True(File.Exists(statePath));
                Assert.False(File.Exists(statePath + ".tmp"));

                // New instance restores from persisted JSON
                var restarted = new LidPolicyService(
                    lidPowerAdapter: adapter,
                    lidStateFilePath: statePath,
                    logger: NullLogger.Instance);

                var restored = restarted.SetLidPolicy(new LidPowerPolicyUpdateRequest
                {
                    KeepAwakeOnAc = false,
                    Confirmed = true
                });

                Assert.Null(restored.ErrorCode);
                Assert.Equal("inactive", restored.State);
                Assert.Equal(1u, adapter.AcIndex);
                Assert.Equal(2u, adapter.DcIndex);
                Assert.False(File.Exists(statePath));
            }
            finally
            {
                CleanupFile(statePath);
            }
        }

        [Fact]
        public void ApplyFailure_RollsBackAndFlagsLocalInterventionWhenRollbackFails()
        {
            string statePath = CreateTempLidPath();
            try
            {
                var adapter = new StubLidPowerAdapter
                {
                    LidPresent = true,
                    ActiveSchemeGuid = Guid.NewGuid(),
                    AcIndex = 2,
                    DcIndex = 1,
                    FailApplyRemaining = 1
                };

                var service = new LidPolicyService(
                    lidPowerAdapter: adapter,
                    lidStateFilePath: statePath,
                    logger: NullLogger.Instance);

                var rolledBack = service.SetLidPolicy(new LidPowerPolicyUpdateRequest
                {
                    KeepAwakeOnAc = true,
                    Confirmed = true
                });

                Assert.Equal("EXECUTION_FAILED", rolledBack.ErrorCode);
                Assert.False(rolledBack.RequiresLocalIntervention);
                Assert.Equal(2u, adapter.AcIndex);
                Assert.False(File.Exists(statePath));

                adapter.FailApplyRemaining = 1;
                adapter.FailWriteOnValue = 2;

                var intervention = service.SetLidPolicy(new LidPowerPolicyUpdateRequest
                {
                    KeepAwakeOnAc = true,
                    Confirmed = true
                });

                Assert.Equal("RESTORE_FAILED_LOCAL_INTERVENTION", intervention.ErrorCode);
                Assert.True(intervention.RequiresLocalIntervention);
            }
            finally
            {
                CleanupFile(statePath);
            }
        }

        [Fact]
        public async Task ConcurrentUpdates_SerializeCleanlyThroughLidPolicyLock()
        {
            string statePath = CreateTempLidPath();
            try
            {
                var adapter = new StubLidPowerAdapter
                {
                    LidPresent = true,
                    ActiveSchemeGuid = Guid.NewGuid(),
                    AcIndex = 1,
                    DcIndex = 3
                };

                var service = new LidPolicyService(
                    lidPowerAdapter: adapter,
                    lidStateFilePath: statePath,
                    logger: NullLogger.Instance);

                var tasks = new Task<LidPowerPolicyStatusDto>[8];
                for (int i = 0; i < tasks.Length; i++)
                {
                    bool enable = i % 2 == 0;
                    tasks[i] = Task.Run(() => service.SetLidPolicy(new LidPowerPolicyUpdateRequest
                    {
                        KeepAwakeOnAc = enable,
                        Confirmed = true
                    }));
                }

                await Task.WhenAll(tasks);
                Assert.Equal(3u, adapter.DcIndex);
            }
            finally
            {
                CleanupFile(statePath);
            }
        }

        [Fact]
        public void AllowNativeExecutionProvider_IsEvaluatedDynamically()
        {
            int evaluations = 0;
            bool allowNative = false;
            var service = new LidPolicyService(
                lidPowerAdapter: null,
                lidStateFilePath: CreateTempLidPath(),
                allowNativeExecutionProvider: () =>
                {
                    evaluations++;
                    return allowNative;
                },
                logger: NullLogger.Instance);

            var status1 = service.GetLidPolicyStatus();
            Assert.Equal("unsupported_no_lid", status1.State);
            Assert.Equal(1, evaluations);

            allowNative = true;
            var status2 = service.GetLidPolicyStatus();
            Assert.Equal(2, evaluations);
            if (!OperatingSystem.IsWindows())
            {
                Assert.Equal("unsupported_no_lid", status2.State);
            }
        }

        private static string CreateTempLidPath() =>
            Path.Combine(Path.GetTempPath(), $"command-lid-unit-{Guid.NewGuid():N}.json");

        private static void CleanupFile(string path)
        {
            if (File.Exists(path))
            {
                File.Delete(path);
            }
            if (File.Exists(path + ".tmp"))
            {
                File.Delete(path + ".tmp");
            }
        }

        private sealed class StubLidPowerAdapter : ILidPowerAdapter
        {
            public bool LidPresent { get; set; } = true;
            public Guid ActiveSchemeGuid { get; set; } = Guid.NewGuid();
            public string ActiveSchemeName { get; set; } = "Equilibrado";
            public uint AcIndex { get; set; } = 1;
            public uint DcIndex { get; set; } = 1;
            public int FailApplyRemaining { get; set; }
            public uint? FailWriteOnValue { get; set; }

            public LidCapabilitiesSnapshot GetCapabilities() => new(LidPresent);

            public bool TryReadActiveScheme(
                out LidSchemeSnapshot? snapshot,
                out bool isPermissionDenied,
                out bool isBlockedByPolicy,
                out string? errorMessage)
            {
                isPermissionDenied = false;
                isBlockedByPolicy = false;
                errorMessage = null;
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
                isPermissionDenied = false;
                isBlockedByPolicy = false;
                if (FailWriteOnValue == acActionIndex)
                {
                    errorMessage = "Simulated write failure";
                    return false;
                }

                AcIndex = acActionIndex;
                errorMessage = null;
                return true;
            }

            public bool TryApplyScheme(
                Guid schemeGuid,
                out bool isPermissionDenied,
                out bool isBlockedByPolicy,
                out string? errorMessage)
            {
                isPermissionDenied = false;
                isBlockedByPolicy = false;
                if (FailApplyRemaining > 0)
                {
                    FailApplyRemaining--;
                    errorMessage = "Simulated apply failure";
                    return false;
                }

                errorMessage = null;
                return true;
            }
        }
    }
}
