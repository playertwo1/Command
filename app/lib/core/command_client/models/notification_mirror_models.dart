/// Payload enviado pelo Android para espelhamento unidirecional no Windows.
/// Nunca deve ter [title] ou [text] gravados em disco ou em logs.
class MirroredNotificationPayload {
  const MirroredNotificationPayload({
    required this.notificationKey,
    required this.packageName,
    required this.appLabel,
    required this.title,
    required this.text,
    required this.timestamp,
  });

  final String notificationKey;
  final String packageName;
  final String appLabel;
  final String title;
  final String text;
  final DateTime timestamp;

  Map<String, dynamic> toJson() => {
        'notificationKey': notificationKey,
        'packageName': packageName,
        'appLabel': appLabel,
        'title': title,
        'text': text,
        'timestamp': timestamp.toUtc().toIso8601String(),
      };
}

class MirroredNotificationResult {
  const MirroredNotificationResult({
    required this.accepted,
    required this.displayed,
    required this.status,
    this.reason,
  });

  final bool accepted;
  final bool displayed;
  final String status;
  final String? reason;

  factory MirroredNotificationResult.fromJson(Map<String, dynamic> json) {
    final rawStatus = json['status'];
    return MirroredNotificationResult(
      accepted: json['accepted'] == true,
      displayed: json['displayed'] == true,
      status: rawStatus?.toString() ?? 'unknown',
      reason: json['reason']?.toString(),
    );
  }
}

/// Estado atual do espelhamento no Windows (`GET /api/v1/notifications/mirror/status`).
class NotificationMirrorStatus {
  const NotificationMirrorStatus({
    required this.isPaused,
  });

  final bool isPaused;

  factory NotificationMirrorStatus.fromJson(Map<String, dynamic> json) {
    return NotificationMirrorStatus(
      isPaused: json['isPaused'] == true || json['IsPaused'] == true,
    );
  }
}
