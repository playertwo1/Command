import 'dart:io' show Platform;

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ClipboardMediaData {
  final Uint8List bytes;
  final String mimeType;

  const ClipboardMediaData({
    required this.bytes,
    required this.mimeType,
  });
}

/// Bridge to Android's `command/clipboard_media` MethodChannel for reading
/// `image/*` clip URIs and writing downloaded PNGs via `FileProvider`.
class ClipboardMediaChannel {
  ClipboardMediaChannel._();

  static final ClipboardMediaChannel instance = ClipboardMediaChannel._();
  static const MethodChannel _channel = MethodChannel('command/clipboard_media');

  @visibleForTesting
  Future<ClipboardMediaData?> Function()? readOverride;

  @visibleForTesting
  Future<bool> Function(Uint8List bytes, String mimeType)? writeOverride;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  Future<ClipboardMediaData?> readClipboardImage() async {
    final override = readOverride;
    if (override != null) {
      return override();
    }
    if (!_isAndroid) {
      return null;
    }

    try {
      final raw = await _channel.invokeMethod<dynamic>('readClipboardImage');
      if (raw is! Map) return null;
      final bytes = raw['bytes'];
      final mimeType = normalizeAllowedClipboardImageMimeType(
        raw['mimeType']?.toString(),
      );
      if (bytes is! Uint8List || bytes.isEmpty || mimeType == null) {
        return null;
      }
      if (bytes.length > kMaxClipboardImageBytes) {
        throw const ClipboardTooLargeException(
          'A imagem excede o limite máximo de 10 MiB.',
          maxBytes: kMaxClipboardImageBytes,
        );
      }
      return ClipboardMediaData(bytes: bytes, mimeType: mimeType);
    } on PlatformException catch (e) {
      if (e.code == 'CLIPBOARD_IMAGE_TOO_LARGE') {
        throw const ClipboardTooLargeException(
          'A imagem excede o limite máximo de 10 MiB.',
          maxBytes: kMaxClipboardImageBytes,
        );
      }
      if (e.code == 'UNSUPPORTED_IMAGE_MIME_TYPE') {
        throw const ClipboardUnsupportedMediaTypeException(
          'Formato de imagem não suportado.',
        );
      }
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool> writeClipboardImage(
    Uint8List bytes, {
    String mimeType = 'image/png',
  }) async {
    final normalizedMime = normalizeAllowedClipboardImageMimeType(mimeType);
    if (bytes.isEmpty ||
        bytes.length > kMaxClipboardImageBytes ||
        normalizedMime == null) {
      return false;
    }

    final override = writeOverride;
    if (override != null) {
      return override(bytes, normalizedMime);
    }
    if (!_isAndroid) {
      return false;
    }

    try {
      final result = await _channel.invokeMethod<bool>(
        'writeClipboardImage',
        {
          'bytes': bytes,
          'mimeType': normalizedMime,
        },
      );
      return result == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
