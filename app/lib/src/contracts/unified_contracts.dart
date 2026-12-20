import 'dart:convert';

/// Códigos canônicos de erro de contrato unificado (U1).
/// Espelho de CommandPC/Models/UnifiedContracts.cs.
class CommandErrorCodes {
  static const String permissionDenied = 'PERMISSION_DENIED';
  static const String streamBusy = 'STREAM_BUSY';
  static const String sessionAlreadyActive = 'SESSION_ALREADY_ACTIVE';
  static const String sessionExpired = 'SESSION_EXPIRED';
  static const String sessionLocked = 'SESSION_LOCKED';
  static const String noActiveSession = 'NO_ACTIVE_SESSION';
  static const String versionIncompatible = 'VERSION_INCOMPATIBLE';
  static const String idempotencyConflict = 'IDEMPOTENCY_CONFLICT';
  static const String operationExpired = 'OPERATION_EXPIRED';
  static const String unknownOutcome = 'UNKNOWN_OUTCOME';
  static const String rateLimited = 'RATE_LIMITED';
  static const String dictationCommandBlocked = 'DICTATION_COMMAND_BLOCKED';
}

enum AssistantInputMode {
  task,
  dictation;

  String toWire() => name;

  static AssistantInputMode fromWire(String? raw) {
    if (raw?.toLowerCase() == 'dictation') return AssistantInputMode.dictation;
    return AssistantInputMode.task;
  }
}

enum OperationOutcomeState {
  draft,
  awaitingClarification,
  awaitingConfirmation,
  accepted,
  executing,
  paused,
  completed,
  partial,
  cancelled,
  failed,
  unknown,
  rejected;

  static OperationOutcomeState fromWire(String? raw) {
    final normalized = (raw ?? '').toLowerCase();
    for (final value in OperationOutcomeState.values) {
      if (value.name.toLowerCase() == normalized) return value;
    }
    return OperationOutcomeState.unknown;
  }
}

class CapabilityEntry {
  final String id;
  final bool supported;
  final bool authorized;
  final String minHostVersion;
  final String requiredRole;
  final String? reason;

  const CapabilityEntry({
    required this.id,
    required this.supported,
    required this.authorized,
    required this.minHostVersion,
    required this.requiredRole,
    this.reason,
  });

  factory CapabilityEntry.fromJson(Map<String, dynamic> json) => CapabilityEntry(
        id: (json['id'] ?? '').toString(),
        supported: json['supported'] == true,
        authorized: json['authorized'] == true,
        minHostVersion: (json['minHostVersion'] ?? '0.0.0').toString(),
        requiredRole: (json['requiredRole'] ?? 'ViewerOnly').toString(),
        reason: json['reason']?.toString(),
      );

  bool get isUsable => supported && authorized;
}

class CapabilitiesManifest {
  final String hostId;
  final String hostVersion;
  final String protocolVersion;
  final String effectiveRole;
  final DateTime generatedAtUtc;
  final int ttlSeconds;
  final Map<String, CapabilityEntry> capabilities;

  const CapabilitiesManifest({
    required this.hostId,
    required this.hostVersion,
    required this.protocolVersion,
    required this.effectiveRole,
    required this.generatedAtUtc,
    required this.ttlSeconds,
    required this.capabilities,
  });

  DateTime get expiresAtUtc => generatedAtUtc.add(Duration(seconds: ttlSeconds));

  bool isExpiredAt(DateTime nowUtc) => !nowUtc.isBefore(expiresAtUtc);

  bool canUse(String capabilityId) => capabilities[capabilityId]?.isUsable ?? false;

  factory CapabilitiesManifest.fromJson(Map<String, dynamic> json) {
    final rawCaps = json['capabilities'];
    final caps = <String, CapabilityEntry>{};
    if (rawCaps is Map) {
      rawCaps.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          caps[key.toString()] = CapabilityEntry.fromJson(value);
        } else if (value is Map) {
          caps[key.toString()] = CapabilityEntry.fromJson(Map<String, dynamic>.from(value));
        }
      });
    }
    return CapabilitiesManifest(
      hostId: (json['hostId'] ?? '').toString(),
      hostVersion: (json['hostVersion'] ?? '0.0.0').toString(),
      protocolVersion: (json['protocolVersion'] ?? '1.0.0').toString(),
      effectiveRole: (json['effectiveRole'] ?? 'ViewerOnly').toString(),
      generatedAtUtc: DateTime.tryParse((json['generatedAtUtc'] ?? '').toString())?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      ttlSeconds: json['ttlSeconds'] is int ? json['ttlSeconds'] as int : 60,
      capabilities: caps,
    );
  }

  static CapabilitiesManifest? tryParseBody(String body) {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) return CapabilitiesManifest.fromJson(decoded);
    return null;
  }
}
