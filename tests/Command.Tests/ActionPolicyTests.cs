using System.Collections.Generic;
using System.Net;
using System.Net.Http.Json;
using System.Threading.Tasks;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Mvc.Testing;
using Xunit;

namespace Command.Tests
{
    public class ActionPolicyTests
    {
        private static DeckAction Act(string type, params (string k, string v)[] ps)
        {
            var d = new Dictionary<string, string>();
            foreach (var (k, v) in ps) d[k] = v;
            return new DeckAction { Type = type, Parameters = d };
        }

        private static DeckProfile Profile(params DeckButton[] buttons) =>
            new() { Id = "p1", Buttons = new List<DeckButton>(buttons) };

        [Theory]
        [InlineData("hotkey")]
        [InlineData("type_text")]
        [InlineData("launch_app")]
        [InlineData("launchApp")]
        [InlineData("ActivateWindow")]
        [InlineData("http")]
        public void TiposQueExecutamCodigo_SaoPrivilegiados(string type) =>
            Assert.True(ActionPolicy.IsPrivileged(Act(type)));

        [Theory]
        [InlineData("discord")]
        [InlineData("mixer")]
        [InlineData("media")]
        [InlineData("obs")]
        [InlineData("tuya")]
        [InlineData("soundboard")]
        [InlineData("timer")]
        [InlineData("windows")]
        public void DemaisTipos_NaoSaoPrivilegiados(string type) =>
            Assert.False(ActionPolicy.IsPrivileged(Act(type)));

        [Fact]
        public void Multi_HerdaDosPassos()
        {
            Assert.True(ActionPolicy.IsPrivileged(Act("multi", ("steps", "[{\"type\":\"mixer\"},{\"type\":\"hotkey\",\"parameters\":{\"keys\":\"^c\"}}]"))));
            Assert.False(ActionPolicy.IsPrivileged(Act("multi", ("steps", "[{\"type\":\"mixer\",\"parameters\":{\"operation\":\"toggleMute\"}}]"))));
            Assert.False(ActionPolicy.IsPrivileged(Act("multi", ("steps", "[{\"type\":\"obs\",\"parameters\":{\"operation\":\"setScene\"}},{\"type\":\"hotkey\",\"parameters\":{\"keys\":\"Ctrl+C\"},\"continueOnError\":true}]"))));
            Assert.True(ActionPolicy.IsPrivileged(Act("multi", ("steps", "[{\"type\":\"obs\"},{\"type\":\"launch_app\",\"parameters\":{\"path\":\"cmd.exe\"}}]"))));

            var saved = Profile();
            var safeMulti = Profile(new DeckButton
            {
                Id = "m1",
                Action = Act("multi", ("steps", "[{\"type\":\"obs\"},{\"type\":\"hotkey\",\"parameters\":{\"keys\":\"Ctrl+C\"}}]"))
            });
            Assert.Null(ActionPolicy.FindRemoteViolation(safeMulti, saved));

            var privilegedMulti = Profile(new DeckButton
            {
                Id = "m2",
                Action = Act("multi", ("steps", "[{\"type\":\"obs\"},{\"type\":\"launch_app\",\"parameters\":{\"path\":\"cmd.exe\"}}]"))
            });
            Assert.Equal("m2", ActionPolicy.FindRemoteViolation(privilegedMulti, saved)?.Id);
        }

        [Fact]
        public void Multi_ComJsonInvalido_ETratadaComoPrivilegiada() =>
            Assert.True(ActionPolicy.IsPrivileged(Act("multi", ("steps", "nao e json"))));

        [Fact]
        public void Remoto_PodeCriarAtalhoDaAllowlist_ENaoSequenciaLivre()
        {
            Assert.True(ActionPolicy.IsAllowlistedHotkey(Act("hotkey", ("keys", "Ctrl+C"))));
            Assert.False(ActionPolicy.IsPrivileged(Act("hotkey", ("keys", "Win+D"))));
            Assert.True(ActionPolicy.IsPrivileged(Act("hotkey", ("keys", "^c"))));
            Assert.True(ActionPolicy.IsPrivileged(Act("hotkey", ("keys", "powershell"))));

            var saved = Profile();
            var allowed = Profile(new DeckButton { Id = "b1", Action = Act("hotkey", ("keys", "Alt+Tab")) });
            Assert.Null(ActionPolicy.FindRemoteViolation(allowed, saved));

            var shell = Profile(new DeckButton { Id = "b2", Action = Act("hotkey", ("keys", "cmd.exe")) });
            Assert.NotNull(ActionPolicy.FindRemoteViolation(shell, saved));

            Assert.False(ActionPolicy.IsPrivileged(Act("catalog_app", ("appId", "obsidian"))));
        }

        [Fact]
        public void Remoto_NaoPodeCriarBotaoPrivilegiado()
        {
            var saved = Profile();
            var incoming = Profile(new DeckButton { Id = "b1", Action = Act("launch_app", ("path", "calc.exe")) });

            Assert.Equal("b1", ActionPolicy.FindRemoteViolation(incoming, saved)?.Id);
            Assert.NotNull(ActionPolicy.FindRemoteViolation(incoming, null));
        }

        [Fact]
        public void Remoto_NaoPodeAlterarParametrosDeBotaoPrivilegiado()
        {
            var saved = Profile(new DeckButton { Id = "b1", Action = Act("hotkey", ("keys", "^c")) });
            var incoming = Profile(new DeckButton { Id = "b1", Action = Act("hotkey", ("keys", "^{ESC}powershell{ENTER}")) });

            Assert.NotNull(ActionPolicy.FindRemoteViolation(incoming, saved));
        }

        [Fact]
        public void Remoto_NaoPodeTransformarBotaoComumEmPrivilegiado()
        {
            var saved = Profile(new DeckButton { Id = "b1", Action = Act("media", ("command", "next")) });
            var incoming = Profile(new DeckButton { Id = "b1", Action = Act("hotkey", ("keys", "^c")) });

            Assert.NotNull(ActionPolicy.FindRemoteViolation(incoming, saved));
        }

        [Fact]
        public void Remoto_PodeMoverERenomearBotaoPrivilegiadoSemMudarAAcao()
        {
            var saved = Profile(new DeckButton { Id = "b1", Row = 0, Label = "Calc", Action = Act("launch_app", ("path", "calc.exe")) });
            var incoming = Profile(
                new DeckButton { Id = "b1", Row = 2, Label = "Calculadora", BackgroundColor = "#FF0000", Action = Act("launch_app", ("path", "calc.exe")) },
                new DeckButton { Id = "b2", Action = Act("discord", ("operation", "toggleMute")) });

            Assert.Null(ActionPolicy.FindRemoteViolation(incoming, saved));
        }

        [Fact]
        public void Remoto_PodeApagarBotaoPrivilegiado()
        {
            var saved = Profile(new DeckButton { Id = "b1", Action = Act("hotkey", ("keys", "^c")) });

            Assert.Null(ActionPolicy.FindRemoteViolation(Profile(), saved));
        }

        [Fact]
        public void Remoto_NaoPodeCriarOuAlterarTypeText_MasPodeRenomearEMover()
        {
            var savedEmpty = Profile();
            var created = Profile(new DeckButton
            {
                Id = "b1",
                Action = Act("type_text", ("text", "echo hi"), ("pressEnter", "true")),
            });
            Assert.Equal("b1", ActionPolicy.FindRemoteViolation(created, savedEmpty)?.Id);

            var saved = Profile(new DeckButton
            {
                Id = "b1",
                Row = 0,
                Label = "Saudação",
                Action = Act("type_text", ("text", "Olá!"), ("pressEnter", "false")),
            });
            var altered = Profile(new DeckButton
            {
                Id = "b1",
                Row = 0,
                Label = "Saudação",
                Action = Act("type_text", ("text", "powershell"), ("pressEnter", "true")),
            });
            Assert.Equal("b1", ActionPolicy.FindRemoteViolation(altered, saved)?.Id);

            var movedAndRenamed = Profile(new DeckButton
            {
                Id = "b1",
                Row = 2,
                Label = "Oi",
                BackgroundColor = "#112233",
                Action = Act("type_text", ("text", "Olá!"), ("pressEnter", "false")),
            });
            Assert.Null(ActionPolicy.FindRemoteViolation(movedAndRenamed, saved));
        }

        [Fact]
        public void IsLocal_SoAceitaLoopback()
        {
            Assert.True(ActionPolicy.IsLocal(IPAddress.Loopback));
            Assert.True(ActionPolicy.IsLocal(IPAddress.IPv6Loopback));
            Assert.True(ActionPolicy.IsLocal(IPAddress.Loopback.MapToIPv6()));
            Assert.False(ActionPolicy.IsLocal(IPAddress.Parse("192.168.0.20")));
            Assert.False(ActionPolicy.IsLocal((IPAddress?)null));
        }
    }

    /// <summary>
    /// O TestServer nao tem IP remoto, entao as requisicoes contam como vindas de fora do PC
    /// -- exatamente o caso do celular. Nenhum destes testes grava perfil.
    /// </summary>
    public class ActionPolicyEndpointTests : IClassFixture<WebApplicationFactory<Command.Program>>
    {
        private readonly WebApplicationFactory<Command.Program> _factory;

        public ActionPolicyEndpointTests(WebApplicationFactory<Command.Program> factory) => _factory = factory;

        private System.Net.Http.HttpClient Client()
        {
            var client = _factory.CreateClient();
            client.DefaultRequestHeaders.Add("X-API-KEY", ApiKeyProvider.GetKey());
            return client;
        }

        [Fact]
        public async Task ExecuteRemoto_DeAcaoPrivilegiada_E403()
        {
            var response = await Client().PostAsJsonAsync("/api/StreamDeck/execute",
                new { type = "launch_app", parameters = new { path = "" } });

            Assert.Equal(HttpStatusCode.Forbidden, response.StatusCode);
        }

        [Fact]
        public async Task ExecuteRemoto_DeAcaoComum_ContinuaLiberado()
        {
            var response = await Client().PostAsJsonAsync("/api/StreamDeck/execute",
                new { type = "none", parameters = new { } });

            Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        }

        [Fact]
        public async Task Press_DeBotaoInexistente_E404()
        {
            var response = await Client().PostAsJsonAsync("/api/StreamDeck/press",
                new { profileId = "nao-existe", buttonId = "nada" });

            Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
        }
    }
}
