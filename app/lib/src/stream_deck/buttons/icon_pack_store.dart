import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';

class _PendingIconLoad {
  _PendingIconLoad({required this.icon, required this.api});

  final IconPackIcon icon;
  final CommandClient api;
  final Completer<Uint8List?> completer = Completer<Uint8List?>();
  final List<bool Function()> waiters = <bool Function()>[];

  bool get hasActiveWaiter =>
      waiters.isEmpty || waiters.any((check) => check());
}

/// Cache e estado reativo da biblioteca de pacotes de ícones do host.
/// Reage automaticamente a `SignalRService.iconPacksUpdated` para manter o
/// configurador web e celulares pareados sincronizados sem reiniciar o app.
class IconPackStore {
  static final IconPackStore instance = IconPackStore._();

  static const int defaultMaxConcurrentLoads = 6;
  static const int defaultMaxCacheEntries = 200;
  static const int defaultMaxCacheBytes = 16 * 1024 * 1024;

  IconPackStore._();

  final packs = signal<List<IconPackSummary>>(const []);
  final icons = signal<List<IconPackIcon>>(const []);
  final loading = signal<bool>(false);
  final error = signal<String?>(null);

  int maxConcurrentLoads = defaultMaxConcurrentLoads;
  int maxCacheEntries = defaultMaxCacheEntries;
  int maxCacheBytes = defaultMaxCacheBytes;

  final LinkedHashMap<String, Uint8List> _assetCache =
      LinkedHashMap<String, Uint8List>();
  int _assetCacheBytes = 0;

  final Map<String, _PendingIconLoad> _inFlight = <String, _PendingIconLoad>{};
  final Queue<_PendingIconLoad> _queue = Queue<_PendingIconLoad>();
  int _activeLoads = 0;

  EffectCleanup? _signalRWatcher;
  int _lastSignalRRevision = -1;
  bool _loadedOnce = false;

  int get cachedEntryCount => _assetCache.length;
  int get cachedByteCount => _assetCacheBytes;

  CommandClient? _resolveClient([CommandClient? override]) {
    if (override != null) return override;
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  SignalRService? _resolveSignalR([SignalRService? override]) {
    if (override != null) return override;
    try {
      return Injector.get<SignalRService>();
    } catch (_) {
      return null;
    }
  }

  /// Garante escuta em tempo real do `DeckHub` e carrega os pacotes na primeira abertura.
  Future<void> ensureLoaded({
    CommandClient? client,
    SignalRService? signalR,
    bool force = false,
  }) async {
    _attachSignalR(client: client, signalR: signalR);
    if (_loadedOnce && !force) return;
    await refresh(client: client);
  }

  void _attachSignalR({CommandClient? client, SignalRService? signalR}) {
    if (_signalRWatcher != null) return;
    final hub = _resolveSignalR(signalR);
    if (hub == null) return;
    _lastSignalRRevision = hub.iconPacksUpdated.value;
    _signalRWatcher = effect(() {
      final rev = hub.iconPacksUpdated.value;
      if (rev != _lastSignalRRevision) {
        _lastSignalRRevision = rev;
        unawaited(refresh(client: client));
      }
    });
  }

  Future<void> refresh({CommandClient? client}) async {
    final api = _resolveClient(client);
    if (api == null) return;

    loading.value = true;
    error.value = null;
    try {
      final (fetchedPacks, searchRes) = await (
        api.iconPacks.listPacks(),
        api.iconPacks.searchIcons(),
      ).wait;
      packs.value = fetchedPacks;
      icons.value = searchRes.items;
      _loadedOnce = true;

      // Remove cached assets for icons that no longer exist.
      final validKeys = searchRes.items.map((e) => e.cacheKey).toSet();
      _assetCache.removeWhere((key, _) => !validKeys.contains(key));
      _recomputeCacheBytes();
    } catch (e) {
      error.value = _friendlyError(e);
    } finally {
      loading.value = false;
    }
  }

  void _recomputeCacheBytes() {
    var total = 0;
    for (final bytes in _assetCache.values) {
      total += bytes.length;
    }
    _assetCacheBytes = total;
  }

  void _putCache(String key, Uint8List bytes) {
    final previous = _assetCache.remove(key);
    if (previous != null) {
      _assetCacheBytes -= previous.length;
    }
    _assetCache[key] = bytes;
    _assetCacheBytes += bytes.length;

    while (_assetCache.length > 1 &&
        (_assetCache.length > maxCacheEntries ||
            _assetCacheBytes > maxCacheBytes)) {
      final oldestKey = _assetCache.keys.first;
      final removed = _assetCache.remove(oldestKey);
      if (removed != null) {
        _assetCacheBytes -= removed.length;
      }
    }
  }

  Uint8List? cachedBytes(IconPackIcon icon) {
    final bytes = _assetCache.remove(icon.cacheKey);
    if (bytes != null) {
      _assetCache[icon.cacheKey] = bytes;
    }
    return bytes;
  }

  Future<Uint8List?> loadIconBytes(
    IconPackIcon icon, {
    CommandClient? client,
    bool Function()? isStillNeeded,
  }) {
    final cached = cachedBytes(icon);
    if (cached != null) return Future.value(cached);

    final existing = _inFlight[icon.cacheKey];
    if (existing != null) {
      if (isStillNeeded != null) {
        existing.waiters.add(isStillNeeded);
      }
      return existing.completer.future;
    }

    final api = _resolveClient(client);
    if (api == null) return Future.value(null);

    final task = _PendingIconLoad(icon: icon, api: api);
    if (isStillNeeded != null) {
      task.waiters.add(isStillNeeded);
    }
    _inFlight[icon.cacheKey] = task;
    _queue.addLast(task);
    _pumpQueue();
    return task.completer.future;
  }

  void _pumpQueue() {
    while (_activeLoads < maxConcurrentLoads && _queue.isNotEmpty) {
      final task = _queue.removeFirst();
      final key = task.icon.cacheKey;
      if (!task.hasActiveWaiter) {
        if (identical(_inFlight[key], task)) {
          _inFlight.remove(key);
        }
        if (!task.completer.isCompleted) {
          task.completer.complete(null);
        }
        continue;
      }

      _activeLoads++;
      unawaited(
        task.api.iconPacks
            .getIconBytes(task.icon.packId, task.icon.iconId)
            .then<Uint8List?>((bytes) {
              if (bytes.isNotEmpty) {
                _putCache(key, bytes);
                return bytes;
              }
              return null;
            }, onError: (_) => null)
            .then((result) {
              if (!task.completer.isCompleted) {
                task.completer.complete(result);
              }
            })
            .whenComplete(() {
              _activeLoads--;
              if (identical(_inFlight[key], task)) {
                _inFlight.remove(key);
              }
              _pumpQueue();
            }),
      );
    }
  }

  Future<String?> loadIconBase64(
    IconPackIcon icon, {
    CommandClient? client,
  }) async {
    final bytes = await loadIconBytes(icon, client: client);
    if (bytes == null || bytes.isEmpty) return null;
    return base64Encode(bytes);
  }

  Future<IconPackDetail> importPack(
    Uint8List bytes, {
    required String fileName,
    String? name,
    CommandClient? client,
  }) async {
    final api = _resolveClient(client);
    if (api == null) {
      throw StateError('CommandClient unavailable');
    }
    final detail = await api.iconPacks.importPack(
      bytes,
      fileName: fileName,
      name: name,
    );
    await refresh(client: api);
    return detail;
  }

  Future<IconPackIcon> uploadPersonalIcon(
    Uint8List bytes, {
    required String fileName,
    String? name,
    List<String>? tags,
    CommandClient? client,
  }) async {
    final api = _resolveClient(client);
    if (api == null) {
      throw StateError('CommandClient unavailable');
    }
    final icon = await api.iconPacks.uploadPersonalIcon(
      bytes,
      fileName: fileName,
      name: name,
      tags: tags,
    );
    _putCache(icon.cacheKey, bytes);
    await refresh(client: api);
    return icon;
  }

  Future<void> deletePack(String packId, {CommandClient? client}) async {
    final api = _resolveClient(client);
    if (api == null) {
      throw StateError('CommandClient unavailable');
    }
    await api.iconPacks.deletePack(packId);
    await refresh(client: api);
  }

  /// Limpa o cache e listeners em testes.
  void resetForTesting() {
    _signalRWatcher?.call();
    _signalRWatcher = null;
    _lastSignalRRevision = -1;
    _loadedOnce = false;
    maxConcurrentLoads = defaultMaxConcurrentLoads;
    maxCacheEntries = defaultMaxCacheEntries;
    maxCacheBytes = defaultMaxCacheBytes;
    _assetCache.clear();
    _assetCacheBytes = 0;
    for (final task in _queue) {
      if (!task.completer.isCompleted) {
        task.completer.complete(null);
      }
    }
    _queue.clear();
    _inFlight.clear();
    _activeLoads = 0;
    packs.value = const [];
    icons.value = const [];
    loading.value = false;
    error.value = null;
  }

  static String friendlyError(Object error) => _friendlyError(error);

  static String _friendlyError(Object e) {
    if (e is DioException) {
      final status = e.response?.statusCode;
      final data = e.response?.data;
      if (data is Map && data['error'] is String) {
        final msg = (data['error'] as String).trim();
        if (msg.isNotEmpty) return msg;
      }
      if (status == 403) {
        return tr(
          'Dispositivos de visualização não podem gerenciar pacotes de ícones.',
        );
      }
      if (status == 413) {
        return tr('O arquivo excede o tamanho máximo permitido.');
      }
    }
    return tr('Não foi possível acessar a biblioteca de ícones do PC.');
  }
}
