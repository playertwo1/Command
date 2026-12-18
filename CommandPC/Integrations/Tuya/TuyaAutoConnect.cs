using System;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Reconecta a Tuya no startup e vigia a conexao, no mesmo espirito do ObsAutoConnect.
    ///
    /// A diferenca importante: o intervalo aqui e LONGO. Cada reconexao reenumera dispositivos
    /// (~4 chamadas por aparelho) e a cota gratuita e de 26 mil chamadas/mes; um watchdog
    /// agressivo queimaria a cota do usuario sozinho. O push MQTT ja tem reconexao propria com
    /// backoff, entao este laco so cobre o caso de a sessao inteira ter caido.
    /// </summary>
    public class TuyaAutoConnect : IHostedService
    {
        private static readonly TimeSpan Interval = TimeSpan.FromMinutes(15);

        private readonly TuyaService _tuya;
        private readonly ILogger<TuyaAutoConnect> _logger;
        private CancellationTokenSource? _cts;
        private int _consecutiveFailures;

        public TuyaAutoConnect(TuyaService tuya, ILogger<TuyaAutoConnect> logger)
        {
            _tuya = tuya;
            _logger = logger;
        }

        public Task StartAsync(CancellationToken cancellationToken)
        {
            _cts = new CancellationTokenSource();
            _ = Task.Run(() => WatchdogAsync(_cts.Token));
            return Task.CompletedTask;
        }

        private async Task WatchdogAsync(CancellationToken ct)
        {
            // Nao competir com o resto do startup.
            try { await Task.Delay(3000, ct); } catch (OperationCanceledException) { return; }

            while (!ct.IsCancellationRequested)
            {
                try
                {
                    if (_tuya.HasSavedSession() && !_tuya.Connected)
                    {
                        await _tuya.ConnectAsync();
                        _consecutiveFailures = 0;
                        _logger.LogInformation("Tuya auto-connect: conectado.");
                    }
                }
#pragma warning disable CA1031 // Auto-connect watchdog retries on any transient failure
                catch (Exception ex)
                {
                    // Sem internet ou token revogado: tenta de novo no proximo ciclo. A
                    // primeira falha costuma ser so a rede ainda subindo depois de um boot,
                    // entao fica em Debug; da segunda em diante o problema e persistente e
                    // precisa aparecer -- ficar mudo aqui ja custou dois dias de deck quebrado.
                    _consecutiveFailures++;
                    if (_consecutiveFailures > 1)
                        _logger.LogWarning("Tuya auto-connect: {N} tentativas seguidas falharam ({Msg})",
                            _consecutiveFailures, ex.Message);
                    else
                        _logger.LogDebug("Tuya auto-connect: {Msg}", ex.Message);
                }
#pragma warning restore CA1031

                try { await Task.Delay(Interval, ct); } catch (OperationCanceledException) { return; }
            }
        }

        public async Task StopAsync(CancellationToken cancellationToken)
        {
            try { _cts?.Cancel(); } catch (ObjectDisposedException) { }
            await _tuya.DisposeAsync();
        }
    }
}
