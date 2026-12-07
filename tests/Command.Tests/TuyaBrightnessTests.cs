using System;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using Command.Services.Tuya;
using Xunit;

namespace Command.Tests
{
    /// <summary>Brilho e publicacao de estado, com aparelho fake: sem conta, chave nem lampada real.</summary>
    public class TuyaBrightnessTests
    {
        private static (FakeTuyaGateway g, TuyaCommandCoordinator c) Make(TuyaDevice d)
        {
            var g = new FakeTuyaGateway();
            g.Devices[d.Id] = d;
            return (g, new TuyaCommandCoordinator(g, TimeSpan.FromMilliseconds(300)));
        }

        [Theory]
        [InlineData(0, 10)]
        [InlineData(100, 1000)]
        [InlineData(50, 505)]
        [InlineData(150, 1000)]   // acima do limite: trava no maximo
        [InlineData(-20, 10)]     // abaixo: trava no minimo
        public void Percentual_vira_valor_na_faixa_real_do_aparelho(double pct, long esperado)
        {
            var fn = new TuyaFunction { Type = "Integer", Values = "{\"min\":10,\"max\":1000,\"step\":1}" };
            Assert.Equal(esperado, TuyaCommandCoordinator.PercentToRaw(fn, pct));
        }

        [Fact]
        public void Passo_da_faixa_e_respeitado()
        {
            var fn = new TuyaFunction { Type = "Integer", Values = "{\"min\":0,\"max\":100,\"step\":10}" };
            Assert.Equal(40, TuyaCommandCoordinator.PercentToRaw(fn, 43));
        }

        [Theory]
        [InlineData(null)]
        [InlineData("")]
        [InlineData("nao e json")]
        [InlineData("{\"min\":5}")]
        [InlineData("{\"min\":10,\"max\":10}")]
        public void Faixa_ilegivel_nao_gera_valor(string? values)
        {
            var fn = new TuyaFunction { Type = "Integer", Values = values };
            Assert.Null(TuyaCommandCoordinator.PercentToRaw(fn, 50));
        }

        [Fact]
        public async Task Brilho_envia_valor_cru_e_so_confirma_com_o_push()
        {
            var (g, c) = Make(FakeTuyaGateway.Light(on: true, dimmer: true));
            var s = await c.SetBrightnessAsync("d1", 50);
            Assert.Equal(TuyaButtonPhase.Confirmed, s.Phase);
            Assert.Equal(1, g.Sent);
            Assert.Equal(505L, Convert.ToInt64(g.Devices["d1"].Status["bright_value_v2"]));
        }

        [Fact]
        public async Task Brilho_sem_retorno_do_push_vira_falha()
        {
            var (g, c) = Make(FakeTuyaGateway.Light(on: true, dimmer: true));
            g.AutoConfirm = false;
            var s = await c.SetBrightnessAsync("d1", 50);
            Assert.Equal(TuyaButtonPhase.Failed, s.Phase);
            Assert.Equal("timeout", s.Reason);
            Assert.False(g.Devices["d1"].Status.ContainsKey("bright_value_v2"));
        }

        [Fact]
        public async Task Aparelho_sem_brilho_falha_sem_enviar_nada()
        {
            var (g, c) = Make(FakeTuyaGateway.Light(dimmer: false));
            var s = await c.SetBrightnessAsync("d1", 50);
            Assert.Equal(TuyaButtonPhase.Failed, s.Phase);
            Assert.Equal("unsupported", s.Reason);
            Assert.Equal(0, g.Sent);
        }

        [Fact]
        public async Task Brilho_com_faixa_ilegivel_falha_sem_enviar()
        {
            var d = FakeTuyaGateway.Light(dimmer: true);
            d.Functions["bright_value_v2"].Values = "???";
            var (g, c) = Make(d);
            var s = await c.SetBrightnessAsync("d1", 50);
            Assert.Equal("bad-range", s.Reason);
            Assert.Equal(0, g.Sent);
        }

        [Fact]
        public async Task Brilho_em_aparelho_offline_ou_sumido_nao_envia()
        {
            var (g, c) = Make(FakeTuyaGateway.Light(dimmer: true));
            g.Devices["d1"].Online = false;
            Assert.Equal(TuyaButtonPhase.Offline, (await c.SetBrightnessAsync("d1", 30)).Phase);

            var gone = await c.SetBrightnessAsync("naoexiste", 30);
            Assert.Equal(TuyaButtonPhase.Failed, gone.Phase);
            Assert.Equal("missing", gone.Reason);
            Assert.Equal(0, g.Sent);
        }

        [Fact]
        public async Task Brilho_com_push_caido_fica_desatualizado()
        {
            var (g, c) = Make(FakeTuyaGateway.Light(dimmer: true));
            g.SetPush(false);
            var s = await c.SetBrightnessAsync("d1", 30);
            Assert.Equal(TuyaButtonPhase.Stale, s.Phase);
            Assert.Equal(0, g.Sent);
        }

        [Fact]
        public void Prefere_bright_value_v2_a_bright_value()
        {
            var d = FakeTuyaGateway.Light(dimmer: true);
            d.Functions["bright_value"] = new TuyaFunction { Type = "Integer", Values = "{\"min\":0,\"max\":255}" };
            Assert.Equal("bright_value_v2", TuyaCommandCoordinator.BrightnessCode(d));
            Assert.Null(TuyaCommandCoordinator.BrightnessCode(FakeTuyaGateway.Light()));
        }

        [Fact]
        public async Task Snapshot_traz_o_ultimo_estado_para_quem_conecta_depois()
        {
            var (g, c) = Make(FakeTuyaGateway.Light());
            Assert.Empty(c.Snapshot());
            await c.ToggleAsync("d1", "switch_led");

            var snap = Assert.Single(c.Snapshot());
            Assert.Equal(TuyaButtonPhase.Available, snap.Phase); // confirmado ja repousou
            Assert.True(snap.On);

            g.Devices["d1"].Online = false;
            Assert.Equal(TuyaButtonPhase.Offline, Assert.Single(c.Snapshot()).Phase);
        }

        [Fact]
        public void Payload_do_botao_usa_fase_em_minusculas_e_nao_leva_segredo()
        {
            var state = new TuyaButtonState("d1", "switch_led", TuyaButtonPhase.Stale, true, "push-down");
            var json = JsonSerializer.Serialize(state.ToPayload());
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            Assert.Equal("stale", root.GetProperty("phase").GetString());
            Assert.Equal("d1", root.GetProperty("deviceId").GetString());
            Assert.True(root.GetProperty("on").GetBoolean());
            Assert.Equal(new[] { "code", "deviceId", "on", "phase", "reason" },
                root.EnumerateObject().Select(p => p.Name).OrderBy(n => n).ToArray());
        }

        [Fact]
        public async Task Perda_e_volta_do_push_reconcilia_o_botao()
        {
            var (g, c) = Make(FakeTuyaGateway.Light());
            await c.ToggleAsync("d1", "switch_led");
            var phases = new System.Collections.Generic.List<TuyaButtonPhase>();
            c.StateChanged += s => phases.Add(s.Phase);

            g.SetPush(false);
            g.SetPush(true);

            Assert.Equal(new[] { TuyaButtonPhase.Stale, TuyaButtonPhase.Available }, phases);
        }
    }
}
