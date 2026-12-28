using System;
using System.Collections.Concurrent;
using System.Threading;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;
using System.Threading.Tasks;

namespace Command.Hubs
{
    public class DeckHub : Hub
    {
        public const string ClipboardUpdateEvent = "ReceiveClipboardUpdate";
        public const string IconPacksUpdateEvent = "ReceiveIconPacksUpdate";
        public const string SliderValueEvent = "ReceiveSliderValue";
        public const string MobileClientsGroupName = "clients:mobile";
        public const string ClipboardAutoSyncGroupName = "clipboard:auto-sync";

        private readonly IServiceProvider _services;
        private readonly ILogger<DeckHub> _logger;

        // Nº de clientes conectados. O SystemMonitorService usa isto pra NÃO ficar
        // fazendo broadcast e poll de mídia (WinRT caro) quando ninguém está ouvindo.
        private static int _connectedCount = 0;
        public static int ConnectedCount => Volatile.Read(ref _connectedCount);

        private static readonly ConcurrentDictionary<string, byte> _clipboardAutoSyncConnections =
            new(StringComparer.Ordinal);
        public static int ClipboardAutoSyncSubscriberCount => _clipboardAutoSyncConnections.Count;

        public DeckHub(IServiceProvider services, ILogger<DeckHub> logger)
        {
            _services = services;
            _logger = logger;
        }

        public static string DeviceGroupName(string deviceId) => $"device:{deviceId.Trim()}";

        private HttpContext? TryGetHttpContext() =>
            Context?.Features is null ? null : Context.GetHttpContext();

        private string? ResolveDeviceId()
        {
            var claim = Context?.User?.FindFirst("device_id")?.Value;
            if (!string.IsNullOrWhiteSpace(claim)) return claim.Trim();

            var http = TryGetHttpContext();
            if (http is null) return null;

            if (http.Request.Headers.TryGetValue("X-Device-Id", out var header) &&
                !string.IsNullOrWhiteSpace(header))
            {
                return header.ToString().Trim();
            }

            if (http.Request.Query.TryGetValue("deviceId", out var query) &&
                !string.IsNullOrWhiteSpace(query))
            {
                return query.ToString().Trim();
            }

            return null;
        }

        private bool IsWebConfiguratorClient()
        {
            var http = TryGetHttpContext();
            return http is not null &&
                   string.Equals(http.Request.Query["client"].ToString(), "web", StringComparison.OrdinalIgnoreCase);
        }

        public async Task<bool> SetClipboardAutoSync(bool enabled)
        {
            var connectionId = Context?.ConnectionId;
            if (string.IsNullOrWhiteSpace(connectionId) || IsWebConfiguratorClient())
            {
                return false;
            }

            if (enabled)
            {
                _clipboardAutoSyncConnections[connectionId] = 0;
                if (Groups is not null)
                {
                    await Groups.AddToGroupAsync(connectionId, ClipboardAutoSyncGroupName);
                }
            }
            else
            {
                _clipboardAutoSyncConnections.TryRemove(connectionId, out _);
                if (Groups is not null)
                {
                    await Groups.RemoveFromGroupAsync(connectionId, ClipboardAutoSyncGroupName);
                }
            }

            return true;
        }

        public Task<bool> AcknowledgeSharePush(string pushId)
        {
            if (_services.GetService(typeof(Services.ISharePushService)) is not Services.ISharePushService sharePush)
            {
                return Task.FromResult(false);
            }

            var deviceId = ResolveDeviceId();
            return Task.FromResult(sharePush.AcknowledgePush(pushId, deviceId));
        }

        // Ao conectar (ou reconectar), envia o estado atual de cada integração só para este
        // cliente, pra UI não ficar desatualizada após reconexão / reinício do backend.
        public override async Task OnConnectedAsync()
        {
            Interlocked.Increment(ref _connectedCount);
            var connectionId = Context?.ConnectionId ?? "(desconhecido)";
            var deviceId = ResolveDeviceId();
            if (!string.IsNullOrWhiteSpace(Context?.ConnectionId) && !string.IsNullOrWhiteSpace(deviceId))
            {
                GetDeviceRegistry().RegisterConnection(Context.ConnectionId, deviceId);
            }
            if (!IsWebConfiguratorClient() && Context?.ConnectionId is not null && Groups is not null)
            {
                try
                {
                    await Groups.AddToGroupAsync(Context.ConnectionId, MobileClientsGroupName);
                }
#pragma warning disable CA1031 // Best-effort group registration on connect
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao registrar cliente {ConnectionId} no grupo de clientes móveis", connectionId);
                }
#pragma warning restore CA1031
            }
            if (!string.IsNullOrWhiteSpace(deviceId) && Context?.ConnectionId is not null && Groups is not null)
            {
                try
                {
                    await Groups.AddToGroupAsync(Context.ConnectionId, DeviceGroupName(deviceId));
                }
#pragma warning disable CA1031 // Best-effort group registration on connect
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao registrar cliente {ConnectionId} no grupo do dispositivo {DeviceId}", connectionId, deviceId);
                }
#pragma warning restore CA1031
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
            // Estado de cada provedor com estado ao vivo (Discord, OBS, Tuya, timers, variaveis...).
            bool variablesSent = false;
            if (_services.GetService(typeof(Services.ActionExecutorService)) is Services.ActionExecutorService executor)
            {
                foreach (var provider in executor.StatefulProviders)
                {
                    try
                    {
                        await Clients.Caller.SendAsync(provider.StateEvent, provider.GetState());
                        if (string.Equals(provider.StateEvent, Services.VariableService.Event, StringComparison.Ordinal))
                            variablesSent = true;
                    }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por provedor
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao enviar estado inicial {StateEvent} para cliente {ConnectionId}", provider.StateEvent, connectionId);
                    }
#pragma warning restore CA1031
                }
            }
            if (!variablesSent && _services.GetService(typeof(Services.VariableService)) is Services.VariableService variables)
            {
                try { await Clients.Caller.SendAsync(Services.VariableService.Event, variables.GetStatePayload()); }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar estado inicial de variaveis ({Event}) para cliente {ConnectionId}", Services.VariableService.Event, connectionId);
                }
#pragma warning restore CA1031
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
            // Estado de política de áudio durante ligação ativa, para exibir o banner na reconexão.
            if (_services.GetService(typeof(Services.ICallAudioPolicyService)) is Services.ICallAudioPolicyService callAudio)
            {
                try
                {
                    await Clients.Caller.SendAsync(Services.CallAudioPolicyService.StateEvent, callAudio.GetState());
                }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco para nao abortar OnConnectedAsync
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar estado inicial de call-audio ({Event}) para cliente {ConnectionId}", Services.CallAudioPolicyService.StateEvent, connectionId);
                }
#pragma warning restore CA1031
            }
            // Estado inicial de brilho e modo de projeção dos monitores.
            if (_services.GetService(typeof(Services.IDisplayControlService)) is Services.IDisplayControlService displayControl)
            {
                try
                {
                    await Clients.Caller.SendAsync(Services.DisplayControlService.StateEvent, displayControl.GetState());
                }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco para nao abortar OnConnectedAsync
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar estado inicial de display ({Event}) para cliente {ConnectionId}", Services.DisplayControlService.StateEvent, connectionId);
                }
#pragma warning restore CA1031
            }
            // Estado inicial de timer de energia agendado (shutdown/sleep/restart/lock/display_off).
            if (_services.GetService(typeof(Services.IPowerControlService)) is Services.IPowerControlService powerControl)
            {
                try
                {
                    await Clients.Caller.SendAsync(Services.PowerControlService.PowerScheduleEvent, powerControl.GetScheduledPowerAction());
                }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco para nao abortar OnConnectedAsync
                catch (Exception ex)
                {
                    _logger.LogWarning(ex, "Falha ao enviar estado inicial de agendamento de energia ({Event}) para cliente {ConnectionId}", Services.PowerControlService.PowerScheduleEvent, connectionId);
                }
#pragma warning restore CA1031
            }
            // Replay de envios PC-para-celular ainda nao expirados e nao confirmados por este dispositivo.
            if (!IsWebConfiguratorClient() &&
                _services.GetService(typeof(Services.ISharePushService)) is Services.ISharePushService sharePush)
            {
                foreach (var pending in sharePush.GetPendingPushesForDevice(deviceId))
                {
                    try
                    {
                        await Clients.Caller.SendAsync(Services.SharePushService.EventName, pending);
                    }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por item
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao reenviar share push pendente {PushId} para cliente {ConnectionId}", pending.PushId, connectionId);
                    }
#pragma warning restore CA1031
                }
            }
            if (_services.GetService(typeof(Services.IPhoneMediaBridgeService)) is Services.IPhoneMediaBridgeService phoneMedia)
            {
                try
                {
                    await Clients.Caller.SendAsync(
                        Services.PhoneMediaBridgeService.ReceivePhoneMediaStateEvent,
                        phoneMedia.GetCurrentState());
                }
#pragma warning disable CA1031 // Envio inicial SignalR e best-effort por bloco
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Falha ao enviar estado inicial de mídia do celular para cliente {ConnectionId}", connectionId);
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

        public async Task ReportPhoneMediaState(Models.PhoneMediaStateDto? state)
        {
            var connectionId = Context?.ConnectionId;
            if (string.IsNullOrWhiteSpace(connectionId))
            {
                return;
            }

            if (_services.GetService(typeof(Services.IPhoneMediaBridgeService)) is Services.IPhoneMediaBridgeService phoneMedia)
            {
                await phoneMedia.UpdateStateAsync(connectionId, ResolveDeviceId(), state);
            }
        }

        private string? ResolveHoldOwner()
        {
            var deviceId = ResolveDeviceId();
            if (!string.IsNullOrWhiteSpace(deviceId)) return deviceId;

            var connectionId = Context?.ConnectionId;
            return string.IsNullOrWhiteSpace(connectionId) ? null : connectionId.Trim();
        }

        public Task<bool> HoldKey(string profileId, string buttonId)
        {
            var owner = ResolveHoldOwner();
            if (string.IsNullOrWhiteSpace(owner)) return Task.FromResult(false);
            if (_services.GetService(typeof(Services.StreamDeckConfigService)) is not Services.StreamDeckConfigService cfg ||
                _services.GetService(typeof(Services.HeldKeyTracker)) is not Services.HeldKeyTracker tracker)
            {
                return Task.FromResult(false);
            }

            if (!cfg.TryGetButton(profileId, buttonId, out var button) || !button.HoldToPress)
                return Task.FromResult(false);

            var action = button.Action;
            if (action == null || !string.Equals(action.Type, "hotkey", StringComparison.OrdinalIgnoreCase))
                return Task.FromResult(false);

            action.Parameters.TryGetValue("keys", out var keys);
            if (string.IsNullOrWhiteSpace(keys)) return Task.FromResult(false);

            try
            {
                var strokes = Lib.Input.KeySequence.Parse(keys);
                if (strokes.Count == 0) return Task.FromResult(false);
                return Task.FromResult(tracker.Hold(owner, $"{profileId}:{buttonId}", strokes[0], button.HoldRepeat));
            }
            catch (FormatException)
            {
                return Task.FromResult(false);
            }
        }

        public Task<bool> RenewHoldKey(string profileId, string buttonId)
        {
            var owner = ResolveHoldOwner();
            if (string.IsNullOrWhiteSpace(owner)) return Task.FromResult(false);
            if (_services.GetService(typeof(Services.HeldKeyTracker)) is not Services.HeldKeyTracker tracker)
                return Task.FromResult(false);

            return Task.FromResult(tracker.Renew(owner, $"{profileId}:{buttonId}"));
        }

        public Task<bool> ReleaseKey(string profileId, string buttonId)
        {
            var owner = ResolveHoldOwner();
            if (string.IsNullOrWhiteSpace(owner)) return Task.FromResult(false);
            if (_services.GetService(typeof(Services.HeldKeyTracker)) is not Services.HeldKeyTracker tracker)
                return Task.FromResult(false);

            return Task.FromResult(tracker.Release(owner, $"{profileId}:{buttonId}"));
        }

        public Task RegisterSmsBridge(bool enabled)
        {
            if (_services.GetService(typeof(Services.ISmsBridgeService)) is Services.ISmsBridgeService sms &&
                !string.IsNullOrWhiteSpace(Context?.ConnectionId))
            {
                if (enabled)
                {
                    sms.RegisterPhoneBridge(Context.ConnectionId, ResolveDeviceId());
                }
                else
                {
                    sms.UnregisterPhoneBridge(Context.ConnectionId);
                }
            }
            return Task.CompletedTask;
        }

        public Task SubmitSmsBridgeResponse(string requestId, string payloadJson, string? error = null)
        {
            if (_services.GetService(typeof(Services.ISmsBridgeService)) is Services.ISmsBridgeService sms)
            {
                sms.CompletePendingRequest(requestId, payloadJson, error);
            }
            return Task.CompletedTask;
        }

        public override async Task OnDisconnectedAsync(Exception? exception)
        {
            Interlocked.Decrement(ref _connectedCount);
            if (!string.IsNullOrWhiteSpace(Context?.ConnectionId))
            {
                var deviceId = ResolveDeviceId();
                var registry = GetDeviceRegistry();
                _clipboardAutoSyncConnections.TryRemove(Context.ConnectionId, out _);
                registry.UnregisterConnection(Context.ConnectionId);
                if (_services.GetService(typeof(Services.ISmsBridgeService)) is Services.ISmsBridgeService sms)
                {
                    sms.UnregisterPhoneBridge(Context.ConnectionId);
                }
                if (_services.GetService(typeof(Services.IPhoneMediaBridgeService)) is Services.IPhoneMediaBridgeService phoneMedia)
                {
                    await phoneMedia.ClearConnectionAsync(Context.ConnectionId);
                }
                if (_services.GetService(typeof(Services.HeldKeyTracker)) is Services.HeldKeyTracker tracker)
                {
                    tracker.ReleaseOwner(Context.ConnectionId);
                    if (!string.IsNullOrWhiteSpace(deviceId) && !registry.IsConnected(deviceId))
                    {
                        tracker.ReleaseOwner(deviceId);
                    }
                }
            }
            await base.OnDisconnectedAsync(exception);
        }

        private Services.ConnectedDeviceRegistry GetDeviceRegistry() =>
            _services.GetService(typeof(Services.ConnectedDeviceRegistry)) as Services.ConnectedDeviceRegistry
            ?? Services.ConnectedDeviceRegistry.Shared;
    }
}
