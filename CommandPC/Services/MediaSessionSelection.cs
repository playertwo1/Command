using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>Uma sessão de mídia controlável. O Windows (GSMTC) implementa isto em
    /// <see cref="MediaControlService"/>; os testes usam sessões falsas, para nunca tocar na
    /// mídia real do PC.</summary>
    public interface IMediaSession
    {
        /// <summary>AUMID da fonte (ex.: "chrome.exe", "AppleInc.AppleMusicWin_…!App").
        /// Não é único: abas/janelas do mesmo navegador compartilham o id.</summary>
        string Id { get; }

        /// <summary>Estado real de reprodução; false se a sessão morreu na leitura.</summary>
        bool IsPlaying { get; }

        /// <summary>Duração total da mídia em segundos (0 se desconhecida ou ao vivo).</summary>
        double DurationSeconds { get; }

        /// <summary>Envia um comando já normalizado (<see cref="MediaCommands"/>). True = o
        /// player aceitou; false = o player recusou (comando não suportado pela fonte).
        /// Lança se a sessão sumiu no meio do comando.</summary>
        Task<bool> SendAsync(string command);

        /// <summary>Move a posição de reprodução para <paramref name="positionSeconds"/>.
        /// True = o player aceitou; false = o player recusou.</summary>
        Task<bool> SeekAsync(double positionSeconds);

        /// <summary>Posição atual da mídia em segundos (0 se desconhecida).</summary>
        double PositionSeconds => 0.0;

        /// <summary>Estado atual do modo aleatório, quando suportado.</summary>
        bool? IsShuffleActive => null;

        /// <summary>Modo de repetição atual ("None", "List" ou "Track"), quando suportado.</summary>
        string? RepeatMode => null;

        /// <summary>Altera o estado de reprodução aleatória.</summary>
        Task<bool> SetShuffleAsync(bool enabled) => Task.FromResult(false);

        /// <summary>Altera o modo de repetição ("None", "List" ou "Track").</summary>
        Task<bool> SetRepeatModeAsync(string mode) => Task.FromResult(false);
    }

    public static class MediaCommands
    {
        public const string Play = "play";
        public const string Pause = "pause";
        public const string Toggle = "playpause";
        public const string Next = "next";
        public const string Previous = "previous";
        public const string Stop = "stop";

        /// <summary>Normaliza apelidos ("toggle" → "playpause"); null se desconhecido.</summary>
        public static string? Normalize(string? command) => command?.Trim().ToLowerInvariant() switch
        {
            "play" => Play,
            "pause" => Pause,
            "playpause" or "toggle" => Toggle,
            "next" => Next,
            "previous" => Previous,
            "stop" => Stop,
            _ => null
        };
    }

    /// <summary>Códigos de erro estáveis do comando de mídia (viram o campo "error" do REST).</summary>
    public static class MediaErrors
    {
        public const string UnknownCommand = "unknown_command";
        /// <summary>Posição de seek negativa, NaN ou infinita.</summary>
        public const string InvalidPosition = "invalid_position";
        /// <summary>Modo de repetição inválido (esperado None, List ou Track).</summary>
        public const string InvalidRepeatMode = "invalid_repeat_mode";
        /// <summary>Nenhuma sessão de mídia no PC (player fechado).</summary>
        public const string NoSession = "no_session";
        /// <summary>O id pedido não existe mais. Não há fallback: o usuário precisa rever.</summary>
        public const string NotFound = "not_found";
        /// <summary>Mais de uma sessão indistinguível (ex.: duas abas do mesmo navegador).</summary>
        public const string Ambiguous = "ambiguous";
        /// <summary>A fonte recusou o comando (não suporta, ou controle desabilitado agora).</summary>
        public const string Rejected = "rejected";
        /// <summary>A sessão sumiu entre a escolha e o envio.</summary>
        public const string SessionGone = "session_gone";
        /// <summary>Broker de mídia do Windows travado/sem resposta.</summary>
        public const string Unavailable = "unavailable";
    }

    public enum MediaSelectionStatus { Selected, NoSessions, NotFound, Ambiguous }

    public sealed record MediaSelection(MediaSelectionStatus Status, IMediaSession? Session, int Candidates);

    /// <summary>
    /// Escolhe a sessão alvo de um comando. Regra do produto: Nunca chutar; o único desempate é "exatamente uma tocando".
    ///
    /// - Com id: só sessões com esse id. Nenhuma → NotFound (sem cair "na que está tocando":
    ///   o app foi fechado/reaberto ou o usuário trocou de player, e mandar o comando para
    ///   outra fonte é exatamente o que a spec proíbe). Uma → ela. Várias (abas do mesmo
    ///   navegador, que o GSMTC não distingue) → a que está tocando, se for exatamente uma;
    ///   com zero ou 2+ tocando → Ambiguous (não chuta).
    /// - Sem id ("o que as teclas de mídia controlariam"): a sessão corrente do sistema; se
    ///   não houver, a única tocando; se não houver nenhuma tocando, a única sessão existente.
    ///   Qualquer outro caso é Ambiguous.
    /// </summary>
    public static class MediaSessionSelector
    {
        public static MediaSelection Select(
            IReadOnlyList<IMediaSession> sessions, IMediaSession? current, string? requestedId)
        {
            if (!string.IsNullOrWhiteSpace(requestedId))
            {
                var matches = sessions.Where(s => s.Id == requestedId).ToList();
                if (matches.Count == 0)
                    return new MediaSelection(MediaSelectionStatus.NotFound, null, 0);
                if (matches.Count == 1)
                    return new MediaSelection(MediaSelectionStatus.Selected, matches[0], 1);
                // Abas indistinguíveis: desempate só se EXATAMENTE uma estiver tocando.
                var playingMatches = matches.Where(s => s.IsPlaying).ToList();
                return playingMatches.Count == 1
                    ? new MediaSelection(MediaSelectionStatus.Selected, playingMatches[0], 1)
                    : new MediaSelection(MediaSelectionStatus.Ambiguous, null, matches.Count);
            }

            if (current != null)
                return new MediaSelection(MediaSelectionStatus.Selected, current, 1);
            if (sessions.Count == 0)
                return new MediaSelection(MediaSelectionStatus.NoSessions, null, 0);

            var playing = sessions.Where(s => s.IsPlaying).ToList();
            if (playing.Count == 1)
                return new MediaSelection(MediaSelectionStatus.Selected, playing[0], 1);
            if (playing.Count == 0 && sessions.Count == 1)
                return new MediaSelection(MediaSelectionStatus.Selected, sessions[0], 1);

            return new MediaSelection(MediaSelectionStatus.Ambiguous, null,
                playing.Count > 1 ? playing.Count : sessions.Count);
        }
    }

    /// <summary>Aplica um comando a uma seleção e traduz cada desfecho em erro estável.</summary>
    public static class MediaCommandRunner
    {
        private const int RPC_E_WRONG_THREAD = unchecked((int)0x8001010E);

        public static Task<MediaCommandResult> RunAsync(
            MediaSelection selection, string command, ILogger logger) =>
            ExecuteAsync(selection, $"comando '{command}'", logger, async (session, id) =>
            {
                if (!await session.SendAsync(command).ConfigureAwait(false))
                {
                    logger.LogWarning("Mídia: '{Id}' recusou o comando '{Command}'.", id, command);
                    return Fail(MediaErrors.Rejected, id);
                }

                logger.LogInformation("Sent command {Command} to session {SessionId}", command, id);
                // Estado logo depois do comando, para o cliente corrigir o palpite otimista.
                return new MediaCommandResult { Success = true, SessionId = id, Playing = session.IsPlaying };
            });

        public static Task<MediaCommandResult> SeekAsync(
            MediaSelection selection, double positionSeconds, ILogger logger)
        {
            if (!double.IsFinite(positionSeconds) || positionSeconds < 0)
            {
                logger.LogWarning("Mídia: seek ignorado — posição inválida ({Position}).", positionSeconds);
                return Task.FromResult(Fail(MediaErrors.InvalidPosition));
            }

            return ExecuteAsync(selection, "seek", logger,
                (session, id) => SeekSessionAsync(session, id, positionSeconds, logger));
        }

        public static string? NormalizeRepeatMode(string? mode) => mode?.Trim().ToLowerInvariant() switch
        {
            "none" or "off" => "None",
            "list" or "all" => "List",
            "track" or "one" => "Track",
            _ => null
        };

        public static Task<MediaCommandResult> SetShuffleAsync(
            MediaSelection selection, bool enabled, ILogger logger) =>
            ExecuteAsync(selection, "shuffle", logger, async (session, id) =>
            {
                if (!await session.SetShuffleAsync(enabled).ConfigureAwait(false))
                {
                    logger.LogWarning("Mídia: '{Id}' recusou shuffle={Enabled}.", id, enabled);
                    return Fail(MediaErrors.Rejected, id);
                }

                return new MediaCommandResult
                {
                    Success = true,
                    SessionId = id,
                    Playing = session.IsPlaying,
                    Shuffle = session.IsShuffleActive ?? enabled
                };
            });

        public static Task<MediaCommandResult> SetRepeatModeAsync(
            MediaSelection selection, string? mode, ILogger logger)
        {
            var normalized = NormalizeRepeatMode(mode);
            if (normalized == null)
            {
                return Task.FromResult(Fail(MediaErrors.InvalidRepeatMode));
            }

            return ExecuteAsync(selection, "repeat", logger, async (session, id) =>
            {
                if (!await session.SetRepeatModeAsync(normalized).ConfigureAwait(false))
                {
                    logger.LogWarning("Mídia: '{Id}' recusou repeat={Mode}.", id, normalized);
                    return Fail(MediaErrors.Rejected, id);
                }

                return new MediaCommandResult
                {
                    Success = true,
                    SessionId = id,
                    Playing = session.IsPlaying,
                    RepeatMode = session.RepeatMode ?? normalized
                };
            });
        }

        public static Task<MediaCommandResult> SkipRelativeAsync(
            MediaSelection selection, double deltaSeconds, ILogger logger)
        {
            if (!double.IsFinite(deltaSeconds))
            {
                return Task.FromResult(Fail(MediaErrors.InvalidPosition));
            }

            return ExecuteAsync(selection, "skip", logger, (session, id) =>
            {
                var currentPos = double.IsFinite(session.PositionSeconds) ? session.PositionSeconds : 0.0;
                var target = Math.Max(0.0, currentPos + deltaSeconds);
                return SeekSessionAsync(session, id, target, logger);
            });
        }

        private static async Task<MediaCommandResult> SeekSessionAsync(
            IMediaSession session, string id, double positionSeconds, ILogger logger)
        {
            var clamped = Math.Max(0.0, positionSeconds);
            var duration = session.DurationSeconds;
            if (double.IsFinite(duration) && duration > 0)
            {
                clamped = Math.Min(clamped, duration);
            }

            if (!await session.SeekAsync(clamped).ConfigureAwait(false))
            {
                logger.LogWarning("Mídia: '{Id}' recusou seek para {Position}s.", id, clamped);
                return Fail(MediaErrors.Rejected, id);
            }

            logger.LogInformation("Seeked session {SessionId} to {PositionSeconds}s", id, clamped);
            return new MediaCommandResult
            {
                Success = true,
                SessionId = id,
                Playing = session.IsPlaying,
                Position = clamped
            };
        }

        private static async Task<MediaCommandResult> ExecuteAsync(
            MediaSelection selection,
            string actionDescription,
            ILogger logger,
            Func<IMediaSession, string, Task<MediaCommandResult>> action)
        {
            switch (selection.Status)
            {
                case MediaSelectionStatus.NoSessions:
                    logger.LogWarning("Mídia: {Action} ignorado — nenhuma sessão de mídia ativa.", actionDescription);
                    return Fail(MediaErrors.NoSession);
                case MediaSelectionStatus.NotFound:
                    logger.LogWarning("Mídia: {Action} ignorado — a sessão pedida não existe mais; não vou escolher outra.", actionDescription);
                    return Fail(MediaErrors.NotFound);
                case MediaSelectionStatus.Ambiguous:
                    logger.LogWarning("Mídia: {Action} ignorado — {N} sessões indistinguíveis; é preciso escolher.", actionDescription, selection.Candidates);
                    return Fail(MediaErrors.Ambiguous, candidates: selection.Candidates);
            }

            var session = selection.Session!;
            string? id = null;
            try
            {
                id = session.Id;
                return await action(session, id).ConfigureAwait(false);
            }
            // Proxy do manager preso a outra thread: o RunAsync do serviço precisa ver isto
            // para recriar o manager.
            catch (COMException ex) when (ex.HResult == RPC_E_WRONG_THREAD) { throw; }
#pragma warning disable CA1031 // Sessao WinRT pode encerrar durante o comando; retorna SessionGone com log
            catch (Exception ex)
            {
                logger.LogWarning(ex, "Mídia: a sessão '{Id}' sumiu durante {Action}.", id, actionDescription);
                return Fail(MediaErrors.SessionGone, id);
            }
#pragma warning restore CA1031
        }

        private static MediaCommandResult Fail(string error, string? id = null, int candidates = 0) =>
            new() { Success = false, SessionId = id, Error = error, Candidates = candidates };
    }
}
