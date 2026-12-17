/// Dispositivo de saída de áudio da soundboard (`GET /api/Soundboard/devices`).
class SoundDevice {
  final String id;
  final String name;

  const SoundDevice({
    required this.id,
    required this.name,
  });

  factory SoundDevice.fromJson(Map<String, dynamic> json) {
    return SoundDevice(
      id: '${json['id']}',
      name: '${json['name'] ?? ''}',
    );
  }

  Map<String, String> toStringMap() => {'id': id, 'name': name};

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// Configuração da soundboard (`GET /api/Soundboard/config`).
class SoundboardConfig {
  final String? cableDeviceId;
  final String? monitorDeviceId;
  final bool monitorEnabled;
  final int volume;
  final Map<String, dynamic> raw;

  const SoundboardConfig({
    this.cableDeviceId,
    this.monitorDeviceId,
    this.monitorEnabled = false,
    this.volume = 100,
    this.raw = const {},
  });

  factory SoundboardConfig.fromJson(Map<String, dynamic> json) {
    return SoundboardConfig(
      cableDeviceId: json['cableDeviceId']?.toString(),
      monitorDeviceId: json['monitorDeviceId']?.toString(),
      monitorEnabled: json['monitorEnabled'] == true,
      volume: (json['volume'] as num?)?.toInt() ?? 100,
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      'cableDeviceId': cableDeviceId,
      'monitorDeviceId': monitorDeviceId,
      'monitorEnabled': monitorEnabled,
      'volume': volume,
    };
  }
}
