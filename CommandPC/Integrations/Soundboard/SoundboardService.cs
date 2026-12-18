using Command.Lib;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using Command.Hubs;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging;
using NAudio.CoreAudioApi;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

namespace Command.Services
{
    /// <summary>
    /// Configuração da soundboard, persistida em %LocalAppData%\Command\soundboard.json
    /// (mesma convenção do Discord/OBS).
    /// </summary>
    public class SoundboardConfig
    {
        /// <summary>Id (MMDevice.ID) do dispositivo de saída "cabo" — o que vai pro Discord/OBS
        /// (ex.: VB-Cable). Vazio = usa o dispositivo de saída padrão do Windows.</summary>
        public string? CableDeviceId { get; set; }

        /// <summary>Id do dispositivo de "monitor" — pra você ouvir (fone/alto-falante).</summary>
        public string? MonitorDeviceId { get; set; }

        /// <summary>Se true, o som toca também no MonitorDeviceId além do cabo.</summary>
        public bool MonitorEnabled { get; set; } = false;

        /// <summary>Volume 0..100.</summary>
        public int Volume { get; set; } = 100;
    }

    /// <summary>
    /// Resultado de busca no MyInstants (proxiado pelo backend).
    /// </summary>
    public class SoundResult
    {
        public string Id { get; set; } = "";
        public string Title { get; set; } = "";
        public string Mp3 { get; set; } = "";
    }

    /// <summary>
    /// Soundboard: busca sons no MyInstants (via wrapper JSON não-oficial), baixa/cacheia o MP3
    /// e reproduz no PC num dispositivo de saída escolhido (cabo virtual pro Discord/OBS + monitor
    /// opcional). Toca um som por vez — apertar outro corta o anterior. O roteamento do dispositivo
    /// de saída pro Discord/OBS é responsabilidade do usuário (VB-Cable / Voicemeeter).
    ///
    /// O Discord RPC deste projeto NÃO injeta áudio; por isso a soundboard sai por um dispositivo
    /// de áudio, não pelo Discord.
    /// </summary>
    public class SoundboardService : Integrations.IIntegration
    {
        public string Name => "soundboard";
        public string Title => "Soundboard";

        /// <summary>O soundboard nao depende de conta: esta sempre pronto.</summary>
        public bool IsConnected => true;

        private const string ApiBase = "https://myinstants-api.vercel.app";

        private readonly ILogger<SoundboardService> _logger;
        private readonly IHttpClientFactory _httpFactory;
        private readonly IHubContext<DeckHub> _hub;

        // Playbacks ativos (cabo + monitor). Protegido por _lock.
        private readonly object _lock = new();
        private readonly List<ActivePlayback> _active = new();

        public string? NowPlayingTitle { get; private set; }

        private sealed class ActivePlayback
        {
            public required IWavePlayer Output { get; init; }
            public required WaveStream Reader { get; init; }

            /// <summary>
            /// Device de saída explícito (null = dispositivo padrão do Windows). O WasapiOut
            /// NÃO descarta o MMDevice que recebe no construtor, então a posse fica aqui e
            /// ele é liberado junto com o Output — senão vaza um proxy COM por som tocado.
            /// </summary>
            public MMDevice? Device { get; init; }
        }

        public SoundboardService(
            ILogger<SoundboardService> logger,
            IHttpClientFactory httpFactory,
            IHubContext<DeckHub> hub)
        {
            _logger = logger;
            _httpFactory = httpFactory;
            _hub = hub;
        }

        // ---- Config em %LocalAppData%\Command\soundboard.json ----
        private static string BaseDir
        {
            get
            {
                var dir = AppPaths.LocalDir;
                return dir;
            }
        }

        private static string ConfigPath => Path.Combine(BaseDir, "soundboard.json");

        private static string CacheDir
        {
            get
            {
                var dir = Path.Combine(BaseDir, "SoundCache");
                Directory.CreateDirectory(dir);
                return dir;
            }
        }

        public SoundboardConfig LoadConfig()
        {
            try
            {
                if (File.Exists(ConfigPath))
                    return JsonSerializer.Deserialize<SoundboardConfig>(File.ReadAllText(ConfigPath)) ?? new SoundboardConfig();
            }
#pragma warning disable CA1031 // Leitura de configuracao da soundboard usa defaults em caso de falha
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao carregar configuracao da soundboard em {Path}", ConfigPath);
            }
#pragma warning restore CA1031
            return new SoundboardConfig();
        }

        public void SaveConfig(SoundboardConfig c)
        {
            try
            {
                File.WriteAllText(ConfigPath, JsonSerializer.Serialize(c));
            }
#pragma warning disable CA1031 // Persistencia de configuracao da soundboard e best-effort com log de aviso
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao salvar configuracao da soundboard em {Path}", ConfigPath);
            }
#pragma warning restore CA1031
        }

        // ---- Busca (proxy do MyInstants) ----
        public async Task<List<SoundResult>> SearchAsync(string query)
        {
            return await FetchAsync($"{ApiBase}/search?q={Uri.EscapeDataString(query ?? "")}");
        }

        public async Task<List<SoundResult>> TrendingAsync()
        {
            return await FetchAsync($"{ApiBase}/trending?q=us");
        }

        private async Task<List<SoundResult>> FetchAsync(string url)
        {
            var results = new List<SoundResult>();
            try
            {
                var http = _httpFactory.CreateClient();
                http.Timeout = TimeSpan.FromSeconds(10);
                var json = await http.GetStringAsync(url);
                using var doc = JsonDocument.Parse(json);
                if (doc.RootElement.TryGetProperty("data", out var data) && data.ValueKind == JsonValueKind.Array)
                {
                    foreach (var item in data.EnumerateArray())
                    {
                        var mp3 = GetStr(item, "mp3");
                        if (string.IsNullOrWhiteSpace(mp3)) continue;
                        results.Add(new SoundResult
                        {
                            Id = GetStr(item, "id"),
                            Title = GetStr(item, "title"),
                            Mp3 = mp3,
                        });
                    }
                }
            }
#pragma warning disable CA1031 // Busca externa no MyInstants retorna lista vazia em falhas de rede/parse
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao buscar sons no MyInstants ({Url})", url);
            }
#pragma warning restore CA1031
            return results;
        }

        private static string GetStr(JsonElement el, string prop)
            => el.TryGetProperty(prop, out var v) && v.ValueKind == JsonValueKind.String ? (v.GetString() ?? "") : "";

        // ---- Cache do MP3 ----
        // SEGURANÇA: o id/url compõe um caminho de arquivo. Deriva-se um nome seguro (só
        // alfanumérico) do id quando válido; senão, um hash da url. Nunca usa a string crua.
        private static bool IsSafeId(string? id)
        {
            if (string.IsNullOrEmpty(id) || id.Length > 128) return false;
            foreach (var c in id)
                if (!(char.IsAsciiLetterOrDigit(c) || c == '-' || c == '_')) return false;
            return true;
        }

        // Um efeito sonoro tem dezenas de KB; o teto barra uma url que aponte para um arquivo
        // enorme. O cache inteiro tambem tem teto: antes crescia sem limite.
        internal const long MaxSoundBytes = 5L * 1024 * 1024;
        internal const long MaxCacheBytes = 200L * 1024 * 1024;

        internal static string CacheFileFor(string id, string url)
        {
            // Hash estavel entre execucoes. O GetHashCode() de string e randomizado por
            // processo no .NET Core: o mesmo som virava outro arquivo a cada boot, era
            // baixado de novo e a pasta so crescia.
            var name = IsSafeId(id)
                ? id
                : "u-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(url)))[..32].ToLowerInvariant();
            return Path.Combine(CacheDir, name + ".mp3");
        }

        private async Task<string> EnsureCachedAsync(string id, string url)
        {
            var path = CacheFileFor(id, url);
            if (File.Exists(path) && new FileInfo(path).Length > 0)
            {
                // Marca o uso para a limpeza por LRU (o Windows nao atualiza o LastAccessTime).
                try { File.SetLastWriteTimeUtc(path, DateTime.UtcNow); }
                catch (IOException ex)
                {
                    _logger.LogDebug(ex, "Falha ao atualizar timestamp LRU do cache de som {Path}", path);
                }
                catch (UnauthorizedAccessException ex)
                {
                    _logger.LogDebug(ex, "Sem permissao para atualizar timestamp LRU do cache de som {Path}", path);
                }
#pragma warning disable CA1031 // Atualizacao de timestamp LRU e best-effort e nao impede playback
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Erro inesperado ao atualizar timestamp LRU do cache de som {Path}", path);
                }
#pragma warning restore CA1031
                return path;
            }

            if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) ||
                (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps))
                throw new InvalidOperationException("URL de som invalida (so http/https).");

            var http = _httpFactory.CreateClient();
            http.Timeout = TimeSpan.FromSeconds(20);
            using var response = await http.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead);
            response.EnsureSuccessStatusCode();
            if (response.Content.Headers.ContentLength > MaxSoundBytes)
                throw new InvalidOperationException("Arquivo de som grande demais.");

            var tmp = path + ".tmp";
            try
            {
                await using (var source = await response.Content.ReadAsStreamAsync())
                await using (var target = File.Create(tmp))
                {
                    // Content-Length pode faltar ou mentir: conta o que chega de fato.
                    var buffer = new byte[81920];
                    long total = 0;
                    int read;
                    while ((read = await source.ReadAsync(buffer)) > 0)
                    {
                        total += read;
                        if (total > MaxSoundBytes)
                            throw new InvalidOperationException("Arquivo de som grande demais.");
                        await target.WriteAsync(buffer.AsMemory(0, read));
                    }
                }
                File.Move(tmp, path, overwrite: true);
            }
            catch
            {
                try { File.Delete(tmp); }
                catch (IOException ex)
                {
                    _logger.LogDebug(ex, "Falha ao remover arquivo temporario de som {Path}", tmp);
                }
                catch (UnauthorizedAccessException ex)
                {
                    _logger.LogDebug(ex, "Sem permissao para remover arquivo temporario de som {Path}", tmp);
                }
#pragma warning disable CA1031 // Remocao de arquivo temporario e limpeza best-effort antes de relancar erro original
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Erro inesperado ao remover arquivo temporario de som {Path}", tmp);
                }
#pragma warning restore CA1031
                throw;
            }

            PruneCache(CacheDir, MaxCacheBytes, keep: path, logger: _logger);
            return path;
        }

        /// <summary>Apaga os sons usados ha mais tempo ate o cache caber em <paramref name="maxBytes"/>.</summary>
        internal static void PruneCache(string dir, long maxBytes, string? keep = null, ILogger? logger = null)
        {
            try
            {
                var files = new DirectoryInfo(dir).GetFiles("*.mp3")
                    .OrderBy(f => f.LastWriteTimeUtc)
                    .ToList();
                var total = files.Sum(f => f.Length);
                foreach (var f in files)
                {
                    if (total <= maxBytes) break;
                    if (keep != null && string.Equals(f.FullName, Path.GetFullPath(keep), StringComparison.OrdinalIgnoreCase))
                        continue;
                    // O tamanho antes: depois do Delete o FileInfo relê o disco e lança.
                    var length = f.Length;
                    try
                    {
                        f.Delete();
                        total -= length;
                    }
                    catch (IOException ex)
                    {
                        logger?.LogDebug(ex, "Falha ao remover arquivo antigo do cache de som {Path}", f.FullName);
                    }
                    catch (UnauthorizedAccessException ex)
                    {
                        logger?.LogDebug(ex, "Sem permissao para remover arquivo antigo do cache de som {Path}", f.FullName);
                    }
                }
            }
#pragma warning disable CA1031 // Limpeza do cache de sons e best-effort e nunca impede reproducao
            catch (Exception ex)
            {
                // limpeza e best-effort: nunca impede o som de tocar
                logger?.LogWarning(ex, "Falha ao limpar cache de sons em {Dir}", dir);
            }
#pragma warning restore CA1031
        }

        // ---- Playback ----
        public async Task PlayAsync(string id, string url, string? title)
        {
            if (string.IsNullOrWhiteSpace(url))
            {
                _logger.LogWarning("PlayAsync sem url (id={Id})", id);
                return;
            }

            string path;
            try { path = await EnsureCachedAsync(id, url); }
#pragma warning disable CA1031 // Falha ao baixar/cachear som e registrada e aborta playback sem propagar
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao baixar/cachear o som {Url}", url);
                return;
            }
#pragma warning restore CA1031

            // Para o que estiver tocando (1 som por vez).
            StopAll(broadcast: false);

            var cfg = LoadConfig();
            float vol = Math.Clamp(cfg.Volume, 0, 100) / 100f;

            var targets = new List<MMDevice?>();
            targets.Add(ResolveDevice(cfg.CableDeviceId)); // null => dispositivo padrão
            if (cfg.MonitorEnabled && !string.IsNullOrWhiteSpace(cfg.MonitorDeviceId))
            {
                var monitor = ResolveDevice(cfg.MonitorDeviceId);
                if (monitor != null) targets.Add(monitor);
            }

            lock (_lock)
            {
                foreach (var device in targets)
                {
                    ActivePlayback? playback = null;
                    try
                    {
                        var reader = new MediaFoundationReader(path);
                        var sample = new VolumeSampleProvider(reader.ToSampleProvider()) { Volume = vol };
                        // WasapiOut em shared mode reamostra automaticamente pro mix format do device.
                        IWavePlayer output = device != null
                            ? new WasapiOut(device, AudioClientShareMode.Shared, false, 200)
                            : new WasapiOut(AudioClientShareMode.Shared, 200);
                        output.Init(sample);
                        // A posse do device passa pro ActivePlayback a partir daqui.
                        playback = new ActivePlayback { Output = output, Reader = reader, Device = device };
                        output.PlaybackStopped += (_, __) => OnPlaybackStopped(playback);
                        output.Play();
                        _active.Add(playback);
                    }
#pragma warning disable CA1031 // Falha de playback em um device de audio nao impede demais outputs
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Falha ao iniciar playback no device {Device}", device?.FriendlyName ?? "(padrão)");
                        // Falhou antes de virar ActivePlayback: ninguém mais liberaria o device.
                        if (playback == null)
                        {
                            try { device?.Dispose(); }
                            catch (Exception disposeEx)
                            {
                                _logger.LogDebug(disposeEx, "Falha ao descartar dispositivo de audio apos erro de playback");
                            }
                        }
                    }
#pragma warning restore CA1031
                }
                NowPlayingTitle = _active.Count > 0 ? (title ?? "") : null;
            }

            await BroadcastAsync();
        }

        private MMDevice? ResolveDevice(string? id)
        {
            if (string.IsNullOrWhiteSpace(id)) return null;
            try
            {
                using var en = new MMDeviceEnumerator();
                return en.GetDevice(id);
            }
#pragma warning disable CA1031 // Resolucao de device NAudio/COM faz fallback para dispositivo padrao
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Dispositivo de saída {Id} não encontrado; usando padrão", id);
                return null;
            }
#pragma warning restore CA1031
        }

        private void OnPlaybackStopped(ActivePlayback pb)
        {
            bool becameEmpty = false;
            lock (_lock)
            {
                if (_active.Remove(pb))
                {
#pragma warning disable CA1031 // Descarte de recursos NAudio/COM no encerramento de playback e best-effort
                    try { pb.Output.Dispose(); }
                    catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar output de playback ao encerrar som"); }
                    try { pb.Reader.Dispose(); }
                    catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar reader de playback ao encerrar som"); }
                    try { pb.Device?.Dispose(); }
                    catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar dispositivo de playback ao encerrar som"); }
#pragma warning restore CA1031
                }
                if (_active.Count == 0)
                {
                    NowPlayingTitle = null;
                    becameEmpty = true;
                }
            }
            if (becameEmpty) _ = BroadcastAsync();
        }

        public void StopAll(bool broadcast = true)
        {
            List<ActivePlayback> toStop;
            lock (_lock)
            {
                toStop = _active.ToList();
                _active.Clear();
                NowPlayingTitle = null;
            }
            foreach (var pb in toStop)
            {
                // PlaybackStopped ainda dispara, mas o item já saiu de _active — o handler vira no-op.
#pragma warning disable CA1031 // Interrupcao e descarte de recursos NAudio/COM em StopAll sao best-effort
                try { pb.Output.Stop(); }
                catch (Exception ex) { _logger.LogDebug(ex, "Falha ao parar output de playback em StopAll"); }
                try { pb.Output.Dispose(); }
                catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar output de playback em StopAll"); }
                try { pb.Reader.Dispose(); }
                catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar reader de playback em StopAll"); }
                try { pb.Device?.Dispose(); }
                catch (Exception ex) { _logger.LogDebug(ex, "Falha ao descartar dispositivo de playback em StopAll"); }
#pragma warning restore CA1031
            }
            if (broadcast) _ = BroadcastAsync();
        }

        // ---- Dispositivos de saída (pro app escolher cabo/monitor) ----
        public List<object> GetOutputDevices()
        {
            var list = new List<object>();
            try
            {
                using var en = new MMDeviceEnumerator();
                foreach (var d in en.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                {
                    // Só precisamos de duas strings; o MMDevice é COM e morre aqui.
                    using (d)
                    {
                        list.Add(new { id = d.ID, name = d.FriendlyName });
                    }
                }
            }
#pragma warning disable CA1031 // Enumeracao de dispositivos NAudio/COM retorna lista parcial em caso de falha
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao enumerar dispositivos de saída");
            }
#pragma warning restore CA1031
            return list;
        }

        public object GetStatePayload() => new
        {
            playing = NowPlayingTitle != null,
            title = NowPlayingTitle,
        };

        private async Task BroadcastAsync()
        {
            try { await _hub.Clients.All.SendAsync("ReceivePlaybackState", GetStatePayload()); }
#pragma warning disable CA1031 // Broadcast SignalR de playback e best-effort
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Falha ao transmitir estado de playback da soundboard (ReceivePlaybackState)");
            }
#pragma warning restore CA1031
        }
    }
}
