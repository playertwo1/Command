/// Descrição de um tipo de ação retornado por `GET /api/actions/schema`.
class ActionSchema {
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
  final List<ActionField> fields;

  const ActionSchema({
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
  });

  factory ActionSchema.fromJson(Map<String, dynamic> j) => ActionSchema(
    type: j['type'] as String? ?? '',
    title: j['title'] as String? ?? (j['type'] as String? ?? ''),
    icon: j['icon'] as String? ?? 'extension',
    category: j['category'] as String? ?? 'Utilidades',
    description: j['description'] as String?,
    privileged: j['privileged'] == true,
    stateful: j['stateful'] == true,
    editor: j['editor'] as String?,
    settings: j['settings'] as String?,
    stateEvent: j['stateEvent'] as String?,
    fields: (j['fields'] as List? ?? const [])
        .whereType<Map>()
        .map((f) => ActionField.fromJson(Map<String, dynamic>.from(f)))
        .toList(),
  );

  /// Valores iniciais de um botão novo deste tipo.
  Map<String, String> defaults() => {
    for (final f in fields)
      if (f.defaultValue != null) f.key: f.defaultValue!,
  };
}

class ActionField {
  final String key;
  final String label;
  final String kind;
  final String? defaultValue;
  final String? help;
  final String? hint;
  final bool required;
  final List<FieldOption> options;
  final String? optionsSource;
  final bool allowCustom;
  final double? min;
  final double? max;
  final String? unit;
  final Map<String, List<String>> visibleWhen;

  const ActionField({
    required this.key,
    required this.label,
    this.kind = 'text',
    this.defaultValue,
    this.help,
    this.hint,
    this.required = false,
    this.options = const [],
    this.optionsSource,
    this.allowCustom = false,
    this.min,
    this.max,
    this.unit,
    this.visibleWhen = const {},
  });

  factory ActionField.fromJson(Map<String, dynamic> j) => ActionField(
    key: j['key'] as String? ?? '',
    label: j['label'] as String? ?? '',
    kind: j['kind'] as String? ?? 'text',
    defaultValue: j['default'] as String?,
    help: j['help'] as String?,
    hint: j['hint'] as String?,
    required: j['required'] == true,
    options: (j['options'] as List? ?? const [])
        .map((o) => FieldOption.fromJson(o))
        .toList(),
    optionsSource: j['optionsSource'] as String?,
    allowCustom: j['allowCustom'] == true,
    min: (j['min'] as num?)?.toDouble(),
    max: (j['max'] as num?)?.toDouble(),
    unit: j['unit'] as String?,
    visibleWhen: (j['visibleWhen'] as Map? ?? const {}).map(
      (k, v) => MapEntry(k as String, (v as List).map((e) => '$e').toList()),
    ),
  );

  /// O campo aparece com os valores atuais do formulário?
  bool isVisible(Map<String, String> values) =>
      visibleWhen.entries.every((e) => e.value.contains(values[e.key] ?? ''));
}

class FieldOption {
  final String value;
  final String label;
  final String? iconBase64;

  const FieldOption(this.value, this.label, {this.iconBase64});

  /// Aceita string, {value, label} ou {name} (o formato das listas do OBS).
  factory FieldOption.fromJson(dynamic o) {
    if (o is Map) {
      final value = '${o['value'] ?? o['id'] ?? o['name'] ?? ''}';
      final icon = o['iconBase64'];
      return FieldOption(
        value,
        '${o['label'] ?? o['name'] ?? value}',
        iconBase64: icon is String && icon.isNotEmpty ? icon : null,
      );
    }
    return FieldOption('$o', '$o');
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

  const MacroStopResult({this.steps, this.count = 0});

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
