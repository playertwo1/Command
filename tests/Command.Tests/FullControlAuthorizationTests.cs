using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Reflection;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using Command.Auth;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.ApplicationParts;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public sealed class FullControlAuthorizationTests : IDisposable
    {
        private string _credentialStoreBacking = string.Empty;
        private readonly PairedDeviceCredentialStore _credentialStore;
        private readonly (string DeviceId, string Credential) _viewerDevice;
        private readonly (string DeviceId, string Credential) _fullControlDeviceA;
        private readonly (string DeviceId, string Credential) _fullControlDeviceB;

        private readonly List<(string Action, string? DeviceId)> _powerActionCalls = new();
        private readonly List<string?> _lidPolicyCallerIds = new();
        private readonly List<string?> _routineExecuteCallerIds = new();
        private readonly FakeMediaAdapter _mediaAdapter = new();
        private readonly FakeOutputAdapter _outputAdapter = new();
        private readonly FakeBroadcaster _broadcaster = new();
        private readonly CallAudioPolicyService _callAudioPolicyService;
        private readonly SecurityPolicyService _securityPolicyService;
        private readonly WebhookNotificationService _webhookService;
        private readonly TestServer _server;

        public FullControlAuthorizationTests()
        {
            _credentialStore = new PairedDeviceCredentialStore(
                path: "in-memory-paired-devices",
                readAllText: _ => _credentialStoreBacking,
                writeAllText: (_, content) => _credentialStoreBacking = content);

            _viewerDevice = _credentialStore.Create("Guest Tablet", "Android");
            _fullControlDeviceA = _credentialStore.Create("Phone A", "Android");
            _fullControlDeviceB = _credentialStore.Create("Phone B", "Android");

            _mediaAdapter.Sessions["Spotify"] = true;
            _outputAdapter.Outputs["speakers"] = false;
            _callAudioPolicyService = new CallAudioPolicyService(
                _mediaAdapter,
                _outputAdapter,
                _broadcaster,
                NullLogger<CallAudioPolicyService>.Instance);

            _securityPolicyService = new SecurityPolicyService(_credentialStore);
            _securityPolicyService.SetDeviceRole(_viewerDevice.DeviceId, "ViewerOnly");
            _webhookService = new WebhookNotificationService();

            var clipboardService = new WindowsClipboardService(
                readClipboardText: () => "secret-clipboard-text",
                writeClipboardText: _ => { },
                launchUrl: _ => { });

            var powerMock = new Mock<IPowerControlService>();
            powerMock.Setup(s => s.GetWakeInfo()).Returns(new NetworkWakeInfoDto
            {
                HostName = "TEST-HOST",
                MacAddress = "AA:BB:CC:DD:EE:FF",
                WolPort = 9,
                SupportsWakeOnLan = true,
            });
            powerMock.Setup(s => s.GetLidPolicyStatus()).Returns(new LidPowerPolicyStatusDto
            {
                LidPresent = true,
                CanModify = true,
                State = "default_sleep",
            });
            powerMock.Setup(s => s.ExecutePowerAction(It.IsAny<PowerActionRequest>(), It.IsAny<string?>()))
                .Returns((PowerActionRequest req, string? deviceId) =>
                {
                    _powerActionCalls.Add((req.Action, deviceId));
                    return new PowerActionResultDto
                    {
                        Success = true,
                        Action = req.Action,
                        Status = "succeeded",
                    };
                });
            powerMock.Setup(s => s.SetLidPolicy(It.IsAny<LidPowerPolicyUpdateRequest>(), It.IsAny<string?>()))
                .Returns((LidPowerPolicyUpdateRequest req, string? deviceId) =>
                {
                    _lidPolicyCallerIds.Add(deviceId);
                    return new LidPowerPolicyStatusDto
                    {
                        LidPresent = true,
                        CanModify = true,
                        State = req.KeepAwakeOnAc ? "keep_awake_on_ac" : "default_sleep",
                    };
                });

            var routineStore = new Dictionary<string, RoutineDefinitionDto>(StringComparer.Ordinal)
            {
                ["routine_existing"] = new RoutineDefinitionDto
                {
                    Id = "routine_existing",
                    Name = "Existing Routine",
                    Steps = new List<RoutineStepDto>
                    {
                        new() { StepId = "s1", ActionType = "delay", DelayMs = 10 },
                    },
                },
            };

            var routineMock = new Mock<IRoutineService>();
            routineMock.Setup(s => s.GetRoutines())
                .Returns(() => routineStore.Values.ToList());
            routineMock.Setup(s => s.GetCustomRoutines())
                .Returns(() => routineStore.Values.ToList());
            routineMock.Setup(s => s.GetRoutine(It.IsAny<string>()))
                .Returns((string id) => routineStore.TryGetValue(id, out var found) ? found : null);
            routineMock.Setup(s => s.SaveCustomRoutine(It.IsAny<RoutineDefinitionDto>()))
                .Returns((RoutineDefinitionDto dto) =>
                {
                    var id = string.IsNullOrWhiteSpace(dto.Id) ? "routine_saved" : dto.Id;
                    dto.Id = id;
                    routineStore[id] = dto;
                    return dto;
                });
            routineMock.Setup(s => s.DeleteCustomRoutine(It.IsAny<string>()))
                .Returns((string id) => routineStore.Remove(id));
            routineMock.Setup(s => s.ExecuteRoutineAsync(It.IsAny<string>(), It.IsAny<bool>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync((string id, bool confirmed, string? deviceId, CancellationToken _) =>
                {
                    _routineExecuteCallerIds.Add(deviceId);
                    return new RoutineExecutionResponse
                    {
                        RoutineId = id,
                        RoutineName = "Existing Routine",
                        OverallStatus = "succeeded",
                    };
                });

            var hostBuilder = new WebHostBuilder()
                .ConfigureServices(services =>
                {
                    services.AddRouting();
                    services.AddControllers()
                        .AddJsonOptions(options =>
                        {
                            options.JsonSerializerOptions.PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.CamelCase;
                            options.JsonSerializerOptions.PropertyNameCaseInsensitive = true;
                        })
                        .ConfigureApplicationPartManager(apm =>
                        {
                            apm.ApplicationParts.Clear();
                            apm.ApplicationParts.Add(new ExplicitControllerApplicationPart(
                                typeof(ClipboardController),
                                typeof(CallStateController),
                                typeof(PowerController),
                                typeof(RoutinesController),
                                typeof(SecurityPolicyController),
                                typeof(CapabilitiesController),
                                typeof(EncryptedBackupController)));
                        });

                    services.AddAuthentication(AuthSchemes.ApiKey)
                        .AddScheme<AuthenticationSchemeOptions, ApiKeyAuthenticationHandler>(AuthSchemes.ApiKey, null)
                        .AddScheme<AuthenticationSchemeOptions, PairedDeviceAuthenticationHandler>(AuthSchemes.PairedDevice, null);
                    services.AddAuthorization(AuthPolicies.Configure);

                    services.AddSingleton(_credentialStore);
                    services.AddSingleton<IClipboardService>(clipboardService);
                    services.AddSingleton(powerMock.Object);
                    services.AddSingleton(routineMock.Object);
                    services.AddSingleton<IWebhookNotificationService>(_webhookService);
                    services.AddSingleton<ISecurityPolicyService>(_securityPolicyService);
                    services.AddSingleton<ICallAudioPolicyService>(_callAudioPolicyService);
                    services.AddSingleton<IEncryptedBackupService>(
                        new EncryptedBackupService(routineMock.Object, _securityPolicyService));
                })
                .Configure(app =>
                {
                    app.UseRouting();
                    app.UseAuthentication();
                    app.UseAuthorization();
                    app.UseEndpoints(endpoints => endpoints.MapControllers());
                });

            _server = new TestServer(hostBuilder);
        }

        public void Dispose()
        {
            _server.Dispose();
            _callAudioPolicyService.Dispose();
        }

        private HttpClient CreateAnonymousClient()
        {
            var client = _server.CreateClient();
            client.BaseAddress = new Uri("https://localhost");
            return client;
        }

        private HttpClient CreatePairedClient((string DeviceId, string Credential) credential)
        {
            var client = CreateAnonymousClient();
            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", credential.Credential);
            return client;
        }

        private HttpClient CreateApiKeyClient()
        {
            var client = CreateAnonymousClient();
            client.DefaultRequestHeaders.Add("X-API-KEY", ApiKeyProvider.GetKey());
            return client;
        }

        [Fact]
        public async Task UnauthenticatedRequests_Return401Unauthorized()
        {
            using var client = CreateAnonymousClient();

            Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync("/api/v1/clipboard")).StatusCode);
            Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsJsonAsync("/api/v1/clipboard", new { text = "hi" })).StatusCode);
            Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsJsonAsync("/api/v1/call-state", new { state = "ringing" })).StatusCode);
            Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsync("/api/v1/power/lock?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsJsonAsync("/api/v1/security/devices/role", new { deviceId = _viewerDevice.DeviceId, role = "FullControl" })).StatusCode);
            Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsJsonAsync("/api/v1/backup/encrypted/export", new { passphrase = "MasterPassword123!" })).StatusCode);
            Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsJsonAsync("/api/v1/backup/encrypted/preview", new { passphrase = "MasterPassword123!", envelope = new { } })).StatusCode);
            Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsJsonAsync("/api/v1/backup/encrypted/restore", new { passphrase = "MasterPassword123!", envelope = new { } })).StatusCode);
        }

        [Fact]
        public async Task ViewerOnlyDevice_Receives403Forbidden_OnAllProtectedMutatingAndClipboardRoutes()
        {
            using var viewer = CreatePairedClient(_viewerDevice);

            // Clipboard GET & POST
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.GetAsync("/api/v1/clipboard")).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/clipboard", new { text = "overwrite", openUrl = false })).StatusCode);

            // CallState mutating routes
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/call-state", new { state = "ringing", pauseMedia = true, muteSystemAudio = true })).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsync("/api/v1/call-state/resume", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsync("/api/v1/call-state/dismiss", null)).StatusCode);

            // PowerController mutating routes
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/power/action", new { action = "lock", confirmed = true })).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsync("/api/v1/power/lock?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsync("/api/v1/power/sleep?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsync("/api/v1/power/shutdown?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsync("/api/v1/power/restart?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsync("/api/v1/power/display-off?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/power/lid-policy", new { keepAwakeOnAc = true, confirmed = true })).StatusCode);

            // RoutinesController mutating routes
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/routines", new
            {
                id = "viewer_custom",
                name = "Viewer Routine",
                steps = new[] { new { stepId = "s1", actionType = "delay", delayMs = 10 } },
            })).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.DeleteAsync("/api/v1/routines/routine_existing")).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsync("/api/v1/routines/routine_existing/execute?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/routines/webhook", new
            {
                enabled = true,
                webhookUrl = "https://example.com/hook",
                notifyOnRoutineComplete = true,
                notifyOnCriticalAlert = false,
            })).StatusCode);

            // SecurityPolicyController role escalation
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/security/devices/role", new
            {
                deviceId = _viewerDevice.DeviceId,
                role = "FullControl",
            })).StatusCode);

            // EncryptedBackupController export, preview, and restore
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/backup/encrypted/export", new
            {
                passphrase = "MasterPassword123!",
            })).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/backup/encrypted/preview", new
            {
                passphrase = "MasterPassword123!",
                envelope = new { },
            })).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden, (await viewer.PostAsJsonAsync("/api/v1/backup/encrypted/restore", new
            {
                passphrase = "MasterPassword123!",
                envelope = new { },
            })).StatusCode);

            // Confirm none of the mutating services executed
            Assert.Empty(_powerActionCalls);
            Assert.Empty(_lidPolicyCallerIds);
            Assert.Empty(_routineExecuteCallerIds);
        }

        [Fact]
        public async Task ViewerOnlyDevice_CanStillAccessReadOnlyStatusRoutes()
        {
            using var viewer = CreatePairedClient(_viewerDevice);

            Assert.Equal(HttpStatusCode.OK, (await viewer.GetAsync("/api/v1/call-state")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await viewer.GetAsync("/api/power/wake-info")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await viewer.GetAsync("/api/power/lid-policy")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await viewer.GetAsync("/api/routines")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await viewer.GetAsync("/api/routines/routine_existing")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await viewer.GetAsync("/api/routines/webhook")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await viewer.GetAsync("/api/security/devices")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await viewer.GetAsync("/api/security/audit")).StatusCode);
        }

        [Theory]
        [InlineData(true)]
        [InlineData(false)]
        public async Task FullControlDeviceAndApiKey_SucceedOnAllProtectedRoutes_WithoutXDeviceIdHeader(bool useApiKey)
        {
            using var client = useApiKey ? CreateApiKeyClient() : CreatePairedClient(_fullControlDeviceA);

            // Clipboard GET & POST
            Assert.Equal(HttpStatusCode.OK, (await client.GetAsync("/api/v1/clipboard")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsJsonAsync("/api/v1/clipboard", new { text = "hello", openUrl = false })).StatusCode);

            // CallState mutating routes
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsJsonAsync("/api/v1/call-state", new { state = "ringing", pauseMedia = true, muteSystemAudio = true })).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsync("/api/v1/call-state/resume", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsync("/api/v1/call-state/dismiss", null)).StatusCode);

            // PowerController mutating routes
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsJsonAsync("/api/v1/power/action", new { action = "lock", confirmed = true })).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsync("/api/v1/power/lock?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsync("/api/v1/power/sleep?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsync("/api/v1/power/shutdown?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsync("/api/v1/power/restart?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsync("/api/v1/power/display-off?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsJsonAsync("/api/v1/power/lid-policy", new { keepAwakeOnAc = true, confirmed = true })).StatusCode);

            // RoutinesController mutating routes
            var customId = useApiKey ? "api_custom_1" : "paired_custom_1";
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsJsonAsync("/api/v1/routines", new
            {
                id = customId,
                name = "Authorized Routine",
                steps = new[] { new { stepId = "s1", actionType = "delay", delayMs = 10 } },
            })).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsync($"/api/v1/routines/{customId}/execute?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.DeleteAsync($"/api/v1/routines/{customId}")).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsJsonAsync("/api/v1/routines/webhook", new
            {
                enabled = true,
                webhookUrl = "https://example.com/hook",
                notifyOnRoutineComplete = true,
                notifyOnCriticalAlert = false,
            })).StatusCode);

            // SecurityPolicyController role update
            Assert.Equal(HttpStatusCode.OK, (await client.PostAsJsonAsync("/api/v1/security/devices/role", new
            {
                deviceId = _viewerDevice.DeviceId,
                role = "ViewerOnly",
            })).StatusCode);

            // EncryptedBackupController export, preview, and restore
            var exportResponse = await client.PostAsJsonAsync("/api/v1/backup/encrypted/export", new
            {
                passphrase = "MasterPassword123!",
            });
            Assert.Equal(HttpStatusCode.OK, exportResponse.StatusCode);
            var envelope = await exportResponse.Content.ReadFromJsonAsync<EncryptedBackupEnvelopeDto>();
            Assert.NotNull(envelope);

            var previewResponse = await client.PostAsJsonAsync("/api/v1/backup/encrypted/preview", new
            {
                passphrase = "MasterPassword123!",
                envelope,
            });
            Assert.Equal(HttpStatusCode.OK, previewResponse.StatusCode);

            var restoreResponse = await client.PostAsJsonAsync("/api/v1/backup/encrypted/restore", new
            {
                passphrase = "MasterPassword123!",
                envelope,
            });
            Assert.Equal(HttpStatusCode.OK, restoreResponse.StatusCode);
        }

        [Fact]
        public async Task SpoofedXDeviceIdHeader_CannotOverrideAuthenticatedClaim_InPowerAndRoutinesControllers()
        {
            using var pairedClient = CreatePairedClient(_fullControlDeviceA);
            pairedClient.DefaultRequestHeaders.Add("X-Device-Id", "spoofed-device-999");

            Assert.Equal(HttpStatusCode.OK, (await pairedClient.PostAsJsonAsync("/api/v1/power/action", new { action = "lock", confirmed = true })).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await pairedClient.PostAsync("/api/v1/power/sleep?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await pairedClient.PostAsJsonAsync("/api/v1/power/lid-policy", new { keepAwakeOnAc = true, confirmed = true })).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await pairedClient.PostAsync("/api/v1/routines/routine_existing/execute?confirmed=true", null)).StatusCode);

            Assert.Equal(2, _powerActionCalls.Count);
            Assert.All(_powerActionCalls, call => Assert.Equal(_fullControlDeviceA.DeviceId, call.DeviceId));
            Assert.Equal(new[] { _fullControlDeviceA.DeviceId }, _lidPolicyCallerIds);
            Assert.Equal(new[] { _fullControlDeviceA.DeviceId }, _routineExecuteCallerIds);

            _powerActionCalls.Clear();
            _lidPolicyCallerIds.Clear();
            _routineExecuteCallerIds.Clear();

            using var apiKeyClient = CreateApiKeyClient();
            apiKeyClient.DefaultRequestHeaders.Add("X-Device-Id", "spoofed-from-apikey");

            Assert.Equal(HttpStatusCode.OK, (await apiKeyClient.PostAsync("/api/v1/power/lock?confirmed=true", null)).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await apiKeyClient.PostAsJsonAsync("/api/v1/power/lid-policy", new { keepAwakeOnAc = false, confirmed = true })).StatusCode);
            Assert.Equal(HttpStatusCode.OK, (await apiKeyClient.PostAsync("/api/v1/routines/routine_existing/execute?confirmed=true", null)).StatusCode);

            Assert.Single(_powerActionCalls);
            Assert.Equal("api_key", _powerActionCalls[0].DeviceId);
            Assert.Equal(new[] { "api_key" }, _lidPolicyCallerIds);
            Assert.Equal(new[] { "api_key" }, _routineExecuteCallerIds);
        }

        [Fact]
        public async Task CallStateResumeAndDismiss_FromOnePairedDevice_DoNotClearAnotherPairedDevicesSnapshot()
        {
            using var phoneA = CreatePairedClient(_fullControlDeviceA);
            using var phoneB = CreatePairedClient(_fullControlDeviceB);
            using var apiKeyClient = CreateApiKeyClient();

            // Phone A starts an active call -> pauses Spotify and mutes speakers.
            var startResp = await phoneA.PostAsJsonAsync("/api/v1/call-state", new
            {
                state = "ringing",
                trigger = "ringing",
                pauseMedia = true,
                muteSystemAudio = true,
            });
            Assert.Equal(HttpStatusCode.OK, startResp.StatusCode);
            Assert.True(_callAudioPolicyService.GetState().Active);
            Assert.False(_mediaAdapter.Sessions["Spotify"]);
            Assert.True(_outputAdapter.Outputs["speakers"]);

            // Phone B tries to resume -> must NOT clear Phone A's snapshot or unmute/resume.
            var resumeByB = await phoneB.PostAsync("/api/v1/call-state/resume", null);
            Assert.Equal(HttpStatusCode.OK, resumeByB.StatusCode);
            var resumeByBPayload = await resumeByB.Content.ReadFromJsonAsync<CallStateEventResult>();
            Assert.NotNull(resumeByBPayload);
            Assert.Equal("ignored", resumeByBPayload!.Action);
            Assert.True(resumeByBPayload.State.Active);
            Assert.False(_mediaAdapter.Sessions["Spotify"]);
            Assert.True(_outputAdapter.Outputs["speakers"]);

            // Phone B tries to dismiss -> must NOT clear Phone A's snapshot.
            var dismissByB = await phoneB.PostAsync("/api/v1/call-state/dismiss", null);
            Assert.Equal(HttpStatusCode.OK, dismissByB.StatusCode);
            var dismissByBPayload = await dismissByB.Content.ReadFromJsonAsync<CallStateEventResult>();
            Assert.NotNull(dismissByBPayload);
            Assert.Equal("ignored", dismissByBPayload!.Action);
            Assert.True(dismissByBPayload.State.Active);

            // Phone A resumes its own snapshot -> clears and restores audio.
            var resumeByA = await phoneA.PostAsync("/api/v1/call-state/resume", null);
            Assert.Equal(HttpStatusCode.OK, resumeByA.StatusCode);
            var resumeByAPayload = await resumeByA.Content.ReadFromJsonAsync<CallStateEventResult>();
            Assert.NotNull(resumeByAPayload);
            Assert.Equal("resumed", resumeByAPayload!.Action);
            Assert.False(resumeByAPayload.State.Active);
            Assert.True(_mediaAdapter.Sessions["Spotify"]);
            Assert.False(_outputAdapter.Outputs["speakers"]);

            // Re-activate on Phone A, then verify ApiKey host caller passes null and clears all snapshots.
            await phoneA.PostAsJsonAsync("/api/v1/call-state", new
            {
                state = "offhook",
                trigger = "offhook",
                pauseMedia = true,
                muteSystemAudio = true,
            });
            Assert.True(_callAudioPolicyService.GetState().Active);

            var hostDismiss = await apiKeyClient.PostAsync("/api/v1/call-state/dismiss", null);
            Assert.Equal(HttpStatusCode.OK, hostDismiss.StatusCode);
            var hostDismissPayload = await hostDismiss.Content.ReadFromJsonAsync<CallStateEventResult>();
            Assert.NotNull(hostDismissPayload);
            Assert.Equal("dismissed", hostDismissPayload!.Action);
            Assert.False(hostDismissPayload.State.Active);
        }

        [Fact]
        public void CallerIdentityHelper_HandlesPrincipalsSafely()
        {
            Assert.False(CallerIdentityHelper.HasFullControl(null));
            Assert.Null(CallerIdentityHelper.GetAuthenticatedDeviceId(null));
            Assert.Null(CallerIdentityHelper.GetAuditCallerId(null));
            Assert.Equal("unknown_caller", CallerIdentityHelper.GetCallStateScopeId(null));

            var viewerPrincipal = new ClaimsPrincipal(new ClaimsIdentity(
                new[] { new Claim("device_id", "dev-v"), new Claim("device_role", "ViewerOnly") },
                AuthSchemes.PairedDevice));
            Assert.False(CallerIdentityHelper.HasFullControl(viewerPrincipal));
            Assert.Equal("dev-v", CallerIdentityHelper.GetAuthenticatedDeviceId(viewerPrincipal));

            var fullPrincipal = new ClaimsPrincipal(new ClaimsIdentity(
                new[] { new Claim("device_id", "dev-f"), new Claim("device_role", "FullControl") },
                AuthSchemes.PairedDevice));
            Assert.True(CallerIdentityHelper.HasFullControl(fullPrincipal));
            Assert.Equal("dev-f", CallerIdentityHelper.GetAuditCallerId(fullPrincipal));
            Assert.Equal("dev-f", CallerIdentityHelper.GetCallStateScopeId(fullPrincipal));

            var apiKeyPrincipal = new ClaimsPrincipal(new ClaimsIdentity(
                new[] { new Claim(ClaimTypes.Name, "ApiKeyUser") },
                AuthSchemes.ApiKey));
            Assert.True(CallerIdentityHelper.HasFullControl(apiKeyPrincipal));
            Assert.Equal("api_key", CallerIdentityHelper.GetAuditCallerId(apiKeyPrincipal));
            Assert.Null(CallerIdentityHelper.GetCallStateScopeId(apiKeyPrincipal));
        }

        private sealed class FakeMediaAdapter : ICallAudioMediaAdapter
        {
            public Dictionary<string, bool> Sessions { get; } = new(StringComparer.Ordinal);

            public Task<IReadOnlyList<string>> PauseAllPlayingSessionsAsync()
            {
                var paused = new List<string>();
                foreach (var key in Sessions.Keys.ToList())
                {
                    if (Sessions[key])
                    {
                        Sessions[key] = false;
                        paused.Add(key);
                    }
                }
                return Task.FromResult<IReadOnlyList<string>>(paused);
            }

            public Task<IReadOnlyList<string>> ResumeSessionsAsync(IReadOnlyCollection<string> sessionIds)
            {
                var resumed = new List<string>();
                foreach (var id in sessionIds)
                {
                    if (Sessions.TryGetValue(id, out var isPlaying) && !isPlaying)
                    {
                        Sessions[id] = true;
                        resumed.Add(id);
                    }
                }
                return Task.FromResult<IReadOnlyList<string>>(resumed);
            }
        }

        private sealed class FakeOutputAdapter : ICallAudioOutputAdapter
        {
            public Dictionary<string, bool> Outputs { get; } = new(StringComparer.Ordinal);

            public IReadOnlyList<CallAudioOutputInfo> GetActiveOutputs() =>
                Outputs.Select(kv => new CallAudioOutputInfo(kv.Key, kv.Value)).ToList();

            public DeviceAudioState? SetOutputMute(string deviceId, bool mute)
            {
                if (!Outputs.ContainsKey(deviceId)) return null;
                Outputs[deviceId] = mute;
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
            public Task BroadcastCallAudioStateAsync(CallAudioPolicyStateDto state) => Task.CompletedTask;
            public Task BroadcastMediaChangedAsync(IReadOnlyList<string> sessionIds, bool playing) => Task.CompletedTask;
            public Task BroadcastOutputChangedAsync(string deviceId, DeviceAudioState state) => Task.CompletedTask;
        }

        private sealed class ExplicitControllerApplicationPart : ApplicationPart, IApplicationPartTypeProvider
        {
            private readonly IReadOnlyList<TypeInfo> _types;

            public ExplicitControllerApplicationPart(params Type[] controllerTypes)
            {
                _types = controllerTypes.Select(t => t.GetTypeInfo()).ToList();
            }

            public override string Name => nameof(ExplicitControllerApplicationPart);

            public IEnumerable<TypeInfo> Types => _types;
        }
    }
}
