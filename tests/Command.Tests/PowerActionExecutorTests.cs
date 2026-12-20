using System;
using System.IO;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class PowerActionExecutorTests
    {
        [Fact]
        public void ExecutePowerAction_RejectsUnconfirmedAndDisallowedActions()
        {
            var executor = new PowerActionExecutor(logger: NullLogger.Instance);

            var unconfirmed = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "lock",
                Confirmed = false
            });
            Assert.False(unconfirmed.Success);
            Assert.Equal("aborted", unconfirmed.Status);
            Assert.Equal("CONFIRMATION_REQUIRED", unconfirmed.ErrorCode);

            var disallowed = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "hibernate",
                Confirmed = true
            });
            Assert.False(disallowed.Success);
            Assert.Equal("failed", disallowed.Status);
            Assert.Equal("ACTION_NOT_ALLOWED", disallowed.ErrorCode);
        }

        [Fact]
        public void ExecutePowerAction_InvokesDelegatesAndHandlesExceptions()
        {
            bool lockCalled = false;
            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);
            var executor = new PowerActionExecutor(
                jobHistory: jobHistory,
                lockWorkstationInvoker: () => { lockCalled = true; return true; },
                suspendStateInvoker: () => throw new InvalidOperationException("Boom"),
                logger: NullLogger.Instance);

            var lockRes = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "lock",
                Confirmed = true,
                RequestId = "exec_lock_1"
            }, deviceId: "dev_1");

            Assert.True(lockCalled);
            Assert.True(lockRes.Success);
            Assert.Equal("succeeded", lockRes.Status);
            Assert.Equal("succeeded", jobHistory.GetJob(lockRes.JobId!)?.Status);

            var sleepRes = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "sleep",
                Confirmed = true,
                RequestId = "exec_sleep_1"
            }, deviceId: "dev_1");

            Assert.False(sleepRes.Success);
            Assert.Equal("failed", sleepRes.Status);
            Assert.Equal("EXECUTION_FAILED", sleepRes.ErrorCode);
            Assert.Equal("Boom", sleepRes.ErrorMessage);
            Assert.Equal("failed", jobHistory.GetJob(sleepRes.JobId!)?.Status);
        }

        [Fact]
        public void ExecutePowerAction_JobHistoryUpdateFailureDoesNotChangeOutcome()
        {
            bool isNew = true;
            var history = new Mock<IJobHistoryService>();
            history
                .Setup(h => h.GetOrCreateJob(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string?>(), out isNew))
                .Returns(new CommandJob { Id = "job-42", Status = "running" });
            history
                .Setup(h => h.UpdateJob(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string?>()))
                .Throws(new IOException("Disk full"));

            var executor = new PowerActionExecutor(
                jobHistory: history.Object,
                exitWindowsInvoker: _ => true,
                logger: NullLogger.Instance);

            var result = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "restart",
                Confirmed = true,
                RequestId = "exec_restart_1"
            });

            Assert.True(result.Success);
            Assert.Equal("succeeded", result.Status);
            Assert.Equal("job-42", result.JobId);
        }

        [Fact]
        public void ExecutePowerAction_ReadsAllowNativeExecutionDynamically()
        {
            bool allowNative = false;
            var executor = new PowerActionExecutor(
                allowNativeExecutionProvider: () => allowNative,
                logger: NullLogger.Instance);

            var simulated = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "display_off",
                Confirmed = true
            });
            Assert.True(simulated.Success);
            Assert.Contains("simulação segura", simulated.Message, StringComparison.OrdinalIgnoreCase);

            allowNative = true;
            var nativeAttempt = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "display_off",
                Confirmed = true
            });

            if (!OperatingSystem.IsWindows())
            {
                Assert.False(nativeAttempt.Success);
                Assert.Equal("UNSUPPORTED_OS", nativeAttempt.ErrorCode);
            }
        }

        [Fact]
        public void PowerControlService_DirectCompositionAndDynamicAllowNativeExecution_WorkAsExpected()
        {
            var wake = new WakeOnLanDiscoveryService();
            bool lockInvoked = false;
            var executor = new PowerActionExecutor(lockWorkstationInvoker: () => { lockInvoked = true; return true; });
            var lid = new LidPolicyService();

            var composed = new PowerControlService(wake, executor, lid);
            var lockResult = composed.ExecutePowerAction(new PowerActionRequest
            {
                Action = "lock",
                Confirmed = true
            });

            Assert.True(lockInvoked);
            Assert.True(lockResult.Success);
            Assert.Equal("unsupported_no_lid", composed.GetLidPolicyStatus().State);

            // Setting AllowNativeExecution after construction propagates to PowerActionExecutor
            var facade = new PowerControlService();
            var simDisplayOff = facade.ExecutePowerAction(new PowerActionRequest
            {
                Action = "display_off",
                Confirmed = true
            });
            Assert.True(simDisplayOff.Success);
            Assert.Contains("simulação segura", simDisplayOff.Message, StringComparison.OrdinalIgnoreCase);

            facade.AllowNativeExecution = true;
            if (!OperatingSystem.IsWindows())
            {
                var nativeDisplayOff = facade.ExecutePowerAction(new PowerActionRequest
                {
                    Action = "display_off",
                    Confirmed = true
                });
                Assert.False(nativeDisplayOff.Success);
                Assert.Equal("UNSUPPORTED_OS", nativeDisplayOff.ErrorCode);
            }

            // DI resolution via ActivatorUtilities.CreateInstance<PowerControlService> succeeds unambiguously
            var services = new ServiceCollection();
            services.AddLogging();
            services.AddSingleton<IJobHistoryService, JobHistoryService>();
            using var provider = services.BuildServiceProvider();
            var activated = ActivatorUtilities.CreateInstance<PowerControlService>(provider);
            Assert.False(activated.AllowNativeExecution);
            activated.AllowNativeExecution = true;
            Assert.True(activated.AllowNativeExecution);
        }
    }
}
