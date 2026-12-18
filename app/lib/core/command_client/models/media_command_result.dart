/// Resultado tipado de `POST /api/v1/Media/sessions/{id}/command` e `/seek`.
class MediaCommandResult {
  final String? sessionId;
  final bool? playing;
  final double? position;
  final Map<String, dynamic> raw;

  const MediaCommandResult({
    this.sessionId,
    this.playing,
    this.position,
    this.raw = const {},
  });

  factory MediaCommandResult.fromJson(Object? data) {
    if (data is! Map) return const MediaCommandResult();
    final json = Map<String, dynamic>.from(data);
    return MediaCommandResult(
      sessionId: json['sessionId']?.toString(),
      playing: json['playing'] is bool ? json['playing'] as bool : null,
      position:
          json['position'] is num ? (json['position'] as num).toDouble() : null,
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      if (sessionId != null) 'sessionId': sessionId,
      if (playing != null) 'playing': playing,
      if (position != null) 'position': position,
    };
  }
}
