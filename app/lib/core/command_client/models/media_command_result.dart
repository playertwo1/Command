/// Resultado tipado de `POST /api/v1/Media/sessions/{id}/command`.
class MediaCommandResult {
  final String? sessionId;
  final bool? playing;
  final Map<String, dynamic> raw;

  const MediaCommandResult({
    this.sessionId,
    this.playing,
    this.raw = const {},
  });

  factory MediaCommandResult.fromJson(Object? data) {
    if (data is! Map) return const MediaCommandResult();
    final json = Map<String, dynamic>.from(data);
    return MediaCommandResult(
      sessionId: json['sessionId']?.toString(),
      playing: json['playing'] is bool ? json['playing'] as bool : null,
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      if (sessionId != null) 'sessionId': sessionId,
      if (playing != null) 'playing': playing,
    };
  }
}
