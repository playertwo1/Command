import 'dart:convert';

import 'package:command/core/command_client/models/json_parse_helpers.dart';
import 'package:command/core/core.dart';
import 'package:command/src/services/clipboard_media_channel.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ClipboardUpdatePayload {
  final String text;
  final int byteLength;
  final String contentHash;
  final DateTime timestampUtc;
  final String kind;
  final String? entryId;
  final String? mimeType;
  final int? width;
  final int? height;

  const ClipboardUpdatePayload({
    required this.text,
    required this.byteLength,
    required this.contentHash,
    required this.timestampUtc,
    this.kind = 'text',
    this.entryId,
    this.mimeType,
    this.width,
    this.height,
  });

  bool get isImage => kind.toLowerCase() == 'image';

  factory ClipboardUpdatePayload.fromJson(Map<String, dynamic> json) {
    final rawKind = (json['kind'] ?? json['Kind'] ?? 'text')
        .toString()
        .trim()
        .toLowerCase();
    final kind = rawKind.isEmpty ? 'text' : rawKind;
    final text = (json['text'] ?? json['Text'] ?? '').toString();
    final utf8Bytes = utf8.encode(text);
    final rawByteLength = parseJsonInt(
      json['byteLength'] ?? json['ByteLength'],
    );
    final rawHash = (json['contentHash'] ?? json['ContentHash'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final contentHash = rawHash.isNotEmpty
        ? rawHash
        : sha256.convert(utf8Bytes).toString().toLowerCase();
    final rawTs = json['timestampUtc'] ?? json['TimestampUtc'];
    final timestampUtc = rawTs is String
        ? (DateTime.tryParse(rawTs)?.toUtc() ?? DateTime.now().toUtc())
        : DateTime.now().toUtc();
    final rawEntryId = (json['entryId'] ?? json['EntryId'])?.toString().trim();
    final rawMime = (json['mimeType'] ?? json['MimeType'])?.toString().trim();
    final rawWidth = json['width'] ?? json['Width'];
    final rawHeight = json['height'] ?? json['Height'];

    return ClipboardUpdatePayload(
      text: text,
      byteLength: rawByteLength > 0 ? rawByteLength : utf8Bytes.length,
      contentHash: contentHash,
      timestampUtc: timestampUtc,
      kind: kind,
      entryId: (rawEntryId != null && rawEntryId.isNotEmpty)
          ? rawEntryId
          : null,
      mimeType: (rawMime != null && rawMime.isNotEmpty) ? rawMime : null,
      width: rawWidth is num ? rawWidth.toInt() : null,
      height: rawHeight is num ? rawHeight.toInt() : null,
    );
  }
}

class ClipboardImageUpdatePayload {
  final String id;
  final String kind;
  final String contentHash;
  final int byteLength;
  final int width;
  final int height;
  final DateTime timestampUtc;

  const ClipboardImageUpdatePayload({
    required this.id,
    required this.kind,
    required this.contentHash,
    required this.byteLength,
    required this.width,
    required this.height,
    required this.timestampUtc,
  });

  factory ClipboardImageUpdatePayload.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? json['Id'] ?? '').toString().trim();
    final kind = (json['kind'] ?? json['Kind'] ?? 'image').toString().trim();
    final contentHash = (json['contentHash'] ?? json['ContentHash'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final byteLength = parseJsonInt(json['byteLength'] ?? json['ByteLength']);
    final width = parseJsonInt(json['width'] ?? json['Width']);
    final height = parseJsonInt(json['height'] ?? json['Height']);
    final rawTs = json['timestampUtc'] ?? json['TimestampUtc'];
    final timestampUtc = rawTs is String
        ? (DateTime.tryParse(rawTs)?.toUtc() ?? DateTime.now().toUtc())
        : DateTime.now().toUtc();

    return ClipboardImageUpdatePayload(
      id: id,
      kind: kind.isEmpty ? 'image' : kind,
      contentHash: contentHash,
      byteLength: byteLength,
      width: width,
      height: height,
      timestampUtc: timestampUtc,
    );
  }
}

/// Manages opt-in PC-to-phone auto clipboard sync preference persistence,
/// hub synchronization (`SetClipboardAutoSync`), `ReceiveClipboardUpdate`
/// (text and two-phase REST images), and `ReceiveClipboardImageUpdate`
/// payload validation and deduplication.
class SignalRClipboardSyncBridge {
  /// Chave de persistência do toggle opt-in de sincronização automática PC -> celular.
  static const String autoClipboardSyncPrefsKey = 'clipboard_auto_sync_enabled';

  SignalRClipboardSyncBridge({
    required Signal<bool> autoClipboardSyncEnabled,
    required Signal<ClipboardUpdatePayload?> lastClipboardUpdate,
    Signal<ClipboardImageUpdatePayload?>? lastClipboardImageUpdate,
    required bool Function() isHubConnected,
    required Future<void> Function(String method, List<Object> args) invokeHub,
    bool isWeb = kIsWeb,
    Logger? logger,
  }) : _autoClipboardSyncEnabled = autoClipboardSyncEnabled,
       _lastClipboardUpdate = lastClipboardUpdate,
       _lastClipboardImageUpdate = lastClipboardImageUpdate,
       _isHubConnected = isHubConnected,
       _invokeHub = invokeHub,
       _isWeb = isWeb,
       _logger = logger ?? Logger('SignalRClipboardSyncBridge');

  final Signal<bool> _autoClipboardSyncEnabled;
  final Signal<ClipboardUpdatePayload?> _lastClipboardUpdate;
  final Signal<ClipboardImageUpdatePayload?>? _lastClipboardImageUpdate;
  final bool Function() _isHubConnected;
  final Future<void> Function(String method, List<Object> args) _invokeHub;
  final bool _isWeb;
  final Logger _logger;

  String? _lastClipboardContentHash;
  String? _lastClipboardImageContentHash;
  bool _autoClipboardPrefLoaded = false;

  /// Escritor de área de transferência (texto) injetável para testes unitários.
  Future<void> Function(String text)? clipboardWriter;

  /// Baixador de imagem (REST) injetável para testes unitários.
  Future<Uint8List?> Function(ClipboardUpdatePayload payload)?
  clipboardImageDownloader;

  /// Escritor de imagem na área de transferência (Android FileProvider) injetável para testes unitários.
  Future<bool> Function(Uint8List bytes, String mimeType)? clipboardImageWriter;

  Future<bool> loadPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(autoClipboardSyncPrefsKey) ?? false;
      _autoClipboardSyncEnabled.value = enabled;
      _autoClipboardPrefLoaded = true;
      if (!_isWeb && _isHubConnected()) {
        await syncToHub(enabled);
      }
      return enabled;
    } catch (e) {
      _logger.fine('Failed to load auto clipboard sync preference: $e');
      return _autoClipboardSyncEnabled.value;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _autoClipboardSyncEnabled.value = enabled;
    _autoClipboardPrefLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(autoClipboardSyncPrefsKey, enabled);
    } catch (e) {
      _logger.warning('Failed to persist auto clipboard sync preference: $e');
    }

    if (!_isWeb && _isHubConnected()) {
      await syncToHub(enabled);
    }
  }

  Future<void> syncToHub([bool? explicitValue]) async {
    if (_isWeb || !_isHubConnected()) return;
    if (explicitValue == null && !_autoClipboardPrefLoaded) {
      await loadPreference();
      return;
    }
    final enabled = explicitValue ?? _autoClipboardSyncEnabled.value;
    try {
      await _invokeHub('SetClipboardAutoSync', [enabled]);
    } catch (e) {
      _logger.fine('Failed to sync SetClipboardAutoSync($enabled): $e');
    }
  }

  Future<Uint8List?> _defaultDownloadImage(
    ClipboardUpdatePayload payload,
  ) async {
    CommandClient? client;
    try {
      client = Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
    if (payload.entryId != null && payload.entryId!.isNotEmpty) {
      final historyBytes = await client.getClipboardHistoryImage(
        payload.entryId!,
      );
      if (historyBytes != null && historyBytes.isNotEmpty) {
        return historyBytes;
      }
    }
    final current = await client.getClipboardImage();
    return current?.bytes;
  }

  Future<bool> _handleImageUpdate(ClipboardUpdatePayload payload) async {
    if (payload.byteLength <= 0 ||
        payload.byteLength > kMaxClipboardImageBytes) {
      return false;
    }
    final mimeType = normalizeAllowedClipboardImageMimeType(
      payload.mimeType ?? 'image/png',
    );
    if (mimeType == null) {
      return false;
    }
    if (payload.contentHash.isEmpty ||
        _lastClipboardContentHash == payload.contentHash) {
      return false;
    }

    final downloader = clipboardImageDownloader ?? _defaultDownloadImage;
    final bytes = await downloader(payload);
    if (bytes == null ||
        bytes.isEmpty ||
        bytes.length > kMaxClipboardImageBytes) {
      return false;
    }

    final computedHash = sha256.convert(bytes).toString().toLowerCase();
    if (_lastClipboardContentHash == computedHash) {
      return false;
    }

    final writer =
        clipboardImageWriter ??
        (b, mime) => ClipboardMediaChannel.instance.writeClipboardImage(
          b,
          mimeType: mime,
        );
    final written = await writer(bytes, mimeType);
    if (!written) {
      return false;
    }

    _lastClipboardContentHash = payload.contentHash;
    _lastClipboardUpdate.value = payload;
    return true;
  }

  Future<bool> handleReceiveClipboardUpdate(List<Object?>? arguments) async {
    if (_isWeb || !_autoClipboardSyncEnabled.value) {
      return false;
    }
    if (arguments == null || arguments.isEmpty) {
      return false;
    }

    try {
      final raw = arguments[0];
      if (raw is! Map) {
        return false;
      }

      final payload = ClipboardUpdatePayload.fromJson(
        Map<String, dynamic>.from(raw),
      );

      if (payload.isImage) {
        return await _handleImageUpdate(payload);
      }

      if (payload.text.isEmpty) {
        return false;
      }

      final utf8Length = utf8.encode(payload.text).length;
      if (utf8Length > kMaxClipboardUtf8Bytes) {
        return false;
      }

      if (_lastClipboardContentHash == payload.contentHash) {
        return false;
      }
      _lastClipboardContentHash = payload.contentHash;

      final writer = clipboardWriter;
      if (writer != null) {
        await writer(payload.text);
      } else {
        await Clipboard.setData(ClipboardData(text: payload.text));
      }

      _lastClipboardUpdate.value = payload;
      return true;
    } catch (e) {
      _logger.warning('Error handling ReceiveClipboardUpdate: $e');
      return false;
    }
  }

  Future<bool> handleReceiveClipboardImageUpdate(
    List<Object?>? arguments,
  ) async {
    if (_isWeb || !_autoClipboardSyncEnabled.value) {
      return false;
    }
    if (arguments == null || arguments.isEmpty) {
      return false;
    }

    try {
      final raw = arguments[0];
      if (raw is! Map) {
        return false;
      }

      final payload = ClipboardImageUpdatePayload.fromJson(
        Map<String, dynamic>.from(raw),
      );
      if (payload.contentHash.isEmpty) {
        return false;
      }
      if (_lastClipboardImageContentHash == payload.contentHash) {
        return false;
      }
      _lastClipboardImageContentHash = payload.contentHash;
      _lastClipboardImageUpdate?.value = payload;
      return true;
    } catch (e) {
      _logger.warning('Error handling ReceiveClipboardImageUpdate: $e');
      return false;
    }
  }
}
