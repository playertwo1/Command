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

class SliderValue {
  final String targetId;
  final double value;
  final double min;
  final double max;
  final String unit;

  const SliderValue({
    required this.targetId,
    required this.value,
    this.min = 0,
    this.max = 100,
    this.unit = '%',
  });

  factory SliderValue.fromJson(Map<String, dynamic> json) {
    return SliderValue(
      targetId: (json['targetId'] as String?) ?? '',
      value: (json['value'] as num?)?.toDouble() ?? 0,
      min: (json['min'] as num?)?.toDouble() ?? 0,
      max: (json['max'] as num?)?.toDouble() ?? 100,
      unit: (json['unit'] as String?) ?? '%',
    );
  }
}
