/// Item do catálogo de ações retornado por `GET /api/actions/schema`.
class ActionSchemaItem {
  final String type;
  final String title;
  final String icon;
  final String category;
  final String? description;
  final bool privileged;
  final bool stateful;
  final String? editor;
  final String? settings;
  final String? stateEvent;
  final List<Map<String, dynamic>> fields;
  final Map<String, dynamic> raw;

  const ActionSchemaItem({
    required this.type,
    required this.title,
    this.icon = 'extension',
    this.category = 'Utilidades',
    this.description,
    this.privileged = false,
    this.stateful = false,
    this.editor,
    this.settings,
    this.stateEvent,
    this.fields = const [],
    this.raw = const {},
  });

  factory ActionSchemaItem.fromJson(Map<String, dynamic> json) {
    final type = json['type']?.toString() ?? '';
    final rawFields = json['fields'];
    final fields = rawFields is List
        ? rawFields
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    return ActionSchemaItem(
      type: type,
      title: json['title']?.toString() ?? type,
      icon: json['icon']?.toString() ?? 'extension',
      category: json['category']?.toString() ?? 'Utilidades',
      description: json['description']?.toString(),
      privileged: json['privileged'] == true,
      stateful: json['stateful'] == true,
      editor: json['editor']?.toString(),
      settings: json['settings']?.toString(),
      stateEvent: json['stateEvent']?.toString(),
      fields: fields,
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      'type': type,
      'title': title,
      'icon': icon,
      'category': category,
      if (description != null) 'description': description,
      'privileged': privileged,
      'stateful': stateful,
      if (editor != null) 'editor': editor,
      if (settings != null) 'settings': settings,
      if (stateEvent != null) 'stateEvent': stateEvent,
      'fields': fields,
    };
  }
}

/// Estado atual de um provedor de ação (`GET /api/actions/state/{type}`).
class ActionStateData {
  final Map<String, dynamic> values;

  const ActionStateData({this.values = const {}});

  factory ActionStateData.fromJson(Map<String, dynamic> json) {
    return ActionStateData(values: Map<String, dynamic>.unmodifiable(json));
  }

  dynamic operator [](String key) => values[key];

  bool get isEmpty => values.isEmpty;

  Map<String, dynamic> toJson() => Map<String, dynamic>.from(values);
}

/// Estado da gravação de macro (`GET /api/macro`).
class MacroStatus {
  final bool recording;
  final int keys;
  final int seconds;
  final int maxSeconds;

  const MacroStatus({
    this.recording = false,
    this.keys = 0,
    this.seconds = 0,
    this.maxSeconds = 60,
  });

  factory MacroStatus.fromJson(Map<String, dynamic> json) {
    return MacroStatus(
      recording: json['recording'] == true,
      keys: (json['keys'] as num?)?.toInt() ?? 0,
      seconds: (json['seconds'] as num?)?.toInt() ?? 0,
      maxSeconds: (json['maxSeconds'] as num?)?.toInt() ?? 60,
    );
  }

  Map<String, dynamic> toJson() => {
        'recording': recording,
        'keys': keys,
        'seconds': seconds,
        'maxSeconds': maxSeconds,
      };
}

/// Resultado de `POST /api/macro/stop`.
class MacroStopResult {
  final String? steps;
  final int count;

  const MacroStopResult({
    this.steps,
    this.count = 0,
  });

  factory MacroStopResult.fromJson(Map<String, dynamic> json) {
    return MacroStopResult(
      steps: json['steps'] as String?,
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        if (steps != null) 'steps': steps,
        'count': count,
      };
}
