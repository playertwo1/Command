import '../command_http_transport.dart';
import '../models/media_command_result.dart';
import '../models/media_session.dart';

class MediaClient {
  final CommandHttpTransport _transport;

  MediaClient(this._transport);

  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async {
    final response = await _transport.dio.get(
      '/api/v1/Media/sessions',
      queryParameters: includeThumbnails
          ? null
          : const {'includeThumbnails': false},
    );
    return (response.data as List)
        .map((e) => MediaSession.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<MediaSession> getMediaSession(
    String id, {
    bool includeThumbnails = true,
  }) async {
    final response = await _transport.dio.get(
      '/api/v1/Media/sessions/$id',
      queryParameters: includeThumbnails
          ? null
          : const {'includeThumbnails': false},
    );
    return MediaSession.fromJson(response.data as Map<String, dynamic>);
  }

  /// Envia um comando de transporte e devolve o que o backend aplicou:
  /// `sessionId` (pode diferir do pedido, quando o id salvo nao existe mais) e
  /// `playing` (estado logo apos o comando).
  Future<MediaCommandResult> sendMediaCommand(String id, String command) async {
    final response = await _transport.dio.post(
      '/api/v1/Media/sessions/$id/command',
      data: {'command': command},
    );
    return MediaCommandResult.fromJson(response.data);
  }

  /// Move a posição de reprodução da sessão em segundos e devolve a posição aplicada.
  Future<MediaCommandResult> seekMediaSession(
    String id,
    double positionSeconds,
  ) async {
    final response = await _transport.dio.post(
      '/api/v1/Media/sessions/$id/seek',
      data: {'positionSeconds': positionSeconds},
    );
    return MediaCommandResult.fromJson(response.data);
  }

  /// Altera o estado de reprodução aleatória (shuffle) da sessão.
  Future<MediaCommandResult> setMediaShuffle(String id, bool enabled) async {
    final response = await _transport.dio.post(
      '/api/v1/Media/sessions/$id/shuffle',
      data: {'enabled': enabled},
    );
    return MediaCommandResult.fromJson(response.data);
  }

  /// Altera o modo de repetição ('None', 'List' ou 'Track') da sessão.
  Future<MediaCommandResult> setMediaRepeat(String id, String mode) async {
    final response = await _transport.dio.post(
      '/api/v1/Media/sessions/$id/repeat',
      data: {'mode': mode},
    );
    return MediaCommandResult.fromJson(response.data);
  }

  /// Avança ou retrocede relativamente em segundos na sessão.
  Future<MediaCommandResult> skipMediaSession(
    String id,
    double deltaSeconds,
  ) async {
    final response = await _transport.dio.post(
      '/api/v1/Media/sessions/$id/skip',
      data: {'deltaSeconds': deltaSeconds},
    );
    return MediaCommandResult.fromJson(response.data);
  }
}
