/// Resultado tipado de `/api/Software/mute` e `/api/Software/toggle-mute`.
class MuteResult {
  final String process;
  final bool? muted;
  final int? affected;
  final Map<String, dynamic> raw;

  const MuteResult({
    this.process = '',
    this.muted,
    this.affected,
    this.raw = const {},
  });

  factory MuteResult.fromJson(Map<String, dynamic> json) {
    return MuteResult(
      process: json['process']?.toString() ?? '',
      muted: json['muted'] is bool ? json['muted'] as bool : null,
      affected: (json['affected'] as num?)?.toInt(),
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      'process': process,
      if (muted != null) 'muted': muted,
      if (affected != null) 'affected': affected,
    };
  }
}
