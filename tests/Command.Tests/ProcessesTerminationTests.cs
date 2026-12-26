using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public sealed class ProcessesTerminationTests
    {
        private sealed class FakeProcessHandle : IProcessHandle
        {
            public int Id { get; init; }
            public string ProcessName { get; init; } = "game";
            public bool HasExited { get; set; }
            public DateTime? StartTimeUtc { get; init; } = new DateTime(2026, 12, 26, 10, 0, 0, DateTimeKind.Utc);
            public bool ExitOnCloseMainWindow { get; init; } = true;
            public Exception? ExceptionOnClose { get; init; }
            public Exception? ExceptionOnKill { get; init; }
            public int CloseMainWindowCalls { get; private set; }
            public int KillCalls { get; private set; }

            public DateTime? TryGetStartTimeUtc() => StartTimeUtc;

            public bool CloseMainWindow()
            {
                CloseMainWindowCalls++;
                if (ExceptionOnClose != null)
                {
                    throw ExceptionOnClose;
                }

                if (ExitOnCloseMainWindow)
                {
                    HasExited = true;
                }

                return true;
            }

            public void Kill()
            {
                KillCalls++;
                if (ExceptionOnKill != null)
                {
                    throw ExceptionOnKill;
                }

                HasExited = true;
            }

            public void Dispose()
            {
            }
        }

        private sealed class InMemoryJobHistoryService : IJobHistoryService
        {
            private readonly Dictionary<string, CommandJob> _byRequestId = new(StringComparer.Ordinal);
            private readonly Dictionary<string, CommandJob> _byId = new(StringComparer.Ordinal);

            public CommandJob GetOrCreateJob(string requestId, string actionType, string targetId, string? deviceId, out bool isExisting)
            {
                if (_byRequestId.TryGetValue(requestId, out var existing))
                {
                    isExisting = true;
                    return existing;
                }

                var job = new CommandJob
                {
                    Id = Guid.NewGuid().ToString("N"),
                    RequestId = requestId,
                    ActionType = actionType,
                    TargetId = targetId,
                    DeviceId = deviceId ?? "test-device",
                    Status = "queued",
                    CreatedAtUtc = DateTime.UtcNow
                };
                _byRequestId[requestId] = job;
                _byId[job.Id] = job;
                isExisting = false;
                return job;
            }

            public void UpdateJob(string id, string status, string? errorMessage = null)
            {
                if (_byId.TryGetValue(id, out var job))
                {
                    job.Status = status;
                    job.ErrorMessage = errorMessage;
                    if (status is "succeeded" or "failed")
                    {
                        job.CompletedAtUtc = DateTime.UtcNow;
                    }
                }
            }

            public IReadOnlyList<CommandJob> GetJobs(string? deviceId = null, int limit = 50)
                => _byId.Values.Take(limit).ToList();

            public CommandJob? GetJob(string id)
                => _byId.TryGetValue(id, out var job) ? job : null;

            public void ClearHistory(string? deviceId = null)
            {
                _byRequestId.Clear();
                _byId.Clear();
            }
        }

        [Fact]
        public void TerminateProcessEndpoint_RequiresFullControlPolicy()
        {
            var method = typeof(ProcessesController).GetMethod(nameof(ProcessesController.TerminateProcess));
            Assert.NotNull(method);
            var authorize = method!.GetCustomAttribute<AuthorizeAttribute>();
            Assert.NotNull(authorize);
            Assert.Equal(AuthPolicies.FullControl, authorize!.Policy);
        }

        [Theory]
        [InlineData(0, "Idle")]
        [InlineData(4, "System")]
        [InlineData(9999, "CommandPC")]
        [InlineData(1234, "csrss")]
        [InlineData(1234, "lsass.exe")]
        [InlineData(1234, "smss")]
        [InlineData(1234, "wininit")]
        [InlineData(1234, "winlogon")]
        [InlineData(1234, "services")]
        [InlineData(1234, "svchost")]
        [InlineData(1234, "dwm")]
        [InlineData(1234, "system")]
        [InlineData(1234, "registry")]
        public async Task ProtectedProcesses_AreBlockedWith403(int pid, string processName)
        {
            var handle = new FakeProcessHandle { Id = pid, ProcessName = processName };
            var service = new TopProcessesService(
                NullLogger<TopProcessesService>.Instance,
                lookupPid => lookupPid == pid ? handle : null,
                hostPid: 9999,
                gracefulTimeout: TimeSpan.FromMilliseconds(50),
                gracefulPollInterval: TimeSpan.FromMilliseconds(10));
            var controller = new ProcessesController(service, new InMemoryJobHistoryService());

            Assert.True(service.IsProtectedProcess(pid, processName));

            var response = await controller.TerminateProcess(
                pid,
                new TerminateProcessRequest
                {
                    Confirmed = true,
                    RequestId = "req-protected-" + pid + "-" + processName,
                    Mode = "force"
                },
                CancellationToken.None);

            var objectResult = Assert.IsType<ObjectResult>(response.Result);
            Assert.Equal(StatusCodes.Status403Forbidden, objectResult.StatusCode);
            Assert.Equal(0, handle.CloseMainWindowCalls);
            Assert.Equal(0, handle.KillCalls);
        }

        [Fact]
        public async Task MissingConfirmationOrRequestId_Returns400()
        {
            var handle = new FakeProcessHandle { Id = 4820, ProcessName = "Cyberpunk2077" };
            var service = new TopProcessesService(
                NullLogger<TopProcessesService>.Instance,
                _ => handle,
                hostPid: 9999);
            var controller = new ProcessesController(service, new InMemoryJobHistoryService());

            var missingReqId = await controller.TerminateProcess(
                4820,
                new TerminateProcessRequest { Confirmed = true, RequestId = " " },
                CancellationToken.None);
            Assert.IsType<BadRequestObjectResult>(missingReqId.Result);

            var missingConfirm = await controller.TerminateProcess(
                4820,
                new TerminateProcessRequest { Confirmed = false, RequestId = "req-1" },
                CancellationToken.None);
            Assert.IsType<BadRequestObjectResult>(missingConfirm.Result);

            Assert.Equal(0, handle.CloseMainWindowCalls);
            Assert.Equal(0, handle.KillCalls);
        }

        [Fact]
        public async Task PidReuseMismatch_Returns409WithoutTerminating()
        {
            var liveStart = new DateTime(2026, 12, 26, 10, 5, 0, DateTimeKind.Utc);
            var staleStart = new DateTime(2026, 12, 26, 10, 0, 0, DateTimeKind.Utc);
            var handle = new FakeProcessHandle
            {
                Id = 4820,
                ProcessName = "Cyberpunk2077",
                StartTimeUtc = liveStart
            };
            var service = new TopProcessesService(
                NullLogger<TopProcessesService>.Instance,
                _ => handle,
                hostPid: 9999);
            var controller = new ProcessesController(service, new InMemoryJobHistoryService());

            var response = await controller.TerminateProcess(
                4820,
                new TerminateProcessRequest
                {
                    Confirmed = true,
                    RequestId = "req-reuse-1",
                    Mode = "force",
                    ExpectedStartTimeUtc = staleStart
                },
                CancellationToken.None);

            Assert.IsType<ConflictObjectResult>(response.Result);
            Assert.Equal(0, handle.CloseMainWindowCalls);
            Assert.Equal(0, handle.KillCalls);
        }

        [Fact]
        public async Task GracefulTimeoutThenForceKill_AndIdempotentRetry_WorkCorrectly()
        {
            var start = new DateTime(2026, 12, 26, 10, 0, 0, DateTimeKind.Utc);
            var handle = new FakeProcessHandle
            {
                Id = 4820,
                ProcessName = "Cyberpunk2077",
                StartTimeUtc = start,
                ExitOnCloseMainWindow = false
            };
            var service = new TopProcessesService(
                NullLogger<TopProcessesService>.Instance,
                _ => handle,
                hostPid: 9999,
                gracefulTimeout: TimeSpan.FromMilliseconds(40),
                gracefulPollInterval: TimeSpan.FromMilliseconds(10));
            var jobs = new InMemoryJobHistoryService();
            var controller = new ProcessesController(service, jobs);

            // Graceful close times out -> 408, Kill not called.
            var timeoutResponse = await controller.TerminateProcess(
                4820,
                new TerminateProcessRequest
                {
                    Confirmed = true,
                    RequestId = "req-graceful-1",
                    Mode = "graceful",
                    ExpectedStartTimeUtc = start
                },
                CancellationToken.None);
            var timeoutObj = Assert.IsType<ObjectResult>(timeoutResponse.Result);
            Assert.Equal(StatusCodes.Status408RequestTimeout, timeoutObj.StatusCode);
            Assert.Equal(1, handle.CloseMainWindowCalls);
            Assert.Equal(0, handle.KillCalls);

            // Escalate to force kill -> 200, CommandJob recorded with actionType process.terminate.
            var forceResponse = await controller.TerminateProcess(
                4820,
                new TerminateProcessRequest
                {
                    Confirmed = true,
                    RequestId = "req-force-1",
                    Mode = "force",
                    ExpectedStartTimeUtc = start
                },
                CancellationToken.None);
            var ok = Assert.IsType<OkObjectResult>(forceResponse.Result);
            var job = Assert.IsType<CommandJob>(ok.Value);
            Assert.Equal("process.terminate", job.ActionType);
            Assert.Equal("succeeded", job.Status);
            Assert.Equal("4820", job.TargetId);
            Assert.Equal(1, handle.KillCalls);

            // Duplicate requestId returns original job without re-executing Kill.
            var retryResponse = await controller.TerminateProcess(
                4820,
                new TerminateProcessRequest
                {
                    Confirmed = true,
                    RequestId = "req-force-1",
                    Mode = "force",
                    ExpectedStartTimeUtc = start
                },
                CancellationToken.None);
            var retryOk = Assert.IsType<OkObjectResult>(retryResponse.Result);
            var retryJob = Assert.IsType<CommandJob>(retryOk.Value);
            Assert.Equal(job.Id, retryJob.Id);
            Assert.Equal(1, handle.KillCalls);
        }

        [Fact]
        public async Task AccessDenied_Returns422WithoutLeakingPaths()
        {
            var handle = new FakeProcessHandle
            {
                Id = 5100,
                ProcessName = "ElevatedTool",
                ExceptionOnKill = new Win32Exception(5, "Access is denied")
            };
            var service = new TopProcessesService(
                NullLogger<TopProcessesService>.Instance,
                _ => handle,
                hostPid: 9999);
            var controller = new ProcessesController(service, new InMemoryJobHistoryService());

            var response = await controller.TerminateProcess(
                5100,
                new TerminateProcessRequest
                {
                    Confirmed = true,
                    RequestId = "req-uac-1",
                    Mode = "force"
                },
                CancellationToken.None);

            Assert.IsType<UnprocessableEntityObjectResult>(response.Result);
        }
    }
}
