enum CallAudioTrigger {
  ringing('ringing'),
  answered('answered');

  const CallAudioTrigger(this.wireValue);

  final String wireValue;

  static CallAudioTrigger fromWire(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    if (normalized == 'answered' ||
        normalized == 'offhook' ||
        normalized == 'talking') {
      return CallAudioTrigger.answered;
    }
    return CallAudioTrigger.ringing;
  }
}

class CallAudioUnsupportedException implements Exception {
  const CallAudioUnsupportedException([
    this.message = 'Paired PC does not support call-audio automation yet.',
  ]);

  final String message;

  @override
  String toString() => 'CallAudioUnsupportedException: $message';
}

/// Evento sanitizado de estado de ligação enviado pelo Android ao CommandPC.
/// Nunca contém números de telefone, nomes de contatos ou áudio.
class CallStateEventPayload {
  const CallStateEventPayload({
    required this.state,
    this.trigger = CallAudioTrigger.ringing,
    this.pauseMedia = true,
    this.muteSystemAudio = false,
    this.autoResume = true,
    this.timestamp,
  });

  final String state;
  final CallAudioTrigger trigger;
  final bool pauseMedia;
  final bool muteSystemAudio;
  final bool autoResume;
  final DateTime? timestamp;

  Map<String, dynamic> toJson() => {
    'state': state,
    'trigger': trigger.wireValue,
    'pauseMedia': pauseMedia,
    'muteSystemAudio': muteSystemAudio,
    'autoResume': autoResume,
    if (timestamp != null) 'timestamp': timestamp!.toUtc().toIso8601String(),
  };
}

class CallAudioPolicyState {
  const CallAudioPolicyState({
    required this.active,
    required this.callState,
    this.sourceDeviceId,
    this.pausedMediaSessionIds = const [],
    this.mutedOutputDeviceIds = const [],
    this.pausedMediaCount = 0,
    this.mutedOutputCount = 0,
    this.startedAtUtc,
    this.updatedAtUtc,
    this.expiresAtUtc,
  });

  static const CallAudioPolicyState inactive = CallAudioPolicyState(
    active: false,
    callState: 'idle',
  );

  final bool active;
  final String callState;
  final String? sourceDeviceId;
  final List<String> pausedMediaSessionIds;
  final List<String> mutedOutputDeviceIds;
  final int pausedMediaCount;
  final int mutedOutputCount;
  final DateTime? startedAtUtc;
  final DateTime? updatedAtUtc;
  final DateTime? expiresAtUtc;

  factory CallAudioPolicyState.fromJson(Map<String, dynamic> json) {
    List<String> parseStringList(dynamic raw) {
      if (raw is List) {
        return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
      }
      return const [];
    }

    DateTime? parseDate(dynamic raw) {
      if (raw is String && raw.isNotEmpty) {
        return DateTime.tryParse(raw);
      }
      return null;
    }

    final pausedSessions = parseStringList(
      json['pausedMediaSessionIds'] ?? json['PausedMediaSessionIds'],
    );
    final mutedOutputs = parseStringList(
      json['mutedOutputDeviceIds'] ?? json['MutedOutputDeviceIds'],
    );
    final rawPausedCount = json['pausedMediaCount'] ?? json['PausedMediaCount'];
    final rawMutedCount = json['mutedOutputCount'] ?? json['MutedOutputCount'];

    return CallAudioPolicyState(
      active: (json['active'] ?? json['Active']) == true,
      callState: (json['callState'] ?? json['CallState'] ?? 'idle').toString(),
      sourceDeviceId: (json['sourceDeviceId'] ?? json['SourceDeviceId'])
          ?.toString(),
      pausedMediaSessionIds: pausedSessions,
      mutedOutputDeviceIds: mutedOutputs,
      pausedMediaCount: rawPausedCount is num
          ? rawPausedCount.toInt()
          : pausedSessions.length,
      mutedOutputCount: rawMutedCount is num
          ? rawMutedCount.toInt()
          : mutedOutputs.length,
      startedAtUtc: parseDate(json['startedAtUtc'] ?? json['StartedAtUtc']),
      updatedAtUtc: parseDate(json['updatedAtUtc'] ?? json['UpdatedAtUtc']),
      expiresAtUtc: parseDate(json['expiresAtUtc'] ?? json['ExpiresAtUtc']),
    );
  }
}

class CallStateEventResult {
  const CallStateEventResult({
    required this.accepted,
    required this.action,
    required this.state,
    this.message,
  });

  final bool accepted;
  final String action;
  final CallAudioPolicyState state;
  final String? message;

  factory CallStateEventResult.fromJson(Map<String, dynamic> json) {
    final rawState = json['state'] ?? json['State'];
    final state = rawState is Map
        ? CallAudioPolicyState.fromJson(Map<String, dynamic>.from(rawState))
        : CallAudioPolicyState.inactive;

    return CallStateEventResult(
      accepted: (json['accepted'] ?? json['Accepted']) == true,
      action: (json['action'] ?? json['Action'] ?? 'ignored').toString(),
      state: state,
      message: (json['message'] ?? json['Message'])?.toString(),
    );
  }
}
