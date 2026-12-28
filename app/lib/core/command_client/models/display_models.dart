class DisplayInfo {
  final String id;
  final int index;
  final String name;
  final bool isPrimary;
  final int x;
  final int y;
  final int width;
  final int height;

  const DisplayInfo({
    required this.id,
    required this.index,
    required this.name,
    required this.isPrimary,
    this.x = 0,
    this.y = 0,
    required this.width,
    required this.height,
  });

  String get shortLabel => '$index';

  String get resolutionLabel => '${width}x$height';

  String menuLabel({required String primaryLabel}) => isPrimary
      ? '$name ($primaryLabel) · $resolutionLabel'
      : '$name · $resolutionLabel';

  static DisplayInfo? resolveActive(
    List<DisplayInfo> displays,
    String? selectedDisplayId,
  ) {
    if (displays.isEmpty) return null;
    if (selectedDisplayId != null && selectedDisplayId.isNotEmpty) {
      for (final display in displays) {
        if (display.id == selectedDisplayId) return display;
      }
    }
    for (final display in displays) {
      if (display.isPrimary) return display;
    }
    return displays.first;
  }

  factory DisplayInfo.fromJson(Map<String, dynamic> json) {
    return DisplayInfo(
      id: json['id'] as String? ?? '',
      index: (json['index'] as num?)?.toInt() ?? 1,
      name: json['name'] as String? ?? 'Monitor',
      isPrimary: json['isPrimary'] as bool? ?? false,
      x: (json['x'] as num?)?.toInt() ?? 0,
      y: (json['y'] as num?)?.toInt() ?? 0,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'index': index,
    'name': name,
    'isPrimary': isPrimary,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };
}

class DisplayInputSourceOption {
  final int code;
  final String name;
  final String label;

  const DisplayInputSourceOption({
    required this.code,
    required this.name,
    required this.label,
  });

  factory DisplayInputSourceOption.fromJson(Map<String, dynamic> json) {
    return DisplayInputSourceOption(
      code: (json['code'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      label: json['label'] as String? ?? (json['name'] as String? ?? ''),
    );
  }

  Map<String, dynamic> toJson() => {'code': code, 'name': name, 'label': label};
}

class DisplayMonitorState {
  final String monitorId;
  final String friendlyName;
  final bool isPrimary;
  final bool isInternal;
  final String controlMethod;
  final bool supportsBrightness;
  final int? brightness;
  final bool supportsContrast;
  final int? contrast;
  final bool supportsInputSource;
  final String? inputSource;
  final List<DisplayInputSourceOption> availableInputs;
  final String? unsupportedReason;

  const DisplayMonitorState({
    required this.monitorId,
    required this.friendlyName,
    this.isPrimary = false,
    this.isInternal = false,
    this.controlMethod = 'unsupported',
    this.supportsBrightness = false,
    this.brightness,
    this.supportsContrast = false,
    this.contrast,
    this.supportsInputSource = false,
    this.inputSource,
    this.availableInputs = const [],
    this.unsupportedReason,
  });

  DisplayMonitorState copyWith({
    int? brightness,
    int? contrast,
    String? inputSource,
  }) {
    return DisplayMonitorState(
      monitorId: monitorId,
      friendlyName: friendlyName,
      isPrimary: isPrimary,
      isInternal: isInternal,
      controlMethod: controlMethod,
      supportsBrightness: supportsBrightness,
      brightness: brightness ?? this.brightness,
      supportsContrast: supportsContrast,
      contrast: contrast ?? this.contrast,
      supportsInputSource: supportsInputSource,
      inputSource: inputSource ?? this.inputSource,
      availableInputs: availableInputs,
      unsupportedReason: unsupportedReason,
    );
  }

  factory DisplayMonitorState.fromJson(Map<String, dynamic> json) {
    final rawInputs = json['availableInputs'];
    final availableInputs = rawInputs is List
        ? rawInputs
              .whereType<Map>()
              .map(
                (e) => DisplayInputSourceOption.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .toList()
        : const <DisplayInputSourceOption>[];
    return DisplayMonitorState(
      monitorId: json['monitorId'] as String? ?? '',
      friendlyName: json['friendlyName'] as String? ?? 'Monitor',
      isPrimary: json['isPrimary'] as bool? ?? false,
      isInternal: json['isInternal'] as bool? ?? false,
      controlMethod: json['controlMethod'] as String? ?? 'unsupported',
      supportsBrightness: json['supportsBrightness'] as bool? ?? false,
      brightness: (json['brightness'] as num?)?.toInt(),
      supportsContrast: json['supportsContrast'] as bool? ?? false,
      contrast: (json['contrast'] as num?)?.toInt(),
      supportsInputSource: json['supportsInputSource'] as bool? ?? false,
      inputSource: json['inputSource'] as String?,
      availableInputs: availableInputs,
      unsupportedReason: json['unsupportedReason'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'monitorId': monitorId,
    'friendlyName': friendlyName,
    'isPrimary': isPrimary,
    'isInternal': isInternal,
    'controlMethod': controlMethod,
    'supportsBrightness': supportsBrightness,
    'brightness': brightness,
    'supportsContrast': supportsContrast,
    'contrast': contrast,
    'supportsInputSource': supportsInputSource,
    'inputSource': inputSource,
    'availableInputs': availableInputs.map((e) => e.toJson()).toList(),
    'unsupportedReason': unsupportedReason,
  };
}

class DisplayControlState {
  final List<DisplayMonitorState> displays;
  final String projectionMode;
  final List<String> supportedModes;
  final bool canModify;
  final String state;
  final String? errorCode;
  final String? errorMessage;

  const DisplayControlState({
    this.displays = const [],
    this.projectionMode = 'unknown',
    this.supportedModes = const ['internal', 'clone', 'extend', 'external'],
    this.canModify = true,
    this.state = 'ready',
    this.errorCode,
    this.errorMessage,
  });

  bool get isOldBackend => state == 'unsupported_old_backend';

  bool get hasControllableDisplay => displays.any((d) => d.supportsBrightness);

  static const DisplayControlState unsupportedOldBackend = DisplayControlState(
    displays: [],
    projectionMode: 'unknown',
    canModify: false,
    state: 'unsupported_old_backend',
    errorCode: 'UNSUPPORTED_OLD_BACKEND',
    errorMessage:
        'Este PC está com uma versão antiga do Command que ainda não suporta controle de tela.',
  );

  DisplayControlState copyWith({
    List<DisplayMonitorState>? displays,
    String? projectionMode,
    bool? canModify,
    String? state,
    String? errorCode,
    String? errorMessage,
  }) {
    return DisplayControlState(
      displays: displays ?? this.displays,
      projectionMode: projectionMode ?? this.projectionMode,
      supportedModes: supportedModes,
      canModify: canModify ?? this.canModify,
      state: state ?? this.state,
      errorCode: errorCode ?? this.errorCode,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }

  factory DisplayControlState.fromJson(Map<String, dynamic> json) {
    final rawDisplays = json['displays'];
    final displays = rawDisplays is List
        ? rawDisplays
              .whereType<Map>()
              .map(
                (e) =>
                    DisplayMonitorState.fromJson(Map<String, dynamic>.from(e)),
              )
              .toList()
        : const <DisplayMonitorState>[];
    final rawModes = json['supportedModes'];
    final supportedModes = rawModes is List
        ? rawModes.map((e) => e.toString()).toList()
        : const ['internal', 'clone', 'extend', 'external'];
    return DisplayControlState(
      displays: displays,
      projectionMode: json['projectionMode'] as String? ?? 'unknown',
      supportedModes: supportedModes,
      canModify: json['canModify'] as bool? ?? true,
      state: json['state'] as String? ?? 'ready',
      errorCode: json['errorCode'] as String?,
      errorMessage: json['errorMessage'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'displays': displays.map((d) => d.toJson()).toList(),
    'projectionMode': projectionMode,
    'supportedModes': supportedModes,
    'canModify': canModify,
    'state': state,
    'errorCode': errorCode,
    'errorMessage': errorMessage,
  };
}

class DisplayControlResult {
  final bool success;
  final String status;
  final DisplayControlState? displayState;
  final String? jobId;
  final String? errorCode;
  final String? errorMessage;

  const DisplayControlResult({
    required this.success,
    required this.status,
    this.displayState,
    this.jobId,
    this.errorCode,
    this.errorMessage,
  });

  factory DisplayControlResult.fromJson(Map<String, dynamic> json) {
    final rawState = json['displayState'];
    return DisplayControlResult(
      success: json['success'] as bool? ?? false,
      status: json['status'] as String? ?? 'failed',
      displayState: rawState is Map
          ? DisplayControlState.fromJson(Map<String, dynamic>.from(rawState))
          : null,
      jobId: json['jobId'] as String?,
      errorCode: json['errorCode'] as String?,
      errorMessage: json['errorMessage'] as String?,
    );
  }
}
