using Windows.Media.Control;
using System.Collections.Generic;
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Windows.Storage.Streams;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Acesso ao WinRT de mídia (GlobalSystemMediaTransportControls). Regras deste arquivo:
    ///
    /// 1. O session manager é criado UMA vez e reusado. Pedir um novo a cada chamada — que era
    ///    o jeito de fugir do RPC_E_WRONG_THREAD (0x8001010E) ao cachear e usar de threads
    ///    diferentes — faz uma ativação COM entre processos por chamada, a cada 3s enquanto
    ///    houver cliente conectado, e nenhuma delas é liberada de forma determinística.
    ///
    /// 2. Todo acesso é serializado por um portão e tem teto de tempo. Quando o serviço de
    ///    mídia do Windows engasga, a chamada RPC fica pendurada (o log de produção mostrou
    ///    /api/v1/Media/sessions levando 6-10s e estourando COMException 0x80010002). Sem
    ///    serialização, cada tick empilhava mais uma thread bloqueada esperando resposta de
    ///    LPC. Com o portão fica no máximo UMA operação em voo.
    ///
    /// 3. Chamada de USUÁRIO nunca é descartada em silêncio. O portão e o disjuntor existem
    ///    para o poller de 3s não martelar um broker travado — mas por muito tempo eles
    ///    também engoliam o toque no botão: se o poll estivesse em voo, o comando esperava
    ///    500ms, desistia e devolvia "falhou" sem nada acima de Debug no log. Era esse o
    ///    "os controles de mídia param de funcionar sem motivo aparente": bastava a leitura
    ///    de sessões (que baixa a thumbnail de cada sessão, fácil passar de 500ms) coincidir
    ///    com o toque. Agora Origin.Interactive espera o portão de verdade e ignora o
    ///    disjuntor; só o poller desiste rápido.
    ///
    /// Como todo acesso passa pelo portão, o manager é sempre usado de forma serializada — é
    /// isso que torna seguro cacheá-lo, sem reintroduzir o RPC_E_WRONG_THREAD.
    /// </summary>
    public class MediaControlService
    {
        /// <summary>De onde veio a chamada — define se ela pode ser descartada.</summary>
        private enum Origin
        {
            /// <summary>Poller de status: ninguém está esperando, desiste na hora.</summary>
            Background,

            /// <summary>Toque do usuário (botão do deck ou REST): espera o portão e tenta
            /// mesmo com o disjuntor aberto.</summary>
            Interactive
        }

        private readonly ILogger<MediaControlService> _logger;
        private readonly SemaphoreSlim _gate = new(1, 1);
        private GlobalSystemMediaTransportControlsSessionManager? _manager;
        private readonly MediaThumbnailCache _thumbnailCache = new();

        internal MediaThumbnailCache ThumbnailCache => _thumbnailCache;

        /// <summary>Chamada de fundo: se já há operação em voo, desiste em vez de enfileirar.</summary>
        private static readonly TimeSpan BackgroundGateWait = TimeSpan.FromMilliseconds(500);

        /// <summary>Chamada do usuário: maior que a operação de fundo mais lenta
        /// (GetAllSessions, 8s), pra o comando ficar na fila em vez de ser descartado.</summary>
        private static readonly TimeSpan InteractiveGateWait = TimeSpan.FromSeconds(10);

        private static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(5);

        // Disjuntor. O broker de mídia do Windows (GSMTC) pode simplesmente parar de
        // responder para a máquina inteira — verificado em 2026-08-04 com um console de 20
        // linhas fora deste projeto: RequestAsync devolveu RPC_E_CALL_CANCELED (0x80010002)
        // após ~10s em MTA e nem retornou em STA. Sem disjuntor, cada request de mídia paga
        // o timeout inteiro e o poller de 3s fica martelando um serviço quebrado.
        //
        // O disjuntor cala o POLLER, não o usuário: um toque no botão sempre tenta. Fechar o
        // circuito para todo mundo deixava o deck morto por um minuto inteiro sem explicação,
        // e é o comando do usuário que costuma descobrir que o broker voltou.
        private int _consecutiveFailures;
        private long _circuitOpenUntilTicks;
        private const int FailuresToOpen = 3;
        private static readonly TimeSpan CircuitCooldown = TimeSpan.FromSeconds(60);

        public MediaControlService(ILogger<MediaControlService> logger)
        {
            _logger = logger;
        }

        /// <summary>True se a tarefa terminou dentro do prazo. Cancela o timer quando a
        /// tarefa ganha, pra não acumular um Task.Delay pendente por chamada.</summary>
        private static async Task<bool> CompletesWithinAsync(Task task, TimeSpan timeout)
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
        private async Task<T> RunAsync<T>(
            Func<GlobalSystemMediaTransportControlsSessionManager, Task<T>> op,
            T fallback,
            string what,
            Origin origin,
            TimeSpan? timeout = null)
        {
            var limit = timeout ?? DefaultTimeout;
            var interactive = origin == Origin.Interactive;

            // Disjuntor aberto: o poller responde na hora, sem tocar no WinRT. Comando do
            // usuário passa assim mesmo — se o broker voltou, é ele quem vai perceber.
            if (Volatile.Read(ref _circuitOpenUntilTicks) > DateTime.UtcNow.Ticks)
            {
                if (!interactive)
                {
                    _logger.LogDebug("Mídia: '{What}' curto-circuitado — subsistema marcado como indisponível.", what);
                    return fallback;
                }
                _logger.LogInformation("Mídia: '{What}' tentado mesmo com o disjuntor aberto (veio do usuário).", what);
            }

            var gateWait = interactive ? InteractiveGateWait : BackgroundGateWait;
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
                    var request = GlobalSystemMediaTransportControlsSessionManager.RequestAsync().AsTask();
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
            if (++_consecutiveFailures < FailuresToOpen) return;

            Volatile.Write(ref _circuitOpenUntilTicks, DateTime.UtcNow.Add(CircuitCooldown).Ticks);
            _logger.LogWarning(
                "Mídia: {N} falhas seguidas ({Reason}); pausando o poller por {Secs}s " +
                "(comandos do usuário continuam passando). " +
                "Normalmente é o broker de mídia do Windows travado, não o Command — " +
                "confirme com um cliente WinRT qualquer antes de procurar bug aqui.",
                _consecutiveFailures, reason, CircuitCooldown.TotalSeconds);
            _consecutiveFailures = 0;
        }

        /// <param name="includeThumbnails">Ler a capa custa uma abertura de stream por sessão
        /// e é o que mais engorda a operação. Quem só quer id/estado passa false.</param>
        public async Task<List<MediaSessionInfo>> GetAllSessionsAsync(bool includeThumbnails = true)
        {
            var pending = await RunAsync(async manager =>
            {
                // Timings por passo ficam em Debug: o NLog roda em minlevel=Info, então não
                // aparecem na operação normal, mas bastam pra achar qual chamada WinRT trava.
                var sw = Stopwatch.StartNew();
                var sessions = manager.GetSessions();
                _logger.LogDebug("[diag] GetSessions() -> {N} sessoes em {Ms}ms", sessions.Count, sw.ElapsedMilliseconds);

                var result = new List<SessionReadResult>();
                var activeSessionIds = new HashSet<string>(StringComparer.Ordinal);
                foreach (var session in sessions)
                {
                    var swS = Stopwatch.StartNew();
                    var read = await GetSessionInfoRawAsync(session, includeThumbnails).ConfigureAwait(false);
                    _logger.LogDebug("[diag] sessao '{Id}' total {Ms}ms", session.SourceAppUserModelId, swS.ElapsedMilliseconds);
                    if (read != null)
                    {
                        result.Add(read);
                        if (!string.IsNullOrEmpty(read.Info.Id))
                            activeSessionIds.Add(read.Info.Id);
                    }
                }

                _thumbnailCache.EvictClosedSessions(activeSessionIds);

                // Mesmo id em várias sessões (abas): se exatamente uma toca, só ela é listada,
                // sem Ambiguous (é a que o comando vai controlar); senão todas ficam Ambiguous.
                foreach (var dup in result.GroupBy(i => i.Info.Id).Where(g => g.Count() > 1).ToList())
                {
                    var playing = dup.Where(i => string.Equals(i.Info.PlaybackStatus, "Playing", StringComparison.OrdinalIgnoreCase)).ToList();
                    if (playing.Count == 1)
                    {
                        playing[0].Info.ResolvedByPlaying = true;
                        foreach (var i in dup.Where(i => !ReferenceEquals(i, playing[0])).ToList()) result.Remove(i);
                    }
                    else foreach (var i in dup) i.Info.Ambiguous = true;
                }
                return result;
            },
            new List<SessionReadResult>(),
            nameof(GetAllSessionsAsync),
            Origin.Interactive,
            // Mais folgado quando lê a thumbnail de cada sessão.
            includeThumbnails ? TimeSpan.FromSeconds(8) : TimeSpan.FromSeconds(4)).ConfigureAwait(false);

            // Resize and Base64-encode any newly read thumbnails outside _gate to avoid blocking WinRT commands.
            var infos = new List<MediaSessionInfo>(pending.Count);
            foreach (var item in pending)
            {
                FinalizeThumbnailOutsideGate(item);
                infos.Add(item.Info);
            }
            return infos;
        }

        public async Task<MediaSessionInfo?> GetSessionByIdAsync(string sessionId, bool includeThumbnails = true)
        {
            var read = await RunAsync<SessionReadResult?>(async manager =>
            {
                // Consulta por id é estrita de propósito: 404 quando o id não existe mais é a
                // resposta certa para um GET. Comando também não tem fallback (ver MediaSessionSelector).
                var matches = manager.GetSessions()
                    .Where(x => x.SourceAppUserModelId == sessionId)
                    .ToList();
                var session = matches.FirstOrDefault(IsPlaying) ?? matches.FirstOrDefault();
                if (session == null) return null;
                var info = await GetSessionInfoRawAsync(session, includeThumbnails).ConfigureAwait(false);
                // Só leitura: mostra o estado, mas avisa que o id não identifica uma aba só.
                if (info != null && matches.Count > 1)
                {
                    if (matches.Count(IsPlaying) == 1) info.Info.ResolvedByPlaying = true;
                    else info.Info.Ambiguous = true;
                }
                return info;
            },
            null,
            nameof(GetSessionByIdAsync),
            Origin.Interactive).ConfigureAwait(false);

            if (read == null) return null;
            FinalizeThumbnailOutsideGate(read);
            return read.Info;
        }

        /// <summary>Escolha da sessão alvo: ver <see cref="MediaSessionSelector"/>. Nunca chuta —
        /// id que sumiu ou sessões indistinguíveis viram erro, não "a que está tocando".</summary>
        private static MediaSelection ResolveSession(
            GlobalSystemMediaTransportControlsSessionManager manager, string? sessionId)
        {
            var sessions = manager.GetSessions().Select(s => (IMediaSession)new GsmtcMediaSession(s)).ToList();
            var currentRaw = manager.GetCurrentSession();
            var current = currentRaw == null ? null : new GsmtcMediaSession(currentRaw);
            return MediaSessionSelector.Select(sessions, current, sessionId);
        }

        /// <summary>Adaptador do GSMTC para <see cref="IMediaSession"/>.</summary>
        private sealed class GsmtcMediaSession : IMediaSession
        {
            private readonly GlobalSystemMediaTransportControlsSession _s;
            public GsmtcMediaSession(GlobalSystemMediaTransportControlsSession s) => _s = s;

            public GlobalSystemMediaTransportControlsSession Raw => _s;
            public string Id => _s.SourceAppUserModelId;
            public bool IsPlaying => MediaControlService.IsPlaying(_s);
            public double DurationSeconds
            {
                get
                {
                    try
                    {
                        var endTime = _s.GetTimelineProperties().EndTime.TotalSeconds;
                        return double.IsFinite(endTime) && endTime > 0 ? endTime : 0.0;
                    }
                    catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // Timeline do SMTC indisponível devolve 0 em vez de derrubar a leitura
                    catch
                    {
                        return 0.0;
                    }
#pragma warning restore CA1031
                }
            }

            public Task<bool> SendAsync(string command) => command switch
            {
                MediaCommands.Play => _s.TryPlayAsync().AsTask(),
                MediaCommands.Pause => _s.TryPauseAsync().AsTask(),
                MediaCommands.Toggle => _s.TryTogglePlayPauseAsync().AsTask(),
                MediaCommands.Next => _s.TrySkipNextAsync().AsTask(),
                MediaCommands.Previous => _s.TrySkipPreviousAsync().AsTask(),
                MediaCommands.Stop => _s.TryStopAsync().AsTask(),
                _ => Task.FromResult(false)
            };

            public Task<bool> SeekAsync(double positionSeconds)
            {
                var clamped = Math.Max(0.0, positionSeconds);
                var duration = DurationSeconds;
                if (duration > 0)
                    clamped = Math.Min(clamped, duration);
                return _s.TryChangePlaybackPositionAsync(TimeSpan.FromSeconds(clamped).Ticks).AsTask();
            }

            public double PositionSeconds
            {
                get
                {
                    try
                    {
                        var pos = _s.GetTimelineProperties().Position.TotalSeconds;
                        return double.IsFinite(pos) && pos > 0 ? pos : 0.0;
                    }
                    catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // Timeline do SMTC indisponível devolve 0
                    catch
                    {
                        return 0.0;
                    }
#pragma warning restore CA1031
                }
            }

            public bool? IsShuffleActive
            {
                get
                {
                    try
                    {
                        return _s.GetPlaybackInfo().IsShuffleActive;
                    }
                    catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // PlaybackInfo indisponível devolve null
                    catch
                    {
                        return null;
                    }
#pragma warning restore CA1031
                }
            }

            public string? RepeatMode
            {
                get
                {
                    try
                    {
                        return _s.GetPlaybackInfo().AutoRepeatMode?.ToString();
                    }
                    catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // PlaybackInfo indisponível devolve null
                    catch
                    {
                        return null;
                    }
#pragma warning restore CA1031
                }
            }

            public Task<bool> SetShuffleAsync(bool enabled) =>
                _s.TryChangeShuffleActiveAsync(enabled).AsTask();

            public Task<bool> SetRepeatModeAsync(string mode)
            {
                var target = mode switch
                {
                    "None" => Windows.Media.MediaPlaybackAutoRepeatMode.None,
                    "Track" => Windows.Media.MediaPlaybackAutoRepeatMode.Track,
                    "List" => Windows.Media.MediaPlaybackAutoRepeatMode.List,
                    _ => (Windows.Media.MediaPlaybackAutoRepeatMode?)null
                };
                if (!target.HasValue) return Task.FromResult(false);
                return _s.TryChangeAutoRepeatModeAsync(target.Value).AsTask();
            }
        }

        private const int RPC_E_WRONG_THREAD = unchecked((int)0x8001010E);

        private static string SafeId(GlobalSystemMediaTransportControlsSession s)
        {
            try { return s.SourceAppUserModelId; }
#pragma warning disable CA1031 // WinRT media session may already be disposed
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Midia: falha ao ler SourceAppUserModelId da sessao");
                return "?";
            }
#pragma warning restore CA1031
        }

        private static bool IsPlaying(GlobalSystemMediaTransportControlsSession s)
        {
            try
            {
                return s.GetPlaybackInfo().PlaybackStatus ==
                       GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            }
#pragma warning disable CA1031 // WinRT media session may close between enumeration and inspection
            catch (Exception ex)
            {
                // A sessão pode morrer entre o GetSessions() e a leitura.
                Lib.Log.Debug(ex, "Midia: falha ao verificar estado de reproducao da sessao");
                return false;
            }
#pragma warning restore CA1031
        }

        private sealed record SessionReadResult(
            MediaSessionInfo Info,
            byte[]? RawThumbnailBytes,
            MediaThumbnailKey? ThumbnailKey);

        private void FinalizeThumbnailOutsideGate(SessionReadResult read)
        {
            if (read.RawThumbnailBytes == null || read.RawThumbnailBytes.Length == 0 || read.ThumbnailKey == null)
            {
                return;
            }

            var encoded = MediaThumbnailCache.ResizeAndEncodeDataUri(read.RawThumbnailBytes);
            _thumbnailCache.Set(read.ThumbnailKey.Value, encoded);
            read.Info.ThumbnailBase64 = encoded;
        }

        private async Task<SessionReadResult?> GetSessionInfoRawAsync(
            GlobalSystemMediaTransportControlsSession session, bool includeThumbnail)
        {
            try
            {
                var sw = Stopwatch.StartNew();
                var mediaProperties = await session.TryGetMediaPropertiesAsync();
                _logger.LogDebug("[diag]   TryGetMediaPropertiesAsync {Ms}ms", sw.ElapsedMilliseconds);

                sw.Restart();
                var playbackInfo = session.GetPlaybackInfo();
                var timelineProperties = session.GetTimelineProperties();
                _logger.LogDebug("[diag]   GetPlaybackInfo+Timeline {Ms}ms", sw.ElapsedMilliseconds);

                var sessionId = session.SourceAppUserModelId;
                var hasThumbnail = mediaProperties.Thumbnail != null;
                string? thumbnailBase64 = null;
                byte[]? rawThumbnailBytes = null;
                MediaThumbnailKey? thumbnailKey = null;

                if (includeThumbnail && hasThumbnail)
                {
                    var key = MediaThumbnailKey.Create(
                        sessionId,
                        mediaProperties.Title,
                        mediaProperties.Artist,
                        mediaProperties.AlbumTitle);
                    thumbnailKey = key;

                    if (_thumbnailCache.TryGet(key, out var cachedThumbnail))
                    {
                        thumbnailBase64 = cachedThumbnail;
                        _logger.LogDebug("[diag]   thumb cache hit para '{Id}'", sessionId);
                    }
                    else
                    {
                        var streamRef = mediaProperties.Thumbnail!;
                        sw.Restart();
                        using var stream = await streamRef.OpenReadAsync();
                        _logger.LogDebug("[diag]   thumb OpenReadAsync {Ms}ms", sw.ElapsedMilliseconds);

                        sw.Restart();
                        using var reader = new DataReader(stream.GetInputStreamAt(0));
                        var bytes = new byte[stream.Size];
                        await reader.LoadAsync((uint)stream.Size);
                        reader.ReadBytes(bytes);
                        rawThumbnailBytes = bytes;
                        _logger.LogDebug("[diag]   thumb LoadAsync+Read {Bytes}B em {Ms}ms", bytes.Length, sw.ElapsedMilliseconds);
                    }
                }

                var info = new MediaSessionInfo
                {
                    Id = sessionId,
                    Title = mediaProperties.Title,
                    Artist = mediaProperties.Artist,
                    AlbumTitle = mediaProperties.AlbumTitle,
                    ThumbnailBase64 = thumbnailBase64,
                    HasThumbnail = hasThumbnail,
                    PlaybackStatus = playbackInfo.PlaybackStatus.ToString(),
                    CanPlayPause = playbackInfo.Controls.IsPlayPauseToggleEnabled,
                    CanGoNext = playbackInfo.Controls.IsNextEnabled,
                    CanGoPrevious = playbackInfo.Controls.IsPreviousEnabled,
                    CanSeek = playbackInfo.Controls.IsPlaybackPositionEnabled,
                    CanShuffle = playbackInfo.Controls.IsShuffleEnabled,
                    IsShuffleActive = playbackInfo.IsShuffleActive,
                    CanRepeat = playbackInfo.Controls.IsRepeatEnabled,
                    RepeatMode = playbackInfo.AutoRepeatMode?.ToString(),
                    Position = timelineProperties.Position.TotalSeconds,
                    Duration = timelineProperties.EndTime.TotalSeconds,
                    PositionUpdatedAtUtc = timelineProperties.LastUpdatedTime != default
                        ? timelineProperties.LastUpdatedTime.UtcDateTime
                        : null
                };
                return new SessionReadResult(info, rawThumbnailBytes, thumbnailKey);
            }
            catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD)
            {
                // Proxy do manager preso a outra thread: pular a sessão e seguir repetia o erro a
                // cada consulta para sempre (o log mostrou um por minuto durante 40 minutos).
                // Subir faz o RunAsync descartar o manager e criar outro na próxima chamada.
                throw;
            }
#pragma warning disable CA1031 // WinRT session read fault isolation returns null for broken session
            catch (Exception ex)
            {
                _logger.LogError(ex, "Mídia: falha lendo a sessão '{Id}' (thread {Thread}, {Apt})",
                    SafeId(session), Environment.CurrentManagedThreadId, Thread.CurrentThread.GetApartmentState());
                return null;
            }
#pragma warning restore CA1031
        }

        /// <summary>
        /// O que está tocando agora (a sessão que as teclas de mídia controlariam), para o botão
        /// "tocando agora". Sem capa por padrão: quem chama pede a capa só quando a faixa muda.
        /// </summary>
        public async Task<MediaSessionInfo?> GetNowPlayingAsync(bool includeThumbnail)
        {
            var read = await RunAsync<SessionReadResult?>(async manager =>
            {
                // "Tocando agora" é só leitura: se há mais de uma candidata, não mostra nenhuma
                // em vez de exibir a faixa da fonte errada.
                var selection = ResolveSession(manager, null);
                return selection.Session is GsmtcMediaSession g
                    ? await GetSessionInfoRawAsync(g.Raw, includeThumbnail).ConfigureAwait(false) : null;
            },
            null,
            nameof(GetNowPlayingAsync),
            // A capa so e lida quando a faixa muda: vale esperar a vez no portao.
            includeThumbnail ? Origin.Interactive : Origin.Background,
            includeThumbnail ? TimeSpan.FromSeconds(6) : TimeSpan.FromSeconds(3)).ConfigureAwait(false);

            if (read == null) return null;
            FinalizeThumbnailOutsideGate(read);
            return read.Info;
        }

        /// <summary>True se há mídia TOCANDO (sessão atual ou qualquer uma). Leve — sem thumbnail/props.</summary>
        public Task<bool> IsAnythingPlayingAsync() =>
            RunAsync(manager =>
            {
                var current = manager.GetCurrentSession();
                if (current != null && IsPlaying(current))
                    return Task.FromResult(true);

                foreach (var s in manager.GetSessions())
                {
                    if (IsPlaying(s)) return Task.FromResult(true);
                }
                return Task.FromResult(false);
            },
            false,
            nameof(IsAnythingPlayingAsync),
            Origin.Background,
            // Chamado a cada 3s pelo SystemMonitorService: não pode segurar o loop.
            TimeSpan.FromSeconds(3));

        /// <summary>
        /// Manda um comando de transporte. sessionId vazio = "a sessão que está tocando",
        /// igual às teclas de mídia do teclado.
        ///
        /// Resolver a sessão acontece DENTRO da mesma operação do portão. Antes, um botão sem
        /// sessionId fazia GetAllSessionsAsync (portão + até 8s + thumbnails) e só então
        /// SendCommandAsync (portão de novo): duas disputas pelo mesmo semáforo por toque, e
        /// perder qualquer uma delas fazia o botão não fazer nada, em silêncio.
        /// </summary>
        public Task<MediaCommandResult> SendCommandAsync(string? sessionId, string command)
        {
            var normalized = MediaCommands.Normalize(command);
            if (normalized == null)
            {
                _logger.LogWarning("Unknown command: {command}", command);
                return Task.FromResult(new MediaCommandResult { Success = false, Error = MediaErrors.UnknownCommand });
            }

            return RunAsync(
                manager => MediaCommandRunner.RunAsync(ResolveSession(manager, sessionId), normalized, _logger),
                // Fallback do RunAsync = broker travado/timeout; a escolha e o envio são testados
                // à parte, sem WinRT (MediaCommandRunner).
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendCommandAsync),
                Origin.Interactive);
        }

        /// <summary>Move a posição de reprodução da sessão pedida, serializado pelo portão.</summary>
        public Task<MediaCommandResult> SendSeekAsync(string? sessionId, double positionSeconds)
        {
            if (!double.IsFinite(positionSeconds) || positionSeconds < 0)
            {
                _logger.LogWarning("Invalid seek position: {positionSeconds}", positionSeconds);
                return Task.FromResult(new MediaCommandResult { Success = false, Error = MediaErrors.InvalidPosition });
            }

            return RunAsync(
                manager => MediaCommandRunner.SeekAsync(ResolveSession(manager, sessionId), positionSeconds, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendSeekAsync),
                Origin.Interactive);
        }

        /// <summary>Altera o estado de reprodução aleatória (shuffle) da sessão.</summary>
        public Task<MediaCommandResult> SendShuffleAsync(string? sessionId, bool enabled) =>
            RunAsync(
                manager => MediaCommandRunner.SetShuffleAsync(ResolveSession(manager, sessionId), enabled, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendShuffleAsync),
                Origin.Interactive);

        /// <summary>Altera o modo de repetição (None, List, Track) da sessão.</summary>
        public Task<MediaCommandResult> SendRepeatModeAsync(string? sessionId, string? mode)
        {
            if (MediaCommandRunner.NormalizeRepeatMode(mode) == null)
            {
                return Task.FromResult(new MediaCommandResult { Success = false, Error = MediaErrors.InvalidRepeatMode });
            }

            return RunAsync(
                manager => MediaCommandRunner.SetRepeatModeAsync(ResolveSession(manager, sessionId), mode, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendRepeatModeAsync),
                Origin.Interactive);
        }

        /// <summary>Avança ou retrocede relativamente em segundos na sessão.</summary>
        public Task<MediaCommandResult> SendSkipRelativeAsync(string? sessionId, double deltaSeconds)
        {
            if (!double.IsFinite(deltaSeconds))
            {
                return Task.FromResult(new MediaCommandResult { Success = false, Error = MediaErrors.InvalidPosition });
            }

            return RunAsync(
                manager => MediaCommandRunner.SkipRelativeAsync(ResolveSession(manager, sessionId), deltaSeconds, _logger),
                new MediaCommandResult { Success = false, Error = MediaErrors.Unavailable },
                nameof(SendSkipRelativeAsync),
                Origin.Interactive);
        }

        /// <summary>
        /// Pausa todas as sessões GSMTC que estão tocando agora, dentro do portão serializado
        /// e sem ler capas/propriedades de mídia, mantendo a latência baixa durante ligações.
        /// Devolve apenas os IDs das sessões que estavam em Playing e aceitaram pausa.
        /// </summary>
        public Task<List<string>> PauseAllPlayingSessionsAsync() =>
            RunAsync(async manager =>
            {
                var pausedIds = new List<string>();
                var seen = new HashSet<string>(StringComparer.Ordinal);
                foreach (var session in manager.GetSessions())
                {
                    if (!IsPlaying(session)) continue;

                    var id = SafeId(session);
                    if (string.IsNullOrWhiteSpace(id) || id == "?") continue;

                    try
                    {
                        var ok = await session.TryPauseAsync().AsTask().ConfigureAwait(false);
                        if (ok && seen.Add(id))
                        {
                            pausedIds.Add(id);
                        }
                    }
                    catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD)
                    {
                        throw;
                    }
#pragma warning disable CA1031 // Sessão WinRT pode fechar entre enumeração e TryPauseAsync
                    catch (Exception ex)
                    {
                        _logger.LogDebug(ex, "Mídia: falha ao pausar sessão '{Id}' durante ligação.", id);
                    }
#pragma warning restore CA1031
                }
                return pausedIds;
            },
            new List<string>(),
            nameof(PauseAllPlayingSessionsAsync),
            Origin.Interactive,
            TimeSpan.FromSeconds(4));

        /// <summary>
        /// Retoma apenas as sessões previamente pausadas pelo Command que ainda existem e
        /// continuam pausadas (pula sessões fechadas ou retomadas manualmente pelo usuário).
        /// </summary>
        public Task<List<string>> ResumeSessionsAsync(IReadOnlyCollection<string> sessionIds)
        {
            if (sessionIds == null || sessionIds.Count == 0)
            {
                return Task.FromResult(new List<string>());
            }

            var wanted = new HashSet<string>(
                sessionIds.Where(id => !string.IsNullOrWhiteSpace(id)),
                StringComparer.Ordinal);
            if (wanted.Count == 0)
            {
                return Task.FromResult(new List<string>());
            }

            return RunAsync(async manager =>
            {
                var resumedIds = new List<string>();
                var resumedSet = new HashSet<string>(StringComparer.Ordinal);

                foreach (var session in manager.GetSessions())
                {
                    var id = SafeId(session);
                    if (!wanted.Contains(id) || resumedSet.Contains(id)) continue;

                    // Pula sessões que já voltaram a tocar manualmente durante a ligação.
                    if (IsPlaying(session)) continue;

                    try
                    {
                        var status = session.GetPlaybackInfo().PlaybackStatus;
                        if (status == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Closed)
                        {
                            continue;
                        }

                        var ok = await session.TryPlayAsync().AsTask().ConfigureAwait(false);
                        if (ok && resumedSet.Add(id))
                        {
                            resumedIds.Add(id);
                        }
                    }
                    catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD)
                    {
                        throw;
                    }
#pragma warning disable CA1031 // Sessão WinRT pode fechar entre enumeração e TryPlayAsync
                    catch (Exception ex)
                    {
                        _logger.LogDebug(ex, "Mídia: falha ao retomar sessão '{Id}' após ligação.", id);
                    }
#pragma warning restore CA1031
                }

                return resumedIds;
            },
            new List<string>(),
            nameof(ResumeSessionsAsync),
            Origin.Interactive,
            TimeSpan.FromSeconds(4));
        }
    }

    /// <summary>Resultado de um comando de transporte: qual sessão recebeu e como ela ficou.</summary>
    public class MediaCommandResult
    {
        public bool Success { get; set; }

        /// <summary>Sessão que de fato recebeu o comando — pode não ser a pedida, quando o id
        /// configurado no botão já não existe.</summary>
        public string? SessionId { get; set; }

        /// <summary>Estado de reprodução logo após o comando; null quando não deu pra ler.</summary>
        public bool? Playing { get; set; }

        /// <summary>Posição aplicada em segundos após um comando de seek.</summary>
        public double? Position { get; set; }

        /// <summary>Estado de shuffle aplicado.</summary>
        public bool? Shuffle { get; set; }

        /// <summary>Modo de repetição aplicado ("None", "List" ou "Track").</summary>
        public string? RepeatMode { get; set; }

        /// <summary>Código de <see cref="MediaErrors"/> quando Success é false.</summary>
        public string? Error { get; set; }

        /// <summary>Quantas sessões indistinguíveis impediram a escolha (erro "ambiguous").</summary>
        public int Candidates { get; set; }
    }

    public class MediaSessionInfo
    {
        public string? Id { get; set; }
        public string? Title { get; set; }
        public string? Artist { get; set; }
        public string? AlbumTitle { get; set; }
        public string? ThumbnailBase64 { get; set; }
        public bool HasThumbnail { get; set; }
        public string? PlaybackStatus { get; set; }
        public bool CanPlayPause { get; set; }
        public bool CanGoNext { get; set; }
        public bool CanGoPrevious { get; set; }
        public bool CanSeek { get; set; }
        public bool CanShuffle { get; set; }
        public bool? IsShuffleActive { get; set; }
        public bool CanRepeat { get; set; }
        public string? RepeatMode { get; set; }
        public double Position { get; set; }
        public double Duration { get; set; }
        public DateTime? PositionUpdatedAtUtc { get; set; }

        /// <summary>True quando outra sessão tem o mesmo Id (ex.: duas abas do mesmo
        /// navegador): comandos para este id são recusados em vez de adivinhar a aba.</summary>
        public bool Ambiguous { get; set; }

        /// <summary>True quando havia várias sessões com este Id mas só esta está tocando:
        /// é ela que recebe os comandos (o app mostra isso em vez de desligar os controles).</summary>
        public bool ResolvedByPlaying { get; set; }
    }

    internal readonly record struct MediaThumbnailKey(
        string SessionId,
        string Title,
        string Artist,
        string AlbumTitle)
    {
        public static MediaThumbnailKey Create(string? sessionId, string? title, string? artist, string? albumTitle) =>
            new(
                sessionId ?? string.Empty,
                title ?? string.Empty,
                artist ?? string.Empty,
                albumTitle ?? string.Empty);
    }

    internal sealed class MediaThumbnailCache
    {
        public const int MaxThumbnailDimensionPx = 200;
        private readonly int _maxEntries;
        private readonly object _lock = new();
        private readonly Dictionary<MediaThumbnailKey, (string DataUri, long LastAccessTick)> _entries = new();
        private long _accessClock;

        public MediaThumbnailCache(int maxEntries = 32)
        {
            _maxEntries = Math.Max(1, maxEntries);
        }

        public int Count
        {
            get
            {
                lock (_lock)
                {
                    return _entries.Count;
                }
            }
        }

        public bool TryGet(MediaThumbnailKey key, out string? dataUri)
        {
            lock (_lock)
            {
                if (_entries.TryGetValue(key, out var entry))
                {
                    _entries[key] = (entry.DataUri, ++_accessClock);
                    dataUri = entry.DataUri;
                    return true;
                }

                dataUri = null;
                return false;
            }
        }

        public void Set(MediaThumbnailKey key, string dataUri)
        {
            lock (_lock)
            {
                // Replace any previous track thumbnail cached for the same session ID.
                var staleSameSession = _entries.Keys
                    .Where(k => string.Equals(k.SessionId, key.SessionId, StringComparison.Ordinal) && !k.Equals(key))
                    .ToList();
                foreach (var oldKey in staleSameSession)
                {
                    _entries.Remove(oldKey);
                }

                _entries[key] = (dataUri, ++_accessClock);

                while (_entries.Count > _maxEntries)
                {
                    var oldest = _entries.OrderBy(kv => kv.Value.LastAccessTick).First().Key;
                    _entries.Remove(oldest);
                }
            }
        }

        public void EvictClosedSessions(IReadOnlySet<string> activeSessionIds)
        {
            lock (_lock)
            {
                var closedKeys = _entries.Keys
                    .Where(k => !activeSessionIds.Contains(k.SessionId))
                    .ToList();
                foreach (var key in closedKeys)
                {
                    _entries.Remove(key);
                }
            }
        }

        public async Task<string?> GetOrFetchAsync(
            MediaThumbnailKey key,
            bool includeThumbnail,
            bool hasThumbnail,
            Func<Task<byte[]?>> readRawBytesAsync)
        {
            if (!includeThumbnail || !hasThumbnail)
            {
                return null;
            }

            if (TryGet(key, out var cached))
            {
                return cached;
            }

            var rawBytes = await readRawBytesAsync().ConfigureAwait(false);
            if (rawBytes == null || rawBytes.Length == 0)
            {
                return null;
            }

            var encoded = ResizeAndEncodeDataUri(rawBytes);
            Set(key, encoded);
            return encoded;
        }

        public static string ResizeAndEncodeDataUri(byte[] rawBytes, int maxDimension = MaxThumbnailDimensionPx)
        {
            try
            {
                using var input = new MemoryStream(rawBytes);
                using var src = Image.FromStream(input);
                int targetW = src.Width;
                int targetH = src.Height;
                if (src.Width > maxDimension || src.Height > maxDimension)
                {
                    var scale = (double)maxDimension / Math.Max(src.Width, src.Height);
                    targetW = Math.Max(1, (int)(src.Width * scale));
                    targetH = Math.Max(1, (int)(src.Height * scale));
                }

                using var dst = new Bitmap(targetW, targetH);
                using (var g = Graphics.FromImage(dst))
                {
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.DrawImage(src, 0, 0, targetW, targetH);
                }

                using var output = new MemoryStream();
                dst.Save(output, ImageFormat.Jpeg);
                return "data:image/jpeg;base64," + Convert.ToBase64String(output.ToArray());
            }
#pragma warning disable CA1031 // Best-effort thumbnail resize falls back to original image bytes
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "Midia: falha ao redimensionar miniatura");
                return "data:image/png;base64," + Convert.ToBase64String(rawBytes);
            }
#pragma warning restore CA1031
        }
    }
}
