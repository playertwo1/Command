using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    /// <summary>Escolha de sessão de mídia com sessões FALSAS: nada aqui toca no GSMTC nem na
    /// mídia real do PC.</summary>
    public class MediaSessionSelectionTests
    {
        private sealed class FakeSession : IMediaSession
        {
            public FakeSession(string id, bool playing = false) { Id = id; IsPlaying = playing; }
            public string Id { get; }
            public bool IsPlaying { get; set; }
            public bool Accepts { get; set; } = true;
            public bool Gone { get; set; }
            public List<string> Received { get; } = new();

            public Task<bool> SendAsync(string command)
            {
                if (Gone) throw new InvalidOperationException("sessão sumiu");
                Received.Add(command);
                return Task.FromResult(Accepts);
            }
        }

        private static MediaSelection Select(string? id, IMediaSession? current, params IMediaSession[] all) =>
            MediaSessionSelector.Select(all, current, id);

        private static Task<MediaCommandResult> Run(MediaSelection sel, string cmd = "pause") =>
            MediaCommandRunner.RunAsync(sel, cmd, NullLogger.Instance);

        [Fact]
        public void Id_unico_seleciona_mesmo_em_segundo_plano()
        {
            var apple = new FakeSession("AppleMusic", playing: false);   // app em segundo plano
            var chrome = new FakeSession("chrome.exe", playing: true);
            var sel = Select("AppleMusic", chrome, apple, chrome);
            Assert.Equal(MediaSelectionStatus.Selected, sel.Status);
            Assert.Same(apple, sel.Session);   // o id pedido ganha da sessão "corrente" do sistema
        }

        [Fact]
        public void Duas_abas_com_uma_tocando_vao_para_a_que_toca()
        {
            var tocando = new FakeSession("chrome.exe", playing: true);
            var parada = new FakeSession("chrome.exe", playing: false);
            foreach (var order in new[] { new[] { tocando, parada }, new[] { parada, tocando } })
            {
                var sel = Select("chrome.exe", parada, order);   // a "corrente" nem importa com id
                Assert.Equal(MediaSelectionStatus.Selected, sel.Status);
                Assert.Same(tocando, sel.Session);
            }
            var r = Run(Select("chrome.exe", null, parada, tocando), "pause").Result;
            Assert.True(r.Success);
            Assert.Equal(new[] { "pause" }, tocando.Received);
            Assert.Empty(parada.Received);
        }

        [Fact]
        public void Duas_abas_tocando_sao_ambiguas_e_nada_e_enviado()
        {
            var a = new FakeSession("chrome.exe", playing: true);
            var b = new FakeSession("chrome.exe", playing: true);
            var sel = Select("chrome.exe", a, a, b);
            Assert.Equal(MediaSelectionStatus.Ambiguous, sel.Status);
            Assert.Equal(2, sel.Candidates);

            var r = Run(sel).Result;
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.Ambiguous, r.Error);
            Assert.Empty(a.Received);
            Assert.Empty(b.Received);
        }

        [Fact]
        public void Duas_abas_nenhuma_tocando_sao_ambiguas_e_nada_e_enviado()
        {
            var a = new FakeSession("chrome.exe", playing: false);
            var b = new FakeSession("chrome.exe", playing: false);
            var sel = Select("chrome.exe", a, a, b);
            Assert.Equal(MediaSelectionStatus.Ambiguous, sel.Status);

            var r = Run(sel).Result;
            Assert.Equal(MediaErrors.Ambiguous, r.Error);
            Assert.Empty(a.Received);
            Assert.Empty(b.Received);
        }

        [Fact]
        public void Aba_que_tocava_parou_entre_listar_e_comandar_nao_manda_para_a_outra()
        {
            var tocando = new FakeSession("chrome.exe", playing: true);
            var parada = new FakeSession("chrome.exe", playing: false);
            var sel = Select("chrome.exe", null, tocando, parada);
            Assert.Same(tocando, sel.Session);

            tocando.Gone = true;   // fechou depois da escolha, antes do envio
            var r = Run(sel).Result;
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.SessionGone, r.Error);
            Assert.Empty(parada.Received);

            // Se só parou de tocar, uma nova escolha vira ambígua (nenhuma tocando): não chuta.
            var a = new FakeSession("chrome.exe", playing: true);
            var c = new FakeSession("chrome.exe", playing: false);
            a.IsPlaying = false;
            Assert.Equal(MediaSelectionStatus.Ambiguous, Select("chrome.exe", null, a, c).Status);
        }

        [Fact]
        public void Id_que_sumiu_nao_cai_na_sessao_ativa()
        {
            var chrome = new FakeSession("chrome.exe", playing: true);
            var sel = Select("AppleMusic", chrome, chrome);
            Assert.Equal(MediaSelectionStatus.NotFound, sel.Status);

            var r = Run(sel, "next").Result;
            Assert.Equal(MediaErrors.NotFound, r.Error);
            Assert.Empty(chrome.Received);
        }

        [Fact]
        public void Sem_id_usa_a_sessao_corrente_do_sistema()
        {
            var a = new FakeSession("a", playing: true);
            var b = new FakeSession("b", playing: true);
            Assert.Same(b, Select(null, b, a, b).Session);
            Assert.Same(b, Select("  ", b, a, b).Session);
        }

        [Fact]
        public void Sem_id_e_sem_corrente_exige_uma_unica_candidata()
        {
            var a = new FakeSession("a", playing: true);
            var b = new FakeSession("b", playing: false);
            Assert.Same(a, Select(null, null, a, b).Session);                 // só uma tocando
            Assert.Same(b, Select(null, null, b).Session);                    // única sessão
            Assert.Equal(MediaSelectionStatus.Ambiguous, Select(null, null, a, new FakeSession("c", true)).Status);
            Assert.Equal(MediaSelectionStatus.Ambiguous, Select(null, null, b, new FakeSession("d")).Status);
        }

        [Fact]
        public void Player_fechado_nao_tem_sessao()
        {
            var sel = Select(null, null);
            Assert.Equal(MediaSelectionStatus.NoSessions, sel.Status);
            Assert.Equal(MediaErrors.NoSession, Run(sel).Result.Error);
            Assert.Equal(MediaSelectionStatus.NotFound, Select("chrome.exe", null).Status);
        }

        [Fact]
        public void Comando_aceito_devolve_a_sessao_que_recebeu_e_o_estado()
        {
            var s = new FakeSession("chrome.exe", playing: true);
            var r = Run(Select("chrome.exe", null, s), "pause").Result;
            Assert.True(r.Success);
            Assert.Equal("chrome.exe", r.SessionId);
            Assert.Equal(true, r.Playing);
            Assert.Equal(new[] { "pause" }, s.Received);
        }

        [Fact]
        public void Comando_recusado_pela_fonte_nao_e_sucesso()
        {
            var s = new FakeSession("youtube-music") { Accepts = false };
            var r = Run(Select("youtube-music", null, s), "next").Result;
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.Rejected, r.Error);
            Assert.Equal("youtube-music", r.SessionId);
        }

        [Fact]
        public void Sessao_que_some_no_meio_do_comando_vira_erro_e_nao_excecao()
        {
            var s = new FakeSession("chrome.exe", playing: true) { Gone = true };
            var r = Run(Select("chrome.exe", null, s)).Result;
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.SessionGone, r.Error);
        }

        [Fact]
        public void Wrong_thread_sobe_para_o_servico_recriar_o_manager()
        {
            var s = new WrongThreadSession();
            Assert.ThrowsAsync<System.Runtime.InteropServices.COMException>(
                () => Run(Select("x", null, s))).Wait();
        }

        private sealed class WrongThreadSession : IMediaSession
        {
            public string Id => "x";
            public bool IsPlaying => false;
            public Task<bool> SendAsync(string command) =>
                throw new System.Runtime.InteropServices.COMException("wrong thread", unchecked((int)0x8001010E));
        }

        [Theory]
        [InlineData("toggle", "playpause")]
        [InlineData("PlayPause", "playpause")]
        [InlineData(" NEXT ", "next")]
        [InlineData("previous", "previous")]
        [InlineData("stop", "stop")]
        [InlineData("rm -rf", null)]
        [InlineData("", null)]
        public void Normaliza_comandos_e_rejeita_desconhecidos(string input, string? expected) =>
            Assert.Equal(expected, MediaCommands.Normalize(input));
    }
}
