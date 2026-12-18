using Command.Integrations;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Watchdog de conexão do OBS. Enquanto o backend roda, verifica a cada poucos
    /// segundos: se o OBS já foi configurado (obs.json existe) e não estamos conectados,
    /// tenta conectar. Tentativas que falham (OBS fechado) são silenciosas (log Debug).
    /// </summary>
    public class ObsAutoConnect : AutoConnectWatchdogService
    {
        private readonly ObsService _obs;

        public ObsAutoConnect(ObsService obs, ILogger<ObsAutoConnect> logger) : base(logger) =>
            _obs = obs;

        protected override string ServiceName => "OBS";
        protected override TimeSpan StartupDelay => TimeSpan.FromMilliseconds(2000);
        protected override TimeSpan PollInterval => TimeSpan.FromSeconds(10);

        protected override async Task<bool> TryConnectAsync(CancellationToken cancellationToken)
        {
            if (!_obs.HasSavedConfig() || _obs.Connected)
                return false;

            await _obs.ConnectAsync();
            return true;
        }

        protected override Task OnShutdownAsync(CancellationToken cancellationToken)
        {
            _obs.Disconnect();
            return Task.CompletedTask;
        }
    }
}
