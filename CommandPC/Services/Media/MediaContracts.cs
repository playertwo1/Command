using System;

namespace Command.Services
{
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
}
