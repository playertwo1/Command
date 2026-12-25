import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// Handles `ReceiveSharePush` validation, 200-entry `pushId` deduplication,
/// broadcast stream dispatch, native notifications, and `AcknowledgeSharePush`.
class SignalRSharePushBridge {
  static const int maxSeenPushIds = 200;

  SignalRSharePushBridge({
    required Signal<SharePushPayload?> latestSharePush,
    Future<Object?>? Function(String pushId)? acknowledgePush,
    bool isWeb = kIsWeb,
    Logger? logger,
  }) : _latestSharePush = latestSharePush,
       _acknowledgePush = acknowledgePush,
       _isWeb = isWeb,
       _logger = logger ?? Logger('SignalRSharePushBridge');

  final Signal<SharePushPayload?> _latestSharePush;
  final Future<Object?>? Function(String pushId)? _acknowledgePush;
  final bool _isWeb;
  final Logger _logger;

  final StreamController<SharePushPayload> _controller =
      StreamController<SharePushPayload>.broadcast();
  final Set<String> _seenPushIds = {};

  /// Serviço de notificações usado ao receber ReceiveSharePush (injetável em testes).
  MobileNotificationService? notificationService;

  Stream<SharePushPayload> get stream => _controller.stream;

  void handleReceiveSharePush(List<Object?>? arguments) {
    if (arguments == null || arguments.isEmpty) return;
    try {
      final raw = arguments[0];
      if (raw is! Map) return;
      final payload = SharePushPayload.fromJson(Map<String, dynamic>.from(raw));
      if (payload.pushId.isEmpty) return;
      if (payload.isUrl && !payload.hasValidHttpUrl) {
        _logger.warning('Rejected ReceiveSharePush with invalid URL scheme');
        return;
      }
      if (payload.isFile &&
          ((payload.fileName ?? '').trim().isEmpty ||
              (payload.token ?? '').trim().isEmpty)) {
        _logger.warning(
          'Rejected ReceiveSharePush with incomplete file payload',
        );
        return;
      }
      if (payload.isFileBatch &&
          (payload.files.isEmpty ||
              payload.files.any(
                (f) => f.fileName.trim().isEmpty || f.token.trim().isEmpty,
              ))) {
        _logger.warning(
          'Rejected ReceiveSharePush with incomplete file_batch payload',
        );
        return;
      }
      if (!payload.isFile && !payload.isUrl && !payload.isFileBatch) return;

      if (!_seenPushIds.add(payload.pushId)) {
        return;
      }
      if (_seenPushIds.length > maxSeenPushIds) {
        _seenPushIds.remove(_seenPushIds.first);
      }

      _latestSharePush.value = payload;
      if (!_controller.isClosed) {
        _controller.add(payload);
      }

      if (!_isWeb) {
        final notifications =
            notificationService ?? MobileNotificationService.instance;
        notifications.notifySharePush(payload);

        final ackFuture = _acknowledgePush?.call(payload.pushId);
        if (ackFuture != null) {
          unawaited(
            ackFuture.catchError((Object e) {
              _logger.fine(
                'Failed to acknowledge share push ${payload.pushId}: $e',
              );
              return null;
            }),
          );
        }
      }
    } catch (e) {
      _logger.warning('Error parsing ReceiveSharePush: $e');
    }
  }
}
