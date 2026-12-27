/// Models for automated Stream Deck button triggers (`/api/triggers`).
class DeckTrigger {
  final String id;
  final String name;
  final bool enabled;
  final String eventType;
  final String buttonId;
  final String? profileId;
  final String? targetApp;
  final String? scheduleTime;
  final String? weekdays;
  final String? hotkey;
  final int cooldownSeconds;
  final String? lastFiredUtc;
  final String? lastResult;

  const DeckTrigger({
    required this.id,
    required this.name,
    required this.enabled,
    required this.eventType,
    required this.buttonId,
    this.profileId,
    this.targetApp,
    this.scheduleTime,
    this.weekdays,
    this.hotkey,
    this.cooldownSeconds = 30,
    this.lastFiredUtc,
    this.lastResult,
  });

  factory DeckTrigger.fromJson(Map<String, dynamic> json) {
    return DeckTrigger(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      enabled: (json['enabled'] as bool?) ?? true,
      eventType: (json['eventType'] as String?) ?? 'startup',
      buttonId: (json['buttonId'] as String?) ?? '',
      profileId: json['profileId'] as String?,
      targetApp: json['targetApp'] as String?,
      scheduleTime: json['scheduleTime'] as String?,
      weekdays: json['weekdays'] as String?,
      hotkey: json['hotkey'] as String?,
      cooldownSeconds: (json['cooldownSeconds'] as num?)?.toInt() ?? 30,
      lastFiredUtc: json['lastFiredUtc'] as String?,
      lastResult: json['lastResult'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    'eventType': eventType,
    'buttonId': buttonId,
    if (profileId != null) 'profileId': profileId,
    if (targetApp != null) 'targetApp': targetApp,
    if (scheduleTime != null) 'scheduleTime': scheduleTime,
    if (weekdays != null) 'weekdays': weekdays,
    if (hotkey != null) 'hotkey': hotkey,
    'cooldownSeconds': cooldownSeconds,
  };

  DeckTrigger copyWith({
    String? id,
    String? name,
    bool? enabled,
    String? eventType,
    String? buttonId,
    String? profileId,
    String? targetApp,
    String? scheduleTime,
    String? weekdays,
    String? hotkey,
    int? cooldownSeconds,
    String? lastFiredUtc,
    String? lastResult,
  }) {
    return DeckTrigger(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      eventType: eventType ?? this.eventType,
      buttonId: buttonId ?? this.buttonId,
      profileId: profileId ?? this.profileId,
      targetApp: targetApp ?? this.targetApp,
      scheduleTime: scheduleTime ?? this.scheduleTime,
      weekdays: weekdays ?? this.weekdays,
      hotkey: hotkey ?? this.hotkey,
      cooldownSeconds: cooldownSeconds ?? this.cooldownSeconds,
      lastFiredUtc: lastFiredUtc ?? this.lastFiredUtc,
      lastResult: lastResult ?? this.lastResult,
    );
  }
}

class TriggerExecutionResult {
  final bool success;
  final String code;
  final String message;

  const TriggerExecutionResult({
    required this.success,
    required this.code,
    required this.message,
  });

  factory TriggerExecutionResult.fromJson(Map<String, dynamic> json) {
    return TriggerExecutionResult(
      success: (json['success'] as bool?) ?? false,
      code: (json['code'] as String?) ?? '',
      message: (json['message'] as String?) ?? '',
    );
  }
}
