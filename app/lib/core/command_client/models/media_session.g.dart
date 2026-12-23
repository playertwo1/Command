// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'media_session.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

MediaSession _$MediaSessionFromJson(Map<String, dynamic> json) => MediaSession(
  id: json['id'] as String?,
  title: json['title'] as String?,
  artist: json['artist'] as String?,
  albumTitle: json['albumTitle'] as String?,
  thumbnailBase64: json['thumbnailBase64'] as String?,
  hasThumbnail: json['hasThumbnail'] as bool? ?? false,
  playbackStatus: json['playbackStatus'] as String?,
  canPlayPause: json['canPlayPause'] as bool? ?? false,
  canGoNext: json['canGoNext'] as bool? ?? false,
  canGoPrevious: json['canGoPrevious'] as bool? ?? false,
  canSeek: json['canSeek'] as bool? ?? false,
  canShuffle: json['canShuffle'] as bool? ?? false,
  isShuffleActive: json['isShuffleActive'] as bool?,
  canRepeat: json['canRepeat'] as bool? ?? false,
  repeatMode: json['repeatMode'] as String?,
  position: (json['position'] as num?)?.toDouble() ?? 0.0,
  duration: (json['duration'] as num?)?.toDouble() ?? 0.0,
  positionUpdatedAtUtc: json['positionUpdatedAtUtc'] == null
      ? null
      : DateTime.parse(json['positionUpdatedAtUtc'] as String),
  ambiguous: json['ambiguous'] as bool? ?? false,
  resolvedByPlaying: json['resolvedByPlaying'] as bool? ?? false,
);

Map<String, dynamic> _$MediaSessionToJson(MediaSession instance) =>
    <String, dynamic>{
      'id': instance.id,
      'title': instance.title,
      'artist': instance.artist,
      'albumTitle': instance.albumTitle,
      'thumbnailBase64': instance.thumbnailBase64,
      'hasThumbnail': instance.hasThumbnail,
      'playbackStatus': instance.playbackStatus,
      'canPlayPause': instance.canPlayPause,
      'canGoNext': instance.canGoNext,
      'canGoPrevious': instance.canGoPrevious,
      'canSeek': instance.canSeek,
      'canShuffle': instance.canShuffle,
      'isShuffleActive': instance.isShuffleActive,
      'canRepeat': instance.canRepeat,
      'repeatMode': instance.repeatMode,
      'position': instance.position,
      'duration': instance.duration,
      'positionUpdatedAtUtc': instance.positionUpdatedAtUtc?.toIso8601String(),
      'ambiguous': instance.ambiguous,
      'resolvedByPlaying': instance.resolvedByPlaying,
    };

MediaCommandData _$MediaCommandDataFromJson(Map<String, dynamic> json) =>
    MediaCommandData(command: json['command'] as String);

Map<String, dynamic> _$MediaCommandDataToJson(MediaCommandData instance) =>
    <String, dynamic>{'command': instance.command};
