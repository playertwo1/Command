using Command.Integrations;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Reconecta a Tuya no startup e vigia a conexao com intervalo longo (15 min)
    /// para respeitar a cota gratuita da API.
    /// </summary>
    public class TuyaAutoConnect : AutoConnectWatchdogService
    {
        private readonly TuyaService _tuya;

        public TuyaAutoConnect(TuyaService tuya, ILogger<TuyaAutoConnect> logger) : base(logger) =>
            _tuya = tuya;

        protected override string ServiceName => "Tuya";
        protected override TimeSpan StartupDelay => TimeSpan.FromMilliseconds(3000);
        protected override TimeSpan PollInterval => TimeSpan.FromMinutes(15);
        protected override bool EscalateRepeatedFailures => true;

        protected override async Task<bool> TryConnectAsync(CancellationToken cancellationToken)
        {
            if (!_tuya.HasSavedSession() || _tuya.Connected)
                return false;

            await _tuya.ConnectAsync();
            return true;
        }

        protected override Task OnShutdownAsync(CancellationToken cancellationToken) =>
            _tuya.DisposeAsync().AsTask();
    }
}
