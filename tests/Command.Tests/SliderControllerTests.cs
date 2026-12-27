using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Controllers;
using Command.Hubs;
using Command.Services;
using Command.Services.Sliders;
using Command.Services.Sliders.Adapters;
using Command.Services.Tuya;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.ApplicationParts;
using Microsoft.AspNetCore.SignalR;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public sealed class SliderControllerTests : IDisposable
    {
        private sealed class SingleTypeApplicationPart : ApplicationPart, IApplicationPartTypeProvider
        {
            private readonly System.Reflection.TypeInfo[] _types;
            public SingleTypeApplicationPart(params Type[] types)
            {
                _types = Array.ConvertAll(types, t => System.Reflection.IntrospectionExtensions.GetTypeInfo(t));
            }
            public override string Name => nameof(SingleTypeApplicationPart);
            public IEnumerable<System.Reflection.TypeInfo> Types => _types;
        }

        private sealed class FakeAdapter : ISliderTargetAdapter
        {
            public string TargetId { get; init; } = "fake_target";
            public string Label { get; init; } = "Fake Target";
            public double Min { get; init; } = 0.0;
            public double Max { get; init; } = 100.0;
            public double Step { get; init; } = 1.0;
            public string Unit { get; init; } = "%";
            public TimeSpan MinWriteInterval { get; init; } = TimeSpan.Zero;
            public bool IsAvailable { get; set; } = true;
            public bool ThrowUnavailable { get; set; }
            public Func<CancellationToken, Task<IReadOnlyList<SliderTargetItemDto>>>? ListItemsOverride { get; init; }
            public Dictionary<string, double> Values { get; } = new(StringComparer.OrdinalIgnoreCase) { ["item-1"] = 42.0 };
            public int WriteCount { get; private set; }
            public int ListCallCount => Volatile.Read(ref _listCallCount);
            private int _listCallCount;

            public Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
            {
                Interlocked.Increment(ref _listCallCount);
                if (ListItemsOverride != null) return ListItemsOverride(ct);
                if (ThrowUnavailable) throw new InvalidOperationException("Adapter failed");
                IReadOnlyList<SliderTargetItemDto> items = new[]
                {
                    new SliderTargetItemDto { Id = "item-1", Label = "Item 1", Available = true },
                };
                return Task.FromResult(items);
            }

            public Task<SliderValueDto> GetValueAsync(string entityId, CancellationToken ct = default)
            {
                if (ThrowUnavailable || !Values.TryGetValue(entityId, out var val))
                {
                    throw new SliderTargetUnavailableException("target_unavailable", $"Entity '{entityId}' unavailable.");
                }

                return Task.FromResult(new SliderValueDto
                {
                    Target = TargetId,
                    EntityId = entityId,
                    Value = val,
                    Min = Min,
                    Max = Max,
                    Step = Step,
                    Unit = Unit,
                    Available = true,
                });
            }

            public Task<SliderValueDto> SetValueAsync(string entityId, double value, CancellationToken ct = default)
            {
                if (ThrowUnavailable)
                {
                    throw new SliderTargetUnavailableException("target_unavailable", $"Entity '{entityId}' unavailable.");
                }

                WriteCount++;
                var clamped = Math.Clamp(value, Min, Max);
                Values[entityId] = clamped;
                return Task.FromResult(new SliderValueDto
                {
                    Target = TargetId,
                    EntityId = entityId,
                    Value = clamped,
                    Min = Min,
                    Max = Max,
                    Step = Step,
                    Unit = Unit,
                    Available = true,
                });
            }
        }

        private string _credentialBacking = string.Empty;
        private readonly PairedDeviceCredentialStore _credentialStore;
        private readonly (string DeviceId, string Credential) _viewer;
        private readonly (string DeviceId, string Credential) _fullControl;
        private readonly FakeAdapter _fakeAdapter = new();
        private readonly Mock<IClientProxy> _allClients = new();
        private readonly TestServer _server;

        public SliderControllerTests()
        {
            _credentialStore = new PairedDeviceCredentialStore(
                path: "in-memory-slider-creds",
                readAllText: _ => _credentialBacking,
                writeAllText: (_, content) => _credentialBacking = content);

            _viewer = _credentialStore.Create("Viewer Tablet", "Android");
            _fullControl = _credentialStore.Create("Control Phone", "Android");
            var securityPolicy = new SecurityPolicyService(_credentialStore);
            securityPolicy.SetDeviceRole(_viewer.DeviceId, "ViewerOnly");

            var hubClients = new Mock<IHubClients>();
            hubClients.SetupGet(c => c.All).Returns(_allClients.Object);
            var hubContext = new Mock<IHubContext<DeckHub>>();
            hubContext.SetupGet(h => h.Clients).Returns(hubClients.Object);

            var monitorMock = new Mock<IMonitorBrightnessService>();
            monitorMock.Setup(m => m.ListMonitors()).Returns(Array.Empty<MonitorBrightnessInfo>());
            monitorMock.Setup(m => m.GetBrightness(It.IsAny<string>())).Returns((int?)null);
            monitorMock.Setup(m => m.SetBrightness(It.IsAny<string>(), It.IsAny<int>())).Returns(false);

            var sliderService = new SliderService(
                new ISliderTargetAdapter[]
                {
                    _fakeAdapter,
                    new MonitorBrightnessSliderAdapter(monitorMock.Object),
                },
                new SliderWriteThrottler(),
                hubContext.Object,
                NullLogger<SliderService>.Instance);

            var builder = new WebHostBuilder()
                .ConfigureServices(services =>
                {
                    services.AddRouting();
                    services.AddControllers()
                        .ConfigureApplicationPartManager(m =>
                        {
                            m.ApplicationParts.Clear();
                            m.ApplicationParts.Add(new SingleTypeApplicationPart(typeof(SliderController)));
                        });
                    services.AddAuthentication(AuthSchemes.ApiKey)
                        .AddScheme<AuthenticationSchemeOptions, ApiKeyAuthenticationHandler>(AuthSchemes.ApiKey, null)
                        .AddScheme<AuthenticationSchemeOptions, PairedDeviceAuthenticationHandler>(AuthSchemes.PairedDevice, null);
                    services.AddAuthorization(AuthPolicies.Configure);
                    services.AddSingleton(_credentialStore);
                    services.AddSingleton(sliderService);
                })
                .Configure(app =>
                {
                    app.UseRouting();
                    app.UseAuthentication();
                    app.UseAuthorization();
                    app.UseEndpoints(endpoints => endpoints.MapControllers());
                });

            _server = new TestServer(builder);
        }

        public void Dispose() => _server.Dispose();

        private HttpClient CreateClient(string? bearerToken = null, string? apiKey = null)
        {
            var client = _server.CreateClient();
            client.BaseAddress = new Uri("https://localhost");
            if (!string.IsNullOrEmpty(bearerToken))
            {
                client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", bearerToken);
            }
            if (!string.IsNullOrEmpty(apiKey))
            {
                client.DefaultRequestHeaders.Add("X-API-KEY", apiKey);
            }
            return client;
        }

        [Fact]
        public async Task UnauthenticatedRequests_ReturnUnauthorized()
        {
            using var client = CreateClient();
            var resp = await client.GetAsync("/api/v1/slider/targets");
            Assert.Equal(HttpStatusCode.Unauthorized, resp.StatusCode);
        }

        [Fact]
        public async Task ViewerOnlyClient_CanReadSliderTargetsAndValues_ButBlockedFromWriting()
        {
            using var client = CreateClient(bearerToken: _viewer.Credential);

            var targetsResp = await client.GetAsync("/api/v1/slider/targets");
            Assert.Equal(HttpStatusCode.OK, targetsResp.StatusCode);

            var valueResp = await client.GetAsync("/api/v1/slider/value?target=fake_target&entityId=item-1");
            Assert.Equal(HttpStatusCode.OK, valueResp.StatusCode);

            var writeResp = await client.PutAsJsonAsync("/api/v1/slider/value", new
            {
                target = "fake_target",
                entityId = "item-1",
                value = 80.0,
            });
            Assert.Equal(HttpStatusCode.Forbidden, writeResp.StatusCode);
            Assert.Equal(0, _fakeAdapter.WriteCount);
        }

        [Fact]
        public async Task FullControlClient_WritesValueAndBroadcastsReceiveSliderValue()
        {
            using var client = CreateClient(bearerToken: _fullControl.Credential);

            var writeResp = await client.PutAsJsonAsync("/api/v1/slider/value", new
            {
                target = "fake_target",
                entityId = "item-1",
                value = 73.0,
            });

            Assert.Equal(HttpStatusCode.OK, writeResp.StatusCode);
            var dto = await writeResp.Content.ReadFromJsonAsync<SliderValueDto>();
            Assert.NotNull(dto);
            Assert.Equal(73.0, dto!.Value);
            Assert.Equal("fake_target", dto.Target);
            Assert.Equal("item-1", dto.EntityId);

            _allClients.Verify(
                c => c.SendCoreAsync(
                    DeckHub.SliderValueEvent,
                    It.Is<object?[]>(args => args.Length == 1 && args[0] is SliderValueDto),
                    It.IsAny<CancellationToken>()),
                Times.Once);
        }

        [Fact]
        public async Task UnknownTargetAndMissingEntity_ReturnStructuredBadRequest()
        {
            using var client = CreateClient(bearerToken: _fullControl.Credential);

            var unknownResp = await client.GetAsync("/api/v1/slider/value?target=nope&entityId=item-1");
            Assert.Equal(HttpStatusCode.BadRequest, unknownResp.StatusCode);
            var unknownJson = await unknownResp.Content.ReadFromJsonAsync<JsonElement>();
            Assert.Equal("unknown_target", unknownJson.GetProperty("error").GetString());

            var missingEntityResp = await client.GetAsync("/api/v1/slider/value?target=fake_target&entityId=");
            Assert.Equal(HttpStatusCode.BadRequest, missingEntityResp.StatusCode);
            var missingJson = await missingEntityResp.Content.ReadFromJsonAsync<JsonElement>();
            Assert.Equal("invalid_entity", missingJson.GetProperty("error").GetString());
        }

        [Fact]
        public async Task UnsupportedMonitorBrightness_ReturnsStructured503Unavailable()
        {
            using var client = CreateClient(bearerToken: _fullControl.Credential);

            var readResp = await client.GetAsync("/api/v1/slider/value?target=monitor_brightness&entityId=ddc:0");
            Assert.Equal(HttpStatusCode.ServiceUnavailable, readResp.StatusCode);
            var body = await readResp.Content.ReadFromJsonAsync<JsonElement>();
            Assert.Equal("monitor_brightness_unavailable", body.GetProperty("error").GetString());
            Assert.False(body.GetProperty("available").GetBoolean());

            var writeResp = await client.PutAsJsonAsync("/api/v1/slider/value", new
            {
                target = "monitor_brightness",
                entityId = "ddc:0",
                value = 50.0,
            });
            Assert.Equal(HttpStatusCode.ServiceUnavailable, writeResp.StatusCode);
        }

        [Fact]
        public async Task SliderWriteThrottler_CoalescesRapidWritesAndKeepsLatestValue()
        {
            var throttler = new SliderWriteThrottler();
            var applied = new List<double>();

            // First write runs immediately.
            var first = await throttler.ExecuteAsync("tuya_light:lamp-1", TimeSpan.FromMilliseconds(120), _ =>
            {
                applied.Add(10);
                return Task.FromResult(10.0);
            });
            Assert.True(first.Executed);

            // Second and third writes arrive within the throttle interval; second is superseded by third.
            var secondTask = throttler.ExecuteAsync("tuya_light:lamp-1", TimeSpan.FromMilliseconds(120), _ =>
            {
                applied.Add(50);
                return Task.FromResult(50.0);
            });
            await Task.Delay(15);
            var thirdTask = throttler.ExecuteAsync("tuya_light:lamp-1", TimeSpan.FromMilliseconds(120), _ =>
            {
                applied.Add(85);
                return Task.FromResult(85.0);
            });

            var second = await secondTask;
            var third = await thirdTask;

            Assert.False(second.Executed);
            Assert.True(third.Executed);
            Assert.Equal(new[] { 10.0, 85.0 }, applied);
        }

        [Fact]
        public async Task SliderWriteThrottler_CoalescesWritesArrivingDuringSlowInFlightWrite_AndRespectsMinInterval()
        {
            using var throttler = new SliderWriteThrottler();
            var applied = new List<double>();
            var firstStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseFirst = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var firstFinishedAt = DateTimeOffset.MinValue;
            var latestStartedAt = DateTimeOffset.MinValue;
            var minInterval = TimeSpan.FromMilliseconds(100);

            var firstTask = throttler.ExecuteAsync("tuya_light:lamp-slow", minInterval, async _ =>
            {
                applied.Add(10);
                firstStarted.TrySetResult();
                await releaseFirst.Task;
                firstFinishedAt = DateTimeOffset.UtcNow;
                return 10.0;
            });

            await firstStarted.Task;

            // Multiple writes arrive while the first slow write is still holding the gate.
            var secondTask = throttler.ExecuteAsync("tuya_light:lamp-slow", minInterval, _ =>
            {
                applied.Add(30);
                return Task.FromResult(30.0);
            });
            var thirdTask = throttler.ExecuteAsync("tuya_light:lamp-slow", minInterval, _ =>
            {
                applied.Add(60);
                return Task.FromResult(60.0);
            });
            var fourthTask = throttler.ExecuteAsync("tuya_light:lamp-slow", minInterval, _ =>
            {
                latestStartedAt = DateTimeOffset.UtcNow;
                applied.Add(90);
                return Task.FromResult(90.0);
            });

            // Intermediate writes must be superseded immediately while waiting on the gate.
            var second = await secondTask;
            var third = await thirdTask;
            Assert.False(second.Executed);
            Assert.Equal(default, second.Result);
            Assert.False(third.Executed);
            Assert.Equal(default, third.Result);

            // Allow the first slow write to finish; only the latest value (90) should run after minInterval.
            releaseFirst.TrySetResult();

            var first = await firstTask;
            var fourth = await fourthTask;

            Assert.True(first.Executed);
            Assert.Equal(10.0, first.Result);
            Assert.True(fourth.Executed);
            Assert.Equal(90.0, fourth.Result);
            Assert.Equal(new[] { 10.0, 90.0 }, applied);
            Assert.True(latestStartedAt - firstFinishedAt >= TimeSpan.FromMilliseconds(80));
        }

        [Fact]
        public async Task SliderWriteThrottler_CallerCancellationPropagates_AndDisposeCleansUpSafely()
        {
            var now = new DateTimeOffset(2026, 12, 27, 12, 0, 0, TimeSpan.Zero);
            var throttler = new SliderWriteThrottler(() => now);
            var firstStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseFirst = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            // Caller cancellation propagates OperationCanceledException.
            using (var cts = new CancellationTokenSource())
            {
                cts.Cancel();
                await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
                    throttler.ExecuteAsync("monitor:0", TimeSpan.FromMilliseconds(50), _ => Task.FromResult(1.0), cts.Token));
            }

            // Idle key eviction removes keys whose cooldown has elapsed.
            var ephemeral = await throttler.ExecuteAsync("app_volume:ephemeral", TimeSpan.FromMilliseconds(50), _ => Task.FromResult(42.0));
            Assert.True(ephemeral.Executed);
            Assert.Equal(1, throttler.TrackedKeyCount);

            now = now.AddMilliseconds(100);
            var activeFirstTask = throttler.ExecuteAsync("tuya_light:lamp-dispose", TimeSpan.FromMilliseconds(50), async _ =>
            {
                firstStarted.TrySetResult();
                await releaseFirst.Task;
                return 10.0;
            });

            await firstStarted.Task;
            Assert.Equal(1, throttler.TrackedKeyCount);

            var waitingTask = throttler.ExecuteAsync("tuya_light:lamp-dispose", TimeSpan.FromMilliseconds(50), _ => Task.FromResult(20.0));

            // Disposing while an in-flight write and a waiter exist must not throw and must cancel the waiter cleanly.
            throttler.Dispose();
            Assert.Equal(0, throttler.TrackedKeyCount);

            var waitingResult = await waitingTask;
            Assert.False(waitingResult.Executed);

            releaseFirst.TrySetResult();
            var activeFirstResult = await activeFirstTask;
            Assert.True(activeFirstResult.Executed);
            Assert.Equal(10.0, activeFirstResult.Result);

            // Calls after Dispose throw ObjectDisposedException.
            await Assert.ThrowsAsync<ObjectDisposedException>(() =>
                throttler.ExecuteAsync("tuya_light:lamp-dispose", TimeSpan.FromMilliseconds(50), _ => Task.FromResult(30.0)));
        }

        [Fact]
        public async Task AppVolumeSliderAdapter_ReadsAndClampsVolume()
        {
            double stored = 55.0;
            var audio = new Mock<IAudioControlService>();
            audio.Setup(a => a.GetActiveAudioProcessNames()).Returns(new[] { "Spotify" });
            audio.Setup(a => a.GetVolumeByProcessName("Spotify")).Returns(() => stored);
            audio.Setup(a => a.GetMuteStateByProcessName("Spotify")).Returns(false);
            audio.Setup(a => a.SetVolumeByProcessName("Spotify", It.IsAny<double>()))
                .Callback<string, double>((_, v) => stored = Math.Clamp(v, 0, 100))
                .Returns(1);

            var adapter = new AppVolumeSliderAdapter(audio.Object);
            var items = await adapter.ListItemsAsync();
            Assert.Single(items);
            Assert.Equal("Spotify", items[0].Id);

            var updated = await adapter.SetValueAsync("Spotify", 150.0);
            Assert.Equal(100.0, updated.Value);
        }

        [Fact]
        public void TuyaRawToPercent_ConvertsRangeAccurately()
        {
            var fn = new TuyaFunction
            {
                Type = "Integer",
                Values = "{\"min\":10,\"max\":1000,\"step\":1}",
            };

            Assert.Equal(0.0, TuyaCommandCoordinator.RawToPercent(fn, 10));
            Assert.Equal(100.0, TuyaCommandCoordinator.RawToPercent(fn, 1000));
            Assert.Equal(50.0, TuyaCommandCoordinator.RawToPercent(fn, 505));
        }

        private static SliderService CreateSliderService(params ISliderTargetAdapter[] adapters)
        {
            var allClients = new Mock<IClientProxy>();
            var hubClients = new Mock<IHubClients>();
            hubClients.SetupGet(c => c.All).Returns(allClients.Object);
            var hubContext = new Mock<IHubContext<DeckHub>>();
            hubContext.SetupGet(h => h.Clients).Returns(hubClients.Object);

            return new SliderService(
                adapters,
                new SliderWriteThrottler(),
                hubContext.Object,
                NullLogger<SliderService>.Instance);
        }

        [Fact]
        public async Task GetTargetsAsync_RunsAdaptersConcurrently_VerifiedBySharedBarrier()
        {
            const int adapterCount = 3;
            int entered = 0;
            var allEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            ISliderTargetAdapter CreateBarrierAdapter(string id) => new FakeAdapter
            {
                TargetId = id,
                ListItemsOverride = async ct =>
                {
                    if (Interlocked.Increment(ref entered) == adapterCount)
                    {
                        allEntered.TrySetResult();
                    }

                    await allEntered.Task.WaitAsync(TimeSpan.FromSeconds(5), ct);
                    return new[] { new SliderTargetItemDto { Id = $"{id}-item", Label = id, Available = true } };
                },
            };

            var service = CreateSliderService(
                CreateBarrierAdapter("a"),
                CreateBarrierAdapter("b"),
                CreateBarrierAdapter("c"));

            var categories = await service.GetTargetsAsync();

            Assert.True(allEntered.Task.IsCompletedSuccessfully);
            Assert.Equal(adapterCount, entered);
            Assert.Equal(adapterCount, categories.Count);
            Assert.All(categories, c =>
            {
                Assert.True(c.Available);
                Assert.Single(c.Items);
            });
        }

        [Fact]
        public async Task GetTargetsAsync_PreservesRegistrationOrder_WhenAdaptersFinishOutOfOrder()
        {
            var gateFirst = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var gateSecond = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var gateThird = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

            ISliderTargetAdapter CreateGatedAdapter(string id, TaskCompletionSource gate) => new FakeAdapter
            {
                TargetId = id,
                ListItemsOverride = async ct =>
                {
                    await gate.Task.WaitAsync(TimeSpan.FromSeconds(5), ct);
                    return new[] { new SliderTargetItemDto { Id = $"{id}-1", Label = id, Available = true } };
                },
            };

            var service = CreateSliderService(
                CreateGatedAdapter("first", gateFirst),
                CreateGatedAdapter("second", gateSecond),
                CreateGatedAdapter("third", gateThird));

            var targetsTask = service.GetTargetsAsync();

            gateThird.SetResult();
            gateSecond.SetResult();
            gateFirst.SetResult();

            var categories = await targetsTask;

            Assert.Equal(new[] { "first", "second", "third" }, categories.Select(c => c.Target).ToArray());
            Assert.All(categories, c => Assert.True(c.Available));
        }

        [Fact]
        public async Task GetTargetsAsync_IsolatesAdapterFaultsAndInternalTimeouts()
        {
            var healthy1 = new FakeAdapter { TargetId = "healthy_1" };
            var failing = new FakeAdapter { TargetId = "failing", ThrowUnavailable = true };
            var timedOut = new FakeAdapter
            {
                TargetId = "timed_out",
                ListItemsOverride = _ => Task.FromException<IReadOnlyList<SliderTargetItemDto>>(
                    new OperationCanceledException("Internal adapter timeout")),
            };
            var healthy2 = new FakeAdapter { TargetId = "healthy_2" };

            var service = CreateSliderService(healthy1, failing, timedOut, healthy2);

            var categories = await service.GetTargetsAsync();

            Assert.Equal(new[] { "healthy_1", "failing", "timed_out", "healthy_2" }, categories.Select(c => c.Target).ToArray());
            Assert.True(categories[0].Available);
            Assert.Single(categories[0].Items);
            Assert.False(categories[1].Available);
            Assert.Empty(categories[1].Items);
            Assert.False(categories[2].Available);
            Assert.Empty(categories[2].Items);
            Assert.True(categories[3].Available);
            Assert.Single(categories[3].Items);
        }

        [Fact]
        public async Task GetTargetsAsync_SkipsUnavailableAdapters()
        {
            var unavailable = new FakeAdapter { TargetId = "offline_adapter", IsAvailable = false };
            var available = new FakeAdapter { TargetId = "online_adapter", IsAvailable = true };

            var service = CreateSliderService(unavailable, available);

            var categories = await service.GetTargetsAsync();

            Assert.Equal(0, unavailable.ListCallCount);
            Assert.Equal(1, available.ListCallCount);
            Assert.False(categories[0].Available);
            Assert.Empty(categories[0].Items);
            Assert.True(categories[1].Available);
            Assert.Single(categories[1].Items);
        }

        [Fact]
        public async Task GetTargetsAsync_PropagatesCallerCancellation()
        {
            var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var slowAdapter = new FakeAdapter
            {
                TargetId = "slow",
                ListItemsOverride = async ct =>
                {
                    started.TrySetResult();
                    await Task.Delay(Timeout.InfiniteTimeSpan, ct);
                    return Array.Empty<SliderTargetItemDto>();
                },
            };

            var service = CreateSliderService(slowAdapter);

            using var cts = new CancellationTokenSource();
            var targetsTask = service.GetTargetsAsync(cts.Token);
            await started.Task.WaitAsync(TimeSpan.FromSeconds(5));
            cts.Cancel();

            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => targetsTask);

            using var preCanceled = new CancellationTokenSource();
            preCanceled.Cancel();
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => service.GetTargetsAsync(preCanceled.Token));
        }

        [Fact]
        public async Task MonitorBrightnessSliderAdapter_OffloadsSynchronousProbeWithoutBlockingFanOut()
        {
            using var probeStarted = new ManualResetEventSlim(false);
            using var allowProbeToFinish = new ManualResetEventSlim(false);

            var monitorMock = new Mock<IMonitorBrightnessService>();
            monitorMock.Setup(m => m.ListMonitors()).Returns(() =>
            {
                probeStarted.Set();
                Assert.True(allowProbeToFinish.Wait(TimeSpan.FromSeconds(5)), "Monitor probe timed out waiting for sibling adapter.");
                return new[]
                {
                    new MonitorBrightnessInfo("ddc:0", "Primary Monitor (DDC/CI)", "ddc", 75, true),
                };
            });

            var monitorAdapter = new MonitorBrightnessSliderAdapter(monitorMock.Object);
            var siblingAdapter = new FakeAdapter
            {
                TargetId = "sibling_after_monitor",
                ListItemsOverride = _ =>
                {
                    allowProbeToFinish.Set();
                    IReadOnlyList<SliderTargetItemDto> items = new[]
                    {
                        new SliderTargetItemDto { Id = "sib-1", Label = "Sibling", Available = true },
                    };
                    return Task.FromResult(items);
                },
            };

            var service = CreateSliderService(monitorAdapter, siblingAdapter);
            var categories = await service.GetTargetsAsync();

            Assert.True(probeStarted.IsSet);
            Assert.Equal(new[] { "monitor_brightness", "sibling_after_monitor" }, categories.Select(c => c.Target).ToArray());
            Assert.True(categories[0].Available);
            Assert.Single(categories[0].Items);
            Assert.Equal("ddc:0", categories[0].Items[0].Id);
            Assert.True(categories[1].Available);
        }

        [Fact]
        public async Task GetTargetsAsync_ThreeAdaptersWith100msDelay_CompletesNearSingleAdapterLatency()
        {
            var delay = TimeSpan.FromMilliseconds(100);
            var adapters = Enumerable.Range(1, 3)
                .Select(i => (ISliderTargetAdapter)new FakeAdapter
                {
                    TargetId = $"delayed_{i}",
                    ListItemsOverride = async ct =>
                    {
                        await Task.Delay(delay, ct);
                        return new[] { new SliderTargetItemDto { Id = $"item-{i}", Label = $"Item {i}", Available = true } };
                    },
                })
                .ToArray();

            var sequentialSw = Stopwatch.StartNew();
            foreach (var adapter in adapters)
            {
                await adapter.ListItemsAsync();
            }
            sequentialSw.Stop();

            var service = CreateSliderService(adapters);
            var concurrentSw = Stopwatch.StartNew();
            var categories = await service.GetTargetsAsync();
            concurrentSw.Stop();

            Assert.Equal(3, categories.Count);
            Assert.All(categories, c => Assert.True(c.Available));
            Assert.True(
                sequentialSw.Elapsed >= TimeSpan.FromMilliseconds(250),
                $"Expected sequential baseline >= 250ms, got {sequentialSw.Elapsed.TotalMilliseconds:F1}ms.");
            Assert.True(
                concurrentSw.Elapsed < sequentialSw.Elapsed && concurrentSw.Elapsed < TimeSpan.FromMilliseconds(250),
                $"Expected concurrent latency ({concurrentSw.Elapsed.TotalMilliseconds:F1}ms) to be well below sequential ({sequentialSw.Elapsed.TotalMilliseconds:F1}ms).");
        }
    }
}
