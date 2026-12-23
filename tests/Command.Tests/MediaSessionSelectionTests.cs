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
            public FakeSession(string id, bool playing = false, double durationSeconds = 180.0)
            {
                Id = id;
                IsPlaying = playing;
                DurationSeconds = durationSeconds;
            }
            public string Id { get; }
            public bool IsPlaying { get; set; }
            public double DurationSeconds { get; set; }
            public bool Accepts { get; set; } = true;
            public bool Gone { get; set; }
            public List<string> Received { get; } = new();
            public List<double> ReceivedSeeks { get; } = new();

            public Task<bool> SendAsync(string command)
            {
                if (Gone) throw new InvalidOperationException("sessão sumiu");
                Received.Add(command);
                return Task.FromResult(Accepts);
            }

            public Task<bool> SeekAsync(double positionSeconds)
            {
                if (Gone) throw new InvalidOperationException("sessão sumiu");
                ReceivedSeeks.Add(positionSeconds);
                return Task.FromResult(Accepts);
            }
        }

        private static MediaSelection Select(string? id, IMediaSession? current, params IMediaSession[] all) =>
            MediaSessionSelector.Select(all, current, id);

        private static Task<MediaCommandResult> Run(MediaSelection sel, string cmd = "pause") =>
            MediaCommandRunner.RunAsync(sel, cmd, NullLogger.Instance);

        private static Task<MediaCommandResult> RunSeek(MediaSelection sel, double positionSeconds) =>
            MediaCommandRunner.SeekAsync(sel, positionSeconds, NullLogger.Instance);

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
        public async Task Duas_abas_com_uma_tocando_vao_para_a_que_toca()
        {
            var tocando = new FakeSession("chrome.exe", playing: true);
            var parada = new FakeSession("chrome.exe", playing: false);
            foreach (var order in new[] { new[] { tocando, parada }, new[] { parada, tocando } })
            {
                var sel = Select("chrome.exe", parada, order);   // a "corrente" nem importa com id
                Assert.Equal(MediaSelectionStatus.Selected, sel.Status);
                Assert.Same(tocando, sel.Session);
            }
            var r = await Run(Select("chrome.exe", null, parada, tocando), "pause");
            Assert.True(r.Success);
            Assert.Equal(new[] { "pause" }, tocando.Received);
            Assert.Empty(parada.Received);
        }

        [Fact]
        public async Task Duas_abas_tocando_sao_ambiguas_e_nada_e_enviado()
        {
            var a = new FakeSession("chrome.exe", playing: true);
            var b = new FakeSession("chrome.exe", playing: true);
            var sel = Select("chrome.exe", a, a, b);
            Assert.Equal(MediaSelectionStatus.Ambiguous, sel.Status);
            Assert.Equal(2, sel.Candidates);

            var r = await Run(sel);
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.Ambiguous, r.Error);
            Assert.Empty(a.Received);
            Assert.Empty(b.Received);
        }

        [Fact]
        public async Task Duas_abas_nenhuma_tocando_sao_ambiguas_e_nada_e_enviado()
        {
            var a = new FakeSession("chrome.exe", playing: false);
            var b = new FakeSession("chrome.exe", playing: false);
            var sel = Select("chrome.exe", a, a, b);
            Assert.Equal(MediaSelectionStatus.Ambiguous, sel.Status);

            var r = await Run(sel);
            Assert.Equal(MediaErrors.Ambiguous, r.Error);
            Assert.Empty(a.Received);
            Assert.Empty(b.Received);
        }

        [Fact]
        public async Task Aba_que_tocava_parou_entre_listar_e_comandar_nao_manda_para_a_outra()
        {
            var tocando = new FakeSession("chrome.exe", playing: true);
            var parada = new FakeSession("chrome.exe", playing: false);
            var sel = Select("chrome.exe", null, tocando, parada);
            Assert.Same(tocando, sel.Session);

            tocando.Gone = true;   // fechou depois da escolha, antes do envio
            var r = await Run(sel);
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
        public async Task Id_que_sumiu_nao_cai_na_sessao_ativa()
        {
            var chrome = new FakeSession("chrome.exe", playing: true);
            var sel = Select("AppleMusic", chrome, chrome);
            Assert.Equal(MediaSelectionStatus.NotFound, sel.Status);

            var r = await Run(sel, "next");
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
        public async Task Player_fechado_nao_tem_sessao()
        {
            var sel = Select(null, null);
            Assert.Equal(MediaSelectionStatus.NoSessions, sel.Status);
            Assert.Equal(MediaErrors.NoSession, (await Run(sel)).Error);
            Assert.Equal(MediaSelectionStatus.NotFound, Select("chrome.exe", null).Status);
        }

        [Fact]
        public async Task Comando_aceito_devolve_a_sessao_que_recebeu_e_o_estado()
        {
            var s = new FakeSession("chrome.exe", playing: true);
            var r = await Run(Select("chrome.exe", null, s), "pause");
            Assert.True(r.Success);
            Assert.Equal("chrome.exe", r.SessionId);
            Assert.Equal(true, r.Playing);
            Assert.Equal(new[] { "pause" }, s.Received);
        }

        [Fact]
        public async Task Comando_recusado_pela_fonte_nao_e_sucesso()
        {
            var s = new FakeSession("youtube-music") { Accepts = false };
            var r = await Run(Select("youtube-music", null, s), "next");
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.Rejected, r.Error);
            Assert.Equal("youtube-music", r.SessionId);
        }

        [Fact]
        public async Task Sessao_que_some_no_meio_do_comando_vira_erro_e_nao_excecao()
        {
            var s = new FakeSession("chrome.exe", playing: true) { Gone = true };
            var r = await Run(Select("chrome.exe", null, s));
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.SessionGone, r.Error);
        }

        [Fact]
        public async Task Wrong_thread_sobe_para_o_servico_recriar_o_manager()
        {
            var s = new WrongThreadSession();
            await Assert.ThrowsAsync<System.Runtime.InteropServices.COMException>(
                () => Run(Select("x", null, s)));
        }

        private sealed class WrongThreadSession : IMediaSession
        {
            public string Id => "x";
            public bool IsPlaying => false;
            public double DurationSeconds => 120.0;
            public Task<bool> SendAsync(string command) =>
                throw new System.Runtime.InteropServices.COMException("wrong thread", unchecked((int)0x8001010E));
            public Task<bool> SeekAsync(double positionSeconds) =>
                throw new System.Runtime.InteropServices.COMException("wrong thread", unchecked((int)0x8001010E));
        }

        [Fact]
        public async Task Seek_sucesso_aplica_posicao_e_faz_clamp_na_duracao()
        {
            var s = new FakeSession("Spotify.exe", playing: true, durationSeconds: 200.0);
            var r1 = await RunSeek(Select("Spotify.exe", null, s), 45.5);
            Assert.True(r1.Success);
            Assert.Equal("Spotify.exe", r1.SessionId);
            Assert.Equal(true, r1.Playing);
            Assert.Equal(45.5, r1.Position);

            var r2 = await RunSeek(Select("Spotify.exe", null, s), 500.0);
            Assert.True(r2.Success);
            Assert.Equal(200.0, r2.Position);
            Assert.Equal(new[] { 45.5, 200.0 }, s.ReceivedSeeks);
        }

        [Fact]
        public async Task Seek_recusado_retorna_rejected()
        {
            var s = new FakeSession("chrome.exe", playing: true) { Accepts = false };
            var r = await RunSeek(Select("chrome.exe", null, s), 30.0);
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.Rejected, r.Error);
            Assert.Equal("chrome.exe", r.SessionId);
        }

        [Fact]
        public async Task Seek_sessao_ausente_ou_nao_encontrada_nao_redireciona()
        {
            var chrome = new FakeSession("chrome.exe", playing: true);
            var notFound = await RunSeek(Select("Spotify.exe", chrome, chrome), 15.0);
            Assert.False(notFound.Success);
            Assert.Equal(MediaErrors.NotFound, notFound.Error);
            Assert.Empty(chrome.ReceivedSeeks);

            var noSession = await RunSeek(Select(null, null), 15.0);
            Assert.False(noSession.Success);
            Assert.Equal(MediaErrors.NoSession, noSession.Error);
        }

        [Fact]
        public async Task Seek_sessao_ambigua_retorna_ambiguous_sem_enviar()
        {
            var a = new FakeSession("chrome.exe", playing: false);
            var b = new FakeSession("chrome.exe", playing: false);
            var r = await RunSeek(Select("chrome.exe", null, a, b), 60.0);
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.Ambiguous, r.Error);
            Assert.Equal(2, r.Candidates);
            Assert.Empty(a.ReceivedSeeks);
            Assert.Empty(b.ReceivedSeeks);
        }

        [Fact]
        public async Task Seek_sessao_que_some_retorna_session_gone()
        {
            var s = new FakeSession("chrome.exe", playing: true) { Gone = true };
            var r = await RunSeek(Select("chrome.exe", null, s), 20.0);
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.SessionGone, r.Error);
        }

        [Theory]
        [InlineData(-1.0)]
        [InlineData(double.NaN)]
        [InlineData(double.PositiveInfinity)]
        [InlineData(double.NegativeInfinity)]
        public async Task Seek_posicao_invalida_retorna_invalid_position(double position)
        {
            var s = new FakeSession("Spotify.exe", playing: true);
            var r = await RunSeek(Select("Spotify.exe", null, s), position);
            Assert.False(r.Success);
            Assert.Equal(MediaErrors.InvalidPosition, r.Error);
            Assert.Empty(s.ReceivedSeeks);
        }

        [Fact]
        public async Task Seek_wrong_thread_sobe_para_recriar_manager()
        {
            var s = new WrongThreadSession();
            await Assert.ThrowsAsync<System.Runtime.InteropServices.COMException>(
                () => RunSeek(Select("x", null, s), 10.0));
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
