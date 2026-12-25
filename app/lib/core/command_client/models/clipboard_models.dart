import 'dart:convert';
import 'dart:typed_data';

const int kMaxClipboardUtf8Bytes = 64 * 1024;
const int kMaxClipboardImageBytes = 10 * 1024 * 1024;
const int kMinClipboardThumbnailDimension = 64;
const int kMaxClipboardThumbnailDimension = 512;
const Set<String> kAllowedClipboardImageMimeTypes = {
  'image/png',
  'image/jpeg',
  'image/webp',
};

String? normalizeAllowedClipboardImageMimeType(String? rawMimeType) {
  if (rawMimeType == null || rawMimeType.trim().isEmpty) return null;
  var normalized = rawMimeType.split(';').first.trim().toLowerCase();
  if (normalized == 'image/jpg') {
    normalized = 'image/jpeg';
  }
  return kAllowedClipboardImageMimeTypes.contains(normalized)
      ? normalized
      : null;
}

class ClipboardPayload {
  final bool hasText;
  final String? text;
  final int byteLength;

  const ClipboardPayload({
    required this.hasText,
    this.text,
    required this.byteLength,
  });

  factory ClipboardPayload.fromJson(Map<String, dynamic> json) {
    final text = json['text'] as String?;
    final hasText =
        (json['hasText'] as bool?) ?? (text != null && text.isNotEmpty);
    final byteLength =
        (json['byteLength'] as num?)?.toInt() ??
        (text != null ? utf8.encode(text).length : 0);
    return ClipboardPayload(
      hasText: hasText && text != null && text.isNotEmpty,
      text: hasText ? text : null,
      byteLength: byteLength,
    );
  }
}

class ClipboardWriteResult {
  final bool success;
  final int byteLength;
  final bool openedUrl;

  const ClipboardWriteResult({
    required this.success,
    required this.byteLength,
    this.openedUrl = false,
  });

  factory ClipboardWriteResult.fromJson(Map<String, dynamic> json) {
    return ClipboardWriteResult(
      success: (json['success'] as bool?) ?? true,
      byteLength: (json['byteLength'] as num?)?.toInt() ?? 0,
      openedUrl: (json['openedUrl'] as bool?) ?? false,
    );
  }
}

class ClipboardImagePayload {
  final Uint8List bytes;
  final String mimeType;
  final int? width;
  final int? height;
  final String? contentHash;

  const ClipboardImagePayload({
    required this.bytes,
    required this.mimeType,
    this.width,
    this.height,
    this.contentHash,
  });

  int get byteLength => bytes.length;
}

class ClipboardImageWriteResult {
  final bool success;
  final String entryId;
  final String mimeType;
  final int width;
  final int height;
  final int byteLength;
  final String contentHash;

  const ClipboardImageWriteResult({
    required this.success,
    required this.entryId,
    required this.mimeType,
    required this.width,
    required this.height,
    required this.byteLength,
    required this.contentHash,
  });

  factory ClipboardImageWriteResult.fromJson(Map<String, dynamic> json) {
    return ClipboardImageWriteResult(
      success: (json['success'] as bool?) ?? true,
      entryId: (json['entryId'] ?? '').toString(),
      mimeType: (json['mimeType'] ?? 'image/png').toString(),
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      byteLength: (json['byteLength'] as num?)?.toInt() ?? 0,
      contentHash: (json['contentHash'] ?? '').toString(),
    );
  }
}

class ClipboardHistoryEntry {
  final String id;
  final String kind;
  final String? textPreview;
  final String? text;
  final String? mimeType;
  final int? width;
  final int? height;
  final int byteLength;
  final String contentHash;
  final DateTime timestampUtc;

  const ClipboardHistoryEntry({
    required this.id,
    required this.kind,
    this.textPreview,
    this.text,
    this.mimeType,
    this.width,
    this.height,
    required this.byteLength,
    required this.contentHash,
    required this.timestampUtc,
  });

  bool get isImage => kind.toLowerCase() == 'image';

  factory ClipboardHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawTs = json['timestampUtc'];
    final parsedTs = rawTs is String
        ? (DateTime.tryParse(rawTs)?.toUtc() ?? DateTime.now().toUtc())
        : DateTime.now().toUtc();
    return ClipboardHistoryEntry(
      id: (json['id'] ?? '').toString(),
      kind: (json['kind'] ?? 'text').toString(),
      textPreview: json['textPreview'] as String?,
      text: json['text'] as String?,
      mimeType: json['mimeType'] as String?,
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      byteLength: (json['byteLength'] as num?)?.toInt() ?? 0,
      contentHash: (json['contentHash'] ?? '').toString(),
      timestampUtc: parsedTs,
    );
  }
}

class ClipboardHistorySnapshot {
  final List<ClipboardHistoryEntry> entries;
  final int maxEntries;
  final int totalImageBytes;
  final int maxImageBytes;

  const ClipboardHistorySnapshot({
    required this.entries,
    required this.maxEntries,
    required this.totalImageBytes,
    required this.maxImageBytes,
  });

  factory ClipboardHistorySnapshot.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'] as List<dynamic>? ?? const [];
    final entries = rawEntries
        .whereType<Map>()
        .map(
          (e) => ClipboardHistoryEntry.fromJson(Map<String, dynamic>.from(e)),
        )
        .toList();
    return ClipboardHistorySnapshot(
      entries: entries,
      maxEntries: (json['maxEntries'] as num?)?.toInt() ?? 20,
      totalImageBytes: (json['totalImageBytes'] as num?)?.toInt() ?? 0,
      maxImageBytes:
          (json['maxImageBytes'] as num?)?.toInt() ?? (50 * 1024 * 1024),
    );
  }
}

class ClipboardHistoryRestoreResult {
  final bool success;
  final String id;
  final String kind;
  final int byteLength;

  const ClipboardHistoryRestoreResult({
    required this.success,
    required this.id,
    required this.kind,
    required this.byteLength,
  });

  factory ClipboardHistoryRestoreResult.fromJson(Map<String, dynamic> json) {
    return ClipboardHistoryRestoreResult(
      success: (json['success'] as bool?) ?? true,
      id: (json['id'] ?? '').toString(),
      kind: (json['kind'] ?? 'text').toString(),
      byteLength: (json['byteLength'] as num?)?.toInt() ?? 0,
    );
  }
}

abstract class ClipboardException implements Exception {
  final String message;
  const ClipboardException(this.message);

  @override
  String toString() => message;
}

class ClipboardTooLargeException extends ClipboardException {
  final int maxBytes;
  const ClipboardTooLargeException(
    super.message, {
    this.maxBytes = kMaxClipboardUtf8Bytes,
  });
}

class ClipboardInvalidUrlException extends ClipboardException {
  const ClipboardInvalidUrlException(super.message);
}

class ClipboardUnsupportedMediaTypeException extends ClipboardException {
  const ClipboardUnsupportedMediaTypeException(super.message);
}

class ClipboardUnauthorizedException extends ClipboardException {
  const ClipboardUnauthorizedException(super.message);
}

/// Retorna a URL normalizada se [text] for estritamente uma URL http ou https válida;
/// retorna null para texto comum ou esquemas não permitidos (file:, javascript:, ms-msdt:, etc.).
String? extractValidWebUrl(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  if (RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(trimmed)) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || !uri.hasAuthority) return null;

  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.host.isEmpty) return null;

  return uri.toString();
}
