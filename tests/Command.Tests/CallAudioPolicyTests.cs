using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public sealed class CallAudioPolicyTests
    {
        private sealed class FakeMediaAdapter : ICallAudioMediaAdapter
        {
            private readonly object _sync = new();
            public Dictionary<string, bool> Sessions { get; } = new(StringComparer.Ordinal);
            public List<string> PausedCalls { get; } = new();
            public List<string> ResumedCalls { get; } = new();
            public Func<Task>? OnBeforePauseAsync { get; set; }
            public Func<IReadOnlyCollection<string>, Task>? OnBeforeResumeAsync { get; set; }
            public int PauseInvocationCount => Volatile.Read(ref _pauseInvocationCount);
            private int _pauseInvocationCount;

            public async Task<IReadOnlyList<string>> PauseAllPlayingSessionsAsync()
            {
                Interlocked.Increment(ref _pauseInvocationCount);
                if (OnBeforePauseAsync is not null)
                {
                    await OnBeforePauseAsync().ConfigureAwait(false);
                }

                lock (_sync)
                {
                    var paused = new List<string>();
                    foreach (var key in Sessions.Keys.ToList())
                    {
                        if (Sessions[key])
                        {
                            Sessions[key] = false;
                            paused.Add(key);
                            PausedCalls.Add(key);
                        }
                    }
                    return paused;
                }
            }

            public async Task<IReadOnlyList<string>> ResumeSessionsAsync(IReadOnlyCollection<string> sessionIds)
            {
                if (OnBeforeResumeAsync is not null)
                {
                    await OnBeforeResumeAsync(sessionIds).ConfigureAwait(false);
                }

                lock (_sync)
                {
                    var resumed = new List<string>();
                    foreach (var id in sessionIds)
                    {
                        if (!Sessions.TryGetValue(id, out var isPlaying)) continue; // Closed
                        if (isPlaying) continue; // Already manually resumed
                        Sessions[id] = true;
                        resumed.Add(id);
                        ResumedCalls.Add(id);
                    }
                    return resumed;
                }
            }
        }

        private sealed class FakeOutputAdapter : ICallAudioOutputAdapter
        {
            private readonly object _sync = new();
            public Dictionary<string, bool> Outputs { get; } = new(StringComparer.Ordinal);
            public List<(string Id, bool Mute)> MuteCalls { get; } = new();

            public IReadOnlyList<CallAudioOutputInfo> GetActiveOutputs()
            {
                lock (_sync)
                {
                    return Outputs.Select(kv => new CallAudioOutputInfo(kv.Key, kv.Value)).ToList();
                }
            }

            public DeviceAudioState? SetOutputMute(string deviceId, bool mute)
            {
                lock (_sync)
                {
                    if (!Outputs.ContainsKey(deviceId)) return null;
                    Outputs[deviceId] = mute;
                    MuteCalls.Add((deviceId, mute));
                    return new DeviceAudioState
                    {
                        Id = deviceId,
                        Title = deviceId,
                        Volume = 75,
                        Mute = mute,
                    };
                }
            }
        }

        private sealed class FakeBroadcaster : ICallAudioBroadcaster
        {
            private readonly object _sync = new();
            public List<CallAudioPolicyStateDto> States { get; } = new();
            public List<(IReadOnlyList<string> SessionIds, bool Playing)> MediaEvents { get; } = new();
            public List<(string DeviceId, bool Mute)> OutputEvents { get; } = new();
            public Func<IReadOnlyList<string>, bool, Task>? OnBeforeMediaBroadcastAsync { get; set; }

            public Task BroadcastCallAudioStateAsync(CallAudioPolicyStateDto state)
            {
                lock (_sync)
                {
                    States.Add(state);
                }
                return Task.CompletedTask;
            }

            public async Task BroadcastMediaChangedAsync(IReadOnlyList<string> sessionIds, bool playing)
            {
                if (OnBeforeMediaBroadcastAsync is not null)
                {
                    await OnBeforeMediaBroadcastAsync(sessionIds, playing).ConfigureAwait(false);
                }

                lock (_sync)
                {
                    MediaEvents.Add((sessionIds, playing));
                }
            }

            public Task BroadcastOutputChangedAsync(string deviceId, DeviceAudioState state)
            {
                lock (_sync)
                {
                    OutputEvents.Add((deviceId, state.Mute));
                }
                return Task.CompletedTask;
            }
        }

        [Fact]
        public async Task RingingTrigger_PausesOnlyPlayingMedia_AndResumesOnlyPausedOnIdle()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            media.Sessions["YouTube"] = false; // Already paused
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["out-1"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var start = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = false,
                AutoResume = true,
            }, "phone-1");

            Assert.True(start.Accepted);
            Assert.Equal("paused", start.Action);
            Assert.True(start.State.Active);
            Assert.Equal(new[] { "Spotify" }, start.State.PausedMediaSessionIds);
            Assert.False(media.Sessions["Spotify"]);
            Assert.False(media.Sessions["YouTube"]);
            Assert.Empty(outputs.MuteCalls);

            var end = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1");

            Assert.True(end.Accepted);
            Assert.Equal("resumed", end.Action);
            Assert.False(end.State.Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.False(media.Sessions["YouTube"]); // Still paused!
            Assert.Equal(new[] { "Spotify" }, media.ResumedCalls);
        }

        [Fact]
        public async Task AnsweredTrigger_IgnoresRinging_AndTriggersOnOffhook()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var ringing = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "answered",
                PauseMedia = true,
            }, "phone-1");

            Assert.True(ringing.Accepted);
            Assert.Equal("ignored", ringing.Action);
            Assert.False(ringing.State.Active);
            Assert.True(media.Sessions["Spotify"]);

            var offhook = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                Trigger = "answered",
                PauseMedia = true,
            }, "phone-1");

            Assert.True(offhook.Accepted);
            Assert.Equal("paused", offhook.Action);
            Assert.True(offhook.State.Active);
            Assert.False(media.Sessions["Spotify"]);
        }

        [Fact]
        public async Task MuteSystemAudio_MutesOnlyUnmutedOutputs_AndBroadcastsVolumeChange()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var media = new FakeMediaAdapter();
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            outputs.Outputs["hdmi"] = true; // Already muted before call
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var start = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = false,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-1");

            Assert.Equal("paused", start.Action);
            Assert.Equal(new[] { "speakers" }, start.State.MutedOutputDeviceIds);
            Assert.True(outputs.Outputs["speakers"]);
            Assert.True(outputs.Outputs["hdmi"]);
            Assert.Single(broadcaster.OutputEvents);
            Assert.Equal(("speakers", true), broadcaster.OutputEvents[0]);

            var end = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1");

            Assert.Equal("resumed", end.Action);
            Assert.False(outputs.Outputs["speakers"]);
            Assert.True(outputs.Outputs["hdmi"]); // Remains muted!
            Assert.Equal(2, broadcaster.OutputEvents.Count);
            Assert.Equal(("speakers", false), broadcaster.OutputEvents[1]);
        }

        [Fact]
        public async Task OverlappingCalls_PreserveOriginalSnapshotIdempotently()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var first = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = true,
            }, "phone-1");
            Assert.Equal("paused", first.Action);

            // Second event (offhook / call waiting) must not overwrite snapshot with empty lists.
            now = now.AddSeconds(5);
            var second = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = true,
            }, "phone-1");

            Assert.Equal("already_active", second.Action);
            Assert.Equal("offhook", second.State.CallState);
            Assert.Equal(new[] { "Spotify" }, second.State.PausedMediaSessionIds);
            Assert.Equal(new[] { "speakers" }, second.State.MutedOutputDeviceIds);
            Assert.Single(media.PausedCalls);
            Assert.Single(outputs.MuteCalls);
        }

        [Fact]
        public async Task ResumeNow_RestoresImmediately_AndPreventsDuplicateResumeOnIdle()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                PauseMedia = true,
                MuteSystemAudio = true,
            }, "phone-1");

            var resumed = await service.ResumeNowAsync();
            Assert.Equal("resumed", resumed.Action);
            Assert.False(resumed.State.Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.False(outputs.Outputs["speakers"]);
            Assert.Single(media.ResumedCalls);

            // User pauses Spotify again during the rest of the call.
            media.Sessions["Spotify"] = false;

            // Call ends -> must NOT resume again because snapshot was cleared.
            var idle = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1");

            Assert.Equal("ignored", idle.Action);
            Assert.False(media.Sessions["Spotify"]);
            Assert.Single(media.ResumedCalls);
        }

        [Fact]
        public async Task SafetyTimeout_ClearsStaleSnapshot_AndUnmutesOutputs()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media,
                outputs,
                broadcaster,
                NullLogger<CallAudioPolicyService>.Instance,
                () => now,
                safetyTimeout: TimeSpan.FromMinutes(10));

            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = true,
                MuteSystemAudio = true,
            }, "phone-1");

            Assert.True(service.GetState().Active);
            Assert.True(outputs.Outputs["speakers"]);

            now = now.AddMinutes(11);
            var expired = await service.ExpireStaleCallsAsync();

            Assert.Equal(1, expired);
            Assert.False(service.GetState().Active);
            Assert.False(outputs.Outputs["speakers"]);
        }

        [Fact]
        public async Task Controller_RejectsInvalidState_AndHasNoAllowAnonymous()
        {
            var media = new FakeMediaAdapter();
            var outputs = new FakeOutputAdapter();
            var broadcaster = new FakeBroadcaster();
            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance);

            var controller = new CallStateController(service)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        User = new ClaimsPrincipal(new ClaimsIdentity(new[]
                        {
                            new Claim("device_id", "paired-android-1"),
                        })),
                    },
                },
            };

            Assert.Empty(typeof(CallStateController).GetCustomAttributes(typeof(AllowAnonymousAttribute), inherit: true));

            var bad = await controller.PostCallState(new CallStateEventRequest { State = "bogus" });
            Assert.IsType<BadRequestObjectResult>(bad.Result);
        }

        [Fact]
        public async Task IdleFastPath_ReturnsUnderOneMillisecond_WhenNoCallIsActive()
        {
            var media = new FakeMediaAdapter();
            var outputs = new FakeOutputAdapter();
            var broadcaster = new FakeBroadcaster();
            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance);

            // Warm up JIT.
            await service.NotifyManualOutputChangeAsync("speakers", mute: false);
            await service.NotifyManualMediaCommandAsync("Spotify", "play");
            Assert.Equal(0, await service.ExpireStaleCallsAsync());

            var sw = Stopwatch.StartNew();
            await service.NotifyManualOutputChangeAsync("speakers", mute: false);
            await service.NotifyManualMediaCommandAsync("Spotify", "play");
            var expired = await service.ExpireStaleCallsAsync();
            sw.Stop();

            Assert.Equal(0, expired);
            Assert.True(sw.Elapsed.TotalMilliseconds < 1.0, $"Expected idle fast path < 1ms, got {sw.Elapsed.TotalMilliseconds:F3}ms");
        }

        [Fact]
        public async Task ConcurrentManualNotifications_CompleteUnder50Ms_WhilePauseIsBlocked_AndExcludeOverrides()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var pauseStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePause = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            media.Sessions["YouTube"] = true;
            media.OnBeforePauseAsync = async () =>
            {
                pauseStarted.TrySetResult();
                await releasePause.Task;
            };

            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            outputs.Outputs["headphones"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var callTask = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-1");

            await pauseStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            var sw = Stopwatch.StartNew();
            await Task.WhenAll(
                service.NotifyManualOutputChangeAsync("speakers", mute: false),
                service.NotifyManualMediaCommandAsync("Spotify", "play"));
            sw.Stop();

            Assert.False(callTask.IsCompleted);
            Assert.True(sw.Elapsed.TotalMilliseconds < 50.0, $"Expected concurrent manual notifications < 50ms, got {sw.Elapsed.TotalMilliseconds:F3}ms");

            releasePause.TrySetResult();
            var startResult = await callTask.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.True(startResult.Accepted);
            Assert.Equal("paused", startResult.Action);
            Assert.Equal(new[] { "YouTube" }, startResult.State.PausedMediaSessionIds);
            Assert.Equal(new[] { "headphones" }, startResult.State.MutedOutputDeviceIds);
            Assert.False(outputs.Outputs["speakers"]);
            Assert.True(outputs.Outputs["headphones"]);
        }

        [Fact]
        public async Task DuplicateCallState_WhilePauseIsBlocked_ReturnsAlreadyActive_WithoutRepeatingIo()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var pauseStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePause = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            media.OnBeforePauseAsync = async () =>
            {
                pauseStarted.TrySetResult();
                await releasePause.Task;
            };

            var outputs = new FakeOutputAdapter();
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var ringingTask = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = false,
            }, "phone-1");

            await pauseStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            var duplicate = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = false,
            }, "phone-1").WaitAsync(TimeSpan.FromSeconds(5));

            Assert.True(duplicate.Accepted);
            Assert.Equal("already_active", duplicate.Action);
            Assert.Equal("offhook", duplicate.State.CallState);
            Assert.Equal(1, media.PauseInvocationCount);
            Assert.False(ringingTask.IsCompleted);

            releasePause.TrySetResult();
            var first = await ringingTask.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.Equal("paused", first.Action);
            Assert.Equal("offhook", first.State.CallState);
            Assert.Equal(new[] { "Spotify" }, first.State.PausedMediaSessionIds);
            Assert.Equal(1, media.PauseInvocationCount);
        }

        [Fact]
        public async Task Idle_WhilePauseIsBlocked_LeavesStateInactive_AndRestoresPausedSessions()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var pauseStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePause = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            media.OnBeforePauseAsync = async () =>
            {
                pauseStarted.TrySetResult();
                await releasePause.Task;
            };

            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var startTask = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-1");

            await pauseStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            var idleResult = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1").WaitAsync(TimeSpan.FromSeconds(5));

            Assert.True(idleResult.Accepted);
            Assert.False(idleResult.State.Active);
            Assert.False(service.GetState().Active);

            releasePause.TrySetResult();
            await startTask.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.False(service.GetState().Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.Equal(new[] { "Spotify" }, media.ResumedCalls);
            Assert.False(outputs.Outputs["speakers"]);
            Assert.Empty(outputs.MuteCalls);
        }

        [Fact]
        public async Task ResumeNow_WhilePauseIsBlocked_LeavesStateInactive_AndRestoresPausedSessions()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var pauseStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePause = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            media.OnBeforePauseAsync = async () =>
            {
                pauseStarted.TrySetResult();
                await releasePause.Task;
            };

            var outputs = new FakeOutputAdapter();
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var startTask = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = false,
                AutoResume = true,
            }, "phone-1");

            await pauseStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            var resumeResult = await service.ResumeNowAsync().WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(resumeResult.Accepted);
            Assert.Equal("resumed", resumeResult.Action);
            Assert.False(resumeResult.State.Active);

            releasePause.TrySetResult();
            await startTask.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.False(service.GetState().Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.Equal(new[] { "Spotify" }, media.ResumedCalls);
        }

        [Fact]
        public async Task Dismiss_WhilePauseIsBlocked_LeavesStateInactive_AndDoesNotResumePausedSessions()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var pauseStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePause = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            media.OnBeforePauseAsync = async () =>
            {
                pauseStarted.TrySetResult();
                await releasePause.Task;
            };

            var outputs = new FakeOutputAdapter();
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var startTask = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = false,
                AutoResume = true,
            }, "phone-1");

            await pauseStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            var dismissResult = await service.DismissAsync().WaitAsync(TimeSpan.FromSeconds(5));
            Assert.True(dismissResult.Accepted);
            Assert.Equal("dismissed", dismissResult.Action);
            Assert.False(dismissResult.State.Active);

            releasePause.TrySetResult();
            await startTask.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.False(service.GetState().Active);
            Assert.False(media.Sessions["Spotify"]);
            Assert.Empty(media.ResumedCalls);
        }

        [Fact]
        public async Task MultiDeviceSharedOwnership_PreservesHeldAudio_UntilLastCallEnds()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-1");

            // Simulate another media session playing and speakers unmuted momentarily? No:
            // phone-2 joins and captures a second session while phone-1 holds Spotify + speakers.
            media.Sessions["YouTube"] = true;
            now = now.AddSeconds(5);
            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-2");

            // Ending phone-2 transfers YouTube to phone-1 (which still has PauseMedia=true),
            // keeping YouTube and Spotify paused and speakers muted while phone-1 is active.
            var endPhone2 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-2");

            Assert.True(endPhone2.State.Active);
            Assert.False(media.Sessions["YouTube"]);
            Assert.False(media.Sessions["Spotify"]);
            Assert.True(outputs.Outputs["speakers"]);

            // Ending phone-1 now restores Spotify, YouTube, and speakers.
            var endPhone1 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1");

            Assert.False(endPhone1.State.Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.True(media.Sessions["YouTube"]);
            Assert.False(outputs.Outputs["speakers"]);
        }

        [Fact]
        public async Task DelayedEarlierStateBroadcast_DoesNotOverwriteNewerState()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var mediaBroadcastStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseMediaBroadcast = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            var broadcaster = new FakeBroadcaster();
            broadcaster.OnBeforeMediaBroadcastAsync = async (_, playing) =>
            {
                if (!playing)
                {
                    mediaBroadcastStarted.TrySetResult();
                    await releaseMediaBroadcast.Task;
                }
            };

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            var startTask = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = false,
                AutoResume = true,
            }, "phone-1");

            await mediaBroadcastStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            // While the initial call's media broadcast is delayed, idle arrives and broadcasts Inactive with a newer version.
            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1").WaitAsync(TimeSpan.FromSeconds(5));

            Assert.Single(broadcaster.States);
            Assert.False(broadcaster.States[0].Active);

            // Releasing the delayed broadcast must NOT emit the stale Active state over the newer Inactive state.
            releaseMediaBroadcast.TrySetResult();
            await startTask.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.Single(broadcaster.States);
            Assert.False(broadcaster.States[^1].Active);
        }

        [Fact]
        public async Task SignalRBroadcaster_BroadcastMediaChangedAsync_FansOutConcurrently_ThenSendsStatus()
        {
            var sessions = new[] { "Spotify", "Chrome", "VLC" };
            var allEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var enteredCount = 0;
            var statusSentWhileMediaPending = false;
            var events = new ConcurrentQueue<string>();

            var clientProxy = new FakeClientProxy(async (method, args) =>
            {
                if (method == "ReceiveMediaState")
                {
                    events.Enqueue(method);
                    if (Interlocked.Increment(ref enteredCount) == sessions.Length)
                    {
                        allEntered.TrySetResult();
                    }

                    // If sends were sequential, this would time out because sessions 2 and 3 would never start.
                    await allEntered.Task.WaitAsync(TimeSpan.FromSeconds(5));

                    // Simulate one best-effort failure to ensure remaining sends and ReceiveMediaStatus still succeed.
                    if (args.Length > 0 && args[0]?.ToString()?.Contains("Chrome", StringComparison.Ordinal) == true)
                    {
                        throw new InvalidOperationException("Simulated SignalR send failure");
                    }
                }
                else if (method == "ReceiveMediaStatus")
                {
                    if (!allEntered.Task.IsCompleted)
                    {
                        statusSentWhileMediaPending = true;
                    }
                    events.Enqueue(method);
                }
            });

            var hubContext = new FakeDeckHubContext(clientProxy);
            var broadcaster = new SignalRCallAudioBroadcaster(
                hubContext,
                NullLogger<SignalRCallAudioBroadcaster>.Instance);

            await broadcaster.BroadcastMediaChangedAsync(sessions, playing: false)
                .WaitAsync(TimeSpan.FromSeconds(5));

            var orderedEvents = events.ToArray();
            Assert.Equal(4, orderedEvents.Length);
            Assert.Equal(3, orderedEvents.Count(e => e == "ReceiveMediaState"));
            Assert.Equal("ReceiveMediaStatus", orderedEvents[^1]);
            Assert.False(statusSentWhileMediaPending);
        }

        [Fact]
        public async Task Benchmark_100ConcurrentManualOutputChanges_During500MsWinRtCall_EliminatesStall()
        {
            const int concurrentCalls = 100;
            const int simulatedWinRtDelayMs = 500;

            // Baseline measurement: models the pre-fix SemaphoreSlim held across the 500ms WinRT call.
            using var baselineGate = new SemaphoreSlim(1, 1);
            var baselineWinRtStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var baselineWinRtTask = Task.Run(async () =>
            {
                await baselineGate.WaitAsync();
                try
                {
                    baselineWinRtStarted.TrySetResult();
                    await Task.Delay(simulatedWinRtDelayMs);
                }
                finally
                {
                    baselineGate.Release();
                }
            });

            await baselineWinRtStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
            var baselineLatencies = new double[concurrentCalls];
            var baselineCallers = Enumerable.Range(0, concurrentCalls).Select(i => Task.Run(async () =>
            {
                var sw = Stopwatch.StartNew();
                await baselineGate.WaitAsync();
                baselineGate.Release();
                sw.Stop();
                baselineLatencies[i] = sw.Elapsed.TotalMilliseconds;
            })).ToArray();

            await Task.WhenAll(baselineCallers).WaitAsync(TimeSpan.FromSeconds(10));
            await baselineWinRtTask.WaitAsync(TimeSpan.FromSeconds(10));
            var baselineP95 = Percentile(baselineLatencies, 0.95);

            // Post-fix measurement: real CallAudioPolicyService while a 500ms simulated WinRT call runs.
            var winRtStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            media.OnBeforePauseAsync = async () =>
            {
                winRtStarted.TrySetResult();
                await Task.Delay(simulatedWinRtDelayMs);
            };
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance);

            // Warm up JIT before measuring latencies.
            await service.NotifyManualOutputChangeAsync("speakers", mute: false);

            var callTask = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = false,
            }, "phone-1");

            await winRtStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            var postFixLatencies = new double[concurrentCalls];
            var postFixCallers = Enumerable.Range(0, concurrentCalls).Select(i => Task.Run(async () =>
            {
                var sw = Stopwatch.StartNew();
                await service.NotifyManualOutputChangeAsync("speakers", mute: false);
                sw.Stop();
                postFixLatencies[i] = sw.Elapsed.TotalMilliseconds;
            })).ToArray();

            await Task.WhenAll(postFixCallers).WaitAsync(TimeSpan.FromSeconds(5));
            await callTask.WaitAsync(TimeSpan.FromSeconds(10));

            var postFixP95 = Percentile(postFixLatencies, 0.95);

            Assert.True(baselineP95 >= 450.0, $"Expected baseline stall >= 450ms (500ms simulated WinRT call), got {baselineP95:F2}ms");
            Assert.True(postFixP95 < 5.0, $"Expected post-fix p95 latency < 5ms, got {postFixP95:F2}ms (baseline p95 was {baselineP95:F2}ms)");
        }

        [Fact]
        public async Task EndingCall_ConcurrentWithNewCall_NeverUnmutesOrResumesDuringNewCall()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var resumeStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseResume = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            // Call 1 starts and pauses Spotify + mutes speakers.
            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-1");

            Assert.False(media.Sessions["Spotify"]);
            Assert.True(outputs.Outputs["speakers"]);

            // Block Call 1's ResumeSessionsAsync so Call 2 arrives while Call 1's restore I/O is in flight.
            media.OnBeforeResumeAsync = async _ =>
            {
                resumeStarted.TrySetResult();
                await releaseResume.Task;
            };

            var idleCall1Task = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1");

            await resumeStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));

            // Call 2 starts while Call 1 is mid-restore.
            var startCall2Task = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-2");

            // Release Call 1's restore; serialized _audioIoGate ensures Call 2 re-pauses & re-mutes after Call 1 finishes.
            media.OnBeforeResumeAsync = null;
            releaseResume.TrySetResult();

            await Task.WhenAll(idleCall1Task, startCall2Task).WaitAsync(TimeSpan.FromSeconds(5));

            // During active Call 2, audio MUST be paused and muted (sound never left playing during Call 2).
            var stateDuringCall2 = service.GetState();
            Assert.True(stateDuringCall2.Active);
            Assert.False(media.Sessions["Spotify"]);
            Assert.True(outputs.Outputs["speakers"]);
            Assert.Contains("Spotify", stateDuringCall2.PausedMediaSessionIds);
            Assert.Contains("speakers", stateDuringCall2.MutedOutputDeviceIds);

            // Ending Call 2 restores Spotify and speakers cleanly.
            var idleCall2 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-2");

            Assert.False(idleCall2.State.Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.False(outputs.Outputs["speakers"]);
        }

        [Fact]
        public async Task MultiDeviceOverlappingCalls_FirstCallEndingFirst_TransfersOwnershipToSecondCall()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            // phone-1 pauses Spotify and mutes speakers.
            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-1");

            // phone-2 joins while Spotify is already paused and speakers are already muted.
            now = now.AddSeconds(5);
            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-2");

            // phone-1 ends FIRST while phone-2 is STILL in a call!
            // Ownership of Spotify and speakers must transfer to phone-2 so audio does NOT return during phone-2.
            var endPhone1 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1");

            Assert.True(endPhone1.State.Active);
            Assert.False(media.Sessions["Spotify"]);
            Assert.True(outputs.Outputs["speakers"]);
            Assert.Empty(media.ResumedCalls);
            Assert.Contains("Spotify", endPhone1.State.PausedMediaSessionIds);
            Assert.Contains("speakers", endPhone1.State.MutedOutputDeviceIds);

            // Now phone-2 ends -> Spotify and speakers restore cleanly.
            var endPhone2 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-2");

            Assert.False(endPhone2.State.Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.False(outputs.Outputs["speakers"]);
            Assert.Equal(new[] { "Spotify" }, media.ResumedCalls);
        }

        [Fact]
        public async Task FirstCallEnding_WhileSecondCallIsPending_TransfersOwnershipAndDoesNotRestore()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var pause2Started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePause2 = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            // phone-1 pauses Spotify and mutes speakers.
            await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-1");

            // phone-2 starts and blocks in PauseAllPlayingSessionsAsync (IsPending = true).
            media.OnBeforePauseAsync = async () =>
            {
                pause2Started.TrySetResult();
                await releasePause2.Task;
            };

            var startPhone2Task = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-2");

            await pause2Started.Task.WaitAsync(TimeSpan.FromSeconds(5));

            // phone-1 ends while phone-2 is still pending!
            var endPhone1 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1").WaitAsync(TimeSpan.FromSeconds(5));

            Assert.True(endPhone1.State.Active);
            Assert.False(media.Sessions["Spotify"]);
            Assert.True(outputs.Outputs["speakers"]);
            Assert.Empty(media.ResumedCalls);

            releasePause2.TrySetResult();
            var startPhone2 = await startPhone2Task.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.True(startPhone2.State.Active);
            Assert.False(media.Sessions["Spotify"]);
            Assert.True(outputs.Outputs["speakers"]);
            Assert.Contains("Spotify", startPhone2.State.PausedMediaSessionIds);
            Assert.Contains("speakers", startPhone2.State.MutedOutputDeviceIds);

            // Ending phone-2 restores both.
            var endPhone2 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-2");

            Assert.False(endPhone2.State.Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.False(outputs.Outputs["speakers"]);
        }

        [Fact]
        public async Task CanceledPendingCall_WhenNewCallStartsBeforePauseFinishes_TransfersPausedMediaToNewCall()
        {
            var now = new DateTimeOffset(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);
            var pause1Started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePause1 = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var pauseCount = 0;

            var media = new FakeMediaAdapter();
            media.Sessions["Spotify"] = true;
            media.OnBeforePauseAsync = async () =>
            {
                if (Interlocked.Increment(ref pauseCount) == 1)
                {
                    pause1Started.TrySetResult();
                    await releasePause1.Task;
                }
            };

            var outputs = new FakeOutputAdapter();
            outputs.Outputs["speakers"] = false;
            var broadcaster = new FakeBroadcaster();

            using var service = new CallAudioPolicyService(
                media, outputs, broadcaster, NullLogger<CallAudioPolicyService>.Instance, () => now);

            // Call 1 starts and blocks inside PauseAllPlayingSessionsAsync.
            var call1Task = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "ringing",
                Trigger = "ringing",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-1");

            await pause1Started.Task.WaitAsync(TimeSpan.FromSeconds(5));

            // Call 1 receives idle (canceling Call 1 with Restore mode).
            var idle1 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-1").WaitAsync(TimeSpan.FromSeconds(5));
            Assert.False(idle1.State.Active);

            // Before Call 1's WinRT pause finishes, Call 2 starts!
            var call2Task = service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "offhook",
                PauseMedia = true,
                MuteSystemAudio = true,
                AutoResume = true,
            }, "phone-2");

            // Now release Call 1's pause. Call 1 must transfer Spotify to Call 2 and NEVER resume Spotify during Call 2.
            releasePause1.TrySetResult();

            await Task.WhenAll(call1Task, call2Task).WaitAsync(TimeSpan.FromSeconds(5));

            var stateDuringCall2 = service.GetState();
            Assert.True(stateDuringCall2.Active);
            Assert.False(media.Sessions["Spotify"]);
            Assert.True(outputs.Outputs["speakers"]);
            Assert.Empty(media.ResumedCalls);
            Assert.Contains("Spotify", stateDuringCall2.PausedMediaSessionIds);
            Assert.Contains("speakers", stateDuringCall2.MutedOutputDeviceIds);

            // Ending Call 2 restores both Spotify and speakers.
            var idle2 = await service.HandleCallStateAsync(new CallStateEventRequest
            {
                State = "idle",
                AutoResume = true,
            }, "phone-2");

            Assert.False(idle2.State.Active);
            Assert.True(media.Sessions["Spotify"]);
            Assert.False(outputs.Outputs["speakers"]);
            Assert.Equal(new[] { "Spotify" }, media.ResumedCalls);
        }

        private static double Percentile(double[] samples, double percentile)
        {
            var sorted = samples.OrderBy(x => x).ToArray();
            var index = (int)Math.Ceiling(percentile * sorted.Length) - 1;
            index = Math.Clamp(index, 0, sorted.Length - 1);
            return sorted[index];
        }

        private sealed class FakeClientProxy : IClientProxy
        {
            private readonly Func<string, object?[], Task> _onSend;

            public FakeClientProxy(Func<string, object?[], Task> onSend)
            {
                _onSend = onSend;
            }

            public Task SendCoreAsync(string method, object?[] args, CancellationToken cancellationToken = default) =>
                _onSend(method, args);
        }

        private sealed class FakeHubClients : IHubClients
        {
            private readonly IClientProxy _all;

            public FakeHubClients(IClientProxy all) => _all = all;

            public IClientProxy All => _all;
            public IClientProxy AllExcept(IReadOnlyList<string> excludedConnectionIds) => _all;
            public IClientProxy Client(string connectionId) => _all;
            public IClientProxy Clients(IReadOnlyList<string> connectionIds) => _all;
            public IClientProxy Group(string groupName) => _all;
            public IClientProxy GroupExcept(string groupName, IReadOnlyList<string> excludedConnectionIds) => _all;
            public IClientProxy Groups(IReadOnlyList<string> groupNames) => _all;
            public IClientProxy User(string userId) => _all;
            public IClientProxy Users(IReadOnlyList<string> userIds) => _all;
        }

        private sealed class FakeDeckHubContext : IHubContext<DeckHub>
        {
            public FakeDeckHubContext(IClientProxy all)
            {
                Clients = new FakeHubClients(all);
                Groups = new FakeGroupManager();
            }

            public IHubClients Clients { get; }
            public IGroupManager Groups { get; }

            private sealed class FakeGroupManager : IGroupManager
            {
                public Task AddToGroupAsync(string connectionId, string groupName, CancellationToken cancellationToken = default) =>
                    Task.CompletedTask;

                public Task RemoveFromGroupAsync(string connectionId, string groupName, CancellationToken cancellationToken = default) =>
                    Task.CompletedTask;
            }
        }
    }
}
