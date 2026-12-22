import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/notification_mirror_models.dart';

class NotificationsClient {
  final CommandHttpTransport _transport;

  NotificationsClient(this._transport);

  /// Encaminha uma notificação sanitizada do Android para o Windows (HTTPS autenticado).
  /// Usa timeout curto para falhar rápido quando o PC estiver offline, sem enfileirar alertas.
  Future<MirroredNotificationResult> mirrorNotification(
    MirroredNotificationPayload payload,
  ) async {
    try {
      final response = await _transport.dio.post(
        '/api/v1/notifications/mirror',
        data: payload.toJson(),
        options: Options(
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      if (response.data is Map) {
        return MirroredNotificationResult.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
      return const MirroredNotificationResult(
        accepted: true,
        displayed: true,
        status: 'displayed',
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return MirroredNotificationResult.fromJson(
          Map<String, dynamic>.from(data),
        );
      }
      rethrow;
    }
  }

  /// Consulta no Windows se o espelhamento de notificações está pausado na bandeja.
  Future<NotificationMirrorStatus> getMirrorStatus() async {
    final response = await _transport.dio.get(
      '/api/v1/notifications/mirror/status',
      options: Options(
        sendTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
    if (response.data is Map) {
      return NotificationMirrorStatus.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    }
    return const NotificationMirrorStatus(isPaused: false);
  }
}
