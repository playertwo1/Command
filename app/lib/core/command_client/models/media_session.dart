import 'package:json_annotation/json_annotation.dart';

part 'media_session.g.dart';

@JsonSerializable()
class MediaSession {
  @JsonKey(name: 'id')
  final String? id;

  @JsonKey(name: 'title')
  final String? title;

  @JsonKey(name: 'artist')
  final String? artist;

  @JsonKey(name: 'albumTitle')
  final String? albumTitle;

  @JsonKey(name: 'thumbnailBase64')
  final String? thumbnailBase64;

  @JsonKey(name: 'hasThumbnail')
  final bool hasThumbnail;

  @JsonKey(name: 'playbackStatus')
  final String? playbackStatus;

  @JsonKey(name: 'canPlayPause')
  final bool canPlayPause;

  @JsonKey(name: 'canGoNext')
  final bool canGoNext;

  @JsonKey(name: 'canGoPrevious')
  final bool canGoPrevious;

  @JsonKey(name: 'canSeek')
  final bool canSeek;

  @JsonKey(name: 'canShuffle')
  final bool canShuffle;

  @JsonKey(name: 'isShuffleActive')
  final bool? isShuffleActive;

  @JsonKey(name: 'canRepeat')
  final bool canRepeat;

  @JsonKey(name: 'repeatMode')
  final String? repeatMode;

  @JsonKey(name: 'position')
  final double position;

  @JsonKey(name: 'duration')
  final double duration;

  @JsonKey(name: 'positionUpdatedAtUtc')
  final DateTime? positionUpdatedAtUtc;

  /// O backend marca true quando outra sessão tem o mesmo id (duas abas do mesmo
  /// navegador): comandos para ela são recusados em vez de adivinhar a aba.
  @JsonKey(name: 'ambiguous')
  final bool ambiguous;

  /// True quando havia várias abas com o mesmo id mas só esta está tocando: o PC manda
  /// os comandos para ela, então os controles ficam ligados.
  @JsonKey(name: 'resolvedByPlaying')
  final bool resolvedByPlaying;

  MediaSession({
    this.id,
    this.title,
    this.artist,
    this.albumTitle,
    this.thumbnailBase64,
    this.hasThumbnail = false,
    this.playbackStatus,
    this.canPlayPause = false,
    this.canGoNext = false,
    this.canGoPrevious = false,
    this.canSeek = false,
    this.canShuffle = false,
    this.isShuffleActive,
    this.canRepeat = false,
    this.repeatMode,
    this.position = 0.0,
    this.duration = 0.0,
    this.positionUpdatedAtUtc,
    this.ambiguous = false,
    this.resolvedByPlaying = false,
  });

  factory MediaSession.fromJson(Map<String, dynamic> json) =>
      _$MediaSessionFromJson(json);

  Map<String, dynamic> toJson() => _$MediaSessionToJson(this);

  /// Copia trocando so o que foi passado. Usado para aplicar o estado que o
  /// backend devolve junto do comando, sem esperar o proximo fetch.
  MediaSession copyWith({
    String? id,
    String? title,
    String? artist,
    String? albumTitle,
    String? thumbnailBase64,
    bool? hasThumbnail,
    String? playbackStatus,
    bool? canPlayPause,
    bool? canGoNext,
    bool? canGoPrevious,
    bool? canSeek,
    bool? canShuffle,
    bool? isShuffleActive,
    bool? canRepeat,
    String? repeatMode,
    double? position,
    double? duration,
    DateTime? positionUpdatedAtUtc,
    bool? ambiguous,
    bool? resolvedByPlaying,
  }) =>
      MediaSession(
        id: id ?? this.id,
        title: title ?? this.title,
        artist: artist ?? this.artist,
        albumTitle: albumTitle ?? this.albumTitle,
        thumbnailBase64: thumbnailBase64 ?? this.thumbnailBase64,
        hasThumbnail: hasThumbnail ?? this.hasThumbnail,
        playbackStatus: playbackStatus ?? this.playbackStatus,
        canPlayPause: canPlayPause ?? this.canPlayPause,
        canGoNext: canGoNext ?? this.canGoNext,
        canGoPrevious: canGoPrevious ?? this.canGoPrevious,
        canSeek: canSeek ?? this.canSeek,
        canShuffle: canShuffle ?? this.canShuffle,
        isShuffleActive: isShuffleActive ?? this.isShuffleActive,
        canRepeat: canRepeat ?? this.canRepeat,
        repeatMode: repeatMode ?? this.repeatMode,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        positionUpdatedAtUtc: positionUpdatedAtUtc ?? this.positionUpdatedAtUtc,
        ambiguous: ambiguous ?? this.ambiguous,
        resolvedByPlaying: resolvedByPlaying ?? this.resolvedByPlaying,
      );

  bool get isPlaying => playbackStatus?.toLowerCase() == 'playing';
  bool get isPaused => playbackStatus?.toLowerCase() == 'paused';
}

@JsonSerializable()
class MediaCommandData {
  @JsonKey(name: 'command')
  final String command;

  MediaCommandData({required this.command});

  factory MediaCommandData.fromJson(Map<String, dynamic> json) =>
      _$MediaCommandDataFromJson(json);

  Map<String, dynamic> toJson() => _$MediaCommandDataToJson(this);
}
