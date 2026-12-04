import 'package:command/core/core.dart';

/// Resultado de ligar um app do mixer a uma sessão de mídia do PC.
sealed class MediaSessionMatch {
  const MediaSessionMatch();
}

/// Exatamente uma sessão serve.
class MediaSessionFound extends MediaSessionMatch {
  final MediaSession session;
  const MediaSessionFound(this.session);
}

/// Nenhuma sessão de mídia para este app (player fechado ou sem controle).
class MediaSessionNone extends MediaSessionMatch {
  const MediaSessionNone();
}

/// Mais de uma sessão parece ser deste app: não dá para saber qual — nunca chutar.
class MediaSessionAmbiguous extends MediaSessionMatch {
  final int candidates;
  const MediaSessionAmbiguous(this.candidates);
}

/// Liga o nome do app do canal de áudio à sessão de mídia correta.
///
/// 1. Id idêntico ao nome: vale (e o backend marca `ambiguous` se o id for repetido,
///    p.ex. duas abas do mesmo navegador).
/// 2. Senão, ids que CONTÊM o nome. Só uma → ela; várias → ambíguo. O código antigo
///    pegava a primeira que combinasse e podia controlar a fonte errada (p.ex. "Music"
///    combina com "AppleMusic" e "YouTubeMusic").
MediaSessionMatch matchMediaSession(
    String? appName, Map<String, MediaSession> sessions) {
  if (appName == null || appName.isEmpty) return const MediaSessionNone();

  final exact = sessions[appName];
  if (exact != null && exact.id != null) {
    return exact.ambiguous
        ? const MediaSessionAmbiguous(2)
        : MediaSessionFound(exact);
  }

  final lower = appName.toLowerCase();
  final partial = sessions.values
      .where((s) => s.id != null && s.id!.toLowerCase().contains(lower))
      .toList();
  if (partial.isEmpty) return const MediaSessionNone();
  if (partial.length > 1 || partial.first.ambiguous) {
    return MediaSessionAmbiguous(partial.length > 1 ? partial.length : 2);
  }
  return MediaSessionFound(partial.first);
}
