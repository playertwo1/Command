/// Models for typed display brightness & projection control (`/api/display`).
class DisplayBrightnessMonitor {
  final String id;
  final String name;
  final String method;
  final int brightness;
  final bool supported;

  const DisplayBrightnessMonitor({
    required this.id,
    required this.name,
    required this.method,
    required this.brightness,
    this.supported = true,
  });

  factory DisplayBrightnessMonitor.fromJson(Map<String, dynamic> json) {
    return DisplayBrightnessMonitor(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      method: (json['method'] as String?) ?? 'wmi',
      brightness: ((json['brightness'] as num?)?.toInt() ?? 50).clamp(0, 100),
      supported: (json['supported'] as bool?) ?? true,
    );
  }
}

class DisplayCapabilities {
  final List<DisplayBrightnessMonitor> monitors;
  final bool projectionSupported;
  final List<String> supportedProjectionModes;

  const DisplayCapabilities({
    this.monitors = const [],
    this.projectionSupported = false,
    this.supportedProjectionModes = const [],
  });

  factory DisplayCapabilities.fromJson(Map<String, dynamic> json) {
    final rawMonitors = json['monitors'];
    final rawModes = json['supportedProjectionModes'];
    return DisplayCapabilities(
      monitors: rawMonitors is List
          ? rawMonitors
                .whereType<Map>()
                .map(
                  (e) => DisplayBrightnessMonitor.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .toList()
          : const [],
      projectionSupported: (json['projectionSupported'] as bool?) ?? false,
      supportedProjectionModes: rawModes is List
          ? rawModes.map((e) => e.toString()).toList()
          : const [],
    );
  }
}
