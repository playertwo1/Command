import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';

/// Cache e estado reativo da biblioteca de pacotes de ícones do host.
/// Reage automaticamente a `SignalRService.iconPacksUpdated` para manter o
/// configurador web e celulares pareados sincronizados sem reiniciar o app.
class IconPackStore {
  static final IconPackStore instance = IconPackStore._();

  IconPackStore._();

  final packs = signal<List<IconPackSummary>>(const []);
  final icons = signal<List<IconPackIcon>>(const []);
  final loading = signal<bool>(false);
  final error = signal<String?>(null);

  final Map<String, Uint8List> _assetCache = <String, Uint8List>{};
  final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};
  EffectCleanup? _signalRWatcher;
  int _lastSignalRRevision = -1;
  bool _loadedOnce = false;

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
      final fetchedPacks = await api.iconPacks.listPacks();
      final searchRes = await api.iconPacks.searchIcons();
      packs.value = fetchedPacks;
      icons.value = searchRes.items;
      _loadedOnce = true;

      // Remove cached assets for icons that no longer exist.
      final validKeys = searchRes.items.map((e) => e.cacheKey).toSet();
      _assetCache.removeWhere((key, _) => !validKeys.contains(key));
    } catch (e) {
      error.value = _friendlyError(e);
    } finally {
      loading.value = false;
    }
  }

  Uint8List? cachedBytes(IconPackIcon icon) => _assetCache[icon.cacheKey];

  Future<Uint8List?> loadIconBytes(IconPackIcon icon, {CommandClient? client}) {
    final cached = _assetCache[icon.cacheKey];
    if (cached != null) return Future.value(cached);

    final existing = _inFlight[icon.cacheKey];
    if (existing != null) return existing;

    final api = _resolveClient(client);
    if (api == null) return Future.value(null);

    final future = api.iconPacks
        .getIconBytes(icon.packId, icon.iconId)
        .then((bytes) {
          if (bytes.isNotEmpty) {
            _assetCache[icon.cacheKey] = bytes;
            return bytes;
          }
          return null;
        }, onError: (_) => null)
        .whenComplete(() => _inFlight.remove(icon.cacheKey));

    _inFlight[icon.cacheKey] = future;
    return future;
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
    _assetCache[icon.cacheKey] = bytes;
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
    _assetCache.clear();
    _inFlight.clear();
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
