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
                Action = "shell",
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

        [Fact]
        public void ExecutePowerAction_HibernateAndLogoff_UseInvokersAuditAndHandleFailure()
        {
            bool hibernateCalled = false;
            bool logoffCalled = false;
            var jobHistory = new JobHistoryService(NullLogger<JobHistoryService>.Instance);
            var executor = new PowerActionExecutor(
                jobHistory: jobHistory,
                hibernateInvoker: () => { hibernateCalled = true; return true; },
                logoffInvoker: () => { logoffCalled = true; return false; },
                logger: NullLogger.Instance);

            var unconfirmedHibernate = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "hibernate",
                Confirmed = false
            });
            Assert.False(unconfirmedHibernate.Success);
            Assert.Equal("CONFIRMATION_REQUIRED", unconfirmedHibernate.ErrorCode);

            var hibernateRes = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "hibernate",
                Confirmed = true,
                RequestId = "exec_hibernate_1"
            }, deviceId: "dev_1");

            Assert.True(hibernateCalled);
            Assert.True(hibernateRes.Success);
            Assert.Equal("succeeded", hibernateRes.Status);
            var hibernateJob = jobHistory.GetJob(hibernateRes.JobId!);
            Assert.NotNull(hibernateJob);
            Assert.Equal("system.hibernate", hibernateJob.ActionType);
            Assert.Equal("succeeded", hibernateJob.Status);

            var logoffRes = executor.ExecutePowerAction(new PowerActionRequest
            {
                Action = "logoff",
                Confirmed = true,
                RequestId = "exec_logoff_1"
            }, deviceId: "dev_1");

            Assert.True(logoffCalled);
            Assert.False(logoffRes.Success);
            Assert.Equal("EXECUTION_FAILED", logoffRes.ErrorCode);
            var logoffJob = jobHistory.GetJob(logoffRes.JobId!);
            Assert.NotNull(logoffJob);
            Assert.Equal("system.logoff", logoffJob.ActionType);
            Assert.Equal("failed", logoffJob.Status);
        }

        [Fact]
        public void WindowsProvider_NeedsConfirmation_IncludesHibernateAndLogoff()
        {
            var hibernate = new DeckAction { Type = "windows", Parameters = { ["operation"] = "hibernate" } };
            var logoff = new DeckAction { Type = "windows", Parameters = { ["operation"] = "logoff" } };
            var lockAction = new DeckAction { Type = "windows", Parameters = { ["operation"] = "lock" } };

            Assert.True(Command.Actions.Providers.WindowsProvider.NeedsConfirmation(hibernate));
            Assert.True(Command.Actions.Providers.WindowsProvider.NeedsConfirmation(logoff));
            Assert.False(Command.Actions.Providers.WindowsProvider.NeedsConfirmation(lockAction));
        }
    }
}
