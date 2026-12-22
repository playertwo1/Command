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
