import 'json_parse_helpers.dart';

/// Condição opcional de estado avaliada antes de disparar um gatilho do deck.
class TriggerConditionData {
  final String type;
  final String? target;
  final String? value;
  final bool negate;

  const TriggerConditionData({
    required this.type,
    this.target,
    this.value,
    this.negate = false,
  });

  factory TriggerConditionData.fromJson(Map<String, dynamic> json) {
    return TriggerConditionData(
      type: (json['type'] ?? json['Type'] ?? '').toString(),
      target: (json['target'] ?? json['Target'])?.toString(),
      value: (json['value'] ?? json['Value'])?.toString(),
      negate: json['negate'] == true || json['Negate'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'type': type,
      if (target != null && target!.trim().isNotEmpty) 'target': target!.trim(),
      if (value != null && value!.trim().isNotEmpty) 'value': value!.trim(),
      'negate': negate,
    };
  }

  TriggerConditionData copyWith({
    String? type,
    String? target,
    String? value,
    bool? negate,
  }) {
    return TriggerConditionData(
      type: type ?? this.type,
      target: target ?? this.target,
      value: value ?? this.value,
      negate: negate ?? this.negate,
    );
  }
}

/// Definição de um gatilho do deck que executa um botão salvo em eventos ou horários.
class DeckTriggerData {
  final String id;
  final String name;
  final bool enabled;
  final String event;
  final Map<String, String> parameters;
  final TriggerConditionData? condition;
  final int cooldownSeconds;
  final String profileId;
  final String buttonId;
  final String gesture;
  final DateTime? lastFiredUtc;
  final String? lastStatus;

  const DeckTriggerData({
    this.id = '',
    required this.name,
    this.enabled = true,
    required this.event,
    this.parameters = const {},
    this.condition,
    this.cooldownSeconds = 0,
    required this.profileId,
    required this.buttonId,
    this.gesture = 'tap',
    this.lastFiredUtc,
    this.lastStatus,
  });

  factory DeckTriggerData.fromJson(Map<String, dynamic> json) {
    final rawParams = json['parameters'] ?? json['Parameters'];
    final params = <String, String>{};
    if (rawParams is Map) {
      for (final entry in rawParams.entries) {
        if (entry.value != null) {
          params[entry.key.toString()] = entry.value.toString();
        }
      }
    }

    final rawCondition = json['condition'] ?? json['Condition'];
    TriggerConditionData? condition;
    if (rawCondition is Map<String, dynamic>) {
      final parsed = TriggerConditionData.fromJson(rawCondition);
      if (parsed.type.trim().isNotEmpty) {
        condition = parsed;
      }
    }

    final rawLastFired = json['lastFiredUtc'] ?? json['LastFiredUtc'];
    DateTime? lastFired;
    if (rawLastFired is String && rawLastFired.isNotEmpty) {
      lastFired = DateTime.tryParse(rawLastFired);
    }

    return DeckTriggerData(
      id: (json['id'] ?? json['Id'] ?? '').toString(),
      name: (json['name'] ?? json['Name'] ?? '').toString(),
      enabled: json['enabled'] != false && json['Enabled'] != false,
      event: (json['event'] ?? json['Event'] ?? 'startup').toString(),
      parameters: params,
      condition: condition,
      cooldownSeconds: parseJsonInt(
        json['cooldownSeconds'] ?? json['CooldownSeconds'],
      ),
      profileId: (json['profileId'] ?? json['ProfileId'] ?? '').toString(),
      buttonId: (json['buttonId'] ?? json['ButtonId'] ?? '').toString(),
      gesture: (json['gesture'] ?? json['Gesture'] ?? 'tap').toString(),
      lastFiredUtc: lastFired,
      lastStatus: (json['lastStatus'] ?? json['LastStatus'])?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id.isNotEmpty) 'id': id,
      'name': name,
      'enabled': enabled,
      'event': event,
      'parameters': parameters,
      if (condition != null && condition!.type.trim().isNotEmpty)
        'condition': condition!.toJson(),
      'cooldownSeconds': cooldownSeconds,
      'profileId': profileId,
      'buttonId': buttonId,
      'gesture': gesture,
    };
  }

  DeckTriggerData copyWith({
    String? id,
    String? name,
    bool? enabled,
    String? event,
    Map<String, String>? parameters,
    TriggerConditionData? condition,
    bool clearCondition = false,
    int? cooldownSeconds,
    String? profileId,
    String? buttonId,
    String? gesture,
    DateTime? lastFiredUtc,
    String? lastStatus,
  }) {
    return DeckTriggerData(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      event: event ?? this.event,
      parameters: parameters ?? this.parameters,
      condition: clearCondition ? null : (condition ?? this.condition),
      cooldownSeconds: cooldownSeconds ?? this.cooldownSeconds,
      profileId: profileId ?? this.profileId,
      buttonId: buttonId ?? this.buttonId,
      gesture: gesture ?? this.gesture,
      lastFiredUtc: lastFiredUtc ?? this.lastFiredUtc,
      lastStatus: lastStatus ?? this.lastStatus,
    );
  }
}

/// Resultado de um teste imediato de gatilho via `POST /api/triggers/{id}/test`.
class TriggerTestResult {
  final bool executed;
  final bool success;
  final String status;
  final String? errorCode;
  final String? errorMessage;

  const TriggerTestResult({
    required this.executed,
    required this.success,
    required this.status,
    this.errorCode,
    this.errorMessage,
  });

  factory TriggerTestResult.fromJson(Map<String, dynamic> json) {
    return TriggerTestResult(
      executed: json['executed'] == true || json['Executed'] == true,
      success: json['success'] == true || json['Success'] == true,
      status: (json['status'] ?? json['Status'] ?? '').toString(),
      errorCode: (json['errorCode'] ?? json['ErrorCode'])?.toString(),
      errorMessage:
          (json['errorMessage'] ?? json['ErrorMessage'] ?? json['error'])
              ?.toString(),
    );
  }
}
