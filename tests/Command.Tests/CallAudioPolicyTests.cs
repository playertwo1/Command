using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Claims;
using System.Threading.Tasks;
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
    public sealed class CallAudioPolicyTests
    {
        private sealed class FakeMediaAdapter : ICallAudioMediaAdapter
        {
            public Dictionary<string, bool> Sessions { get; } = new(StringComparer.Ordinal);
            public List<string> PausedCalls { get; } = new();
            public List<string> ResumedCalls { get; } = new();

            public Task<IReadOnlyList<string>> PauseAllPlayingSessionsAsync()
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
                return Task.FromResult<IReadOnlyList<string>>(paused);
            }

            public Task<IReadOnlyList<string>> ResumeSessionsAsync(IReadOnlyCollection<string> sessionIds)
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
                return Task.FromResult<IReadOnlyList<string>>(resumed);
            }
        }

        private sealed class FakeOutputAdapter : ICallAudioOutputAdapter
        {
            public Dictionary<string, bool> Outputs { get; } = new(StringComparer.Ordinal);
            public List<(string Id, bool Mute)> MuteCalls { get; } = new();

            public IReadOnlyList<CallAudioOutputInfo> GetActiveOutputs() =>
                Outputs.Select(kv => new CallAudioOutputInfo(kv.Key, kv.Value)).ToList();

            public DeviceAudioState? SetOutputMute(string deviceId, bool mute)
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

        private sealed class FakeBroadcaster : ICallAudioBroadcaster
        {
            public List<CallAudioPolicyStateDto> States { get; } = new();
            public List<(IReadOnlyList<string> SessionIds, bool Playing)> MediaEvents { get; } = new();
            public List<(string DeviceId, bool Mute)> OutputEvents { get; } = new();

            public Task BroadcastCallAudioStateAsync(CallAudioPolicyStateDto state)
            {
                States.Add(state);
                return Task.CompletedTask;
            }

            public Task BroadcastMediaChangedAsync(IReadOnlyList<string> sessionIds, bool playing)
            {
                MediaEvents.Add((sessionIds, playing));
                return Task.CompletedTask;
            }

            public Task BroadcastOutputChangedAsync(string deviceId, DeviceAudioState state)
            {
                OutputEvents.Add((deviceId, state.Mute));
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
    }
}
