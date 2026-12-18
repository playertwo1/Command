using Command.Lib;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Hubs;
using Command.Services.Tuya;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Plugin Tuya/Smart Life (cobre as marcas que sao rebrand da Tuya: Nova Digital, Positivo,
    /// RSmart, Elgin...). Mesmo formato do ObsService: config em %LocalAppData%\Command,
    /// estado espelhado ao vivo pelo SignalR, e um watchdog cuidando da conexao.
    ///
    /// O estado vem por PUSH (MQTT), nunca por polling: o tier gratuito da Tuya permite ~26 mil
    /// chamadas de API por mes (~0,6/min), o que torna polling impossivel; as mensagens de push
    /// tem cota separada de 68 mil/mes.
    /// </summary>
    public class TuyaService : IAsyncDisposable, Integrations.IIntegration, ITuyaGateway
    {
        private readonly ILogger<TuyaService> _logger;
        private readonly IHubContext<DeckHub> _hub;
        private readonly HttpClient _http;

        private readonly SemaphoreSlim _connectLock = new(1, 1);
        private readonly ConcurrentDictionary<string, TuyaDevice> _devices = new();

        private TuyaConfig _config = new();
        private List<TuyaHome> _homes = new();
        private TuyaApiClient? _api;
        private TuyaDeviceRepository? _repo;
        private TuyaMqttClient? _mqtt;
        private int _connectedEpoch = -1;
        private Task? _inFlightRefresh;
        private int _inFlightRefreshEpoch = -1;

        // Pareamento em andamento (o QR expira em 1-2 min, entao isso e efemero de proposito).
        private (string Token, string UserCode, DateTime Expires)? _pendingPairing;

        // Revogacao x gravacao da sessao. _sessionEpoch sobe a cada revogacao; quem comecou antes
        // dela (poll de pareamento, renovacao de token de uma conexao antiga, refresh em voo)
        // descobre aqui que a sessao nao existe mais e nao a regrava. _sessionLock serializa todo
        // acesso ao tuya.json, as trocas de _config e o cancelamento do refresh ativo.
        private readonly object _sessionLock = new();
        private int _sessionEpoch;
        private CancellationTokenSource? _activeRefreshCts;

        public bool Connected => _api != null;

        public string Name => "tuya";
        public string Title => "Tuya";
        public bool IsConnected => Connected;
        public bool PushConnected => _mqtt?.Connected ?? false;

        /// <summary>Maquina de estados do botao (Enviando/Confirmado/Falha/Offline/Desatualizado).</summary>
        public TuyaCommandCoordinator Buttons { get; }

        // O MQTT e recriado a cada reenumeracao; estes eventos sao estaveis para o coordenador.
        public event Action<TuyaStatusReport>? StatusReported;
        public event Action<bool>? ConnectionChanged;

        public TuyaService(ILogger<TuyaService> logger, IHubContext<DeckHub> hub, IHttpClientFactory httpFactory,
            string? configPathOverride = null)
        {
            _logger = logger;
            _hub = hub;
            _http = httpFactory.CreateClient("tuya");
            _configPath = configPathOverride ?? DefaultConfigPath;
            _config = LoadConfig();

            Buttons = new TuyaCommandCoordinator(this);
            Buttons.StateChanged += state => _ = BroadcastButtonStateAsync(state);
        }

        // ---- Config em %LocalAppData%\Command\tuya.json ----

        private readonly string _configPath;

        private string ConfigPath => _configPath;

        private static string DefaultConfigPath
        {
            get
            {
                var dir = AppPaths.LocalDir;
                return Path.Combine(dir, "tuya.json");
            }
        }

        public TuyaConfig LoadConfig()
        {
            try
            {
                if (File.Exists(ConfigPath))
                    return JsonSerializer.Deserialize<TuyaConfig>(SecretFile.ReadAllText(ConfigPath)) ?? new TuyaConfig();
            }
#pragma warning disable CA1031 // Fallback to empty Tuya config on unreadable file
            catch (Exception ex)
            {
                _logger.LogWarning("Tuya: config ilegivel ({Msg}); comecando do zero", ex.Message);
            }
#pragma warning restore CA1031
            return new TuyaConfig();
        }

        public bool HasSavedSession() => _config.HasSession;

        /// <summary>
        /// Grava em arquivo temporario e troca, em vez de escrever por cima. Uma queda de luz
        /// no meio de um WriteAllText deixa o tuya.json truncado, o LoadConfig cai no catch e
        /// a sessao evapora -- o usuario tem que refazer o pareamento por QR. Aqui o arquivo
        /// bom so e substituido depois que o novo esta inteiro no disco.
        /// </summary>
        private void SaveConfig()
        {
            var path = ConfigPath;
            var tmp = path + ".tmp";
            try
            {
                SecretFile.WriteAllText(tmp, JsonSerializer.Serialize(_config));

                if (File.Exists(path))
                    File.Replace(tmp, path, null);
                else
                    File.Move(tmp, path);
            }
#pragma warning disable CA1031 // Best-effort Tuya config persistence
            catch (Exception ex)
            {
                _logger.LogError("Tuya: falha ao salvar config: {Msg}", ex.Message);
                try { if (File.Exists(tmp)) File.Delete(tmp); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
#pragma warning restore CA1031
        }

        // ---- Pareamento por QR ----

        /// <summary>Passo 1: gera o QR que o usuario escaneia com o app Smart Life / Tuya Smart.</summary>
        public async Task<object> StartPairingAsync(string userCode)
        {
            var auth = new TuyaAuth(_http, _logger);
            var (token, payload) = await auth.RequestQrCodeAsync(userCode, _config.ClientId, _config.Schema);

            _pendingPairing = (token, userCode, DateTime.UtcNow.AddMinutes(2));

            // O QR ja vai renderizado: o app Flutter nao tem lib de geracao de QR (so de
            // leitura), e o backend ja carrega o QRCoder para o pareamento do proprio Command.
            var png = Convert.ToBase64String(Lib.PairingInfo.BuildQrPng(payload));

            return new { qrPayload = payload, qrPng = png, expiresInSeconds = 120 };
        }

        /// <summary>
        /// Passo 2: o configurador chama isso em laco ate virar true. Devolve false enquanto
        /// o usuario nao escaneou -- nao e erro.
        /// </summary>
        public async Task<bool> PollPairingAsync()
        {
            if (_pendingPairing is not { } pending) return false;

            if (DateTime.UtcNow > pending.Expires)
            {
                _pendingPairing = null;
                throw new InvalidOperationException("QR expirado; gere outro.");
            }

            int epoch;
            lock (_sessionLock) epoch = _sessionEpoch;

            var auth = new TuyaAuth(_http, _logger);
            var token = await auth.TryCompleteLoginAsync(pending.Token, pending.UserCode, _config.ClientId);
            if (token == null) return false;

            lock (_sessionLock)
            {
                // Revogado (ou QR trocado) enquanto a Tuya respondia: descarta o login em vez de
                // ressuscitar uma sessao que o usuario acabou de remover.
                if (epoch != _sessionEpoch || _pendingPairing is not { } current || current.Token != pending.Token)
                {
                    _logger.LogInformation("Tuya: pareamento descartado (sessao revogada ou QR substituido)");
                    return false;
                }

                _pendingPairing = null;
                _config.UserCode = pending.UserCode;
                _config.Token = token;
                SaveConfig();
            }

            _logger.LogInformation("Tuya: pareado (uid {Uid}, endpoint {Endpoint})", token.Uid, token.Endpoint);

            await ConnectAsync();
            return true;
        }

        // ---- Conexao ----

        public async Task ConnectAsync()
        {
            Task? existingRefresh = null;
            TaskCompletionSource? ownedRefresh = null;
            int epoch = 0;
            TuyaApiClient? api = null;
            TuyaDeviceRepository? repo = null;
            CancellationTokenSource? refreshCts = null;

            await _connectLock.WaitAsync();
            try
            {
                TuyaToken token;
                string clientId;
                lock (_sessionLock)
                {
                    if (!_config.HasSession)
                        throw new InvalidOperationException("Tuya nao pareado.");

                    epoch = _sessionEpoch;
                    token = _config.Token!;
                    clientId = _config.ClientId;

                    if (_inFlightRefresh != null && _inFlightRefreshEpoch == epoch)
                    {
                        existingRefresh = _inFlightRefresh;
                    }
                    else
                    {
                        refreshCts = new CancellationTokenSource();
                        _activeRefreshCts = refreshCts;
                    }
                }

                if (existingRefresh == null)
                {
                    api = new TuyaApiClient(_http, _logger, token, clientId);
                    var capturedEpoch = epoch;
                    api.TokenRefreshed += refreshed => PersistRefreshedToken(capturedEpoch, refreshed);

                    repo = new TuyaDeviceRepository(api, _logger);
                    _api = api;
                    _repo = repo;
                    _connectedEpoch = epoch;

                    ownedRefresh = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    _inFlightRefresh = ownedRefresh.Task;
                    _inFlightRefreshEpoch = epoch;
                }
            }
            finally
            {
                _connectLock.Release();
            }

            if (existingRefresh != null)
            {
                await existingRefresh;
                return;
            }

            await ExecuteRefreshAndCommitAsync(epoch, api!, repo!, refreshCts!, ownedRefresh!, resetApiOnFailure: true);
        }

        /// <summary>
        /// Reconstroi o cache de dispositivos. CARO: ~4 chamadas por aparelho. Chamar so a
        /// pedido do usuario ou no startup, nunca periodicamente.
        /// </summary>
        public async Task RefreshDevicesAsync()
        {
            Task? existingRefresh = null;
            TaskCompletionSource? ownedRefresh = null;
            int epoch = 0;
            TuyaApiClient? api = null;
            TuyaDeviceRepository? repo = null;
            CancellationTokenSource? refreshCts = null;

            await _connectLock.WaitAsync();
            try
            {
                if (_repo == null || _api == null)
                    throw new InvalidOperationException("Tuya nao conectado.");

                lock (_sessionLock)
                {
                    if (_connectedEpoch != _sessionEpoch)
                        throw new InvalidOperationException("Tuya nao conectado.");

                    epoch = _sessionEpoch;
                    if (_inFlightRefresh != null && _inFlightRefreshEpoch == epoch)
                    {
                        existingRefresh = _inFlightRefresh;
                    }
                    else
                    {
                        refreshCts = new CancellationTokenSource();
                        _activeRefreshCts = refreshCts;
                    }
                }

                if (existingRefresh == null)
                {
                    api = _api;
                    repo = _repo;
                    ownedRefresh = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    _inFlightRefresh = ownedRefresh.Task;
                    _inFlightRefreshEpoch = epoch;
                }
            }
            finally
            {
                _connectLock.Release();
            }

            if (existingRefresh != null)
            {
                await existingRefresh;
                return;
            }

            await ExecuteRefreshAndCommitAsync(epoch, api!, repo!, refreshCts!, ownedRefresh!, resetApiOnFailure: false);
        }

        private async Task ExecuteRefreshAndCommitAsync(
            int epoch,
            TuyaApiClient api,
            TuyaDeviceRepository repo,
            CancellationTokenSource refreshCts,
            TaskCompletionSource ownedRefresh,
            bool resetApiOnFailure)
        {
            TuyaMqttClient? oldMqtt = null;
            bool committed = false;

            try
            {
                var (homes, devices) = await RefreshDevicesInternalAsync(repo, refreshCts.Token);

                await _connectLock.WaitAsync();
                try
                {
                    bool stale;
                    lock (_sessionLock) stale = epoch != _sessionEpoch;

                    if (stale || !ReferenceEquals(_api, api))
                    {
                        _logger.LogInformation("Tuya: refresh descartado (sessao revogada ou substituida)");
                    }
                    else
                    {
                        _homes = homes;
                        _devices.Clear();
                        foreach (var device in devices)
                            _devices[device.Id] = device;

                        oldMqtt = ReplacePushLocked(api, homes, devices);
                        committed = true;
                    }
                }
                finally
                {
                    if (ReferenceEquals(_inFlightRefresh, ownedRefresh.Task))
                        _inFlightRefresh = null;
                    _connectLock.Release();
                }

                if (oldMqtt != null)
                {
                    try { await oldMqtt.DisposeAsync(); }
#pragma warning disable CA1031 // Best-effort disposal of previous MQTT client
                    catch (Exception ex) { _logger.LogDebug("Tuya: falha ao encerrar MQTT anterior: {Msg}", ex.Message); }
#pragma warning restore CA1031
                }

                if (committed)
                    await BroadcastStateAsync();

                ownedRefresh.TrySetResult();
            }
            catch (OperationCanceledException) when (epoch != SessionEpoch)
            {
                _logger.LogInformation("Tuya: refresh cancelado por revogacao de sessao");
                await ClearInFlightRefreshAsync(ownedRefresh.Task, api, resetApi: false);
                ownedRefresh.TrySetResult();
            }
            catch (Exception ex)
            {
                await ClearInFlightRefreshAsync(ownedRefresh.Task, api, resetApi: resetApiOnFailure);
                ownedRefresh.TrySetException(ex);
                throw;
            }
            finally
            {
                lock (_sessionLock)
                {
                    if (ReferenceEquals(_activeRefreshCts, refreshCts))
                        _activeRefreshCts = null;
                }
                refreshCts.Dispose();
            }
        }

        private async Task ClearInFlightRefreshAsync(Task ownedTask, TuyaApiClient api, bool resetApi)
        {
            await _connectLock.WaitAsync();
            try
            {
                if (ReferenceEquals(_inFlightRefresh, ownedTask))
                    _inFlightRefresh = null;

                if (resetApi && ReferenceEquals(_api, api))
                {
                    // Sem isso o servico fica preso em "conectado" com zero dispositivo: o
                    // watchdog so reage a !Connected, e Connected e so _api != null. Foi o que
                    // aconteceu numa queda de energia -- o connect do boot pegou a rede ainda
                    // subindo, falhou aqui, e ninguem tentou de novo por dois dias.
                    _api = null;
                    _repo = null;
                }
            }
            finally
            {
                _connectLock.Release();
            }
        }

        private async Task<(List<TuyaHome> Homes, List<TuyaDevice> Devices)> RefreshDevicesInternalAsync(
            TuyaDeviceRepository repo, CancellationToken ct)
        {
            var homes = await repo.QueryHomesAsync(ct);

            var homeTasks = homes
                .Select(home => repo.QueryDevicesAsync(home.Id, home.Name, ct))
                .ToArray();

            var devicesByHome = await Task.WhenAll(homeTasks);
            var devices = new List<TuyaDevice>();
            foreach (var homeDevices in devicesByHome)
                devices.AddRange(homeDevices);

            _logger.LogInformation("Tuya: {N} dispositivo(s) em {H} casa(s)", devices.Count, homes.Count);
            return (homes, devices);
        }

        private TuyaMqttClient? ReplacePushLocked(TuyaApiClient api, List<TuyaHome> homes, List<TuyaDevice> devices)
        {
            var oldMqtt = _mqtt;
            var mqtt = new TuyaMqttClient(api, _logger);
            mqtt.UpdateDevices(homes, devices);
            mqtt.StatusReported += OnStatusReported;
            mqtt.ConnectionChanged += connected => { ConnectionChanged?.Invoke(connected); _ = BroadcastStateAsync(); };
            mqtt.Start();
            _mqtt = mqtt;
            return oldMqtt;
        }

        private void OnStatusReported(TuyaStatusReport report)
        {
            if (!_devices.TryGetValue(report.DeviceId, out var device)) return;

            foreach (var change in report.Changes)
                device.Status[change.Key] = change.Value;

            // Depois de atualizar o cache: o coordenador le o aparelho ao confirmar.
            StatusReported?.Invoke(report);

            // Empurra so o que mudou: o app usa isso para repintar o botao (ActiveColor).
            _ = _hub.Clients.All.SendAsync("ReceiveTuyaDeviceState", new
            {
                deviceId = report.DeviceId,
                status = report.Changes,
            });
        }

        // ---- Acoes ----

        public IReadOnlyCollection<TuyaDevice> Devices => _devices.Values.ToList();

        public TuyaDevice? GetDevice(string deviceId)
            => _devices.TryGetValue(deviceId, out var d) ? d : null;

        public async Task SendCommandAsync(string deviceId, string code, object? value, CancellationToken ct = default)
        {
            var repo = _repo ?? throw new InvalidOperationException("Tuya nao conectado.");
            var device = GetDevice(deviceId) ?? throw new InvalidOperationException($"Dispositivo {deviceId} desconhecido.");
            if (!TuyaDevicePolicy.IsAllowedCategory(device.Category))
                throw new InvalidOperationException("Categoria de dispositivo Tuya nao permitida.");
            if (!TuyaDevicePolicy.TryPrepareCommand(device, code, value, out var preparedValue, out var error))
                throw new InvalidOperationException(error ?? $"Funcao Tuya '{code}' nao permitida.");
            if (code.StartsWith("bright", StringComparison.Ordinal) && TuyaCommandCoordinator.BrightnessCode(device) == null)
                throw new InvalidOperationException("Dispositivo nao suporta brilho.");

            await repo.SendCommandAsync(deviceId, code, preparedValue).WaitAsync(ct);
        }

        /// <summary>Renovacao de token de uma conexao: so grava se a sessao dela ainda e a vigente.</summary>
        internal void PersistRefreshedToken(int epoch, TuyaToken token)
        {
            // O refresh token gira a cada renovacao; perder isso obriga o usuario a parear de
            // novo, entao a sessao e regravada na hora -- exceto se foi revogada nesse meio tempo.
            lock (_sessionLock)
            {
                if (epoch != _sessionEpoch) return;
                _config.Token = token;
                SaveConfig();
            }
        }

        internal int SessionEpoch { get { lock (_sessionLock) return _sessionEpoch; } }

        /// <summary>Revoga a sessao local da Tuya sem desparear apps OEM.</summary>
        public async Task RevokeAsync()
        {
            Exception? cleanupError = null;
            TuyaMqttClient? oldMqtt;

            // 1) Invalida a sessao em memoria e no disco sob o mesmo lock que protege as
            //    gravacoes: depois daqui nenhum poll/renovacao/refresh antigo consegue regravar
            //    ou repovoar dispositivos, e qualquer refresh em andamento e cancelado na hora.
            lock (_sessionLock)
            {
                _sessionEpoch++;
                var ctsToCancel = _activeRefreshCts;
                _activeRefreshCts = null;
                try { ctsToCancel?.Cancel(); }
                catch (ObjectDisposedException) { }

                _pendingPairing = null;
                _config.Token = null;
                _config.UserCode = null;

                foreach (var path in new[] { ConfigPath, ConfigPath + ".tmp" })
                {
                    try
                    {
                        File.Delete(path);
                        if (File.Exists(path)) throw new IOException("O arquivo de sessão ainda existe.");
                    }
#pragma warning disable CA1031 // Record cleanup error while continuing revocation
                    catch (Exception ex)
                    {
                        cleanupError ??= ex;
                        _logger.LogWarning("Tuya: falha ao remover arquivo da sessão local ({Msg})", ex.Message);
                    }
#pragma warning restore CA1031
                }
            }

            // 2) Troca curta de estado em memoria sob _connectLock (nunca bloqueada por I/O de rede).
            await _connectLock.WaitAsync();
            try
            {
                _api = null;
                _repo = null;
                _connectedEpoch = -1;
                _inFlightRefresh = null;
                _inFlightRefreshEpoch = -1;
                oldMqtt = _mqtt;
                _mqtt = null;
                _devices.Clear();
                _homes.Clear();
            }
            finally
            {
                _connectLock.Release();
            }

            // 3) Encerra o push fora do lock para nao atrasar outras operacoes.
            if (oldMqtt != null)
            {
                try { await oldMqtt.DisposeAsync(); }
#pragma warning disable CA1031 // Record MQTT disposal error while continuing revocation
                catch (Exception ex)
                {
                    cleanupError ??= ex;
                    _logger.LogWarning("Tuya: falha ao encerrar conexão MQTT na revogação ({Msg})", ex.Message);
                }
#pragma warning restore CA1031
            }

            ConnectionChanged?.Invoke(false);
            await BroadcastStateAsync();
            if (cleanupError != null)
                throw new InvalidOperationException("Sessão removida da memória, mas a limpeza do armazenamento local falhou.", cleanupError);
        }

        /// <summary>
        /// Inverte um DP booleano usando o ultimo estado conhecido (que o push mantem fresco).
        /// Passa pelo coordenador: o botao so vira "confirmado" quando o push confirma.
        /// </summary>
        public Task<TuyaButtonState> ToggleAsync(string deviceId, string code)
        {
            RequireReady(deviceId);
            return Buttons.ToggleAsync(deviceId, code);
        }

        public Task<TuyaButtonState> SetAsync(string deviceId, string code, object? value)
        {
            RequireReady(deviceId);
            return Buttons.SetAsync(deviceId, code, value);
        }

        /// <summary>Brilho em % (0..100), convertido para a faixa real do aparelho.</summary>
        public Task<TuyaButtonState> SetBrightnessAsync(string deviceId, double percent)
        {
            RequireReady(deviceId);
            return Buttons.SetBrightnessAsync(deviceId, percent);
        }

        private void RequireReady(string deviceId)
        {
            if (_repo == null) throw new InvalidOperationException("Tuya nao conectado.");
            if (GetDevice(deviceId) == null) throw new InvalidOperationException($"Dispositivo {deviceId} desconhecido.");
        }

        private async Task BroadcastButtonStateAsync(TuyaButtonState state)
        {
            try { await _hub.Clients.All.SendAsync("ReceiveTuyaButtonState", state.ToPayload()); }
#pragma warning disable CA1031 // Best-effort SignalR broadcast
            catch (Exception ex) { _logger.LogDebug("Tuya: broadcast do botao falhou: {Msg}", ex.Message); }
#pragma warning restore CA1031
        }

        public object GetStatePayload() => new
        {
            connected = Connected,
            push = PushConnected,
            paired = _config.HasSession,
            userCode = _config.UserCode,
            buttons = Buttons.Snapshot().ToDictionary(s => $"{s.DeviceId}/{s.Code}", s => s.ToPayload()),
            devices = _devices.Values
                .Where(d => TuyaDevicePolicy.IsAllowedCategory(d.Category))
                .Select(d => new
                {
                    id = d.Id,
                    name = d.Name,
                    category = d.Category,
                    productName = d.ProductName,
                    homeId = d.HomeId,
                    homeName = d.HomeName,
                    roomId = d.RoomId,
                    roomName = d.RoomName,
                    online = d.Online,
                    icon = d.Icon,
                    status = d.Status,
                    functions = d.Functions
                        .Where(f => TuyaDevicePolicy.IsAllowedFunction(d.Category, f.Key, f.Value))
                        .ToDictionary(f => f.Key, f => new { type = f.Value.Type, values = f.Value.Values }),
                }),
        };

        private async Task BroadcastStateAsync()
        {
            try { await _hub.Clients.All.SendAsync("ReceiveTuyaState", GetStatePayload()); }
#pragma warning disable CA1031 // Best-effort SignalR broadcast
            catch (Exception ex) { _logger.LogDebug("Tuya: broadcast falhou: {Msg}", ex.Message); }
#pragma warning restore CA1031
        }

        public async ValueTask DisposeAsync()
        {
            lock (_sessionLock)
            {
                try { _activeRefreshCts?.Cancel(); }
                catch (ObjectDisposedException) { }
                _activeRefreshCts = null;
            }
            Buttons.Dispose();
            if (_mqtt != null) await _mqtt.DisposeAsync();
            _connectLock.Dispose();
        }
    }
}
