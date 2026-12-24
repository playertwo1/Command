class SliderTargetItem {
  final String id;
  final String label;
  final bool available;
  final double? min;
  final double? max;
  final double? step;
  final String? unit;

  const SliderTargetItem({
    required this.id,
    required this.label,
    this.available = true,
    this.min,
    this.max,
    this.step,
    this.unit,
  });

  factory SliderTargetItem.fromJson(Map<String, dynamic> json) =>
      SliderTargetItem(
        id: json['id']?.toString() ?? '',
        label: json['label']?.toString() ?? json['id']?.toString() ?? '',
        available: json['available'] is bool ? json['available'] as bool : true,
        min: (json['min'] as num?)?.toDouble(),
        max: (json['max'] as num?)?.toDouble(),
        step: (json['step'] as num?)?.toDouble(),
        unit: json['unit']?.toString(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'available': available,
    if (min != null) 'min': min,
    if (max != null) 'max': max,
    if (step != null) 'step': step,
    if (unit != null) 'unit': unit,
  };
}

class SliderTargetCategory {
  final String target;
  final String label;
  final double min;
  final double max;
  final double step;
  final String unit;
  final bool available;
  final List<SliderTargetItem> items;

  const SliderTargetCategory({
    required this.target,
    required this.label,
    this.min = 0,
    this.max = 100,
    this.step = 1,
    this.unit = '%',
    this.available = true,
    this.items = const [],
  });

  factory SliderTargetCategory.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map(
                (e) => SliderTargetItem.fromJson(Map<String, dynamic>.from(e)),
              )
              .toList()
        : const <SliderTargetItem>[];
    return SliderTargetCategory(
      target: json['target']?.toString() ?? '',
      label: json['label']?.toString() ?? json['target']?.toString() ?? '',
      min: (json['min'] as num?)?.toDouble() ?? 0,
      max: (json['max'] as num?)?.toDouble() ?? 100,
      step: (json['step'] as num?)?.toDouble() ?? 1,
      unit: json['unit']?.toString() ?? '%',
      available: json['available'] is bool ? json['available'] as bool : true,
      items: items,
    );
  }

  Map<String, dynamic> toJson() => {
    'target': target,
    'label': label,
    'min': min,
    'max': max,
    'step': step,
    'unit': unit,
    'available': available,
    'items': items.map((e) => e.toJson()).toList(),
  };
}

class SliderValue {
  final String target;
  final String entityId;
  final double value;
  final double min;
  final double max;
  final double step;
  final String unit;
  final bool muted;
  final bool available;
  final bool throttled;
  final String? displayValue;

  const SliderValue({
    required this.target,
    required this.entityId,
    required this.value,
    this.min = 0,
    this.max = 100,
    this.step = 1,
    this.unit = '%',
    this.muted = false,
    this.available = true,
    this.throttled = false,
    this.displayValue,
  });

  String get key => '$target|$entityId';

  factory SliderValue.fromJson(Map<String, dynamic> json) => SliderValue(
    target: json['target']?.toString() ?? '',
    entityId: json['entityId']?.toString() ?? '',
    value: (json['value'] as num?)?.toDouble() ?? 0,
    min: (json['min'] as num?)?.toDouble() ?? 0,
    max: (json['max'] as num?)?.toDouble() ?? 100,
    step: (json['step'] as num?)?.toDouble() ?? 1,
    unit: json['unit']?.toString() ?? '%',
    muted: json['muted'] == true,
    available: json['available'] is bool ? json['available'] as bool : true,
    throttled: json['throttled'] == true,
    displayValue: json['displayValue']?.toString(),
  );

  Map<String, dynamic> toJson() => {
    'target': target,
    'entityId': entityId,
    'value': value,
    'min': min,
    'max': max,
    'step': step,
    'unit': unit,
    'muted': muted,
    'available': available,
    'throttled': throttled,
    if (displayValue != null) 'displayValue': displayValue,
  };
}
