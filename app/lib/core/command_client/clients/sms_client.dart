import '../command_http_transport.dart';

class SmsBridgeStatus {
  final bool connected;
  final String? deviceId;

  const SmsBridgeStatus({required this.connected, this.deviceId});

  factory SmsBridgeStatus.fromJson(Map<String, dynamic> json) {
    return SmsBridgeStatus(
      connected: json['connected'] == true,
      deviceId: json['deviceId']?.toString(),
    );
  }
}

class SmsThread {
  final String threadId;
  final String address;
  final String? contactName;
  final String snippet;
  final int timestampMs;
  final int unreadCount;

  const SmsThread({
    required this.threadId,
    required this.address,
    this.contactName,
    required this.snippet,
    required this.timestampMs,
    required this.unreadCount,
  });

  String get displayName =>
      (contactName != null && contactName!.trim().isNotEmpty)
      ? contactName!.trim()
      : address;

  factory SmsThread.fromJson(Map<String, dynamic> json) {
    return SmsThread(
      threadId: json['threadId']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      contactName: json['contactName']?.toString(),
      snippet: json['snippet']?.toString() ?? '',
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
      unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class SmsMessage {
  final String id;
  final String threadId;
  final String address;
  final String body;
  final int timestampMs;
  final bool isIncoming;

  const SmsMessage({
    required this.id,
    required this.threadId,
    required this.address,
    required this.body,
    required this.timestampMs,
    required this.isIncoming,
  });

  factory SmsMessage.fromJson(Map<String, dynamic> json) {
    return SmsMessage(
      id: json['id']?.toString() ?? '',
      threadId: json['threadId']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      body: json['body']?.toString() ?? '',
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
      isIncoming: json['isIncoming'] == true,
    );
  }
}

class SmsSendResult {
  final bool sent;
  final String address;
  final int timestampMs;

  const SmsSendResult({
    required this.sent,
    required this.address,
    required this.timestampMs,
  });

  factory SmsSendResult.fromJson(Map<String, dynamic> json) {
    return SmsSendResult(
      sent: json['sent'] == true,
      address: json['address']?.toString() ?? '',
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class SmsClient {
  final CommandHttpTransport _transport;

  SmsClient(this._transport);

  Future<SmsBridgeStatus> getStatus() async {
    final res = await _transport.dio.get('/api/v1/sms/status');
    return SmsBridgeStatus.fromJson(
      Map<String, dynamic>.from(res.data as Map? ?? const {}),
    );
  }

  Future<List<SmsThread>> listThreads({int limit = 30}) async {
    final res = await _transport.dio.get(
      '/api/v1/sms/threads',
      queryParameters: {'limit': limit},
    );
    final data = res.data;
    final raw = data is Map ? data['threads'] : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => SmsThread.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<SmsMessage>> getMessages(
    String threadId, {
    int limit = 50,
  }) async {
    final encoded = Uri.encodeComponent(threadId);
    final res = await _transport.dio.get(
      '/api/v1/sms/threads/$encoded/messages',
      queryParameters: {'limit': limit},
    );
    final data = res.data;
    final raw = data is Map ? data['messages'] : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => SmsMessage.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<SmsSendResult> sendSms({
    required String address,
    required String body,
  }) async {
    final res = await _transport.dio.post(
      '/api/v1/sms/send',
      data: {'address': address, 'body': body},
    );
    return SmsSendResult.fromJson(
      Map<String, dynamic>.from(res.data as Map? ?? const {}),
    );
  }
}
