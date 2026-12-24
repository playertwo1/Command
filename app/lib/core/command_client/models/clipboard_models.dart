import 'dart:convert';

const int kMaxClipboardUtf8Bytes = 64 * 1024;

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

class ClipboardHistoryEntry {
  final String id;
  final String kind;
  final String? previewText;
  final String contentHash;
  final int byteLength;
  final int? width;
  final int? height;
  final DateTime? timestampUtc;

  const ClipboardHistoryEntry({
    required this.id,
    required this.kind,
    this.previewText,
    required this.contentHash,
    required this.byteLength,
    this.width,
    this.height,
    this.timestampUtc,
  });

  factory ClipboardHistoryEntry.fromJson(Map<String, dynamic> json) {
    return ClipboardHistoryEntry(
      id: json['id']?.toString() ?? '',
      kind: json['kind']?.toString() ?? 'text',
      previewText: json['previewText']?.toString(),
      contentHash: json['contentHash']?.toString() ?? '',
      byteLength: (json['byteLength'] as num?)?.toInt() ?? 0,
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      timestampUtc: json['timestampUtc'] != null
          ? DateTime.tryParse(json['timestampUtc'].toString())
          : null,
    );
  }
}
