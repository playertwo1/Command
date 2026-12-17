using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Services;
using Command.Services.Tuya;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    /// <summary>
    /// Testes de paralelismo limitado, narrowing de lock e cancelamento seguro na revogacao da Tuya.
    /// </summary>
    public class TuyaConcurrencyTests
    {
        private const string RefreshTokenValue = "ref-concurrency-1234567890";

        private static (TuyaService Service, string ConfigPath, string TempDirectory) CreateService(
            HttpMessageHandler handler,
            TuyaToken? tokenOverride = null)
        {
            var hubMock = new Mock<IHubContext<DeckHub>>();
            var clientsMock = new Mock<IHubClients>();
            clientsMock.Setup(c => c.All).Returns(new Mock<IClientProxy>().Object);
            hubMock.Setup(h => h.Clients).Returns(clientsMock.Object);

            var httpFactory = new Mock<IHttpClientFactory>();
            httpFactory.Setup(f => f.CreateClient("tuya")).Returns(new HttpClient(handler));

            var tempDirectory = Path.Combine(Path.GetTempPath(), "Command.Tests", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDirectory);
            var configPath = Path.Combine(tempDirectory, "tuya.json");

            var token = tokenOverride ?? new TuyaToken
            {
                AccessToken = "acc-concurrency",
                RefreshToken = RefreshTokenValue,
                Uid = "u-concurrency",
                Endpoint = "https://tuya.invalid",
                IssuedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                ExpiresInSeconds = 3600,
            };

            File.WriteAllText(configPath, JsonSerializer.Serialize(new TuyaConfig
            {
                UserCode = "user-concurrency",
                Token = token,
            }));

            var service = new TuyaService(NullLogger<TuyaService>.Instance, hubMock.Object, httpFactory.Object, configPath);
            return (service, configPath, tempDirectory);
        }

        private static object? GetPrivateField(object target, string fieldName)
            => target.GetType().GetField(fieldName, BindingFlags.NonPublic | BindingFlags.Instance)!.GetValue(target);

        private static HttpResponseMessage BuildEncryptedResponse(HttpRequestMessage request, string refreshToken, object resultObj)
        {
            var rid = string.Join("", request.Headers.GetValues("X-requestId"));
            var sid = string.Join("", request.Headers.GetValues("X-sid"));
            var hashKey = TuyaCrypto.HashKey(rid, refreshToken);
            var secret = TuyaCrypto.GenerateSecret(rid, sid, hashKey);

            var resultJson = JsonSerializer.Serialize(resultObj);
            var encryptedResult = TuyaCrypto.Encrypt(resultJson, secret);
            var envelope = JsonSerializer.Serialize(new { success = true, result = encryptedResult });

            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(envelope, Encoding.UTF8, "application/json"),
            };
        }

        private static string DecryptQueryHomeId(HttpRequestMessage request, string refreshToken)
        {
            var query = request.RequestUri!.Query;
            const string prefix = "?encdata=";
            if (!query.StartsWith(prefix, StringComparison.Ordinal)) return "";
            var enc = Uri.UnescapeDataString(query[prefix.Length..]);
            var rid = string.Join("", request.Headers.GetValues("X-requestId"));
            var sid = string.Join("", request.Headers.GetValues("X-sid"));
            var hashKey = TuyaCrypto.HashKey(rid, refreshToken);
            var secret = TuyaCrypto.GenerateSecret(rid, sid, hashKey);
            var json = TuyaCrypto.Decrypt(enc, secret);
            using var doc = JsonDocument.Parse(json);
            return doc.RootElement.GetProperty("homeId").GetString() ?? "";
        }

        private static object BuildMockDiscoveryPayload(string path, string homeIdFromQuery, int homesCount, int devicesPerHome)
        {
            if (path == "/v1.0/m/life/users/homes")
            {
                return Enumerable.Range(1, homesCount)
                    .Select(h => (object)new { ownerId = $"h{h}", name = $"Casa {h}" })
                    .ToArray();
            }

            if (path.StartsWith("/v1.0/m/life/homes/", StringComparison.Ordinal) && path.EndsWith("/rooms", StringComparison.Ordinal))
            {
                var homeId = path.Split('/')[5];
                return new
                {
                    rooms = new object[]
                    {
                        new { room_id = $"{homeId}_r1", name = $"Sala {homeId}" },
                        new { room_id = $"{homeId}_r2", name = $"Quarto {homeId}" },
                    },
                };
            }

            if (path == "/v1.0/m/life/ha/home/devices")
            {
                var list = new List<object>();
                for (int d = 1; d <= devicesPerHome; d++)
                {
                    var isLight = d % 2 == 1;
                    list.Add(new
                    {
                        id = $"{homeIdFromQuery}_dev{d}",
                        name = $"Device {homeIdFromQuery}-{d}",
                        category = isLight ? "dj" : "cz",
                        product_name = isLight ? "Lampada" : "Tomada",
                        room_id = d % 2 == 1 ? $"{homeIdFromQuery}_r1" : $"{homeIdFromQuery}_r2",
                        online = true,
                        status = new object[] { new { code = isLight ? "switch_led" : "switch_1", value = true } },
                    });
                }
                // Categoria bloqueada deve continuar sendo ignorada sem chamadas extras de enriquecimento.
                list.Add(new { id = $"{homeIdFromQuery}_cam", name = "Camera", category = "sp", room_id = $"{homeIdFromQuery}_r1", online = true });
                return list.ToArray();
            }

            if (path.EndsWith("/specifications", StringComparison.Ordinal))
            {
                return new
                {
                    functions = new object[]
                    {
                        new { code = "switch_led", type = "Boolean", values = "{}" },
                        new { code = "switch_1", type = "Boolean", values = "{}" },
                        new { code = "bright_value_v2", type = "Integer", values = "{\"min\":10,\"max\":1000}" },
                        new { code = "child_lock", type = "Boolean", values = "{}" },
                    },
                };
            }

            if (path.EndsWith("/status", StringComparison.Ordinal))
            {
                return new
                {
                    dpStatusRelationDTOS = new object[]
                    {
                        new { supportLocal = true, dpId = 20, statusCode = "switch_led" },
                    },
                };
            }

            if (path.EndsWith("/custom-type", StringComparison.Ordinal))
                return false;

            return new { };
        }

        [Fact]
        public async Task RefreshDevicesAsync_paraleliza_com_limite_4_e_acelera_mais_de_3x()
        {
            const int homesCount = 2;
            const int devicesPerHome = 6;
            const int simulatedLatencyMs = 60;

            int inFlight = 0;
            int peakConcurrency = 0;
            int discoveryRequests = 0;
            bool measureLatency = false;

            var handler = new AsyncScriptedHandler(async (request, ct) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path == "/v1.0/m/life/ha/access/config")
                    return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);

                if (measureLatency)
                {
                    Interlocked.Increment(ref discoveryRequests);
                    var current = Interlocked.Increment(ref inFlight);
                    int observed;
                    do
                    {
                        observed = peakConcurrency;
                        if (current <= observed) break;
                    }
                    while (Interlocked.CompareExchange(ref peakConcurrency, current, observed) != observed);

                    try
                    {
                        await Task.Delay(simulatedLatencyMs, ct);
                    }
                    finally
                    {
                        Interlocked.Decrement(ref inFlight);
                    }
                }

                var homeId = path == "/v1.0/m/life/ha/home/devices"
                    ? DecryptQueryHomeId(request, RefreshTokenValue)
                    : "";
                var payload = BuildMockDiscoveryPayload(path, homeId, homesCount, devicesPerHome);
                return BuildEncryptedResponse(request, RefreshTokenValue, payload);
            });

            var (service, _, tempDirectory) = CreateService(handler);
            try
            {
                await service.ConnectAsync();

                measureLatency = true;
                var sw = Stopwatch.StartNew();
                await service.RefreshDevicesAsync();
                sw.Stop();

                // 1 homes + 2*(rooms + devices) + 12*(spec + status + custom-type) = 41 chamadas.
                Assert.Equal(41, discoveryRequests);
                Assert.InRange(peakConcurrency, 2, TuyaDeviceRepository.DefaultMaxConcurrency);
                Assert.Equal(TuyaDeviceRepository.DefaultMaxConcurrency, peakConcurrency);

                var sequentialBaselineMs = discoveryRequests * simulatedLatencyMs; // 2460 ms
                var speedup = (double)sequentialBaselineMs / Math.Max(1, sw.ElapsedMilliseconds);
                Assert.True(speedup >= 3.0,
                    $"Expected >= 3.0x speedup over sequential baseline ({sequentialBaselineMs} ms), got {sw.ElapsedMilliseconds} ms ({speedup:F2}x).");

                var devices = service.Devices;
                Assert.Equal(homesCount * devicesPerHome, devices.Count);
                Assert.DoesNotContain(devices, d => d.Id.EndsWith("_cam", StringComparison.Ordinal));

                var sampleLight = Assert.Single(devices, d => d.Id == "h1_dev1");
                Assert.Equal("h1", sampleLight.HomeId);
                Assert.Equal("Casa 1", sampleLight.HomeName);
                Assert.Equal("h1_r1", sampleLight.RoomId);
                Assert.Equal("Sala h1", sampleLight.RoomName);
                Assert.True(sampleLight.SupportLocal);
                Assert.Equal("switch_led", sampleLight.DpIdToCode["20"]);
                Assert.True(sampleLight.Functions.ContainsKey("switch_led"));
                Assert.True(sampleLight.Functions.ContainsKey("bright_value_v2"));
                Assert.False(sampleLight.Functions.ContainsKey("child_lock"));

                var samplePlug = Assert.Single(devices, d => d.Id == "h2_dev2");
                Assert.Equal("h2", samplePlug.HomeId);
                Assert.Equal("Casa 2", samplePlug.HomeName);
                Assert.Equal("Quarto h2", samplePlug.RoomName);
                Assert.True(samplePlug.Functions.ContainsKey("switch_1"));
                Assert.False(samplePlug.Functions.ContainsKey("bright_value_v2"));
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task RevokeAsync_nao_espera_refresh_em_andamento_e_descarta_resposta_tardia()
        {
            var refreshBlocked = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseLateResponse = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var cancellationObserved = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            bool blockNextHomesCall = false;

            var handler = new AsyncScriptedHandler(async (request, ct) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path == "/v1.0/m/life/ha/access/config")
                    return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);

                if (blockNextHomesCall && path == "/v1.0/m/life/users/homes")
                {
                    blockNextHomesCall = false;
                    using var reg = ct.Register(() => cancellationObserved.TrySetResult());
                    refreshBlocked.TrySetResult();
                    // Ignora intencionalmente o ct no aguardo para simular resposta tardia que
                    // chega depois de RevokeAsync retornar.
                    await releaseLateResponse.Task;
                }

                var homeId = path == "/v1.0/m/life/ha/home/devices"
                    ? DecryptQueryHomeId(request, RefreshTokenValue)
                    : "";
                var payload = BuildMockDiscoveryPayload(path, homeId, homesCount: 1, devicesPerHome: 2);
                return BuildEncryptedResponse(request, RefreshTokenValue, payload);
            });

            var (service, configPath, tempDirectory) = CreateService(handler);
            try
            {
                await service.ConnectAsync();
                Assert.Equal(2, service.Devices.Count);
                Assert.NotNull(GetPrivateField(service, "_mqtt"));

                blockNextHomesCall = true;
                var refreshTask = service.RefreshDevicesAsync();
                await refreshBlocked.Task.WaitAsync(TimeSpan.FromSeconds(5));

                // RevokeAsync deve concluir imediatamente enquanto a chamada HTTP ainda esta travada.
                await service.RevokeAsync().WaitAsync(TimeSpan.FromSeconds(2));

                // O token da requisicao em andamento deve ter sido cancelado imediatamente.
                await cancellationObserved.Task.WaitAsync(TimeSpan.FromSeconds(2));
                Assert.False(service.Connected);
                Assert.False(File.Exists(configPath));
                Assert.Empty(service.Devices);
                Assert.Null(GetPrivateField(service, "_mqtt"));

                // Libera a resposta tardia: ela deve ser descartada sem repovoar _devices nem reiniciar _mqtt.
                releaseLateResponse.TrySetResult();
                await refreshTask.WaitAsync(TimeSpan.FromSeconds(5));

                Assert.False(service.Connected);
                Assert.Empty(service.Devices);
                Assert.Null(GetPrivateField(service, "_mqtt"));
                var homes = (List<TuyaHome>)GetPrivateField(service, "_homes")!;
                Assert.Empty(homes);
            }
            finally
            {
                releaseLateResponse.TrySetResult();
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task RevokeAsync_cancela_requisicao_em_andamento_imediatamente()
        {
            var refreshBlocked = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            bool blockNextHomesCall = false;

            var handler = new AsyncScriptedHandler(async (request, ct) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path == "/v1.0/m/life/ha/access/config")
                    return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);

                if (blockNextHomesCall && path == "/v1.0/m/life/users/homes")
                {
                    blockNextHomesCall = false;
                    refreshBlocked.TrySetResult();
                    await Task.Delay(Timeout.InfiniteTimeSpan, ct);
                }

                var homeId = path == "/v1.0/m/life/ha/home/devices"
                    ? DecryptQueryHomeId(request, RefreshTokenValue)
                    : "";
                var payload = BuildMockDiscoveryPayload(path, homeId, homesCount: 1, devicesPerHome: 2);
                return BuildEncryptedResponse(request, RefreshTokenValue, payload);
            });

            var (service, _, tempDirectory) = CreateService(handler);
            try
            {
                await service.ConnectAsync();
                blockNextHomesCall = true;

                var refreshTask = service.RefreshDevicesAsync();
                await refreshBlocked.Task.WaitAsync(TimeSpan.FromSeconds(5));

                await service.RevokeAsync().WaitAsync(TimeSpan.FromSeconds(2));
                await refreshTask.WaitAsync(TimeSpan.FromSeconds(2));

                Assert.False(service.Connected);
                Assert.Empty(service.Devices);
                Assert.Null(GetPrivateField(service, "_mqtt"));
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task RefreshDevicesAsync_concorrentes_deduplicam_chamadas_na_nuvem()
        {
            var firstRefreshEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseRefresh = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            bool gateNextHomesCall = false;
            int homesCallsDuringWave = 0;

            var handler = new AsyncScriptedHandler(async (request, ct) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path == "/v1.0/m/life/ha/access/config")
                    return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);

                if (gateNextHomesCall && path == "/v1.0/m/life/users/homes")
                {
                    Interlocked.Increment(ref homesCallsDuringWave);
                    firstRefreshEntered.TrySetResult();
                    await releaseRefresh.Task.WaitAsync(ct);
                }

                var homeId = path == "/v1.0/m/life/ha/home/devices"
                    ? DecryptQueryHomeId(request, RefreshTokenValue)
                    : "";
                var payload = BuildMockDiscoveryPayload(path, homeId, homesCount: 1, devicesPerHome: 2);
                return BuildEncryptedResponse(request, RefreshTokenValue, payload);
            });

            var (service, _, tempDirectory) = CreateService(handler);
            try
            {
                await service.ConnectAsync();

                gateNextHomesCall = true;
                var first = service.RefreshDevicesAsync();
                await firstRefreshEntered.Task.WaitAsync(TimeSpan.FromSeconds(5));

                var overlapping = Enumerable.Range(0, 4).Select(_ => service.RefreshDevicesAsync()).ToArray();
                releaseRefresh.TrySetResult();

                await Task.WhenAll(overlapping.Prepend(first)).WaitAsync(TimeSpan.FromSeconds(5));

                Assert.Equal(1, homesCallsDuringWave);
                Assert.Equal(2, service.Devices.Count);
            }
            finally
            {
                releaseRefresh.TrySetResult();
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task QueryDevicesAsync_degrada_falhas_parciais_de_comodos_specs_e_strategy()
        {
            var token = new TuyaToken
            {
                AccessToken = "acc-partial",
                RefreshToken = RefreshTokenValue,
                Uid = "u1",
                Endpoint = "https://tuya.invalid",
                IssuedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                ExpiresInSeconds = 3600,
            };

            var handler = new AsyncScriptedHandler((request, _) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path == "/v1.0/m/life/homes/h1/rooms")
                    return Task.FromResult(new HttpResponseMessage(HttpStatusCode.InternalServerError));
                if (path == "/v1.1/m/life/h1_dev1/specifications")
                    return Task.FromResult(new HttpResponseMessage(HttpStatusCode.InternalServerError));
                if (path == "/v1.0/m/life/devices/h1_dev2/status")
                    return Task.FromResult(new HttpResponseMessage(HttpStatusCode.InternalServerError));
                if (path == "/v1.0/m/life/ha/h1_dev3/code/custom-type")
                    return Task.FromResult(new HttpResponseMessage(HttpStatusCode.InternalServerError));

                var homeId = path == "/v1.0/m/life/ha/home/devices"
                    ? DecryptQueryHomeId(request, RefreshTokenValue)
                    : "";
                var payload = BuildMockDiscoveryPayload(path, homeId, homesCount: 1, devicesPerHome: 3);
                return Task.FromResult(BuildEncryptedResponse(request, RefreshTokenValue, payload));
            });

            var api = new TuyaApiClient(new HttpClient(handler), NullLogger.Instance, token, "HA_fake");
            var repo = new TuyaDeviceRepository(api, NullLogger.Instance);

            var devices = await repo.QueryDevicesAsync("h1", "Casa 1");

            Assert.Equal(3, devices.Count);

            var dev1 = Assert.Single(devices, d => d.Id == "h1_dev1");
            Assert.Null(dev1.RoomName); // rooms falhou: degrada sem quebrar
            Assert.Empty(dev1.Functions); // specifications falhou: degrada sem quebrar
            Assert.True(dev1.SupportLocal); // strategy continuou funcionando

            var dev2 = Assert.Single(devices, d => d.Id == "h1_dev2");
            Assert.NotEmpty(dev2.Functions); // specifications funcionou
            Assert.False(dev2.SupportLocal); // strategy falhou: mantem default false

            var dev3 = Assert.Single(devices, d => d.Id == "h1_dev3");
            Assert.NotEmpty(dev3.Functions);
            Assert.True(dev3.SupportLocal); // custom-type falhou: mantem supportLocal=true
        }

        [Fact]
        public async Task ConnectAsync_falha_reseta_api_e_repo_para_permitir_nova_tentativa()
        {
            bool failNextHomes = true;

            var handler = new AsyncScriptedHandler((request, _) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path == "/v1.0/m/life/ha/access/config")
                    return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));

                if (failNextHomes && path == "/v1.0/m/life/users/homes")
                {
                    failNextHomes = false;
                    return Task.FromResult(new HttpResponseMessage(HttpStatusCode.BadGateway));
                }

                var homeId = path == "/v1.0/m/life/ha/home/devices"
                    ? DecryptQueryHomeId(request, RefreshTokenValue)
                    : "";
                var payload = BuildMockDiscoveryPayload(path, homeId, homesCount: 1, devicesPerHome: 2);
                return Task.FromResult(BuildEncryptedResponse(request, RefreshTokenValue, payload));
            });

            var (service, _, tempDirectory) = CreateService(handler);
            try
            {
                await Assert.ThrowsAsync<TuyaApiException>(() => service.ConnectAsync());
                Assert.False(service.Connected);
                Assert.Null(GetPrivateField(service, "_api"));
                Assert.Null(GetPrivateField(service, "_repo"));

                // Proxima tentativa (ex.: TuyaAutoConnect) deve conectar normalmente.
                await service.ConnectAsync();
                Assert.True(service.Connected);
                Assert.Equal(2, service.Devices.Count);
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task Chamadas_paralelas_com_token_expirado_disparam_no_maximo_uma_renovacao()
        {
            const string newRefreshToken = "ref-rotated-9876543210";
            int tokenRefreshCalls = 0;

            var expiredToken = new TuyaToken
            {
                AccessToken = "acc-expired",
                RefreshToken = RefreshTokenValue,
                Uid = "u-refresh",
                Endpoint = "https://tuya.invalid",
                IssuedAt = DateTimeOffset.UtcNow.AddHours(-2).ToUnixTimeMilliseconds(),
                ExpiresInSeconds = 3600,
            };

            var handler = new AsyncScriptedHandler(async (request, ct) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path == "/v1.0/m/token/" + RefreshTokenValue)
                {
                    Interlocked.Increment(ref tokenRefreshCalls);
                    await Task.Delay(50, ct);
                    return BuildEncryptedResponse(request, RefreshTokenValue, new
                    {
                        accessToken = "acc-fresh",
                        refreshToken = newRefreshToken,
                        uid = "u-refresh",
                        expireTime = 7200L,
                    });
                }

                var homeId = path == "/v1.0/m/life/ha/home/devices"
                    ? DecryptQueryHomeId(request, newRefreshToken)
                    : "";
                var payload = BuildMockDiscoveryPayload(path, homeId, homesCount: 2, devicesPerHome: 3);
                return BuildEncryptedResponse(request, newRefreshToken, payload);
            });

            var api = new TuyaApiClient(new HttpClient(handler), NullLogger.Instance, expiredToken, "HA_fake");
            var repo = new TuyaDeviceRepository(api, NullLogger.Instance);

            var tasks = new[]
            {
                repo.QueryDevicesAsync("h1", "Casa 1"),
                repo.QueryDevicesAsync("h2", "Casa 2"),
            };

            var results = await Task.WhenAll(tasks);

            Assert.Equal(1, tokenRefreshCalls);
            Assert.Equal(3, results[0].Count);
            Assert.Equal(3, results[1].Count);
        }

        private sealed class AsyncScriptedHandler : HttpMessageHandler
        {
            private readonly Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> _handler;

            public AsyncScriptedHandler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> handler)
                => _handler = handler;

            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
                => _handler(request, cancellationToken);
        }
    }
}
