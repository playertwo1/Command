import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

/// Cache LRU limitado de imagens decodificadas de base64.
///
/// Reutilizar a mesma instância de [Uint8List] para o mesmo payload base64 evita
/// decodificações síncronas repetidas em `build()` e permite que `MemoryImage`
/// acerte o `ImageCache` do Flutter (que compara buffers por identidade).
class Base64ImageCache {
  static const int defaultMaxEntries = 128;
  static const int defaultMaxBytes = 16 * 1024 * 1024;

  static final Base64ImageCache instance = Base64ImageCache();

  final int maxEntries;
  final int maxBytes;

  final LinkedHashMap<String, Uint8List> _entries =
      LinkedHashMap<String, Uint8List>();
  int _totalBytes = 0;
  int _decodeCount = 0;
  int _hitCount = 0;

  Base64ImageCache({
    this.maxEntries = defaultMaxEntries,
    this.maxBytes = defaultMaxBytes,
  }) : assert(maxEntries >= 0),
       assert(maxBytes >= 0);

  int get length => _entries.length;
  int get totalBytes => _totalBytes;
  int get decodeCount => _decodeCount;
  int get hitCount => _hitCount;

  /// Decodifica [raw] usando a instância compartilhada [instance].
  static Uint8List? decode(String? raw) => instance.decodeBytes(raw);

  /// Limpa o cache compartilhado [instance].
  static void clear() => instance.clearCache();

  /// Remove o prefixo opcional `data:...;base64,`. Retorna `null` se vazio ou
  /// se o cabeçalho `data:` estiver malformado (sem vírgula).
  static String? stripDataUri(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    if (raw.startsWith('data:')) {
      final comma = raw.indexOf(',');
      if (comma < 0) return null;
      final payload = raw.substring(comma + 1);
      return payload.isEmpty ? null : payload;
    }
    return raw;
  }

  /// Decodifica [raw], retornando o [Uint8List] em cache quando disponível ou
  /// `null` em caso de entrada vazia/inválida.
  Uint8List? decodeBytes(String? raw) {
    final key = stripDataUri(raw);
    if (key == null) return null;

    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      _hitCount++;
      return cached;
    }

    final Uint8List bytes;
    try {
      _decodeCount++;
      bytes = base64Decode(key);
    } catch (_) {
      return null;
    }

    if (bytes.isEmpty) return null;

    final byteLength = bytes.lengthInBytes;
    if (maxEntries <= 0 || byteLength > maxBytes) {
      return bytes;
    }

    _entries[key] = bytes;
    _totalBytes += byteLength;

    while (_entries.length > maxEntries || _totalBytes > maxBytes) {
      final oldestKey = _entries.keys.first;
      final removed = _entries.remove(oldestKey);
      if (removed != null) {
        _totalBytes -= removed.lengthInBytes;
      }
    }

    return bytes;
  }

  void clearCache() {
    _entries.clear();
    _totalBytes = 0;
    _decodeCount = 0;
    _hitCount = 0;
  }
}
