import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/call_audio_models.dart';

class CallAudioClient {
  final CommandHttpTransport _transport;

  CallAudioClient(this._transport);

  static bool _isUnsupportedStatus(int? statusCode) =>
      statusCode == 404 || statusCode == 405 || statusCode == 501;

  /// Envia uma transição de estado de ligação sanitizada (`ringing`, `offhook`, `idle`)
  /// ao CommandPC sobre HTTPS autenticado.
  Future<CallStateEventResult> sendCallState(
    CallStateEventPayload payload,
  ) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/call-state',
        data: payload.toJson(),
        options: Options(
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      if (response.data is Map) {
        return CallStateEventResult.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
      return const CallStateEventResult(
        accepted: true,
        action: 'paused',
        state: CallAudioPolicyState.inactive,
      );
    } on DioException catch (e) {
      if (_isUnsupportedStatus(e.response?.statusCode)) {
        throw const CallAudioUnsupportedException();
      }
      final data = e.response?.data;
      if (data is Map) {
        return CallStateEventResult.fromJson(
          Map<String, dynamic>.from(data),
        );
      }
      rethrow;
    }
  }

  /// Consulta o estado atual da política de áudio durante ligações no PC pareado.
  Future<CallAudioPolicyState> getCallAudioState() async {
    try {
      final response = await _transport.dio.get(
        '/api/v1/call-state',
        options: Options(
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
        ),
      );
      if (response.data is Map) {
        return CallAudioPolicyState.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
      return CallAudioPolicyState.inactive;
    } on DioException catch (e) {
      if (_isUnsupportedStatus(e.response?.statusCode)) {
        throw const CallAudioUnsupportedException();
      }
      rethrow;
    }
  }

  /// Retoma imediatamente o áudio do PC pausado/mutado por uma ligação e limpa o snapshot.
  Future<CallStateEventResult> resumeCallAudio() async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/call-state/resume',
        options: Options(
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      if (response.data is Map) {
        return CallStateEventResult.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
      return const CallStateEventResult(
        accepted: true,
        action: 'resumed',
        state: CallAudioPolicyState.inactive,
      );
    } on DioException catch (e) {
      if (_isUnsupportedStatus(e.response?.statusCode)) {
        throw const CallAudioUnsupportedException();
      }
      rethrow;
    }
  }

  /// Dispensa o banner/estado de ligação ativa no PC sem retomar a mídia pausada.
  Future<CallStateEventResult> dismissCallAudio() async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/call-state/dismiss',
        options: Options(
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      if (response.data is Map) {
        return CallStateEventResult.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
      return const CallStateEventResult(
        accepted: true,
        action: 'dismissed',
        state: CallAudioPolicyState.inactive,
      );
    } on DioException catch (e) {
      if (_isUnsupportedStatus(e.response?.statusCode)) {
        throw const CallAudioUnsupportedException();
      }
      rethrow;
    }
  }
}
