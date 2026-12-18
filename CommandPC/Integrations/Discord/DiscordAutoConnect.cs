using Command.Integrations;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Watchdog de conexão do Discord. Enquanto o backend roda, verifica a cada poucos
    /// segundos: se há credenciais + token salvos (discord.json) e não estamos conectados,
    /// tenta reconectar sem popup (interactive:false).
    /// </summary>
    public class DiscordAutoConnect : AutoConnectWatchdogService
    {
        private readonly DiscordRpcService _discord;

        public DiscordAutoConnect(DiscordRpcService discord, ILogger<DiscordAutoConnect> logger) : base(logger) =>
            _discord = discord;

        protected override string ServiceName => "Discord";
        protected override TimeSpan StartupDelay => TimeSpan.FromMilliseconds(2000);
        protected override TimeSpan PollInterval => TimeSpan.FromSeconds(10);
        protected override bool EscalateRepeatedFailures => true;
        protected override bool DeduplicateFailureWarnings => true;
        protected override bool ReportRetryCountOnConnect => true;

        // Pipe inexistente = Discord fechado: estado normal, nao e problema.
        protected override bool IsExpectedTransientError(Exception exception) => exception is IOException;

        protected override async Task<bool> TryConnectAsync(CancellationToken cancellationToken)
        {
            var cfg = _discord.LoadConfig();
            if (string.IsNullOrEmpty(cfg.ClientId) ||
                string.IsNullOrEmpty(cfg.AccessToken) ||
                _discord.Connected)
            {
                return false;
            }

            await _discord.ConnectAsync(interactive: false);
            return true;
        }

        protected override Task OnShutdownAsync(CancellationToken cancellationToken)
        {
            _discord.Disconnect();
            return Task.CompletedTask;
        }
    }
}
