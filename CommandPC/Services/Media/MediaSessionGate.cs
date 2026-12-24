using System;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;
using Windows.Media.Control;

namespace Command.Services
{
    /// <summary>De onde veio a chamada — define se ela pode ser descartada.</summary>
    internal enum MediaGateOrigin
    {
        /// <summary>Poller de status: ninguém está esperando, desiste na hora.</summary>
        Background,

        /// <summary>Toque do usuário (botão do deck ou REST): espera o portão e tenta
        /// mesmo com o disjuntor aberto.</summary>
        Interactive
    }

    internal class MediaSessionGate<TManager> where TManager : class
    {
        private readonly ILogger _logger;
        private readonly Func<Task<TManager>> _managerFactory;
        private readonly Func<DateTime> _utcNow;
        private readonly SemaphoreSlim _gate = new(1, 1);
        private readonly TimeSpan _backgroundGateWait;
        private readonly TimeSpan _interactiveGateWait;
        private readonly TimeSpan _defaultTimeout;
        private readonly int _failuresToOpen;
        private readonly TimeSpan _circuitCooldown;

        private TManager? _manager;
        private int _consecutiveFailures;
        private long _circuitOpenUntilTicks;

        internal static readonly TimeSpan DefaultBackgroundGateWait = TimeSpan.FromMilliseconds(500);
        internal static readonly TimeSpan DefaultInteractiveGateWait = TimeSpan.FromSeconds(10);
        internal static readonly TimeSpan DefaultOperationTimeout = TimeSpan.FromSeconds(5);
        internal const int DefaultFailuresToOpen = 3;
        internal static readonly TimeSpan DefaultCircuitCooldown = TimeSpan.FromSeconds(60);

        public MediaSessionGate(
            ILogger logger,
            Func<Task<TManager>> managerFactory,
            Func<DateTime>? utcNow = null,
            TimeSpan? backgroundGateWait = null,
            TimeSpan? interactiveGateWait = null,
            TimeSpan? defaultTimeout = null,
            int failuresToOpen = DefaultFailuresToOpen,
            TimeSpan? circuitCooldown = null)
        {
            _logger = logger;
            _managerFactory = managerFactory;
            _utcNow = utcNow ?? (() => DateTime.UtcNow);
            _backgroundGateWait = backgroundGateWait ?? DefaultBackgroundGateWait;
            _interactiveGateWait = interactiveGateWait ?? DefaultInteractiveGateWait;
            _defaultTimeout = defaultTimeout ?? DefaultOperationTimeout;
            _failuresToOpen = Math.Max(1, failuresToOpen);
            _circuitCooldown = circuitCooldown ?? DefaultCircuitCooldown;
        }

        internal bool IsCircuitOpen => Volatile.Read(ref _circuitOpenUntilTicks) > _utcNow().Ticks;
        internal bool HasCachedManager => _manager != null;

        /// <summary>True se a tarefa terminou dentro do prazo. Cancela o timer quando a
        /// tarefa ganha, pra não acumular um Task.Delay pendente por chamada.</summary>
        internal static async Task<bool> CompletesWithinAsync(Task task, TimeSpan timeout)
        {
            using var cts = new CancellationTokenSource();
            var winner = await Task.WhenAny(task, Task.Delay(timeout, cts.Token)).ConfigureAwait(false);
            if (winner != task) return false;
            cts.Cancel();
            return true;
        }

        /// <summary>
        /// Executa uma operação sobre o session manager de forma serializada e com timeout,
        /// devolvendo o fallback em vez de propagar falha — os chamadores tratam ausência de
        /// mídia como estado normal.
        /// </summary>
        public async Task<T> RunAsync<T>(
            Func<TManager, Task<T>> op,
            T fallback,
            string what,
            MediaGateOrigin origin,
            TimeSpan? timeout = null)
        {
            var limit = timeout ?? _defaultTimeout;
            var interactive = origin == MediaGateOrigin.Interactive;

            // Disjuntor aberto: o poller responde na hora, sem tocar no WinRT. Comando do
            // usuário passa assim mesmo — se o broker voltou, é ele quem vai perceber.
            if (Volatile.Read(ref _circuitOpenUntilTicks) > _utcNow().Ticks)
            {
                if (!interactive)
                {
                    _logger.LogDebug("Mídia: '{What}' curto-circuitado — subsistema marcado como indisponível.", what);
                    return fallback;
                }
                _logger.LogInformation("Mídia: '{What}' tentado mesmo com o disjuntor aberto (veio do usuário).", what);
            }

            var gateWait = interactive ? _interactiveGateWait : _backgroundGateWait;
            if (!await _gate.WaitAsync(gateWait).ConfigureAwait(false))
            {
                // Em Warning quando é o usuário: um botão que não faz nada precisa deixar
                // rastro no log, senão vira "parou de funcionar sem motivo".
                if (interactive)
                    _logger.LogWarning(
                        "Mídia: '{What}' descartado — o portão ficou ocupado por {Secs}s. " +
                        "O broker de mídia do Windows provavelmente está travado.",
                        what, gateWait.TotalSeconds);
                else
                    _logger.LogDebug("Mídia: '{What}' descartado — outra operação ainda em voo.", what);
                return fallback;
            }

            try
            {
                var manager = _manager;
                if (manager == null)
                {
                    var request = _managerFactory();
                    if (!await CompletesWithinAsync(request, limit).ConfigureAwait(false))
                    {
                        _logger.LogWarning("Mídia: timeout ({Secs}s) obtendo o session manager.", limit.TotalSeconds);
                        NoteFailure("timeout no RequestAsync");
                        return fallback;
                    }
                    _manager = manager = await request.ConfigureAwait(false);
                }

                var task = op(manager);
                if (!await CompletesWithinAsync(task, limit).ConfigureAwait(false))
                {
                    // O manager é PRESERVADO aqui de propósito. CompletesWithinAsync só
                    // desiste de esperar — a chamada WinRT continua viva (não dá pra cancelar
                    // RPC em voo). Zerar o campo fazia a próxima chamada ativar um segundo
                    // manager por COM e usá-lo EM PARALELO com a órfã, que é exatamente a
                    // concorrência que o portão existe pra impedir — e o jeito de trazer o
                    // RPC_E_WRONG_THREAD de volta. Timeout é sintoma de broker lento; proxy
                    // podre chega como exceção, e aí sim o manager é recriado.
                    _logger.LogWarning("Mídia: timeout ({Secs}s) em '{What}'; a chamada WinRT ficou pendurada.",
                        limit.TotalSeconds, what);
                    NoteFailure($"timeout em {what}");
                    return fallback;
                }

                var result = await task.ConfigureAwait(false);
                NoteSuccess();
                return result;
            }
#pragma warning disable CA1031 // Fronteira WinRT/COM invalida proxy obsoleto e registra falha sem derrubar servico
            catch (Exception ex)
            {
                // Proxy possivelmente obsoleto (serviço de mídia reiniciado, sessão sumiu):
                // força recriação na próxima chamada em vez de repetir o erro para sempre.
                _manager = null;
                _logger.LogError(ex, "Mídia: falha em '{What}'", what);
                NoteFailure($"{ex.GetType().Name} 0x{ex.HResult:X8}");
                return fallback;
            }
#pragma warning restore CA1031
            finally
            {
                _gate.Release();
            }
        }

        // NoteSuccess/NoteFailure só são chamados de dentro do portão, então _consecutiveFailures
        // não precisa de sincronização; o tique de reabertura é lido fora e usa Volatile.
        private void NoteSuccess()
        {
            if (_consecutiveFailures != 0 || Volatile.Read(ref _circuitOpenUntilTicks) != 0)
                _logger.LogInformation("Mídia: subsistema respondendo de novo.");
            _consecutiveFailures = 0;
            Volatile.Write(ref _circuitOpenUntilTicks, 0);
        }

        private void NoteFailure(string reason)
        {
            if (++_consecutiveFailures < _failuresToOpen) return;

            Volatile.Write(ref _circuitOpenUntilTicks, _utcNow().Add(_circuitCooldown).Ticks);
            _logger.LogWarning(
                "Mídia: {N} falhas seguidas ({Reason}); pausando o poller por {Secs}s " +
                "(comandos do usuário continuam passando). " +
                "Normalmente é o broker de mídia do Windows travado, não o Command — " +
                "confirme com um cliente WinRT qualquer antes de procurar bug aqui.",
                _consecutiveFailures, reason, _circuitCooldown.TotalSeconds);
            _consecutiveFailures = 0;
        }
    }

    internal sealed class MediaSessionGate : MediaSessionGate<GlobalSystemMediaTransportControlsSessionManager>
    {
        public MediaSessionGate(ILogger logger)
            : base(logger, () => GlobalSystemMediaTransportControlsSessionManager.RequestAsync().AsTask())
        {
        }
    }
}
