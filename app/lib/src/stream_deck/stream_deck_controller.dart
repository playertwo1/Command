import 'dart:async';
import 'dart:convert';

import 'package:command/src/connection/pc_store.dart';
import 'package:command/core/core.dart'; // Contains CommandClient, DeckProfile, etc.
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/deck_shortcut_sync.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DeckEditFailure {
  final String message;
  final bool isConflict;

  const DeckEditFailure({required this.message, this.isConflict = false});
}

class StreamDeckController {
  StreamDeckController({
    CommandClient? client,
    this.failureHighlightDuration = const Duration(milliseconds: 1400),
    this.holdRenewInterval = const Duration(milliseconds: 1500),
  }) : _clientOverride = client;

  final CommandClient? _clientOverride;
  final Duration failureHighlightDuration;
  final Duration holdRenewInterval;
  CommandClient get _client => _clientOverride ?? Injector.get<CommandClient>();

  // Signals state
  final isLoading = signal(false);
  final error = signal<String?>(null);
  final profiles = signal<List<DeckProfile>>([]);
  final currentProfile = signal<DeckProfile?>(null);
  final currentPageIndex = signal<int>(0);

  DeckPage? get activePage {
    final profile = currentProfile.value;
    if (profile == null) return null;
    final pages = profile.effectivePages;
    final idx = currentPageIndex.value.clamp(0, pages.length - 1);
    return pages[idx];
  }

  void setPageIndex(int index) {
    final profile = currentProfile.value;
    if (profile == null) {
      currentPageIndex.value = 0;
      return;
    }
    final pages = profile.effectivePages;
    currentPageIndex.value = index.clamp(0, pages.length - 1);
  }

  void nextPage() {
    final profile = currentProfile.value;
    if (profile == null) return;
    final count = profile.effectivePages.length;
    if (count <= 1) return;
    currentPageIndex.value = (currentPageIndex.value + 1) % count;
  }

  void prevPage() {
    final profile = currentProfile.value;
    if (profile == null) return;
    final count = profile.effectivePages.length;
    if (count <= 1) return;
    currentPageIndex.value = (currentPageIndex.value - 1 + count) % count;
  }

  void goToPage(String target) {
    final profile = currentProfile.value;
    if (profile == null) return;
    final pages = profile.effectivePages;
    final byId = pages.indexWhere((p) => p.id == target);
    if (byId != -1) {
      currentPageIndex.value = byId;
      return;
    }
    final parsed = int.tryParse(target.trim());
    if (parsed != null) {
      // 1-based page number from Companion/user config
      currentPageIndex.value = (parsed - 1).clamp(0, pages.length - 1);
    }
  }

  Future<String?> addPage({String? name}) async {
    final profile = currentProfile.value;
    if (profile == null) return null;
    final pages = List<DeckPage>.from(profile.effectivePages);
    final nextNum = pages.length + 1;
    final newPage = DeckPage(
      id: 'page_${DateTime.now().microsecondsSinceEpoch}',
      name: (name?.trim().isNotEmpty == true)
          ? name!.trim()
          : tr('Página {n}', {'n': nextNum}),
    );
    pages.add(newPage);
    await updateProfileFull(profile.withPages(pages));
    if (editFailure.value == null) {
      currentPageIndex.value = pages.length - 1;
    }
    return editFailure.value?.message;
  }

  Future<String?> renamePage(String pageId, String newName) async {
    final profile = currentProfile.value;
    final trimmed = newName.trim();
    if (profile == null || trimmed.isEmpty) return null;
    final pages = profile.effectivePages
        .map((p) => p.id == pageId ? p.copyWith(name: trimmed) : p)
        .toList();
    await updateProfileFull(profile.withPages(pages));
    return editFailure.value?.message;
  }

  Future<String?> deletePage(String pageId) async {
    final profile = currentProfile.value;
    if (profile == null) return null;
    final pages = List<DeckPage>.from(profile.effectivePages);
    if (pages.length <= 1) {
      return tr('Mantenha pelo menos uma página no perfil.');
    }
    final removedIdx = pages.indexWhere((p) => p.id == pageId);
    if (removedIdx == -1) return null;
    pages.removeAt(removedIdx);
    await updateProfileFull(profile.withPages(pages));
    if (editFailure.value == null) {
      currentPageIndex.value = currentPageIndex.value.clamp(
        0,
        pages.length - 1,
      );
    }
    return editFailure.value?.message;
  }

  Future<String?> reorderPage(int oldIndex, int newIndex) async {
    final profile = currentProfile.value;
    if (profile == null) return null;
    final pages = List<DeckPage>.from(profile.effectivePages);
    if (oldIndex < 0 ||
        oldIndex >= pages.length ||
        newIndex < 0 ||
        newIndex >= pages.length ||
        oldIndex == newIndex) {
      return null;
    }
    final moved = pages.removeAt(oldIndex);
    pages.insert(newIndex, moved);
    await updateProfileFull(profile.withPages(pages));
    if (editFailure.value == null) {
      currentPageIndex.value = newIndex;
    }
    return editFailure.value?.message;
  }

  /// Mostrando o último deck salvo no aparelho porque o PC não respondeu.
  final offline = signal(false);
  final actionFailure = signal<String?>(null);
  final editFailure = signal<DeckEditFailure?>(null);

  void clearEditFailure() {
    actionFailure.value = null;
    editFailure.value = null;
  }

  void _setEditFailure(String message, {bool isConflict = false}) {
    actionFailure.value = message;
    editFailure.value = DeckEditFailure(
      message: message,
      isConflict: isConflict,
    );
  }

  static String _conflictHistoryResetMessage() => tr(
    'O perfil foi alterado em outro dispositivo. Os perfis foram recarregados e o histórico de desfazer foi reiniciado.',
  );

  /// Botão que acabou de falhar na execução (para destaque breve de erro no bloco).
  final failedButtonId = signal<String?>(null);
  final clipboardButton = signal<DeckButton?>(null);

  Timer? _failedButtonTimer;
  final Map<String, Timer> _holdRenewTimers = {};

  @visibleForTesting
  int get activeHoldTimerCount => _holdRenewTimers.length;

  @visibleForTesting
  int get undoStackLength => _undoStack.length;

  @visibleForTesting
  int get redoStackLength => _redoStack.length;

  static DeckButton _cloneButton(DeckButton b) => DeckButton.fromJson(
    jsonDecode(jsonEncode(b.toJson())) as Map<String, dynamic>,
  );

  void copyButton(DeckButton button) {
    clipboardButton.value = _cloneButton(button);
  }

  void clearClipboard() {
    clipboardButton.value = null;
  }

  Future<String?> pasteButtonAt(int row, int column) async {
    final source = clipboardButton.value;
    if (source == null) return null;
    final pasted = _cloneButton(source).copyWith(
      id: 'btn_${DateTime.now().microsecondsSinceEpoch}',
      row: row,
      column: column,
    );
    return updateButton(pasted);
  }

  static const int maxHistoryEntries = 50;
  final List<_DeckHistoryEntry> _undoStack = [];
  final List<_DeckHistoryEntry> _redoStack = [];
  String? _historyPcScope;

  final canUndo = signal(false);
  final canRedo = signal(false);

  void clearHistory() {
    _undoStack.clear();
    _redoStack.clear();
    _syncHistorySignals();
  }

  void _syncHistorySignals() {
    canUndo.value = _undoStack.isNotEmpty;
    canRedo.value = _redoStack.isNotEmpty;
  }

  static DeckProfile _cloneProfile(DeckProfile profile) => DeckProfile.fromJson(
    jsonDecode(jsonEncode(profile.toJson())) as Map<String, dynamic>,
  );

  static DeckProfile _withRevision(DeckProfile profile, String? revision) {
    final json =
        jsonDecode(jsonEncode(profile.toJson())) as Map<String, dynamic>;
    json['revision'] = revision;
    return DeckProfile.fromJson(json);
  }

  void _recordHistory({
    required String profileId,
    required DeckProfile? before,
    required DeckProfile? after,
  }) {
    _historyPcScope ??= _cacheKey;
    _undoStack.add(
      _DeckHistoryEntry(
        profileId: profileId,
        before: before == null ? null : _cloneProfile(before),
        after: after == null ? null : _cloneProfile(after),
      ),
    );
    if (_undoStack.length > maxHistoryEntries) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _syncHistorySignals();
  }

  Future<bool> undo() => _applyHistoryStep(isUndo: true);

  Future<bool> redo() => _applyHistoryStep(isUndo: false);

  Future<bool> _applyHistoryStep({required bool isUndo}) async {
    final source = isUndo ? _undoStack : _redoStack;
    final destination = isUndo ? _redoStack : _undoStack;
    if (source.isEmpty || isLoading.value) return false;

    final entry = source.last;
    final target = isUndo ? entry.before : entry.after;

    try {
      isLoading.value = true;
      clearEditFailure();

      if (target == null) {
        final existing = profiles.value
            .where((p) => p.id == entry.profileId)
            .firstOrNull;
        if (existing != null && !canDeleteProfile(existing)) {
          _setEditFailure(tr('Mantenha pelo menos um perfil principal.'));
          return false;
        }
        await _client.deleteProfile(entry.profileId);
        profiles.value = profiles.value
            .where((p) => p.id != entry.profileId)
            .toList();
        if (currentProfile.value?.id == entry.profileId) {
          final topLevel = profiles.value.where((p) => !p.isFolder).toList();
          if (topLevel.isNotEmpty) {
            currentProfile.value = topLevel.first;
          } else if (profiles.value.isNotEmpty) {
            currentProfile.value = profiles.value.first;
          } else {
            currentProfile.value = null;
          }
        }
      } else {
        final existing = profiles.value
            .where((p) => p.id == entry.profileId)
            .firstOrNull;
        final payload = _withRevision(target, existing?.revision);
        final saved = await _client.saveProfile(payload);
        final index = profiles.value.indexWhere((p) => p.id == saved.id);
        if (index != -1) {
          final next = List<DeckProfile>.from(profiles.value);
          next[index] = saved;
          profiles.value = next;
        } else {
          profiles.value = [...profiles.value, saved];
        }
        currentProfile.value = saved;
      }

      source.removeLast();
      destination.add(entry);
      if (destination.length > maxHistoryEntries) {
        destination.removeAt(0);
      }
      _syncHistorySignals();
      unawaited(_saveCache(profiles.value));
      return true;
    } catch (e) {
      if (e is DioException && e.response?.statusCode == 409) {
        clearHistory();
        await loadProfiles();
        _setEditFailure(_conflictHistoryResetMessage(), isConflict: true);
      } else {
        _setEditFailure(deckEditError(e));
      }
      return false;
    } finally {
      isLoading.value = false;
    }
  }

  void dispose() {
    _failedButtonTimer?.cancel();
    _failedButtonTimer = null;
    for (final timer in _holdRenewTimers.values) {
      timer.cancel();
    }
    _holdRenewTimers.clear();
  }

  void _markButtonFailed(String buttonId) {
    _failedButtonTimer?.cancel();
    failedButtonId.value = buttonId;
    if (failureHighlightDuration > Duration.zero) {
      _failedButtonTimer = Timer(failureHighlightDuration, () {
        if (failedButtonId.value == buttonId) {
          failedButtonId.value = null;
        }
      });
    }
  }

  static String? notFoundAppFeedback(Object error) {
    if (error is! DioException || error.response?.data is! Map) return null;
    final payload = error.response!.data as Map;
    return payload['errorCode'] == 'APP_NOT_FOUND'
        ? tr(
            'App não encontrado. Edite o botão para escolher outro aplicativo.',
          )
        : null;
  }

  /// Extrai `{ errorCode, error }` de uma resposta HTTP de falha do PC.
  static ({String? errorCode, String? message})? parseActionError(
    Object error,
  ) {
    if (error is! DioException || error.response == null) return null;
    final raw = error.response!.data;
    Map<dynamic, dynamic>? payload;
    if (raw is Map) {
      payload = raw;
    } else if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) payload = decoded;
      } catch (_) {}
    }
    if (payload == null) return null;
    final errorCode = payload['errorCode'] is String
        ? payload['errorCode'] as String
        : null;
    final rawMessage = payload['error'] is String
        ? (payload['error'] as String).trim()
        : null;
    if (errorCode == 'APP_NOT_FOUND') {
      return (
        errorCode: errorCode,
        message: tr(
          'App não encontrado. Edite o botão para escolher outro aplicativo.',
        ),
      );
    }
    if (rawMessage != null && rawMessage.isNotEmpty) {
      return (errorCode: errorCode, message: rawMessage);
    }
    if (errorCode != null && errorCode.isNotEmpty) {
      return (
        errorCode: errorCode,
        message: tr('Não foi possível executar a ação.'),
      );
    }
    return null;
  }

  // Cada PC pareado tem o seu deck guardado.
  static String get _cacheKey => PcStore.scoped('deck_cache');
  static String get _lastProfileKey => PcStore.scoped('deck_last_profile');

  Future<void> loadProfiles() async {
    final scope = _cacheKey;
    if (_historyPcScope != null && _historyPcScope != scope) {
      clearHistory();
    }
    _historyPcScope = scope;

    // Primeira carga: mostra na hora o último deck salvo; o do PC substitui quando chegar.
    // Com o PC desligado (sem "connection refused"), a espera pode passar de 20 s.
    if (profiles.value.isEmpty) {
      isLoading.value = true;
      error.value = null;
      final cached = await _loadCache();
      if (cached.isNotEmpty && profiles.value.isEmpty) {
        profiles.value = cached;
        isLoading.value = false;
        unawaited(_selectInitial(cached));
      }
    }
    try {
      isLoading.value = profiles.value.isEmpty;
      error.value = null;
      final result = await _client.getProfiles();
      profiles.value = result;
      offline.value = false;
      // Se o app abriu sem o PC, o catálogo de ações (e os estados ao vivo que ele
      // assina, como os timers) ainda não carregou: tenta agora. Já carregado = nada.
      unawaited(ActionCatalog.instance.load());
      unawaited(_selectInitial(result));
      unawaited(_saveCache(result));
    } catch (e) {
      error.value = e.toString();
      // Sem PC: fica o último deck que o aparelho viu (carregado acima), avisando.
      offline.value = profiles.value.isNotEmpty;
    } finally {
      isLoading.value = false;
    }
  }

  /// Abre no perfil em que o usuário estava da última vez (ou mantém o atual).
  Future<void> _selectInitial(List<DeckProfile> list) async {
    if (list.isEmpty) return;
    final topLevel = list.where((p) => !p.isFolder).toList();
    final fallback = topLevel.isNotEmpty ? topLevel.first : list.first;
    final current = currentProfile.value;
    if (current != null) {
      // Recarga: pega a versão nova do mesmo perfil.
      currentProfile.value = list.firstWhere(
        (p) => p.id == current.id,
        orElse: () => fallback,
      );
      return;
    }
    String? last;
    try {
      last = (await SharedPreferences.getInstance()).getString(_lastProfileKey);
    } catch (_) {}
    currentProfile.value = topLevel.firstWhere(
      (p) => p.id == last,
      orElse: () => fallback,
    );
  }

  /// Lembra o perfil visível para abrir nele da próxima vez.
  Future<void> rememberProfile(String id) async {
    try {
      await (await SharedPreferences.getInstance()).setString(
        _lastProfileKey,
        id,
      );
    } catch (_) {}
  }

  Future<void> _saveCache(List<DeckProfile> list) async {
    if (kIsWeb) return; // o configurador roda no próprio PC
    try {
      final json = jsonEncode(list.map((p) => p.toJson()).toList());
      await (await SharedPreferences.getInstance()).setString(_cacheKey, json);
    } catch (_) {}
    unawaited(DeckShortcutSyncStore.syncProfiles(list));
  }

  Future<List<DeckProfile>> _loadCache() async {
    if (kIsWeb) return const [];
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_cacheKey);
      if (raw == null) return const [];
      return (jsonDecode(raw) as List)
          .map((e) => DeckProfile.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Executa a ação de um gesto ('tap', 'longPress', 'doubleTap'). Devolve false se o
  /// PC não respondeu, para a tela avisar.
  Future<bool> executeButtonAction(
    DeckButton button, {
    String gesture = 'tap',
    bool confirmed = false,
  }) async {
    // Botão de dois estados vai ao PC mesmo sem ação: o toque alterna o estado lá.
    final toggles = gesture == 'tap' && button.toggle;
    if (button.actionFor(gesture) == null && !toggles) return true;

    // O PC executa a ação salva no perfil, pelo id do botão: o celular não escolhe o
    // que roda. Procura o perfil dono do botão (a página atual, ou uma pasta aberta).
    final current = currentProfile.value;
    final owner =
        current != null && current.buttons.any((b) => b.id == button.id)
        ? current
        : profiles.value
              .where((p) => p.buttons.any((b) => b.id == button.id))
              .firstOrNull;
    if (owner == null) return true;

    try {
      actionFailure.value = null;
      if (failedButtonId.value == button.id) {
        _failedButtonTimer?.cancel();
        failedButtonId.value = null;
      }
      await _client.pressButton(
        owner.id,
        button.id,
        gesture: gesture,
        confirmed: confirmed,
      );
      return true;
    } catch (e) {
      debugPrint('Error executing action: $e');
      if (e is DioException && e.response != null) {
        // O PC respondeu, mas o botão não existe mais lá: o deck daqui está velho.
        if (e.response!.statusCode == 404) {
          unawaited(loadProfiles());
          return true;
        }
        final parsed = parseActionError(e);
        actionFailure.value =
            parsed?.message ??
            notFoundAppFeedback(e) ??
            tr('Não foi possível executar a ação.');
        _markButtonFailed(button.id);
        return false;
      }
      _markButtonFailed(button.id);
      return false;
    }
  }

  /// Mensagem que o PC mandou ao recusar o pedido (403), se houver.
  static String? _forbiddenMessage(Object e) {
    if (e is! DioException || e.response?.statusCode != 403) return null;
    final data = e.response?.data;
    if (data is Map && data['error'] is String) return data['error'] as String;
    return tr('O PC recusou a alteração.');
  }

  /// Salva o botão. Devolve a mensagem de recusa do PC (ex.: tentar criar no celular um
  /// botão que abre programas) para a tela mostrar; outros erros vão para [error].
  Future<String?> updateButton(DeckButton newButton) async {
    final profile = currentProfile.value;
    if (profile == null) return null;

    try {
      isLoading.value = true;
      clearEditFailure();
      final previous = _cloneProfile(profile);

      // Update local state first (optimistic) on active page
      final pages = List<DeckPage>.from(profile.effectivePages);
      final pageIdx = currentPageIndex.value.clamp(0, pages.length - 1);
      final activePg = pages[pageIdx];
      final updatedButtons = List<DeckButton>.from(activePg.buttons);
      final index = updatedButtons.indexWhere(
        (b) => b.row == newButton.row && b.column == newButton.column,
      );

      if (index != -1) {
        if (newButton.id.isEmpty && index != -1) {
          updatedButtons.removeAt(index);
        } else {
          updatedButtons[index] = newButton;
        }
      } else if (newButton.id.isNotEmpty) {
        updatedButtons.add(newButton);
      }

      pages[pageIdx] = activePg.copyWith(buttons: updatedButtons);
      final nextProfile = profile.pages != null && profile.pages!.isNotEmpty
          ? profile.withPages(pages)
          : profile.copyWith(buttons: updatedButtons);

      final updatedProfile = await _client.saveProfile(nextProfile);

      // Update signal
      currentProfile.value = updatedProfile;

      // Also update list if needed
      final profileIndex = profiles.value.indexWhere((p) => p.id == profile.id);
      if (profileIndex != -1) {
        profiles.value[profileIndex] = updatedProfile;
        profiles.value = List.from(profiles.value); // Trigger notify
      }
      _recordHistory(
        profileId: profile.id,
        before: previous,
        after: updatedProfile,
      );
      unawaited(_saveCache(profiles.value));
    } catch (e) {
      if (e is DioException && e.response?.statusCode == 409) {
        clearHistory();
        await loadProfiles();
        final msg = _conflictHistoryResetMessage();
        _setEditFailure(msg, isConflict: true);
        return msg;
      }
      final forbidden = _forbiddenMessage(e);
      if (forbidden != null) return forbidden;
      error.value = e.toString();
    } finally {
      isLoading.value = false;
    }
    return null;
  }

  Future<void> updateProfileFull(DeckProfile updatedProfile) async {
    try {
      isLoading.value = true;
      clearEditFailure();
      final existing = profiles.value
          .where((p) => p.id == updatedProfile.id)
          .firstOrNull;
      final previous = existing == null ? null : _cloneProfile(existing);
      final saved = await _client.saveProfile(updatedProfile);
      currentProfile.value = saved;

      // Update in list (or append if newly created)
      final index = profiles.value.indexWhere((p) => p.id == updatedProfile.id);
      if (index != -1) {
        profiles.value[index] = saved;
        profiles.value = List.from(profiles.value); // Trigger notify
      } else {
        profiles.value = [...profiles.value, saved];
      }
      _recordHistory(profileId: saved.id, before: previous, after: saved);
      unawaited(_saveCache(profiles.value));
    } catch (e) {
      final isConflict = e is DioException && e.response?.statusCode == 409;
      if (isConflict) {
        clearHistory();
      }
      await loadProfiles();
      _setEditFailure(
        isConflict ? _conflictHistoryResetMessage() : deckEditError(e),
        isConflict: isConflict,
      );
    } finally {
      isLoading.value = false;
    }
  }

  /// Cria um perfil ou pasta no PC e atualiza a lista local.
  Future<DeckProfile?> createProfile({
    required String name,
    bool isFolder = false,
  }) async {
    try {
      isLoading.value = true;
      clearEditFailure();
      final profile = DeckProfile(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        name: name.trim(),
        rows: 3,
        columns: 5,
        isFolder: isFolder,
      );
      final saved = await _client.saveProfile(profile);
      final index = profiles.value.indexWhere((p) => p.id == saved.id);
      if (index != -1) {
        final next = List<DeckProfile>.from(profiles.value);
        next[index] = saved;
        profiles.value = next;
      } else {
        profiles.value = [...profiles.value, saved];
      }
      unawaited(_saveCache(profiles.value));
      return saved;
    } catch (e) {
      await loadProfiles();
      _setEditFailure(deckEditError(e));
      return null;
    } finally {
      isLoading.value = false;
    }
  }

  /// Persiste a nova ordem de perfis no PC e atualiza a lista local.
  Future<String?> reorderProfiles(List<String> profileIds) async {
    try {
      isLoading.value = true;
      actionFailure.value = null;
      final reordered = await _client.reorderProfiles(profileIds);
      profiles.value = reordered;
      final current = currentProfile.value;
      if (current != null) {
        final updated = reordered.where((p) => p.id == current.id).firstOrNull;
        if (updated != null) currentProfile.value = updated;
      }
      unawaited(_saveCache(reordered));
      return null;
    } catch (e) {
      await loadProfiles();
      final msg = deckEditError(e);
      actionFailure.value = msg;
      return msg;
    } finally {
      isLoading.value = false;
    }
  }

  String deckEditError(Object error) {
    final response = error is DioException ? error.response : null;
    final data = response?.data;
    if (data is Map && data['error'] is String) return data['error'] as String;
    return tr(
      'Não foi possível confirmar a alteração. Confira o Deck antes de tentar novamente.',
    );
  }

  Future<void> transferButton({
    required bool duplicate,
    required DeckProfile source,
    required DeckProfile target,
    required String buttonId,
    required int row,
    required int column,
  }) async {
    final beforeSource = _cloneProfile(source);
    var succeeded = false;
    try {
      await _client.transferDeckButton(
        duplicate: duplicate,
        source: source,
        target: target,
        buttonId: buttonId,
        row: row,
        column: column,
      );
      succeeded = true;
    } finally {
      await loadProfiles();
    }
    if (succeeded && source.id == target.id) {
      final afterSource = profiles.value
          .where((p) => p.id == source.id)
          .firstOrNull;
      if (afterSource != null) {
        _recordHistory(
          profileId: source.id,
          before: beforeSource,
          after: afterSource,
        );
      }
    }
  }

  void switchProfile(String profileId) {
    try {
      final profile = profiles.value.firstWhere((p) => p.id == profileId);
      currentProfile.value = profile;
      clearEditFailure();
    } catch (e) {
      debugPrint('Profile not found: $profileId');
    }
  }

  bool canDeleteProfile(DeckProfile profile) {
    if (profile.isFolder) return true;
    final topLevelCount = profiles.value.where((p) => !p.isFolder).length;
    return topLevelCount > 1;
  }

  Future<String?> deleteProfile(String id) async {
    final target = profiles.value.where((p) => p.id == id).firstOrNull;
    if (target != null && !canDeleteProfile(target)) {
      return tr('Mantenha pelo menos um perfil principal.');
    }
    try {
      isLoading.value = true;
      actionFailure.value = null;
      final previous = target == null ? null : _cloneProfile(target);
      await _client.deleteProfile(id);

      // Remove from list
      profiles.value = profiles.value.where((p) => p.id != id).toList();
      if (previous != null) {
        _recordHistory(profileId: id, before: previous, after: null);
      }
      unawaited(_saveCache(profiles.value));

      // If current profile was deleted, switch to a top-level profile when available
      if (currentProfile.value?.id == id) {
        final topLevel = profiles.value.where((p) => !p.isFolder).toList();
        if (topLevel.isNotEmpty) {
          currentProfile.value = topLevel.first;
        } else if (profiles.value.isNotEmpty) {
          currentProfile.value = profiles.value.first;
        } else {
          currentProfile.value = null;
        }
      }
      return null;
    } catch (e) {
      final msg = deckEditError(e);
      actionFailure.value = msg;
      return msg;
    } finally {
      isLoading.value = false;
    }
  }

  /// Move um botão para (newRow,newCol); troca de lugar se o destino estiver ocupado.
  Future<void> moveButton(DeckButton button, int newRow, int newCol) async {
    final profile = currentProfile.value;
    if (profile == null) return;
    if (button.row == newRow && button.column == newCol) return;

    final buttons = List<DeckButton>.from(profile.buttons);
    final srcIdx = buttons.indexWhere(
      (b) => b.row == button.row && b.column == button.column,
    );
    if (srcIdx == -1) return;
    final targetIdx = buttons.indexWhere(
      (b) => b.row == newRow && b.column == newCol,
    );

    if (targetIdx != -1 && targetIdx != srcIdx) {
      // Troca: o botão que estava no destino vai para a posição de origem.
      buttons[targetIdx] = _copyWithPos(
        buttons[targetIdx],
        button.row,
        button.column,
      );
    }
    buttons[srcIdx] = _copyWithPos(buttons[srcIdx], newRow, newCol);

    await updateProfileFull(profile.copyWith(buttons: buttons));
  }

  /// Ajusta as dimensões (linhas/colunas) do perfil atual.
  Future<void> setGridSize(int rows, int columns) async {
    final profile = currentProfile.value;
    if (profile == null) return;
    await updateProfileFull(
      profile.copyWith(rows: rows.clamp(1, 10), columns: columns.clamp(1, 10)),
    );
  }

  Future<DeckProfile?> duplicateProfile(String id) async {
    try {
      isLoading.value = true;
      actionFailure.value = null;
      final copy = await _client.duplicateProfile(id);
      profiles.value = [...profiles.value, copy];
      unawaited(_saveCache(profiles.value));
      return copy;
    } catch (e) {
      actionFailure.value = deckEditError(e);
      return null;
    } finally {
      isLoading.value = false;
    }
  }

  Future<SharedProfileCode?> encodeSharedProfile(String profileId) async {
    try {
      actionFailure.value = null;
      return await _client.encodeSharedProfile(profileId);
    } catch (e) {
      actionFailure.value = deckEditError(e);
      return null;
    }
  }

  Future<SharedProfilePreview?> previewSharedProfile(String code) async {
    try {
      actionFailure.value = null;
      return await _client.previewSharedProfile(code);
    } catch (e) {
      actionFailure.value = deckEditError(e);
      return null;
    }
  }

  Future<DeckProfile?> importSharedProfile(String code, {String? name}) async {
    try {
      isLoading.value = true;
      actionFailure.value = null;
      final imported = await _client.importSharedProfile(code, name: name);
      profiles.value = [...profiles.value, imported];
      unawaited(_saveCache(profiles.value));
      return imported;
    } catch (e) {
      actionFailure.value = deckEditError(e);
      return null;
    } finally {
      isLoading.value = false;
    }
  }

  DeckProfile? _ownerOfButton(String buttonId) {
    final current = currentProfile.value;
    if (current != null && current.buttons.any((b) => b.id == buttonId)) {
      return current;
    }
    return profiles.value
        .where((p) => p.buttons.any((b) => b.id == buttonId))
        .firstOrNull;
  }

  void _cancelHoldTimer(String key) {
    _holdRenewTimers.remove(key)?.cancel();
  }

  void _startHoldTimer(String profileId, String buttonId) {
    final key = '$profileId:$buttonId';
    _cancelHoldTimer(key);
    if (holdRenewInterval <= Duration.zero) return;
    _holdRenewTimers[key] = Timer.periodic(holdRenewInterval, (_) {
      unawaited(_renewHoldKey(profileId, buttonId));
    });
  }

  Future<void> _renewHoldKey(String profileId, String buttonId) async {
    try {
      final sr = Injector.get<SignalRService>();
      if (await sr.renewHoldKey(profileId, buttonId)) return;
    } catch (_) {}
    try {
      await _client.sendKeyEvent(profileId, buttonId, 'renew');
    } catch (e) {
      debugPrint('Error renewing holdKey: $e');
    }
  }

  Future<void> holdKey(DeckButton button) async {
    final owner = _ownerOfButton(button.id);
    if (owner == null) return;
    _startHoldTimer(owner.id, button.id);
    try {
      final sr = Injector.get<SignalRService>();
      if (await sr.holdKey(owner.id, button.id)) return;
    } catch (_) {}
    try {
      await _client.sendKeyEvent(owner.id, button.id, 'down');
    } catch (e) {
      debugPrint('Error sending holdKey: $e');
    }
  }

  Future<void> releaseKey(DeckButton button) async {
    final owner = _ownerOfButton(button.id);
    if (owner == null) {
      final suffix = ':${button.id}';
      final matchingKeys = _holdRenewTimers.keys
          .where((k) => k.endsWith(suffix))
          .toList();
      for (final key in matchingKeys) {
        _cancelHoldTimer(key);
      }
      return;
    }
    _cancelHoldTimer('${owner.id}:${button.id}');
    try {
      final sr = Injector.get<SignalRService>();
      if (await sr.releaseKey(owner.id, button.id)) return;
    } catch (_) {}
    try {
      await _client.sendKeyEvent(owner.id, button.id, 'up');
    } catch (e) {
      debugPrint('Error sending releaseKey: $e');
    }
  }

  DeckButton _copyWithPos(DeckButton b, int row, int col) =>
      b.copyWith(row: row, column: col);
}

class _DeckHistoryEntry {
  final String profileId;
  final DeckProfile? before;
  final DeckProfile? after;

  const _DeckHistoryEntry({
    required this.profileId,
    required this.before,
    required this.after,
  });
}
