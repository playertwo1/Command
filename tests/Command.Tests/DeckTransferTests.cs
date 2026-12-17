using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Claims;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    /// <summary>Duplicar e mover botões entre perfis do Deck (spec: deck-mobile).</summary>
    public sealed class DeckTransferTests : IDisposable
    {
        private readonly string _dir = Path.Combine(Path.GetTempPath(), "command-deck-transfer-" + Guid.NewGuid().ToString("N"));

        public DeckTransferTests() => Directory.CreateDirectory(_dir);
        public void Dispose() { try { Directory.Delete(_dir, true); } catch (IOException) { } }

        private StreamDeckConfigService Service() =>
            new(NullLogger<StreamDeckConfigService>.Instance, _dir);

        private static DeckProfile Profile(string id, params DeckButton[] buttons) =>
            new() { Id = id, Name = id, UseCustomGrid = true, Rows = 3, Columns = 4, Buttons = buttons.ToList() };

        private static DeckButton Button(string id, int row, int column, DeckAction? action = null) =>
            new() { Id = id, Row = row, Column = column, Label = id, Action = action ?? new DeckAction { Type = "media", Parameters = { ["command"] = "next" } } };

        private static DeckTransfer Req(string op, DeckProfile source, DeckProfile target, string buttonId, int row, int column) =>
            new(op, source.Id, buttonId, source.Revision!, target.Id, target.Revision!, row, column);

        private (StreamDeckConfigService Svc, DeckProfile A, DeckProfile B) Seed(params DeckButton[] sourceButtons)
        {
            var svc = Service();
            svc.SaveProfile(Profile("a", sourceButtons));
            svc.SaveProfile(Profile("b"));
            var all = svc.GetProfiles();
            return (svc, all.Single(p => p.Id == "a"), all.Single(p => p.Id == "b"));
        }

        private static DeckAction Hotkey => new() { Type = "launch_app", Parameters = { ["path"] = "calc.exe" } };

        [Fact]
        public void Duplicar_CriaIdNovo_SemCompartilharEstado_EMantemOOriginal()
        {
            var (svc, a, b) = Seed(Button("x", 0, 0));

            svc.TransferButton(Req("duplicate", a, b, "x", 1, 2), remote: true);

            var after = svc.GetProfiles();
            var original = after.Single(p => p.Id == "a").Buttons.Single();
            var copy = after.Single(p => p.Id == "b").Buttons.Single();
            Assert.Equal("x", original.Id);
            Assert.NotEqual("x", copy.Id);
            Assert.Equal((1, 2), (copy.Row, copy.Column));
            Assert.Equal("x", copy.Label);
            Assert.NotSame(original.Action, copy.Action);

            // Editar a cópia não pode alterar o original (nem na memória devolvida, nem no que foi salvo).
            copy.Action!.Parameters["command"] = "previous";
            Assert.Equal("next", svc.GetProfiles().Single(p => p.Id == "a").Buttons.Single().Action!.Parameters["command"]);
            Assert.Equal("next", svc.GetProfiles().Single(p => p.Id == "b").Buttons.Single().Action!.Parameters["command"]);
        }

        [Fact]
        public void Duplicar_NoMesmoPerfil_EValido()
        {
            var (svc, a, _) = Seed(Button("x", 0, 0));

            svc.TransferButton(Req("duplicate", a, a, "x", 2, 3), remote: true);

            var buttons = svc.GetProfiles().Single(p => p.Id == "a").Buttons;
            Assert.Equal(2, buttons.Count);
            Assert.Equal(2, buttons.Select(b => b.Id).Distinct().Count());
        }

        [Fact]
        public void Mover_MantemId_ERemoveDaOrigem_ComOrdemPersistida()
        {
            var (svc, a, b) = Seed(Button("x", 0, 0), Button("y", 0, 1));

            svc.TransferButton(Req("move", a, b, "x", 2, 1), remote: true);

            // Reabrir o serviço lê o que foi gravado no disco.
            var reloaded = Service().GetProfiles();
            Assert.Equal(new[] { "a", "b" }, reloaded.Select(p => p.Id));
            Assert.Equal(new[] { "y" }, reloaded[0].Buttons.Select(x => x.Id));
            var moved = reloaded[1].Buttons.Single();
            Assert.Equal("x", moved.Id);
            Assert.Equal((2, 1), (moved.Row, moved.Column));
        }

        [Fact]
        public void Mover_NoMesmoPerfil_AtualizaPosicaoSemDuplicar()
        {
            var (svc, a, _) = Seed(Button("x", 0, 0));

            svc.TransferButton(Req("move", a, a, "x", 1, 1), remote: true);

            var button = svc.GetProfiles().Single(p => p.Id == "a").Buttons.Single();
            Assert.Equal(("x", 1, 1), (button.Id, button.Row, button.Column));
        }

        [Fact]
        public void Conflito_CelularXPc_RevisaoAntigaEhRecusada_SemSobrescrever()
        {
            var (svc, a, b) = Seed(Button("x", 0, 0));
            var staleRequest = Req("move", a, b, "x", 0, 0);

            // O configurador do PC salva o perfil de destino antes de o celular confirmar.
            var edited = Profile("b", Button("pc", 0, 0));
            edited.Revision = b.Revision;
            svc.SaveEditedProfile(edited, remote: false);

            var ex = Assert.Throws<DeckEditException>(() => svc.TransferButton(staleRequest, remote: true));
            Assert.Equal(409, ex.Status);
            var after = svc.GetProfiles();
            Assert.Equal(new[] { "x" }, after.Single(p => p.Id == "a").Buttons.Select(x => x.Id));
            Assert.Equal(new[] { "pc" }, after.Single(p => p.Id == "b").Buttons.Select(x => x.Id));
        }

        [Fact]
        public void Conflito_SalvarPerfilComRevisaoAntiga_Eh409_EReenvioComRevisaoNovaPassa()
        {
            var (svc, a, _) = Seed(Button("x", 0, 0));
            var first = Profile("a", Button("x", 0, 0)); first.Revision = a.Revision; first.Name = "celular";
            var saved = svc.SaveEditedProfile(first, remote: true);
            Assert.NotEqual(a.Revision, saved.Revision);

            var stale = Profile("a"); stale.Revision = a.Revision; stale.Name = "pc";
            Assert.Equal(409, Assert.Throws<DeckEditException>(() => svc.SaveEditedProfile(stale, remote: false)).Status);
            Assert.Equal("celular", svc.GetProfile("a")!.Name);

            stale.Revision = saved.Revision;
            svc.SaveEditedProfile(stale, remote: false);
            Assert.Equal("pc", svc.GetProfile("a")!.Name);
        }

        [Fact]
        public void Transferir_AposMudarOrigem_ConsomeRevisao_NaoReaplicaAMesmaRequisicao()
        {
            var (svc, a, b) = Seed(Button("x", 0, 0));
            var request = Req("move", a, b, "x", 0, 0);
            svc.TransferButton(request, remote: true);

            // O botão já saiu da origem: a mesma requisição não se reaplica.
            Assert.Equal(404, Assert.Throws<DeckEditException>(() => svc.TransferButton(request, remote: true)).Status);
            Assert.Single(svc.GetProfiles().Single(p => p.Id == "b").Buttons);
        }

        public static IEnumerable<object[]> DestinosInvalidos() => new[]
        {
            new object[] { "move", "a", "inexistente", 0, 0, 404 },     // perfil de destino removido
            new object[] { "move", "inexistente", "b", 0, 0, 404 },     // perfil de origem removido
            new object[] { "move", "a", "b", 3, 0, 409 },               // fora da grade (3 linhas)
            new object[] { "move", "a", "b", 0, 4, 409 },               // fora da grade (4 colunas)
            new object[] { "move", "a", "b", -1, 0, 409 },              // posição negativa
            new object[] { "move", "a", "b", 0, 3, 409 },               // span 2 não cabe na última coluna
            new object[] { "move", "a", "b", 1, 1, 409 },               // célula ocupada
            new object[] { "copy", "a", "b", 2, 0, 400 },               // operação desconhecida
        };

        [Theory]
        [MemberData(nameof(DestinosInvalidos))]
        public void DestinoInvalido_EhRecusado_SemAlterarNada(string op, string sourceId, string targetId, int row, int column, int status)
        {
            var wide = Button("x", 0, 0); wide.ColumnSpan = 2;
            var svc = Service();
            svc.SaveProfile(Profile("a", wide));
            svc.SaveProfile(Profile("b", Button("occ", 1, 1)));
            var all = svc.GetProfiles();
            var a = all.Single(p => p.Id == "a");
            var b = all.Single(p => p.Id == "b");
            var request = new DeckTransfer(op, sourceId, "x", a.Revision!, targetId, b.Revision!, row, column);
            var before = System.Text.Json.JsonSerializer.Serialize(svc.GetProfiles());

            var ex = Assert.Throws<DeckEditException>(() => svc.TransferButton(request, remote: true));

            Assert.Equal(status, ex.Status);
            Assert.Equal(before, System.Text.Json.JsonSerializer.Serialize(svc.GetProfiles()));
        }

        [Fact]
        public void BotaoRemovidoDepoisDeAbrirOMenu_Eh404()
        {
            var (svc, a, b) = Seed(Button("x", 0, 0));
            var ex = Assert.Throws<DeckEditException>(() => svc.TransferButton(Req("move", a, b, "fantasma", 0, 0), remote: true));
            Assert.Equal(404, ex.Status);
        }

        [Fact]
        public void BotaoPrivilegiado_RecusadoNoRemoto_PermitidoNoPc()
        {
            var (svc, a, b) = Seed(Button("x", 0, 0, Hotkey));

            var ex = Assert.Throws<DeckEditException>(() => svc.TransferButton(Req("duplicate", a, b, "x", 0, 0), remote: true));
            Assert.Equal(403, ex.Status);
            Assert.Empty(svc.GetProfiles().Single(p => p.Id == "b").Buttons);

            svc.TransferButton(Req("duplicate", a, b, "x", 0, 0), remote: false);
            Assert.Single(svc.GetProfiles().Single(p => p.Id == "b").Buttons);
        }

        [Fact]
        public void PastaDeDestino_ApontandoParaOProprioPerfilOuRemovido_BloqueiaMover()
        {
            var folder = new DeckAction { Type = "open_profile", Parameters = { ["profileId"] = "b" } };
            var (svc, a, b) = Seed(Button("x", 0, 0, folder));

            // Cópia para dentro da própria pasta criaria um laço.
            Assert.Equal(409, Assert.Throws<DeckEditException>(() => svc.TransferButton(Req("move", a, b, "x", 0, 0), remote: true)).Status);
            // Para o perfil que não é a pasta, a referência continua válida.
            svc.TransferButton(Req("duplicate", a, a, "x", 1, 1), remote: true);

            svc.DeleteProfile("b");
            a = svc.GetProfile("a")!;
            var ex = Assert.Throws<DeckEditException>(() => svc.TransferButton(Req("duplicate", a, a, "x", 2, 2), remote: true));
            Assert.Equal(409, ex.Status);
        }

        [Fact]
        public void FalhaDeEscrita_NaoDuplicaNemPerdeBotao_ENaoMudaRevisao()
        {
            var (svc, a, b) = Seed(Button("x", 0, 0));
            // Força falha no commit: o destino do snapshot passa a ser um diretório.
            var snapshot = Path.Combine(_dir, "deck-profiles.json");
            File.Delete(snapshot);
            Directory.CreateDirectory(snapshot);

            var ex = Assert.Throws<DeckEditException>(() => svc.TransferButton(Req("move", a, b, "x", 0, 0), remote: true));

            Assert.Equal(500, ex.Status);
            var after = svc.GetProfiles();
            Assert.Equal(new[] { "x" }, after.Single(p => p.Id == "a").Buttons.Select(x => x.Id));
            Assert.Empty(after.Single(p => p.Id == "b").Buttons);
            Assert.Equal(a.Revision, after.Single(p => p.Id == "a").Revision);
        }

        [Fact]
        public async Task Viewer_NaoTransfere_NemSalva()
        {
            var controller = new StreamDeckController(null!, null!, NullLogger<StreamDeckController>.Instance, null!, null!, null!)
            {
                ControllerContext = new ControllerContext
                {
                    HttpContext = new DefaultHttpContext
                    {
                        User = new ClaimsPrincipal(new ClaimsIdentity(new[]
                        {
                            new Claim("device_id", "d1"), new Claim("device_role", "ViewOnly"),
                        }, "PairedDevice")),
                    },
                },
            };

            var transfer = await controller.TransferButton(new DeckTransfer("move", "a", "x", "r", "b", "r", 0, 0));
            var save = await controller.SaveProfile(new DeckProfile());
            var reorder = await controller.ReorderProfiles(new ReorderProfilesRequest { ProfileIds = new List<string> { "a" } });

            Assert.Equal(403, Assert.IsAssignableFrom<ObjectResult>(transfer).StatusCode);
            Assert.Equal(403, Assert.IsAssignableFrom<ObjectResult>(save).StatusCode);
            Assert.Equal(403, Assert.IsAssignableFrom<ObjectResult>(reorder.Result).StatusCode);
        }

        [Fact]
        public void OrdemDosPerfis_PermaneceAposEditarETransferir()
        {
            var (svc, a, b) = Seed(Button("x", 0, 0));
            svc.SaveProfile(Profile("c"));
            var c = svc.GetProfile("c")!;

            svc.TransferButton(Req("duplicate", a, c, "x", 0, 0), remote: true);

            Assert.Equal(new[] { "a", "b", "c" }, Service().GetProfiles().Select(p => p.Id));
        }

        [Fact]
        public void ReorderProfiles_PersisteOrdemNoDisco_ERejeitaDuplicadosOuDesconhecidos()
        {
            var (svc, _, _) = Seed();
            svc.SaveProfile(Profile("c"));

            var reordered = svc.ReorderProfiles(new[] { "c", "a", "b" });
            Assert.Equal(new[] { "c", "a", "b" }, reordered.Select(p => p.Id));
            Assert.Equal(new[] { "c", "a", "b" }, Service().GetProfiles().Select(p => p.Id));

            // Duplicate ID rejected
            Assert.Equal(400, Assert.Throws<DeckEditException>(() => svc.ReorderProfiles(new[] { "a", "a", "b" })).Status);
            // Unknown ID rejected
            Assert.Equal(400, Assert.Throws<DeckEditException>(() => svc.ReorderProfiles(new[] { "a", "b", "unknown" })).Status);
            // Missing ID rejected
            Assert.Equal(400, Assert.Throws<DeckEditException>(() => svc.ReorderProfiles(new[] { "a", "b" })).Status);
        }

        [Fact]
        public void PerfilLegadoSemIsFolder_CarregaComoFalso_EIsFolderPersiste()
        {
            File.WriteAllText(
                Path.Combine(_dir, "deck-profiles.json"),
                "[{\"id\":\"legacy\",\"name\":\"Legacy\",\"rows\":3,\"columns\":4,\"buttons\":[]}]");

            var svc = Service();
            var legacy = svc.GetProfile("legacy");
            Assert.NotNull(legacy);
            Assert.False(legacy!.IsFolder);

            var folder = Profile("media");
            folder.IsFolder = true;
            svc.SaveProfile(folder);

            var reloaded = Service().GetProfile("media");
            Assert.NotNull(reloaded);
            Assert.True(reloaded!.IsFolder);
        }
    }
}
