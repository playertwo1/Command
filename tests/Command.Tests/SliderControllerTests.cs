using System;
using System.Collections.Generic;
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
            public Dictionary<string, double> Values { get; } = new(StringComparer.OrdinalIgnoreCase) { ["item-1"] = 42.0 };
            public int WriteCount { get; private set; }

            public Task<IReadOnlyList<SliderTargetItemDto>> ListItemsAsync(CancellationToken ct = default)
            {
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
    }
}
