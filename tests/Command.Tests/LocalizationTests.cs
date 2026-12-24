using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text;
using System.Text.RegularExpressions;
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

        [Fact]
        public void TodasAsChavesLUi_ExistemEmInglesEEspanholComMesmosPlaceholders()
        {
            var commandPcDir = FindCommandPcDirectory();
            var uiCallRegex = new Regex(@"\bL\.Ui\(\s*""((?:\\.|[^""\\])*)""", RegexOptions.Compiled);
            var placeholderRegex = new Regex(@"\{([a-zA-Z0-9_]+)\}", RegexOptions.Compiled);

            var discoveredKeys = new Dictionary<string, List<string>>(StringComparer.Ordinal);
            foreach (var file in Directory.EnumerateFiles(commandPcDir, "*.cs", SearchOption.AllDirectories))
            {
                var relPath = Path.GetRelativePath(commandPcDir, file);
                if (relPath.StartsWith("obj" + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)
                    || relPath.StartsWith("bin" + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                var source = File.ReadAllText(file);
                foreach (Match match in uiCallRegex.Matches(source))
                {
                    var key = UnescapeCSharpStringLiteral(match.Groups[1].Value);
                    if (!discoveredKeys.TryGetValue(key, out var locations))
                    {
                        locations = new List<string>();
                        discoveredKeys[key] = locations;
                    }
                    if (!locations.Contains(relPath))
                    {
                        locations.Add(relPath);
                    }
                }
            }

            Assert.NotEmpty(discoveredKeys);

            var errors = new List<string>();
            foreach (var (key, locations) in discoveredKeys.OrderBy(kv => kv.Key, StringComparer.Ordinal))
            {
                var where = string.Join(", ", locations);
                var ptPlaceholders = ExtractPlaceholders(placeholderRegex, key);

                if (!L.En.TryGetValue(key, out var enValue) || string.IsNullOrWhiteSpace(enValue))
                {
                    errors.Add($"[Missing En] \"{key}\" ({where})");
                }
                else
                {
                    var enPlaceholders = ExtractPlaceholders(placeholderRegex, enValue);
                    if (!ptPlaceholders.SetEquals(enPlaceholders))
                    {
                        errors.Add($"[Placeholder mismatch En] \"{key}\": PT=[{string.Join(",", ptPlaceholders)}] vs EN=[{string.Join(",", enPlaceholders)}] ({where})");
                    }
                }

                if (!L.EsUi.TryGetValue(key, out var esValue) || string.IsNullOrWhiteSpace(esValue))
                {
                    errors.Add($"[Missing EsUi] \"{key}\" ({where})");
                }
                else
                {
                    var esPlaceholders = ExtractPlaceholders(placeholderRegex, esValue);
                    if (!ptPlaceholders.SetEquals(esPlaceholders))
                    {
                        errors.Add($"[Placeholder mismatch EsUi] \"{key}\": PT=[{string.Join(",", ptPlaceholders)}] vs ES=[{string.Join(",", esPlaceholders)}] ({where})");
                    }
                }
            }

            Assert.True(errors.Count == 0, "Falhas de paridade L.Ui:\n" + string.Join("\n", errors));
        }

        [Fact]
        public void UiEmEspanhol_TraduzDiagnosticoDeRedeSemFallbackEmIngles()
        {
            var previousCulture = CultureInfo.CurrentUICulture;
            try
            {
                CultureInfo.CurrentUICulture = new CultureInfo("es-ES");

                Assert.Equal("Estado", L.Ui("Status"));
                Assert.Equal("Comprobación", L.Ui("Verificação"));
                Assert.Equal("Detalles", L.Ui("Detalhes"));
                Assert.Equal("Escuchando en el puerto 4787.", L.Ui("Escutando na porta {port}.", ("port", 4787)));
                Assert.Equal("Reglas del Firewall de Windows", L.Ui("Regras do Firewall do Windows"));
                Assert.Equal("Reglas ausentes en el Firewall: TCP 4787.", L.Ui("Regras ausentes no Firewall: {ports}.", ("ports", "TCP 4787")));
            }
            finally
            {
                CultureInfo.CurrentUICulture = previousCulture;
            }
        }

        [Fact]
        public void LocalizationDictionaries_ContainNoDuplicateKeys()
        {
            var commandPcDir = FindCommandPcDirectory();
            var keyPattern = new Regex(@"^\s*\[""((?:\\.|[^""\\])*)""\]\s*=", RegexOptions.Multiline);

            foreach (var fileName in new[] { "Localization.en.cs", "Localization.es.cs" })
            {
                var filePath = Path.Combine(commandPcDir, "Lib", fileName);
                var content = File.ReadAllText(filePath);
                var seen = new HashSet<string>(StringComparer.Ordinal);
                var duplicates = new List<string>();

                foreach (Match match in keyPattern.Matches(content))
                {
                    var key = UnescapeCSharpStringLiteral(match.Groups[1].Value);
                    if (!seen.Add(key))
                    {
                        duplicates.Add(key);
                    }
                }

                Assert.True(
                    duplicates.Count == 0,
                    $"{fileName} contém chaves duplicadas: {string.Join(", ", duplicates)}");
            }

            var previousCulture = CultureInfo.CurrentUICulture;
            try
            {
                CultureInfo.CurrentUICulture = new CultureInfo("en-US");
                Assert.Equal("Stopwatch", L.Ui("Cronômetro"));
                Assert.Equal("Counter", L.Ui("Contador"));
                Assert.Equal("Next", L.Ui("Próxima"));
                Assert.Equal("Previous", L.Ui("Anterior"));
            }
            finally
            {
                CultureInfo.CurrentUICulture = previousCulture;
            }
        }

        [Fact]
        public void SchemasDisplayEVariable_TraduzemTitulosCategoriasDescricoesECamposEmIngles()
        {
            var schemas = new[]
            {
                new Command.Actions.Providers.DisplayProvider(new StubDisplayControlAdapter()).Describe(),
                new Command.Actions.Providers.VariableProvider(new Command.Services.VariableService(storagePath: Path.Combine(Path.GetTempPath(), $"vars-l10n-{Guid.NewGuid():N}.json"))).Describe(),
            };

            InEnglish(() =>
            {
                foreach (var s in schemas)
                {
                    Assert.NotEqual(s.Title, L.T(s.Title));
                    Assert.NotEqual(s.Category, L.T(s.Category));
                    Assert.NotNull(s.Description);
                    Assert.NotEqual(s.Description, L.T(s.Description!));
                    foreach (var f in s.Fields)
                    {
                        Assert.NotEqual(f.Label, L.T(f.Label));
                        if (f.Hint != null) Assert.NotEqual(f.Hint, L.T(f.Hint));
                        foreach (var o in f.Options ?? new List<FieldOption>())
                            Assert.NotEqual(o.Label, L.T(o.Label));
                    }
                }
                return true;
            });
        }

        private sealed class StubDisplayControlAdapter : Command.Services.IDisplayControlAdapter
        {
            public Command.Services.DisplayCapabilitiesDto GetCapabilities() =>
                new(Array.Empty<Command.Services.DisplayBrightnessMonitorDto>(), false, Array.Empty<string>());
            public int? GetBrightness(string monitorId) => null;
            public bool SetBrightness(string monitorId, int brightness) => false;
            public bool SetProjectionMode(string mode) => false;
        }

        private static string FindCommandPcDirectory()
        {
            var dir = new DirectoryInfo(AppContext.BaseDirectory);
            while (dir != null)
            {
                var candidate = Path.Combine(dir.FullName, "CommandPC");
                if (Directory.Exists(candidate) && File.Exists(Path.Combine(dir.FullName, "Command.sln")))
                {
                    return candidate;
                }
                dir = dir.Parent;
            }

            throw new DirectoryNotFoundException("Não foi possível localizar o diretório CommandPC a partir de " + AppContext.BaseDirectory);
        }

        private static HashSet<string> ExtractPlaceholders(Regex regex, string value)
        {
            var set = new HashSet<string>(StringComparer.Ordinal);
            foreach (Match m in regex.Matches(value))
            {
                set.Add(m.Groups[1].Value);
            }
            return set;
        }

        private static string UnescapeCSharpStringLiteral(string raw)
        {
            var sb = new StringBuilder(raw.Length);
            for (var i = 0; i < raw.Length; i++)
            {
                if (raw[i] == '\\' && i + 1 < raw.Length)
                {
                    i++;
                    sb.Append(raw[i] switch
                    {
                        'n' => '\n',
                        'r' => '\r',
                        't' => '\t',
                        '"' => '"',
                        '\\' => '\\',
                        _ => raw[i],
                    });
                }
                else
                {
                    sb.Append(raw[i]);
                }
            }
            return sb.ToString();
        }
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
