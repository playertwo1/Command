using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Json;
using System.Threading.Tasks;
using Command.Actions;
using Command.Auth;
using Command.Lib;
using Microsoft.AspNetCore.Mvc.Testing;
using Xunit;

namespace Command.Tests
{
    public class LocalizationTests
    {
        private static T InEnglish<T>(System.Func<T> f)
        {
            L.English = true;
            try { return f(); }
            finally { L.English = false; }
        }

        [Fact]
        public void SemIngles_DevolveOPortugues() =>
            Assert.Equal("Abrir programa", L.T("Abrir programa"));

        [Fact]
        public void ComIngles_DevolveATraducao() =>
            Assert.Equal("Open program", InEnglish(() => L.T("Abrir programa")));

        [Fact]
        public void SemTraducao_FicaOPortugues() =>
            Assert.Equal("Texto que ninguém traduziu", InEnglish(() => L.T("Texto que ninguém traduziu")));

        [Fact]
        public void Placeholders_SaoTrocadosDepoisDeTraduzir()
        {
            Assert.Equal(" Button: \"Live\".", InEnglish(() => L.T(" Botão: \"{label}\".", ("label", "Live"))));
            Assert.Equal(" Botão: \"Live\".", L.T(" Botão: \"{label}\".", ("label", "Live")));
        }

        [Theory]
        [InlineData("en", true)]
        [InlineData("en-US,pt;q=0.8", true)]
        [InlineData("EN-gb", true)]
        [InlineData("pt-BR", false)]
        [InlineData("pt-BR,en;q=0.9", false)]
        [InlineData("", false)]
        [InlineData(null, false)]
        public void AcceptLanguage_UsaAPrimeiraPreferencia(string? header, bool english) =>
            Assert.Equal(english, L.IsEnglish(header));
    }

    public class LocalizedSchemaEndpointTests : IClassFixture<WebApplicationFactory<Command.Program>>
    {
        // Nomes proprios: iguais nos dois idiomas.
        private static readonly HashSet<string> SameInEnglish = new()
        {
            "Discord", "OBS Studio", "Soundboard", "Windows", "Home Assistant", "Spotify", "Twitch", "YouTube", "Streaming",
        };

        private readonly WebApplicationFactory<Command.Program> _factory;

        public LocalizedSchemaEndpointTests(WebApplicationFactory<Command.Program> factory) => _factory = factory;

        private async Task<List<ActionSchema>> Schema(string language)
        {
            var client = _factory.CreateClient();
            client.DefaultRequestHeaders.Add("X-API-KEY", ApiKeyProvider.GetKey());
            client.DefaultRequestHeaders.Add("Accept-Language", language);
            return (await client.GetFromJsonAsync<List<ActionSchema>>("/api/actions/schema"))!;
        }

        [Fact]
        public async Task InventarioDeAppsInstalados_ExigeChaveDoPareamento()
        {
            var anonymous = _factory.CreateClient();
            Assert.Equal(System.Net.HttpStatusCode.Unauthorized,
                (await anonymous.GetAsync("/api/installed-apps")).StatusCode);
            Assert.Equal(System.Net.HttpStatusCode.Unauthorized,
                (await anonymous.PostAsync("/api/installed-apps/refresh", null)).StatusCode);
            // TestServer não tem IP de loopback: a chave sozinha basta para o schema.
            var picker = (await Schema("pt-BR")).Single(s => s.Type == "catalog_app");
            Assert.Equal("/api/installed-apps", picker.Fields.Single().OptionsSource);
        }

        [Fact]
        public async Task SchemaEmIngles_TraduzTitulosCategoriasEDescricoes()
        {
            var pt = await Schema("pt-BR");
            var en = (await Schema("en")).ToDictionary(s => s.Type);

            foreach (var s in pt)
            {
                var t = en[s.Type];
                if (!SameInEnglish.Contains(s.Title)) Assert.NotEqual(s.Title, t.Title);
                if (!SameInEnglish.Contains(s.Category)) Assert.NotEqual(s.Category, t.Category);
                if (s.Description != null) Assert.NotEqual(s.Description, t.Description);
                // Valores e chaves nunca mudam.
                Assert.Equal(s.Fields.Select(f => f.Key), t.Fields.Select(f => f.Key));
                Assert.Equal(s.Fields.Select(f => f.Default), t.Fields.Select(f => f.Default));
            }
        }

        [Fact]
        public async Task SchemaEmPortugues_NaoMuda()
        {
            var pt = await Schema("pt-BR");
            Assert.Contains(pt, s => s.Title == "Abrir programa");
        }
    }
}
