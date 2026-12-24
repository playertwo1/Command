/// Models for the unified `/api/v1/slider` target catalog and value API.
class SliderTarget {
  final String targetId;
  final String category;
  final String label;
  final double min;
  final double max;
  final double step;
  final double value;
  final String unit;
  final bool available;

  const SliderTarget({
    required this.targetId,
    required this.category,
    required this.label,
    this.min = 0,
    this.max = 100,
    this.step = 1,
    this.value = 0,
    this.unit = '%',
    this.available = true,
  });

  factory SliderTarget.fromJson(Map<String, dynamic> json) {
    return SliderTarget(
      targetId: (json['targetId'] as String?) ?? '',
      category: (json['category'] as String?) ?? '',
      label: (json['label'] as String?) ?? '',
      min: (json['min'] as num?)?.toDouble() ?? 0,
      max: (json['max'] as num?)?.toDouble() ?? 100,
      step: (json['step'] as num?)?.toDouble() ?? 1,
      value: (json['value'] as num?)?.toDouble() ?? 0,
      unit: (json['unit'] as String?) ?? '%',
      available: (json['available'] as bool?) ?? true,
    );
  }
}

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
  String get targetId => entityId.isEmpty ? target : '$target:$entityId';

  factory SliderValue.fromJson(Map<String, dynamic> json) {
    var target = json['target']?.toString() ?? '';
    var entityId = json['entityId']?.toString() ?? '';
    if (target.isEmpty && entityId.isEmpty) {
      final rawTargetId = json['targetId']?.toString() ?? '';
      final sep = rawTargetId.indexOf(':');
      if (sep > 0) {
        target = rawTargetId.substring(0, sep);
        entityId = rawTargetId.substring(sep + 1);
      } else {
        target = rawTargetId;
      }
    }
    return SliderValue(
      target: target,
      entityId: entityId,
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
  }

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
