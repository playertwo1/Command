using System;
using System.Threading;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;
using System.Threading.Tasks;

namespace Command.Hubs
{
    public class DeckHub : Hub
    {
        private readonly IServiceProvider _services;
        private readonly ILogger<DeckHub> _logger;

        // Nº de clientes conectados. O SystemMonitorService usa isto pra NÃO ficar
        // fazendo broadcast e poll de mídia (WinRT caro) quando ninguém está ouvindo.
        private static int _connectedCount = 0;
        public static int ConnectedCount => Volatile.Read(ref _connectedCount);

        public DeckHub(IServiceProvider services, ILogger<DeckHub> logger)
        {
            _services = services;
            _logger = logger;
        }

        // Ao conectar (ou reconectar), envia o estado atual de cada integração só para este
        // cliente, pra UI não ficar desatualizada após reconexão / reinício do backend.
        public override async Task OnConnectedAsync()
        {
            Interlocked.Increment(ref _connectedCount);
            var connectionId = Context?.ConnectionId ?? "(desconhecido)";
            var deviceId = Context?.User?.FindFirst("device_id")?.Value;
            if (!string.IsNullOrWhiteSpace(Context?.ConnectionId) && !string.IsNullOrWhiteSpace(deviceId))
            {
                GetDeviceRegistry().RegisterConnection(Context.ConnectionId, deviceId);
            }
            // Manda a grade física atual (o configurador web a usa no lugar de um seletor manual).
            if (_services.GetService(typeof(Services.StreamDeckConfigService)) is Services.StreamDeckConfigService cfg)
            {
                try
                {
                    var layout = cfg.GetLayout();
                    await Clients.Caller.SendAsync("ReceiveLayoutUpdate",
                        new { rows = layout.Rows, columns = layout.Columns });
                }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco para nao abortar OnConnectedAsync
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar layout inicial (ReceiveLayoutUpdate) para cliente {ConnectionId}", connectionId);
                }
#pragma warning restore CA1031
            }
            // Estado de cada provedor com estado ao vivo (Discord, OBS, Tuya, timers...).
            if (_services.GetService(typeof(Services.ActionExecutorService)) is Services.ActionExecutorService executor)
            {
                foreach (var provider in executor.StatefulProviders)
                {
                    try { await Clients.Caller.SendAsync(provider.StateEvent, provider.GetState()); }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por provedor
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao enviar estado inicial {StateEvent} para cliente {ConnectionId}", provider.StateEvent, connectionId);
                    }
#pragma warning restore CA1031
                }
            }
            // Botoes de dois estados ligados e valores dos botoes de informacao.
            if (_services.GetService(typeof(Services.ButtonToggleService)) is Services.ButtonToggleService toggles)
            {
                try { await Clients.Caller.SendAsync(Services.ButtonToggleService.Event, toggles.GetState()); }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar estado inicial de toggles ({Event}) para cliente {ConnectionId}", Services.ButtonToggleService.Event, connectionId);
                }
#pragma warning restore CA1031
            }
            if (_services.GetService(typeof(Services.InfoService)) is Services.InfoService info)
            {
                try
                {
                    await Clients.Caller.SendAsync(Services.InfoService.Event, info.GetState());
                    if (info.NowPlaying is { } np)
                        await Clients.Caller.SendAsync(Services.InfoService.NowPlayingEvent, np);
                }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar estado inicial de informacoes ({Event}) para cliente {ConnectionId}", Services.InfoService.Event, connectionId);
                }
#pragma warning restore CA1031
            }
            // Perfil do app em foco, para o celular abrir ja no perfil certo.
            if (_services.GetService(typeof(Services.ForegroundWatcher)) is Services.ForegroundWatcher fg)
            {
                try { await Clients.Caller.SendAsync(Services.ForegroundWatcher.Event, fg.GetState()); }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar perfil em foco inicial ({Event}) para cliente {ConnectionId}", Services.ForegroundWatcher.Event, connectionId);
                }
#pragma warning restore CA1031
            }
            // Historico recente de telemetria (60s) para sparklines imediatos ao conectar/reconectar.
            if (_services.GetService(typeof(Services.SystemMonitorService)) is Services.SystemMonitorService monitor)
            {
                try
                {
                    await Clients.Caller.SendAsync(Services.SystemMonitorService.HistoryEvent, monitor.GetHistorySnapshot());
                }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar historico de telemetria inicial ({Event}) para cliente {ConnectionId}", Services.SystemMonitorService.HistoryEvent, connectionId);
                }
#pragma warning restore CA1031
            }
            await base.OnConnectedAsync();
        }

        public Task ReportPhoneBattery(int percent, bool isCharging)
        {
            var connectionId = Context?.ConnectionId;
            if (string.IsNullOrWhiteSpace(connectionId))
            {
                return Task.CompletedTask;
            }

            GetDeviceRegistry().UpdateBattery(connectionId, percent, isCharging);
            return Task.CompletedTask;
        }

        public override async Task OnDisconnectedAsync(Exception? exception)
        {
            Interlocked.Decrement(ref _connectedCount);
            if (!string.IsNullOrWhiteSpace(Context?.ConnectionId))
            {
                GetDeviceRegistry().UnregisterConnection(Context.ConnectionId);
            }
            await base.OnDisconnectedAsync(exception);
        }

        private Services.ConnectedDeviceRegistry GetDeviceRegistry() =>
            _services.GetService(typeof(Services.ConnectedDeviceRegistry)) as Services.ConnectedDeviceRegistry
            ?? Services.ConnectedDeviceRegistry.Shared;
    }
}
