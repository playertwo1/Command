using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Hubs;
using Command.Services;
using Command.Services.Tuya;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    /// <summary>Politica de dispositivos/DPs seguros, agrupamento por comodo e revogacao local com fixtures/fakes.</summary>
    public class TuyaPolicyAndRoomTests
    {
        [Theory]
        [InlineData("dj", true)]
        [InlineData("dd", true)]
        [InlineData("dc", true)]
        [InlineData("cz", true)]
        [InlineData("pc", true)]
        [InlineData("kg", true)]
        [InlineData("sp", false)]      // camera
        [InlineData("ms", false)]      // fechadura
        [InlineData("jtmspro", false)] // fechadura
        [InlineData("mk", false)]      // fechadura
        [InlineData("", false)]
        [InlineData(null, false)]
        public void Categoria_permite_somente_luz_e_tomada(string? category, bool expected)
        {
            Assert.Equal(expected, TuyaDevicePolicy.IsAllowedCategory(category));
        }

        [Theory]
        [InlineData("switch_led", "Boolean", true)]
        [InlineData("switch_1", "Boolean", true)]
        [InlineData("switch_usb1", "Boolean", true)]
        [InlineData("bright_value_v2", "Integer", true)]
        [InlineData("bright_value", "Integer", true)]
        [InlineData("temp_value_v2", "Integer", true)]
        [InlineData("colour_data_v2", "Json", true)]
        [InlineData("work_mode", "Enum", true)]
        [InlineData("child_lock", "Boolean", false)]
        [InlineData("unlock_ble", "Boolean", false)]
        [InlineData("countdown_1", "Integer", false)]
        [InlineData("ptz_control", "Enum", false)]
        [InlineData("record_switch", "Boolean", false)]
        [InlineData("bright_mode", "Enum", false)]
        [InlineData("arbitrary_dp", "String", false)]
        [InlineData("arbitrary_raw", "Raw", false)]
        public void Funcao_permite_somente_dps_seguros(string code, string type, bool expected)
        {
            var fn = new TuyaFunction { Type = type, Values = "{}" };
            Assert.Equal(expected, TuyaDevicePolicy.IsAllowedFunction(code, fn));
        }

        [Fact]
        public async Task Coordenador_recusa_camera_fechadura_e_dp_arbitrario_sem_enviar()
        {
            var g = new FakeTuyaGateway();
            g.Devices["cam1"] = new TuyaDevice
            {
                Id = "cam1",
                Name = "Camera",
                Category = "sp",
                Online = true,
                Functions = { ["switch_1"] = new TuyaFunction { Type = "Boolean" } },
            };
            g.Devices["plug1"] = new TuyaDevice
            {
                Id = "plug1",
                Name = "Tomada",
                Category = "cz",
                Online = true,
                Functions =
                {
                    ["switch_1"] = new TuyaFunction { Type = "Boolean" },
                    ["child_lock"] = new TuyaFunction { Type = "Boolean" },
                },
            };

            var coord = new TuyaCommandCoordinator(g, TimeSpan.FromMilliseconds(200));

            var camRes = await coord.ToggleAsync("cam1", "switch_1");
            Assert.Equal(TuyaButtonPhase.Failed, camRes.Phase);
            Assert.Equal("unsupported-device", camRes.Reason);

            var dpRes = await coord.SetAsync("plug1", "child_lock", true);
            Assert.Equal(TuyaButtonPhase.Failed, dpRes.Phase);
            Assert.Equal("unsupported", dpRes.Reason);

            var brightRes = await coord.SetBrightnessAsync("plug1", 50);
            Assert.Equal(TuyaButtonPhase.Failed, brightRes.Phase);
            Assert.Equal("unsupported", brightRes.Reason);

            Assert.Equal(0, g.Sent);
        }

        [Fact]
        public async Task Repositorio_agrupa_por_comodo_e_filtra_categorias_e_dps_inseguros()
        {
            var token = new TuyaToken
            {
                AccessToken = "acc-fake",
                RefreshToken = "ref-fake-1234567890",
                Uid = "u1",
                Endpoint = "https://tuya.invalid",
                IssuedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                ExpiresInSeconds = 3600,
            };

            var requestedPaths = new List<string>();
            var handler = new FakeTuyaHttpHandler(token.RefreshToken, path =>
            {
                requestedPaths.Add(path);
                if (path == "/v1.0/m/life/homes/h1/rooms")
                    return new object[] { new { room_id = 101, name = "Sala" }, new { room_id = 102, name = "Escritorio" } };

                if (path == "/v1.0/m/life/ha/home/devices")
                    return new object[]
                    {
                        new { id = "light1", name = "Luminaria", category = "dj", room_id = 101, online = true, status = new[] { new { code = "switch_led", value = true } } },
                        new { id = "plug1", name = "Regua PC", category = "pc", room_name = "Escritorio", online = true, status = new[] { new { code = "switch_1", value = false } } },
                        new { id = "cam1", name = "Camera Entrada", category = "sp", room_id = 101, online = true },
                        new { id = "lock1", name = "Fechadura", category = "ms", room_id = 101, online = true },
                    };

                if (path.EndsWith("/specifications", StringComparison.Ordinal))
                    return new
                    {
                        functions = new object[]
                        {
                            new { code = "switch_led", type = "Boolean", values = "{}" },
                            new { code = "switch_1", type = "Boolean", values = "{}" },
                            new { code = "bright_value_v2", type = "Integer", values = "{\"min\":10,\"max\":1000}" },
                            new { code = "child_lock", type = "Boolean", values = "{}" },
                            new { code = "countdown_1", type = "Integer", values = "{\"min\":0,\"max\":86400}" },
                            new { code = "custom_raw", type = "Raw", values = "{}" },
                        }
                    };

                if (path.EndsWith("/status", StringComparison.Ordinal))
                    return new { dpStatusRelationDTOS = Array.Empty<object>() };

                if (path.EndsWith("/custom-type", StringComparison.Ordinal))
                    return false;

                return new { };
            });

            var http = new HttpClient(handler);
            var api = new TuyaApiClient(http, NullLogger.Instance, token, "HA_fake");
            var repo = new TuyaDeviceRepository(api, NullLogger.Instance);

            var devices = await repo.QueryDevicesAsync("h1", "Casa");

            Assert.Equal(2, devices.Count);
            Assert.DoesNotContain(devices, d => d.Id is "cam1" or "lock1");
            Assert.DoesNotContain(requestedPaths, p => p.Contains("cam1") || p.Contains("lock1"));

            var light = Assert.Single(devices, d => d.Id == "light1");
            Assert.Equal("Casa", light.HomeName);
            Assert.Equal("101", light.RoomId);
            Assert.Equal("Sala", light.RoomName);
            Assert.True(light.Functions.ContainsKey("switch_led"));
            Assert.True(light.Functions.ContainsKey("bright_value_v2"));
            Assert.False(light.Functions.ContainsKey("child_lock"));
            Assert.False(light.Functions.ContainsKey("countdown_1"));
            Assert.False(light.Functions.ContainsKey("custom_raw"));

            var plug = Assert.Single(devices, d => d.Id == "plug1");
            Assert.Equal("Escritorio", plug.RoomName);
        }

        [Fact]
        public async Task Controller_recusa_comando_desconhecido_e_restringe_revoke_a_localhost()
        {
            var hubMock = new Mock<IHubContext<DeckHub>>();
            var clientsMock = new Mock<IHubClients>();
            var proxyMock = new Mock<IClientProxy>();
            clientsMock.Setup(c => c.All).Returns(proxyMock.Object);
            hubMock.Setup(h => h.Clients).Returns(clientsMock.Object);

            var httpFactory = new Mock<IHttpClientFactory>();
            httpFactory.Setup(f => f.CreateClient("tuya")).Returns(new HttpClient());

            var service = new TuyaService(NullLogger<TuyaService>.Instance, hubMock.Object, httpFactory.Object);
            var controller = new TuyaController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() }
            };

            var badCmd = await controller.Command(new TuyaController.CommandDto
            {
                DeviceId = "inexistente",
                Code = "unlock_ble",
                Value = true,
            });
            Assert.IsType<BadRequestObjectResult>(badCmd);

            controller.ControllerContext.HttpContext.Connection.RemoteIpAddress = IPAddress.Parse("192.168.1.50");
            var remoteRevoke = await controller.Revoke();
            var forbidden = Assert.IsType<ObjectResult>(remoteRevoke);
            Assert.Equal(403, forbidden.StatusCode);

            controller.ControllerContext.HttpContext.Connection.RemoteIpAddress = IPAddress.Loopback;
            var localRevoke = await controller.Revoke();
            Assert.IsType<OkObjectResult>(localRevoke);
        }

        private sealed class FakeTuyaHttpHandler : HttpMessageHandler
        {
            private readonly string _refreshToken;
            private readonly Func<string, object> _responder;

            public FakeTuyaHttpHandler(string refreshToken, Func<string, object> responder)
            {
                _refreshToken = refreshToken;
                _responder = responder;
            }

            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
            {
                var rid = string.Join("", request.Headers.GetValues("X-requestId"));
                var sid = string.Join("", request.Headers.GetValues("X-sid"));
                var hashKey = TuyaCrypto.HashKey(rid, _refreshToken);
                var secret = TuyaCrypto.GenerateSecret(rid, sid, hashKey);

                var path = request.RequestUri!.AbsolutePath;
                var resultObj = _responder(path);
                var resultJson = JsonSerializer.Serialize(resultObj);
                var encryptedResult = TuyaCrypto.Encrypt(resultJson, secret);

                var envelope = JsonSerializer.Serialize(new { success = true, result = encryptedResult });
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent(envelope, Encoding.UTF8, "application/json"),
                });
            }
        }
    }
}
