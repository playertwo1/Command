using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Command.Services.Tuya;
using Xunit;

namespace Command.Tests
{
    /// <summary>Dispositivo fake: nenhuma conta, chave de API ou aparelho real.</summary>
    internal sealed class FakeTuyaGateway : ITuyaGateway
    {
        public readonly Dictionary<string, TuyaDevice> Devices = new();
        public bool PushConnected { get; set; } = true;
        public bool AutoConfirm = true;
        public bool ThrowOnSend;
        public int Sent;
        public event Action<TuyaStatusReport>? StatusReported;
        public event Action<bool>? ConnectionChanged;

        public TuyaDevice? GetDevice(string id) => Devices.TryGetValue(id, out var d) ? d : null;

        public async Task SendCommandAsync(string deviceId, string code, object? value, CancellationToken ct = default)
        {
            Sent++;
            if (ThrowOnSend) throw new InvalidOperationException("nuvem fora");
            if (AutoConfirm)
            {
                await Task.Delay(10, ct);
                Report(deviceId, code, value);
            }
        }

        public void Report(string deviceId, string code, object? value)
        {
            Devices[deviceId].Status[code] = value;
            StatusReported?.Invoke(new TuyaStatusReport { DeviceId = deviceId, Changes = { [code] = value } });
        }

        public void SetPush(bool on) { PushConnected = on; ConnectionChanged?.Invoke(on); }

        public static TuyaDevice Light(string id = "d1", bool on = false, bool dimmer = false)
        {
            var d = new TuyaDevice { Id = id, Name = "Luz", Category = "dj", Online = true };
            d.Status["switch_led"] = on;
            d.Functions["switch_led"] = new TuyaFunction { Type = "Boolean" };
            if (dimmer) d.Functions["bright_value_v2"] = new TuyaFunction { Type = "Integer", Values = "{\"min\":10,\"max\":1000}" };
            return d;
        }
    }

    public class TuyaCommandCoordinatorTests
    {
        private static (FakeTuyaGateway g, TuyaCommandCoordinator c, List<TuyaButtonPhase> phases) Make(TuyaDevice? d = null)
        {
            var g = new FakeTuyaGateway();
            d ??= FakeTuyaGateway.Light();
            g.Devices[d.Id] = d;
            var c = new TuyaCommandCoordinator(g, TimeSpan.FromMilliseconds(300));
            var phases = new List<TuyaButtonPhase>();
            c.StateChanged += s => phases.Add(s.Phase);
            return (g, c, phases);
        }

        [Fact]
        public async Task Luz_disponivel_enviando_confirmado()
        {
            var (g, c, phases) = Make();
            var s = await c.ToggleAsync("d1", "switch_led");
            Assert.Equal(TuyaButtonPhase.Confirmed, s.Phase);
            Assert.True(s.On);
            Assert.Equal(new[] { TuyaButtonPhase.Sending, TuyaButtonPhase.Confirmed }, phases);
            Assert.Equal(TuyaButtonPhase.Available, c.GetState("d1", "switch_led").Phase);
        }

        [Fact]
        public async Task Envio_sem_retorno_do_push_nao_confirma()
        {
            var (g, c, _) = Make();
            g.AutoConfirm = false;
            var s = await c.ToggleAsync("d1", "switch_led");
            Assert.Equal(TuyaButtonPhase.Failed, s.Phase);
            Assert.Equal("timeout", s.Reason);
            Assert.False(g.Devices["d1"].Status["switch_led"] is true); // sem inversao otimista
        }

        [Fact]
        public async Task Erro_de_envio_vira_falha()
        {
            var (g, c, _) = Make();
            g.ThrowOnSend = true;
            var s = await c.ToggleAsync("d1", "switch_led");
            Assert.Equal(TuyaButtonPhase.Failed, s.Phase);
            Assert.Equal("send-error", s.Reason);
        }

        [Fact]
        public async Task Segundo_toque_durante_envio_e_ignorado()
        {
            var (g, c, _) = Make();
            g.AutoConfirm = false;
            var first = c.ToggleAsync("d1", "switch_led");
            var second = await c.ToggleAsync("d1", "switch_led");
            Assert.Equal(TuyaButtonPhase.Sending, second.Phase);
            Assert.Equal(1, g.Sent);
            g.Report("d1", "switch_led", true);
            Assert.Equal(TuyaButtonPhase.Confirmed, (await first).Phase);
        }

        [Fact]
        public async Task Aparelho_offline_nao_envia()
        {
            var d = FakeTuyaGateway.Light(); d.Online = false;
            var (g, c, _) = Make(d);
            var s = await c.ToggleAsync("d1", "switch_led");
            Assert.Equal(TuyaButtonPhase.Offline, s.Phase);
            Assert.Equal(0, g.Sent);
        }

        [Fact]
        public async Task Aparelho_desaparecido_falha_sem_enviar()
        {
            var (g, c, _) = Make();
            g.Devices.Remove("d1");
            var s = await c.ToggleAsync("d1", "switch_led");
            Assert.Equal(TuyaButtonPhase.Failed, s.Phase);
            Assert.Equal("missing", s.Reason);
            Assert.Equal(0, g.Sent);
        }

        [Fact]
        public async Task Push_caido_fica_desatualizado_e_reconcilia_ao_voltar()
        {
            var (g, c, _) = Make();
            await c.ToggleAsync("d1", "switch_led");
            g.SetPush(false);
            Assert.Equal(TuyaButtonPhase.Stale, c.GetState("d1", "switch_led").Phase);
            var blocked = await c.ToggleAsync("d1", "switch_led");
            Assert.Equal(TuyaButtonPhase.Stale, blocked.Phase);
            g.SetPush(true);
            Assert.Equal(TuyaButtonPhase.Available, c.GetState("d1", "switch_led").Phase);
        }

        [Fact]
        public async Task Mudanca_externa_reconcilia_sem_enviar()
        {
            var (g, c, phases) = Make();
            g.Report("d1", "switch_led", true); // alguem ligou no interruptor/app
            Assert.Equal(0, g.Sent);
            Assert.True(c.GetState("d1", "switch_led").On);
            Assert.Contains(TuyaButtonPhase.Available, phases);
        }

        [Fact]
        public async Task Dp_inexistente_e_recusado()
        {
            var (g, c, _) = Make();
            var s = await c.SetAsync("d1", "bright_value_v2", 500);
            Assert.Equal("unsupported", s.Reason);
            Assert.Equal(0, g.Sent);
        }

        [Fact]
        public void Brilho_so_quando_o_aparelho_declara_suporte()
        {
            Assert.False(TuyaCommandCoordinator.SupportsBrightness(FakeTuyaGateway.Light()));
            Assert.True(TuyaCommandCoordinator.SupportsBrightness(FakeTuyaGateway.Light(dimmer: true)));
        }
    }
}
