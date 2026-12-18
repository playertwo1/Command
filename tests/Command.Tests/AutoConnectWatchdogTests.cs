using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Integrations;
using Command.Services;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class AutoConnectWatchdogTests
    {
        private sealed record LogEntry(LogLevel Level, string Message);

        private sealed class RecordingLogger : ILogger
        {
            private readonly ConcurrentQueue<LogEntry> _entries = new();

            public IReadOnlyList<LogEntry> Entries => _entries.ToArray();

            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

            public bool IsEnabled(LogLevel logLevel) => true;

            public void Log<TState>(
                LogLevel logLevel,
                EventId eventId,
                TState state,
                Exception? exception,
                Func<TState, Exception?, string> formatter)
            {
                _entries.Enqueue(new LogEntry(logLevel, formatter(state, exception)));
            }
        }

        private sealed class TestWatchdog : AutoConnectWatchdogService
        {
            private readonly Func<int, CancellationToken, Task<bool>> _attempt;
            private readonly Func<TimeSpan, CancellationToken, Task>? _delayOverride;
            private readonly Func<Exception, bool>? _transientPredicate;
            private readonly Func<CancellationToken, Task>? _onShutdown;
            private int _attemptCount;

            public TestWatchdog(
                ILogger logger,
                Func<int, CancellationToken, Task<bool>> attempt,
                TimeSpan? startupDelay = null,
                TimeSpan? pollInterval = null,
                string serviceName = "Test",
                bool escalateRepeatedFailures = false,
                bool deduplicateFailureWarnings = false,
                bool reportRetryCountOnConnect = false,
                Func<Exception, bool>? transientPredicate = null,
                Func<TimeSpan, CancellationToken, Task>? delayOverride = null,
                Func<CancellationToken, Task>? onShutdown = null)
                : base(logger)
            {
                _attempt = attempt;
                StartupDelay = startupDelay ?? TimeSpan.FromMilliseconds(2000);
                PollInterval = pollInterval ?? TimeSpan.FromSeconds(10);
                ServiceName = serviceName;
                EscalateRepeatedFailures = escalateRepeatedFailures;
                DeduplicateFailureWarnings = deduplicateFailureWarnings;
                ReportRetryCountOnConnect = reportRetryCountOnConnect;
                _transientPredicate = transientPredicate;
                _delayOverride = delayOverride;
                _onShutdown = onShutdown;
            }

            public List<TimeSpan> RecordedDelays { get; } = new();
            public int AttemptCount => Volatile.Read(ref _attemptCount);

            protected override string ServiceName { get; }
            protected override TimeSpan StartupDelay { get; }
            protected override TimeSpan PollInterval { get; }
            protected override bool EscalateRepeatedFailures { get; }
            protected override bool DeduplicateFailureWarnings { get; }
            protected override bool ReportRetryCountOnConnect { get; }

            protected override bool IsExpectedTransientError(Exception exception) =>
                _transientPredicate?.Invoke(exception) ?? false;

            protected override Task<bool> TryConnectAsync(CancellationToken cancellationToken)
            {
                var n = Interlocked.Increment(ref _attemptCount);
                return _attempt(n, cancellationToken);
            }

            protected override Task DelayAsync(TimeSpan delay, CancellationToken cancellationToken)
            {
                RecordedDelays.Add(delay);
                return _delayOverride != null
                    ? _delayOverride(delay, cancellationToken)
                    : base.DelayAsync(delay, cancellationToken);
            }

            protected override Task OnShutdownAsync(CancellationToken cancellationToken) =>
                _onShutdown != null ? _onShutdown(cancellationToken) : base.OnShutdownAsync(cancellationToken);
        }

        private static Func<TimeSpan, CancellationToken, Task> YieldUntilDone(TaskCompletionSource done) =>
            async (_, ct) =>
            {
                await Task.Yield();
                if (done.Task.IsCompleted)
                    await Task.Delay(Timeout.Infinite, ct);
                ct.ThrowIfCancellationRequested();
            };

        [Fact]
        public async Task StartupDelayAndRepeatedPolling_UsesConfiguredIntervals()
        {
            var logger = new RecordingLogger();
            var completedThreeAttempts = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var watchdog = new TestWatchdog(
                logger,
                attempt: (n, _) =>
                {
                    if (n == 3)
                        completedThreeAttempts.TrySetResult();
                    return Task.FromResult(false);
                },
                startupDelay: TimeSpan.FromMilliseconds(2500),
                pollInterval: TimeSpan.FromSeconds(15),
                delayOverride: YieldUntilDone(completedThreeAttempts));

            await watchdog.StartAsync(CancellationToken.None);
            await completedThreeAttempts.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await watchdog.StopAsync(CancellationToken.None);

            Assert.Equal(3, watchdog.AttemptCount);
            Assert.True(watchdog.RecordedDelays.Count >= 3);
            Assert.Equal(TimeSpan.FromMilliseconds(2500), watchdog.RecordedDelays[0]);
            Assert.Equal(TimeSpan.FromSeconds(15), watchdog.RecordedDelays[1]);
            Assert.Equal(TimeSpan.FromSeconds(15), watchdog.RecordedDelays[2]);
        }

        [Fact]
        public async Task EscalationDisabled_LogsAllFailuresAtDebug()
        {
            var logger = new RecordingLogger();
            var done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var watchdog = new TestWatchdog(
                logger,
                attempt: (n, _) =>
                {
                    if (n == 3)
                        done.TrySetResult();
                    if (n <= 3)
                        throw new InvalidOperationException("obs closed");
                    return Task.FromResult(false);
                },
                serviceName: "OBS",
                escalateRepeatedFailures: false,
                delayOverride: YieldUntilDone(done));

            await watchdog.StartAsync(CancellationToken.None);
            await done.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await watchdog.StopAsync(CancellationToken.None);

            var debugs = logger.Entries.Where(e => e.Level == LogLevel.Debug).ToList();
            var warnings = logger.Entries.Where(e => e.Level == LogLevel.Warning).ToList();
            Assert.Equal(3, debugs.Count);
            Assert.Empty(warnings);
            Assert.All(debugs, e => Assert.Equal("OBS auto-connect: obs closed", e.Message));
        }

        [Fact]
        public async Task EscalationWithoutDeduplication_WarnsEveryTimeAfterFirst_AndResetsOnConnect()
        {
            var logger = new RecordingLogger();
            var done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var watchdog = new TestWatchdog(
                logger,
                attempt: (n, _) => n switch
                {
                    1 or 2 or 3 => throw new InvalidOperationException("network down"),
                    4 => Task.FromResult(true),
                    5 => SignalAndThrow(done, new InvalidOperationException("network down")),
                    _ => Task.FromResult(false)
                },
                serviceName: "Tuya",
                escalateRepeatedFailures: true,
                deduplicateFailureWarnings: false,
                reportRetryCountOnConnect: false,
                delayOverride: YieldUntilDone(done));

            await watchdog.StartAsync(CancellationToken.None);
            await done.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await watchdog.StopAsync(CancellationToken.None);

            Assert.Collection(
                logger.Entries,
                e =>
                {
                    Assert.Equal(LogLevel.Debug, e.Level);
                    Assert.Equal("Tuya auto-connect: network down", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Warning, e.Level);
                    Assert.Equal("Tuya auto-connect: 2 tentativas seguidas falharam (network down)", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Warning, e.Level);
                    Assert.Equal("Tuya auto-connect: 3 tentativas seguidas falharam (network down)", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Information, e.Level);
                    Assert.Equal("Tuya auto-connect: conectado.", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Debug, e.Level);
                    Assert.Equal("Tuya auto-connect: network down", e.Message);
                });
        }

        [Fact]
        public async Task EscalationWithDeduplicationAndRetryCount_DeduplicatesWarnings_AndReportsRetriesOnConnect()
        {
            var logger = new RecordingLogger();
            var done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var watchdog = new TestWatchdog(
                logger,
                attempt: (n, _) => n switch
                {
                    1 or 2 or 3 => throw new InvalidOperationException("rpc stuck"),
                    4 => throw new InvalidOperationException("token revoked"),
                    5 => Task.FromResult(true),
                    6 => throw new InvalidOperationException("token revoked"),
                    7 => SignalAndThrow(done, new InvalidOperationException("token revoked")),
                    _ => Task.FromResult(false)
                },
                serviceName: "Discord",
                escalateRepeatedFailures: true,
                deduplicateFailureWarnings: true,
                reportRetryCountOnConnect: true,
                delayOverride: YieldUntilDone(done));

            await watchdog.StartAsync(CancellationToken.None);
            await done.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await watchdog.StopAsync(CancellationToken.None);

            Assert.Collection(
                logger.Entries,
                e =>
                {
                    Assert.Equal(LogLevel.Debug, e.Level);
                    Assert.Equal("Discord auto-connect: rpc stuck", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Warning, e.Level);
                    Assert.Equal("Discord auto-connect: 2 tentativas seguidas falharam (rpc stuck)", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Debug, e.Level);
                    Assert.Equal("Discord auto-connect: rpc stuck", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Warning, e.Level);
                    Assert.Equal("Discord auto-connect: 4 tentativas seguidas falharam (token revoked)", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Information, e.Level);
                    Assert.Equal("Discord auto-connect: conectado depois de 4 tentativas.", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Debug, e.Level);
                    Assert.Equal("Discord auto-connect: token revoked", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Warning, e.Level);
                    Assert.Equal("Discord auto-connect: 2 tentativas seguidas falharam (token revoked)", e.Message);
                });
        }

        [Fact]
        public async Task ExpectedTransientError_LogsAtDebug_WithoutIncrementingFailureCounter()
        {
            var logger = new RecordingLogger();
            var done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var watchdog = new TestWatchdog(
                logger,
                attempt: (n, _) => n switch
                {
                    1 => throw new InvalidOperationException("rpc error"),
                    2 or 3 => throw new IOException("pipe not found"),
                    4 => SignalAndThrow(done, new InvalidOperationException("rpc error")),
                    _ => Task.FromResult(false)
                },
                serviceName: "Discord",
                escalateRepeatedFailures: true,
                deduplicateFailureWarnings: true,
                transientPredicate: ex => ex is IOException,
                delayOverride: YieldUntilDone(done));

            await watchdog.StartAsync(CancellationToken.None);
            await done.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await watchdog.StopAsync(CancellationToken.None);

            Assert.Collection(
                logger.Entries,
                e => Assert.Equal(LogLevel.Debug, e.Level),
                e =>
                {
                    Assert.Equal(LogLevel.Debug, e.Level);
                    Assert.Equal("Discord auto-connect: pipe not found", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Debug, e.Level);
                    Assert.Equal("Discord auto-connect: pipe not found", e.Message);
                },
                e =>
                {
                    Assert.Equal(LogLevel.Warning, e.Level);
                    Assert.Equal("Discord auto-connect: 2 tentativas seguidas falharam (rpc error)", e.Message);
                });
        }

        [Fact]
        public async Task StopAsync_CancelsStartupDelayAndRunsShutdownHookAfterLoopExits()
        {
            var logger = new RecordingLogger();
            var events = new ConcurrentQueue<string>();
            var delayStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            using var watchdog = new TestWatchdog(
                logger,
                attempt: (_, _) => Task.FromResult(false),
                startupDelay: TimeSpan.FromSeconds(30),
                pollInterval: TimeSpan.FromSeconds(10),
                delayOverride: async (delay, ct) =>
                {
                    delayStarted.TrySetResult();
                    try
                    {
                        await Task.Delay(delay, ct);
                    }
                    catch (OperationCanceledException)
                    {
                        events.Enqueue("loop-canceled");
                        throw;
                    }
                },
                onShutdown: _ =>
                {
                    events.Enqueue("shutdown-hook");
                    return Task.CompletedTask;
                });

            await watchdog.StartAsync(CancellationToken.None);
            await delayStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await watchdog.StopAsync(CancellationToken.None);

            Assert.Equal(0, watchdog.AttemptCount);
            Assert.Empty(logger.Entries);
            Assert.Equal(new[] { "loop-canceled", "shutdown-hook" }, events.ToArray());
        }

        [Fact]
        public async Task CancellationDuringAttempt_ExitsCleanlyWithoutFailureLogs()
        {
            var logger = new RecordingLogger();
            var attemptStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var shutdownCalled = false;

            using var watchdog = new TestWatchdog(
                logger,
                attempt: async (_, ct) =>
                {
                    attemptStarted.TrySetResult();
                    await Task.Delay(TimeSpan.FromSeconds(30), ct);
                    return true;
                },
                startupDelay: TimeSpan.Zero,
                escalateRepeatedFailures: true,
                onShutdown: _ =>
                {
                    shutdownCalled = true;
                    return Task.CompletedTask;
                });

            await watchdog.StartAsync(CancellationToken.None);
            await attemptStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await watchdog.StopAsync(CancellationToken.None);

            Assert.True(shutdownCalled);
            Assert.Empty(logger.Entries);
        }

        [Fact]
        public async Task ConcreteAutoConnectServices_PreserveInheritanceTimingsAndShutdown()
        {
            var hub = new Mock<IHubContext<DeckHub>>().Object;
            var httpFactory = new Mock<IHttpClientFactory>();
            httpFactory.Setup(f => f.CreateClient(It.IsAny<string>())).Returns(() => new HttpClient());
            var tempTuyaConfig = Path.Combine(Path.GetTempPath(), $"tuya-watchdog-test-{Guid.NewGuid():N}.json");

            var discordService = new DiscordRpcService(NullLogger<DiscordRpcService>.Instance, hub);
            var obsService = new ObsService(NullLogger<ObsService>.Instance, hub);
            await using var tuyaService = new TuyaService(
                NullLogger<TuyaService>.Instance,
                hub,
                httpFactory.Object,
                configPathOverride: tempTuyaConfig);

            using var discord = new DiscordAutoConnect(discordService, NullLogger<DiscordAutoConnect>.Instance);
            using var obs = new ObsAutoConnect(obsService, NullLogger<ObsAutoConnect>.Instance);
            using var tuya = new TuyaAutoConnect(tuyaService, NullLogger<TuyaAutoConnect>.Instance);

            Assert.IsAssignableFrom<AutoConnectWatchdogService>(discord);
            Assert.IsAssignableFrom<AutoConnectWatchdogService>(obs);
            Assert.IsAssignableFrom<AutoConnectWatchdogService>(tuya);

            Assert.Equal("Discord", GetProtectedProperty<string>(discord, "ServiceName"));
            Assert.Equal(TimeSpan.FromMilliseconds(2000), GetProtectedProperty<TimeSpan>(discord, "StartupDelay"));
            Assert.Equal(TimeSpan.FromSeconds(10), GetProtectedProperty<TimeSpan>(discord, "PollInterval"));
            Assert.True(GetProtectedProperty<bool>(discord, "EscalateRepeatedFailures"));
            Assert.True(GetProtectedProperty<bool>(discord, "DeduplicateFailureWarnings"));
            Assert.True(GetProtectedProperty<bool>(discord, "ReportRetryCountOnConnect"));
            Assert.True(InvokeIsExpectedTransientError(discord, new IOException("pipe")));
            Assert.False(InvokeIsExpectedTransientError(discord, new InvalidOperationException("other")));

            Assert.Equal("OBS", GetProtectedProperty<string>(obs, "ServiceName"));
            Assert.Equal(TimeSpan.FromMilliseconds(2000), GetProtectedProperty<TimeSpan>(obs, "StartupDelay"));
            Assert.Equal(TimeSpan.FromSeconds(10), GetProtectedProperty<TimeSpan>(obs, "PollInterval"));
            Assert.False(GetProtectedProperty<bool>(obs, "EscalateRepeatedFailures"));
            Assert.False(GetProtectedProperty<bool>(obs, "DeduplicateFailureWarnings"));

            Assert.Equal("Tuya", GetProtectedProperty<string>(tuya, "ServiceName"));
            Assert.Equal(TimeSpan.FromMilliseconds(3000), GetProtectedProperty<TimeSpan>(tuya, "StartupDelay"));
            Assert.Equal(TimeSpan.FromMinutes(15), GetProtectedProperty<TimeSpan>(tuya, "PollInterval"));
            Assert.True(GetProtectedProperty<bool>(tuya, "EscalateRepeatedFailures"));
            Assert.False(GetProtectedProperty<bool>(tuya, "DeduplicateFailureWarnings"));
            Assert.False(GetProtectedProperty<bool>(tuya, "ReportRetryCountOnConnect"));

            await discord.StartAsync(CancellationToken.None);
            await obs.StartAsync(CancellationToken.None);
            await tuya.StartAsync(CancellationToken.None);

            await discord.StopAsync(CancellationToken.None);
            await obs.StopAsync(CancellationToken.None);
            await tuya.StopAsync(CancellationToken.None);
        }

        private static Task<bool> SignalAndThrow(TaskCompletionSource done, Exception exception)
        {
            done.TrySetResult();
            return Task.FromException<bool>(exception);
        }

        private static T GetProtectedProperty<T>(object instance, string name)
        {
            var prop = instance.GetType().GetProperty(name, BindingFlags.Instance | BindingFlags.NonPublic);
            Assert.NotNull(prop);
            return (T)prop!.GetValue(instance)!;
        }

        private static bool InvokeIsExpectedTransientError(object instance, Exception ex)
        {
            var method = instance.GetType().GetMethod("IsExpectedTransientError", BindingFlags.Instance | BindingFlags.NonPublic);
            Assert.NotNull(method);
            return (bool)method!.Invoke(instance, new object[] { ex })!;
        }
    }
}
