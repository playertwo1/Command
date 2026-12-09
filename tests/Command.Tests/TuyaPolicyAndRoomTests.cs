using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Linq;
using System.Net.Http;
using System.Reflection;
using System.Security.Claims;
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
        [InlineData("dj", "switch_led", "Boolean", true)]
        [InlineData("cz", "switch_1", "Boolean", true)]
        [InlineData("pc", "switch_usb1", "Boolean", true)]
        [InlineData("dj", "bright_value_v2", "Integer", true)]
        [InlineData("dj", "bright_value", "Integer", true)]
        [InlineData("dj", "temp_value_v2", "Integer", true)]
        [InlineData("dj", "colour_data_v2", "Json", true)]
        [InlineData("dj", "work_mode", "Enum", true)]
        [InlineData("cz", "bright_value", "Integer", false)]
        [InlineData("cz", "child_lock", "Boolean", false)]
        [InlineData("ms", "switch_led", "Boolean", false)]
        [InlineData("ms", "unlock_ble", "Boolean", false)]
        [InlineData("dj", "countdown_1", "Integer", false)]
        [InlineData("dj", "ptz_control", "Enum", false)]
        [InlineData("dj", "record_switch", "Boolean", false)]
        [InlineData("dj", "bright_mode", "Enum", false)]
        [InlineData("dj", "arbitrary_dp", "String", false)]
        [InlineData("dj", "arbitrary_raw", "Raw", false)]
        public void Funcao_permite_somente_dps_seguros(string category, string code, string type, bool expected)
        {
            var fn = new TuyaFunction { Type = type, Values = "{}" };
            Assert.Equal(expected, TuyaDevicePolicy.IsAllowedFunction(category, code, fn));
        }

        [Theory]
        [InlineData("{\"min\":10,\"max\":1000,\"step\":10}", 10, true)]
        [InlineData("{\"min\":10,\"max\":1000,\"step\":10}", 1000, true)]
        [InlineData("{\"min\":10,\"max\":1000,\"step\":10}", 1001, false)]
        [InlineData("{\"min\":10,\"max\":1000,\"step\":10}", 15, false)]
        public void Integer_valida_faixa_e_step_declarados(string values, int value, bool expected)
        {
            var device = new TuyaDevice { Category = "dj", Functions = { ["bright_value"] = new TuyaFunction { Type = "Integer", Values = values } } };
            Assert.Equal(expected, TuyaDevicePolicy.TryPrepareCommand(device, "bright_value", value,
                out _, out _));
        }

        [Fact]
        public void Comando_booleano_rejeita_valor_de_tipo_incompativel()
        {
            var device = new TuyaDevice { Category = "cz", Functions = { ["switch_1"] = new TuyaFunction { Type = "Boolean" } } };
            Assert.False(TuyaDevicePolicy.TryPrepareCommand(device, "switch_1", new { arbitrary = true },
                out _, out _));
        }

        [Fact]
        public void Cor_aceita_somente_hsv_limitado_e_sem_campos_extras()
        {
            var device = new TuyaDevice
            {
                Category = "dj",
                Functions = { ["colour_data_v2"] = new TuyaFunction { Type = "Json" } },
            };
            var valid = JsonSerializer.Deserialize<object>("{\"h\":360,\"s\":1000,\"v\":0}");
            var extra = JsonSerializer.Deserialize<object>("{\"h\":1,\"s\":2,\"v\":3,\"switch\":true}");

            Assert.True(TuyaDevicePolicy.TryPrepareCommand(device, "colour_data_v2", valid, out _, out _));
            Assert.False(TuyaDevicePolicy.TryPrepareCommand(device, "colour_data_v2", extra, out _, out _));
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
                    return new { rooms = new object[] { new { room_id = 101, name = "Sala" }, new { room_id = 102, name = "Escritorio" } } };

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

            var tempDirectory = Path.Combine(Path.GetTempPath(), "Command.Tests", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDirectory);
            var configPath = Path.Combine(tempDirectory, "tuya.json");
            File.WriteAllText(configPath, JsonSerializer.Serialize(new TuyaConfig
            {
                UserCode = "fixture-user",
                Token = new TuyaToken
                {
                    AccessToken = "fixture-access-token",
                    RefreshToken = "fixture-refresh-token",
                    Uid = "fixture-user",
                    Endpoint = "https://tuya.invalid",
                },
            }));

            TuyaService? service = null;
            try
            {
                service = new TuyaService(NullLogger<TuyaService>.Instance, hubMock.Object, httpFactory.Object, configPath);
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
                Assert.True(File.Exists(configPath));

                controller.ControllerContext.HttpContext.Connection.RemoteIpAddress = IPAddress.Loopback;
                var localRevoke = await controller.Revoke();
                Assert.IsType<OkObjectResult>(localRevoke);
                Assert.False(File.Exists(configPath));
                using var state = JsonDocument.Parse(JsonSerializer.Serialize(service.GetStatePayload()));
                Assert.False(state.RootElement.GetProperty("paired").GetBoolean());
            }
            finally
            {
                if (service != null) await service.DisposeAsync();
                if (Directory.Exists(tempDirectory)) Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task Revogacao_retorna_erro_se_armazenamento_nao_puder_ser_removido()
        {
            var hubMock = new Mock<IHubContext<DeckHub>>();
            var clientsMock = new Mock<IHubClients>();
            var proxyMock = new Mock<IClientProxy>();
            clientsMock.Setup(c => c.All).Returns(proxyMock.Object);
            hubMock.Setup(h => h.Clients).Returns(clientsMock.Object);
            var httpFactory = new Mock<IHttpClientFactory>();
            httpFactory.Setup(f => f.CreateClient("tuya")).Returns(new HttpClient());

            var tempDirectory = Path.Combine(Path.GetTempPath(), "Command.Tests", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDirectory);
            await using var service = new TuyaService(NullLogger<TuyaService>.Instance, hubMock.Object,
                httpFactory.Object, tempDirectory);
            var controller = new TuyaController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() },
            };
            controller.ControllerContext.HttpContext.Connection.RemoteIpAddress = IPAddress.Loopback;

            try
            {
                var result = await controller.Revoke();
                var error = Assert.IsType<ObjectResult>(result);
                Assert.Equal(500, error.StatusCode);
                using var state = JsonDocument.Parse(JsonSerializer.Serialize(service.GetStatePayload()));
                Assert.False(state.RootElement.GetProperty("paired").GetBoolean());
            }
            finally
            {
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        // ---------- Valores e specs malformados: recusa segura, nunca excecao ----------

        private static TuyaDevice LightWith(string code, string type, string? values) => new()
        {
            Id = "light1",
            Category = "dj",
            Functions = { [code] = new TuyaFunction { Type = type, Values = values } },
        };

        private static object? Json(string json) => JsonSerializer.Deserialize<object>(json);

        [Theory]
        [InlineData("[1,2]")]                                            // raiz nao e objeto
        [InlineData("\"abc\"")]
        [InlineData("123")]
        [InlineData("null")]
        [InlineData("not json")]
        [InlineData("")]
        [InlineData("{\"min\":\"1\",\"max\":\"10\"}")]                   // limites como texto
        [InlineData("{\"min\":1,\"max\":\"10\"}")]
        [InlineData("{\"min\":null,\"max\":10}")]
        [InlineData("{\"min\":1,\"max\":10,\"step\":\"2\"}")]            // step ilegivel
        [InlineData("{\"min\":1,\"max\":10,\"step\":null}")]
        [InlineData("{\"min\":1,\"max\":10,\"step\":0}")]
        [InlineData("{\"min\":10,\"max\":1}")]                           // faixa invertida
        [InlineData("{\"min\":-79228162514264337593543950335,\"max\":79228162514264337593543950335}")] // estouro do decimal
        public void Integer_com_spec_malformada_recusa_sem_lancar(string values)
        {
            var device = LightWith("bright_value", "Integer", values);

            var ok = TuyaDevicePolicy.TryPrepareCommand(device, "bright_value", 5, out var prepared, out var error);

            Assert.False(ok);
            Assert.Null(prepared);
            Assert.False(string.IsNullOrWhiteSpace(error));
        }

        [Theory]
        [InlineData("\"abc\"")]
        [InlineData("true")]
        [InlineData("null")]
        [InlineData("[1,2]")]
        [InlineData("{\"a\":1}")]
        [InlineData("1e400")]
        [InlineData("1000000000000000000000000000000")]
        public void Integer_com_valor_malformado_recusa_sem_lancar(string rawValue)
        {
            var device = LightWith("bright_value", "Integer", "{\"min\":0,\"max\":100}");

            var ok = TuyaDevicePolicy.TryPrepareCommand(device, "bright_value", Json(rawValue), out var prepared, out var error);

            Assert.False(ok);
            Assert.Null(prepared);
            Assert.False(string.IsNullOrWhiteSpace(error));
        }

        [Theory]
        [InlineData("[1]")]
        [InlineData("\"x\"")]
        [InlineData("{}")]
        [InlineData("{\"range\":\"colour\"}")]
        [InlineData("{\"range\":[1,2]}")]
        [InlineData("{\"range\":null}")]
        public void Enum_com_spec_malformada_recusa_sem_lancar(string values)
        {
            var device = LightWith("work_mode", "Enum", values);

            var ok = TuyaDevicePolicy.TryPrepareCommand(device, "work_mode", "colour", out var prepared, out var error);

            Assert.False(ok);
            Assert.Null(prepared);
            Assert.False(string.IsNullOrWhiteSpace(error));
        }

        [Fact]
        public void Enum_com_spec_valida_aceita_apenas_valor_declarado()
        {
            var device = LightWith("work_mode", "Enum", "{\"range\":[\"white\",\"colour\"]}");

            Assert.True(TuyaDevicePolicy.TryPrepareCommand(device, "work_mode", "colour", out var prepared, out _));
            Assert.Equal("colour", prepared);
            Assert.False(TuyaDevicePolicy.TryPrepareCommand(device, "work_mode", "music", out _, out _));
        }

        [Theory]
        [InlineData("{\"h\":\"1\",\"s\":1,\"v\":1}")]   // componente como texto
        [InlineData("{\"h\":1,\"s\":null,\"v\":1}")]
        [InlineData("{\"h\":{},\"s\":1,\"v\":1}")]
        [InlineData("{\"h\":1,\"s\":[1],\"v\":1}")]
        [InlineData("{\"h\":1,\"s\":2}")]                // faltando v
        [InlineData("[1,2,3]")]
        [InlineData("\"{\\\"h\\\":1}\"")]
        [InlineData("123")]
        [InlineData("null")]
        public void Cor_malformada_recusa_sem_lancar(string rawValue)
        {
            var device = LightWith("colour_data_v2", "Json", null);

            var ok = TuyaDevicePolicy.TryPrepareCommand(device, "colour_data_v2", Json(rawValue), out var prepared, out var error);

            Assert.False(ok);
            Assert.Null(prepared);
            Assert.False(string.IsNullOrWhiteSpace(error));
        }

        [Theory]
        [InlineData("[1]")]
        [InlineData("\"x\"")]
        [InlineData("{\"min\":\"0\",\"max\":\"100\"}")]
        [InlineData("{\"min\":0,\"max\":100,\"step\":\"5\"}")]
        [InlineData("{\"min\":0,\"max\":100,\"step\":0}")]
        [InlineData("{\"min\":0,\"max\":1e30}")]                 // fora do long: nao envia
        [InlineData("{\"min\":-1e30,\"max\":1e30}")]
        [InlineData("")]
        [InlineData(null)]
        public void Brilho_com_faixa_malformada_nao_gera_valor(string? values)
        {
            var fn = new TuyaFunction { Type = "Integer", Values = values };

            Assert.Null(TuyaCommandCoordinator.PercentToRaw(fn, 100));
        }

        private static (TuyaService Service, TuyaController Controller, string ConfigPath, string TempDirectory)
            NewServiceWithSession(HttpMessageHandler? handler = null, bool withSession = true)
        {
            var hubMock = new Mock<IHubContext<DeckHub>>();
            var clientsMock = new Mock<IHubClients>();
            clientsMock.Setup(c => c.All).Returns(new Mock<IClientProxy>().Object);
            hubMock.Setup(h => h.Clients).Returns(clientsMock.Object);
            var httpFactory = new Mock<IHttpClientFactory>();
            httpFactory.Setup(f => f.CreateClient("tuya")).Returns(handler == null ? new HttpClient() : new HttpClient(handler));

            var tempDirectory = Path.Combine(Path.GetTempPath(), "Command.Tests", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDirectory);
            var configPath = Path.Combine(tempDirectory, "tuya.json");
            if (withSession)
            {
                File.WriteAllText(configPath, JsonSerializer.Serialize(new TuyaConfig
                {
                    UserCode = "fixture-user",
                    Token = new TuyaToken
                    {
                        AccessToken = "fixture-access-token",
                        RefreshToken = "fixture-refresh-token",
                        Uid = "fixture-user",
                        Endpoint = "https://tuya.invalid",
                    },
                }));
            }

            var service = new TuyaService(NullLogger<TuyaService>.Instance, hubMock.Object, httpFactory.Object, configPath);
            var controller = new TuyaController(service)
            {
                ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() },
            };
            return (service, controller, configPath, tempDirectory);
        }

        private static void SeedDevice(TuyaService service, TuyaDevice device)
        {
            var field = typeof(TuyaService).GetField("_devices", BindingFlags.NonPublic | BindingFlags.Instance)!;
            ((ConcurrentDictionary<string, TuyaDevice>)field.GetValue(service)!)[device.Id] = device;
        }

        private static bool IsPaired(TuyaService service)
        {
            using var state = JsonDocument.Parse(JsonSerializer.Serialize(service.GetStatePayload()));
            return state.RootElement.GetProperty("paired").GetBoolean();
        }

        private static void Authenticate(TuyaController controller, params Claim[] claims)
            => controller.ControllerContext.HttpContext.User = new ClaimsPrincipal(new ClaimsIdentity(claims, "test"));

        [Fact]
        public async Task Controller_comando_com_spec_malformada_devolve_400_em_vez_de_lancar()
        {
            var (service, controller, _, tempDirectory) = NewServiceWithSession();
            try
            {
                SeedDevice(service, LightWith("bright_value", "Integer", "[1,2]"));
                SeedDevice(service, new TuyaDevice
                {
                    Id = "light2",
                    Category = "dj",
                    Functions = { ["colour_data_v2"] = new TuyaFunction { Type = "Json" } },
                });

                var badSpec = await controller.Command(new TuyaController.CommandDto
                {
                    DeviceId = "light1",
                    Code = "bright_value",
                    Value = Json("5"),
                });
                Assert.IsType<BadRequestObjectResult>(badSpec);

                var badColor = await controller.Command(new TuyaController.CommandDto
                {
                    DeviceId = "light2",
                    Code = "colour_data_v2",
                    Value = Json("{\"h\":\"1\",\"s\":1,\"v\":1}"),
                });
                Assert.IsType<BadRequestObjectResult>(badColor);
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task Repositorio_ignora_entradas_malformadas_sem_derrubar_a_enumeracao()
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
            var handler = new FakeTuyaHttpHandler(token.RefreshToken, path =>
            {
                if (path == "/v1.0/m/life/users/homes")
                    return new object[] { "texto", 5, new { ownerId = "h1", name = "Casa" } };
                if (path == "/v1.0/m/life/homes/h1/rooms")
                    return new { rooms = new object[] { "x", new { room_id = 101, name = "Sala" } } };
                if (path == "/v1.0/m/life/ha/home/devices")
                    return new object[]
                    {
                        "nao-sou-objeto",
                        42,
                        new
                        {
                            id = "light1", name = "Luminaria", category = "dj", room_id = 101, online = true,
                            status = new object[]
                            {
                                "x",
                                new { code = 7, value = true },
                                new { code = "switch_led", value = true },
                            },
                        },
                    };
                if (path.EndsWith("/specifications", StringComparison.Ordinal))
                    return new
                    {
                        functions = new object[]
                        {
                            "x",
                            7,
                            new { code = "switch_led", type = "Boolean", values = "{}" },
                            new { code = "bright_value_v2", type = "Integer", values = 5 },
                        },
                    };
                if (path.EndsWith("/status", StringComparison.Ordinal))
                    return new { dpStatusRelationDTOS = new object[] { "x", new { supportLocal = true, dpId = 20, statusCode = "switch_led" } } };
                if (path.EndsWith("/custom-type", StringComparison.Ordinal))
                    return false;
                return new { };
            });
            var api = new TuyaApiClient(new HttpClient(handler), NullLogger.Instance, token, "HA_fake");
            var repo = new TuyaDeviceRepository(api, NullLogger.Instance);

            var homes = await repo.QueryHomesAsync();
            var home = Assert.Single(homes);
            Assert.Equal("h1", home.Id);

            var devices = await repo.QueryDevicesAsync(home.Id, home.Name);
            var light = Assert.Single(devices);
            Assert.Equal("Sala", light.RoomName);
            Assert.Equal(true, light.Status["switch_led"]);
            Assert.Single(light.Status);
            Assert.True(light.Functions.ContainsKey("switch_led"));
            // values que nao e texto vira "" (spec ilegivel): o DP existe, mas qualquer valor sera recusado.
            Assert.False(TuyaDevicePolicy.TryPrepareCommand(light, "bright_value_v2", 50, out _, out _));
        }

        // ---------- Revogacao: Android (celular pareado) e corridas ----------

        [Fact]
        public async Task Revogacao_remota_aceita_celular_pareado_com_controle_total()
        {
            var (service, controller, configPath, tempDirectory) = NewServiceWithSession();
            try
            {
                controller.ControllerContext.HttpContext.Connection.RemoteIpAddress = IPAddress.Parse("192.168.1.50");
                Authenticate(controller, new Claim("device_id", "phone-1"), new Claim("device_role", "FullControl"));

                var result = await controller.Revoke();

                Assert.IsType<OkObjectResult>(result);
                Assert.False(File.Exists(configPath));
                Assert.False(IsPaired(service));
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task Revogacao_remota_aceita_chave_de_api_autenticada()
        {
            var (service, controller, configPath, tempDirectory) = NewServiceWithSession();
            try
            {
                controller.ControllerContext.HttpContext.Connection.RemoteIpAddress = IPAddress.Parse("100.64.0.9");
                Authenticate(controller, new Claim(ClaimTypes.Name, "ApiKeyUser"));

                Assert.IsType<OkObjectResult>(await controller.Revoke());
                Assert.False(File.Exists(configPath));
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task Revogacao_remota_recusa_visualizacao_e_requisicao_anonima()
        {
            var (service, controller, configPath, tempDirectory) = NewServiceWithSession();
            try
            {
                controller.ControllerContext.HttpContext.Connection.RemoteIpAddress = IPAddress.Parse("192.168.1.50");

                Authenticate(controller, new Claim("device_id", "phone-2"), new Claim("device_role", "ViewerOnly"));
                var viewer = Assert.IsType<ObjectResult>(await controller.Revoke());
                Assert.Equal(403, viewer.StatusCode);

                controller.ControllerContext.HttpContext.User = new ClaimsPrincipal(new ClaimsIdentity());
                var anonymous = Assert.IsType<ObjectResult>(await controller.Revoke());
                Assert.Equal(403, anonymous.StatusCode);

                Assert.True(File.Exists(configPath));
                Assert.True(IsPaired(service));
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task Revogacao_durante_pareamento_em_andamento_nao_ressuscita_a_sessao()
        {
            var pollReached = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePoll = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var handler = new ScriptedHandler(async request =>
            {
                if (request.Method == HttpMethod.Post)
                    return Reply("{\"success\":true,\"result\":{\"qrcode\":\"qr-1\"}}");

                pollReached.TrySetResult();
                await releasePoll.Task;
                return Reply("{\"success\":true,\"t\":1700000000000,\"result\":{\"access_token\":\"a\",\"refresh_token\":\"r\"," +
                             "\"uid\":\"u\",\"terminal_id\":\"t\",\"endpoint\":\"https://tuya.invalid\",\"expire_time\":7200}}");
            });
            var (service, _, configPath, tempDirectory) = NewServiceWithSession(handler, withSession: false);
            try
            {
                await service.StartPairingAsync("USERCODE");
                var poll = service.PollPairingAsync();
                await pollReached.Task.WaitAsync(TimeSpan.FromSeconds(10));

                await service.RevokeAsync();
                releasePoll.SetResult();
                var scanned = await poll.WaitAsync(TimeSpan.FromSeconds(10));

                Assert.False(scanned);
                Assert.False(File.Exists(configPath));
                Assert.False(IsPaired(service));
            }
            finally
            {
                releasePoll.TrySetResult();
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task Renovacao_de_token_de_conexao_antiga_nao_regrava_sessao_revogada()
        {
            var (service, _, configPath, tempDirectory) = NewServiceWithSession();
            try
            {
                var staleEpoch = service.SessionEpoch;
                var refreshed = new TuyaToken { AccessToken = "novo", RefreshToken = "novo-refresh", Uid = "fixture-user" };

                // Antes da revogacao a renovacao e gravada normalmente.
                service.PersistRefreshedToken(staleEpoch, refreshed);
                Assert.Contains("novo-refresh", Command.Lib.SecretFile.ReadAllText(configPath));

                await service.RevokeAsync();
                Assert.False(File.Exists(configPath));

                // Uma conexao antiga que ainda renova o token nao pode trazer a sessao de volta.
                service.PersistRefreshedToken(staleEpoch, refreshed);
                Assert.False(File.Exists(configPath));
                Assert.False(service.HasSavedSession());
                Assert.False(IsPaired(service));
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public async Task Revogacoes_concorrentes_terminam_sem_sessao_e_sem_excecao()
        {
            var (service, _, configPath, tempDirectory) = NewServiceWithSession();
            try
            {
                var revokes = Enumerable.Range(0, 8).Select(_ => Task.Run(() => service.RevokeAsync())).ToArray();
                await Task.WhenAll(revokes).WaitAsync(TimeSpan.FromSeconds(10));

                Assert.False(File.Exists(configPath));
                Assert.False(service.HasSavedSession());
                await Assert.ThrowsAsync<InvalidOperationException>(() => service.RefreshDevicesAsync());
            }
            finally
            {
                await service.DisposeAsync();
                Directory.Delete(tempDirectory, recursive: true);
            }
        }

        [Fact]
        public void Mensagens_da_integracao_Tuya_tem_traducao_em_ingles()
        {
            var messages = new[]
            {
                "Dispositivo Tuya desconhecido.",
                "Categoria de dispositivo Tuya nao permitida.",
                "Funcao Tuya nao permitida.",
                "A funcao Tuya exige valor booleano.",
                "Valor inteiro fora da faixa declarada pelo dispositivo.",
                "Valor nao permitido para a funcao Tuya.",
                "Valor JSON de cor invalido; use h (0..360), s e v (0..1000).",
                "Valor ou especificacao Tuya invalidos.",
                "Dispositivo nao suporta brilho.",
                "Revogacao exige o configurador local ou um dispositivo com controle total.",
                "Sessão removida da memória, mas a limpeza do armazenamento local falhou.",
                "QR expirado; gere outro.",
                "Tuya nao pareado.",
                "Tuya nao conectado.",
                "userCode obrigatorio",
                "deviceId e code obrigatorios",
            };

            Command.Lib.L.English = true;
            try
            {
                foreach (var pt in messages)
                    Assert.NotEqual(pt, Command.Lib.L.T(pt));
            }
            finally { Command.Lib.L.English = false; }
        }

        private static HttpResponseMessage Reply(string json) =>
            new(HttpStatusCode.OK) { Content = new StringContent(json, Encoding.UTF8, "application/json") };

        private sealed class ScriptedHandler : HttpMessageHandler
        {
            private readonly Func<HttpRequestMessage, Task<HttpResponseMessage>> _script;
            public ScriptedHandler(Func<HttpRequestMessage, Task<HttpResponseMessage>> script) => _script = script;

            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
                => _script(request);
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
