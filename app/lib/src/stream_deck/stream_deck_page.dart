import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/connection_troubleshooter_sheet.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/backup/backup_file.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';
import 'package:command/src/stream_deck/layout/desktop_layout.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/button_editor_dialog.dart';
import 'package:command/src/stream_deck/widgets/button_transfer_dialog.dart';
import 'package:command/src/stream_deck/widgets/deck_app_bar.dart';
import 'package:command/src/stream_deck/widgets/deck_state_overlays.dart';
import 'package:command/src/stream_deck/widgets/mobile_deck_grid.dart';
import 'package:command/src/stream_deck/widgets/profile_backdrop.dart';
import 'package:command/src/stream_deck/widgets/profile_manager_sheet.dart';
import 'package:command/src/stream_deck/widgets/profile_settings_dialog.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:command/src/stream_deck/widgets/variable_manager_sheet.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class StreamDeckPage extends StatefulWidget {
  final VoidCallback onToggleFullscreen;
  final bool isFullscreen;
  final BiometricGuardService? guardService;
  final ValueNotifier<AndroidShortcutRequest?>? shortcutRequestNotifier;

  const StreamDeckPage({
    super.key,
    required this.onToggleFullscreen,
    required this.isFullscreen,
    this.guardService,
    this.shortcutRequestNotifier,
  });

  @override
  State<StreamDeckPage> createState() => _StreamDeckPageState();
}

class _StreamDeckPageState extends State<StreamDeckPage> {
  final StreamDeckController controller = StreamDeckController();
  late PageController _pageController;

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;
  void Function()? _deckSyncCleanup;
  final List<String> _navStack = []; // pilha de pastas (perfis) abertas
  DeckProfile? _rootProfile; // perfil-raiz antes de entrar em pastas
  int? _reportedCols; // última grade reportada ao PC (evita reenvio)
  int? _reportedRows;

  /// Modo de edição: o toque abre o editor em vez de executar. Necessário para editar
  /// botões cujo toque longo já tem uma ação própria.
  bool _editMode = false;
  bool _savingDrag = false;
  bool _importingBackup = false;

  /// Perfil em que o usuário estava antes de o app em foco trocar de perfil sozinho.
  String? _profileBeforeAuto;

  /// Página mudando por código (não pelo dedo).
  bool _jumping = false;

  /// Último aviso de troca automática já aplicado ('' = nenhum ainda).
  String? _appliedAuto = '';
  void Function()? _autoProfileCleanup;
  void Function()? _reconnectCleanup;
  void Function()? _pageSyncCleanup;

  @override
  void initState() {
    super.initState();
    controller.loadProfiles();
    // Catálogo de ações: ícones padrão e estados ao vivo (timers, Windows).
    ActionCatalog.instance.load();

    // Sync ao vivo: recarrega os perfis quando o backend avisa que o deck mudou
    // (ex.: alguém editou no configurador web do PC).
    final signalR = Injector.get<SignalRService>();
    var lastSeen = signalR.deckUpdated.value;
    _deckSyncCleanup = effect(() {
      final v = signalR.deckUpdated.value;
      if (v != lastSeen) {
        lastSeen = v;
        controller.loadProfiles();
      }
    });

    _pageController = PageController();

    // A página acompanha o perfil atual quando ele muda por fora do arrastar (último
    // perfil aberto, troca automática pelo app em foco).
    _pageSyncCleanup = effect(() {
      final current = controller.currentProfile.value;
      final list = _topLevelProfiles(controller.profiles.value);
      if (current == null || _navStack.isNotEmpty) return;
      final index = list.indexWhere((p) => p.id == current.id);
      untracked(() => _jumpToPage(index));
    });

    // Troca automática: o PC avisa qual perfil pertence ao app em foco. Também roda
    // quando os perfis chegam (o aviso pode vir antes), mas cada aviso só é aplicado
    // uma vez: recarregar o deck não puxa o usuário de volta.
    _autoProfileCleanup = effect(() {
      final auto = signalR.autoProfile.value;
      final enabled = ThemeController.instance.autoProfile.value;
      controller.profiles.value;
      if (!enabled || kIsWeb || auto.isEmpty) return;
      final id = auto['profileId'] as String?;
      if (id == _appliedAuto) return;
      untracked(() {
        if (_applyAutoProfile(id)) _appliedAuto = id;
      });
    });

    // Reconectou (PC reiniciado, Wi-Fi voltou): o deck pode ter mudado enquanto a
    // conexão estava fora, e os avisos de mudança se perderam. Recarrega.
    var wasConnected = signalR.connectionStatus.value == 'Connected';
    _reconnectCleanup = effect(() {
      final connected = signalR.connectionStatus.value == 'Connected';
      if (connected && !wasConnected) untracked(controller.loadProfiles);
      wasConnected = connected;
    });

    widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _consumePendingShortcutRequest();
    });
  }

  @override
  void didUpdateWidget(covariant StreamDeckPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shortcutRequestNotifier != widget.shortcutRequestNotifier) {
      oldWidget.shortcutRequestNotifier?.removeListener(
        _onShortcutRequestChanged,
      );
      widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
      _consumePendingShortcutRequest();
    }
  }

  void _onShortcutRequestChanged() {
    _consumePendingShortcutRequest();
  }

  void _consumePendingShortcutRequest() {
    final notifier = widget.shortcutRequestNotifier;
    final request = notifier?.value;
    if (request == null ||
        !mounted ||
        request.action != AndroidShortcutAction.deckButton) {
      return;
    }
    notifier!.value = null;
    unawaited(_handleDeckButtonShortcut(request));
  }

  Future<void> _handleDeckButtonShortcut(AndroidShortcutRequest request) async {
    final profileId = request.profileId?.trim();
    final buttonId = request.buttonId?.trim();
    if (profileId == null ||
        profileId.isEmpty ||
        buttonId == null ||
        buttonId.isEmpty) {
      return;
    }
    if (controller.profiles.value.isEmpty) {
      await controller.loadProfiles();
    }
    if (!mounted) return;
    final profile = controller.profiles.value
        .where((p) => p.id == profileId)
        .firstOrNull;
    final button = profile?.buttons.where((b) => b.id == buttonId).firstOrNull;
    if (profile == null || button == null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Botão do Deck não encontrado. Atualize o Deck para sincronizar.',
            ),
          ),
        ),
      );
      return;
    }

    controller.currentProfile.value = profile;
    final label = (button.label?.trim().isNotEmpty == true)
        ? button.label!.trim()
        : button.id;
    final authorized = await _guard.confirmAndAuthorizeCriticalAction(
      context,
      actionTitle: label,
      confirmDialog: (_) => _confirmDeckButton(label),
    );
    if (!authorized || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (controller.offline.value) {
      _offlineNotice(messenger);
      return;
    }
    final ok = await controller.executeButtonAction(button, confirmed: true);
    if (!ok && mounted) {
      _actionFailureNotice(messenger);
    }
  }

  Future<bool> _confirmDeckButton(String buttonLabel) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Confirmar botão do Deck')),
        content: Text(
          tr('Executar "{label}" no PC agora?', {'label': buttonLabel}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Confirmar')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void _jumpToPage(int index) {
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) return;
      if (_pageController.page?.round() != index) {
        // O jumpToPage dispara onPageChanged: marcado para não parecer um arrastar.
        _jumping = true;
        _pageController.jumpToPage(index);
        _jumping = false;
      }
    });
  }

  /// Aplica um aviso de troca automática. False se os perfis ainda não chegaram.
  bool _applyAutoProfile(String? profileId) {
    final list = controller.profiles.value;
    if (list.isEmpty) return false;
    if (profileId != null) {
      final target = list.where((p) => p.id == profileId).firstOrNull;
      if (target == null) return true;
      final current = controller.currentProfile.value;
      if (current?.id == target.id && _navStack.isEmpty) return true;
      // Guarda para onde voltar só na primeira troca automática da sequência.
      _profileBeforeAuto ??= current?.id;
      setState(() {
        _navStack.clear();
        _rootProfile = null;
      });
      controller.currentProfile.value = target;
      return true;
    } else if (_profileBeforeAuto != null) {
      final back = list.where((p) => p.id == _profileBeforeAuto).firstOrNull;
      _profileBeforeAuto = null;
      if (back != null) {
        setState(() {
          _navStack.clear();
          _rootProfile = null;
        });
        controller.currentProfile.value = back;
      }
    }
    return true;
  }

  @override
  void dispose() {
    widget.shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
    controller.dispose();
    _pageSyncCleanup?.call();
    _autoProfileCleanup?.call();
    _reconnectCleanup?.call();
    _deckSyncCleanup?.call();
    _pageController.dispose();
    super.dispose();
  }

  List<DeckProfile> _topLevelProfiles(List<DeckProfile> profiles) {
    final topLevel = profiles.where((p) => !p.isFolder).toList();
    return topLevel.isNotEmpty ? topLevel : profiles;
  }

  DeckProfile? _folderProfile(List<DeckProfile> profiles) {
    if (_navStack.isEmpty) return null;
    try {
      return profiles.firstWhere((p) => p.id == _navStack.last);
    } catch (_) {
      return null;
    }
  }

  /// Trata um gesto: abre pasta (open_profile), volta (back) ou executa a ação.
  Future<void> _handlePress(
    DeckButton b,
    List<DeckProfile> profiles, {
    String gesture = 'tap',
  }) async {
    // Botão de monitor ou de informação sem ação: só mostra, o toque não faz nada.
    if (gesture == 'tap' &&
        (b.dynamicType?.isNotEmpty ?? false) &&
        b.action == null &&
        !b.toggle) {
      return;
    }
    final action = b.actionFor(gesture);
    final type = action?.type;
    if (type == 'open_profile') {
      final targetId = action!.parameters['profileId'];
      DeckProfile? target;
      try {
        target = profiles.firstWhere((p) => p.id == targetId);
      } catch (_) {
        target = null;
      }
      if (target != null) {
        setState(() {
          _rootProfile ??= controller.currentProfile.value;
          _navStack.add(target!.id);
          controller.currentProfile.value = target;
        });
      }
      return;
    }
    if (type == 'back') {
      _goBack(profiles);
      return;
    }
    // Dois estados vai ao PC mesmo sem ação: o toque alterna o estado lá.
    if (action == null && !(gesture == 'tap' && b.toggle)) return;
    if (_needsPowerConfirm(action)) {
      final operation = action!.parameters['operation'] ?? '';
      final actionTitle = operation == 'restart'
          ? tr('Reiniciar o PC')
          : tr('Desligar o PC');
      final authorized = await _guard.confirmAndAuthorizeCriticalAction(
        context,
        actionTitle: actionTitle,
        confirmDialog: (_) => _confirmPower(operation),
      );
      if (!authorized || !mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      if (controller.offline.value) {
        _offlineNotice(messenger);
        return;
      }
      unawaited(
        controller
            .executeButtonAction(b, gesture: gesture, confirmed: true)
            .then((ok) {
              if (!ok && mounted) _actionFailureNotice(messenger);
            }),
      );
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (controller.offline.value) {
      _offlineNotice(messenger);
      return;
    }
    unawaited(
      controller.executeButtonAction(b, gesture: gesture).then((ok) {
        if (!ok) _actionFailureNotice(messenger);
      }),
    );
  }

  bool _needsPowerConfirm(DeckAction? action) {
    if (action == null || action.type != 'windows') return false;
    final op = action.parameters['operation'];
    return op == 'shutdown' || op == 'restart';
  }

  Future<bool> _confirmPower(String operation) async {
    final restart = operation == 'restart';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(restart ? tr('Reiniciar o PC') : tr('Desligar o PC')),
        content: Text(
          restart ? tr('Reiniciar o PC agora?') : tr('Desligar o PC agora?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Confirmar')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void _offlineNotice(ScaffoldMessengerState messenger) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            tr('O PC não respondeu. Confira se o Command está aberto nele.'),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  void _actionFailureNotice(ScaffoldMessengerState messenger) {
    final message = controller.actionFailure.value;
    if (message == null) {
      _offlineNotice(messenger);
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
      );
  }

  void _goBack(List<DeckProfile> profiles) {
    setState(() {
      if (_navStack.isNotEmpty) _navStack.removeLast();
      if (_navStack.isEmpty) {
        final topLevel = _topLevelProfiles(profiles);
        final rootId = _rootProfile?.id;
        final restored = rootId == null
            ? null
            : topLevel.where((p) => p.id == rootId).firstOrNull;
        controller.currentProfile.value =
            restored ??
            (topLevel.isNotEmpty
                ? topLevel.first
                : controller.currentProfile.value);
        _rootProfile = null;
      } else {
        try {
          controller.currentProfile.value = profiles.firstWhere(
            (p) => p.id == _navStack.last,
          );
        } catch (_) {}
      }
    });
  }

  void _openProfileFromManager(DeckProfile profile) {
    final profiles = controller.profiles.value;
    if (profile.isFolder) {
      final topLevel = _topLevelProfiles(profiles);
      final current = controller.currentProfile.value;
      final fallbackRoot = current != null && !current.isFolder
          ? current
          : (topLevel.isNotEmpty ? topLevel.first : current);
      setState(() {
        _rootProfile ??= fallbackRoot;
        _navStack
          ..clear()
          ..add(profile.id);
        controller.currentProfile.value = profile;
      });
    } else {
      setState(() {
        _navStack.clear();
        _rootProfile = null;
      });
      controller.currentProfile.value = profile;
      controller.rememberProfile(profile.id);
    }
  }

  void _handleProfileDeleted(String deletedId) {
    if (_navStack.contains(deletedId) || _rootProfile?.id == deletedId) {
      setState(() {
        _navStack.removeWhere((id) => id == deletedId);
        if (_rootProfile?.id == deletedId) _rootProfile = null;
      });
    }
  }

  Future<void> _showButtonMenu(
    DeckButton button, {
    List<DeckProfile>? profiles,
    int? gridRows,
    int? gridColumns,
  }) async {
    final source = controller.currentProfile.value;
    if (source == null) return;
    final hasDoubleTap = button.doubleTapAction != null;
    final result = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasDoubleTap)
              ListTile(
                key: const ValueKey('button_menu_double_tap_action'),
                leading: const Icon(Icons.touch_app_outlined),
                title: Text(tr('Executar ação de toque duplo')),
                onTap: () => Navigator.pop(context, 'doubleTap'),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(tr('Editar botão')),
              onTap: () => Navigator.pop(context, 'edit'),
            ),
            ListTile(
              enabled: source.revision != null && !controller.offline.value,
              leading: const Icon(Icons.copy_outlined),
              title: Text(tr('Duplicar')),
              onTap: () => Navigator.pop(context, 'duplicate'),
            ),
            ListTile(
              enabled: source.revision != null && !controller.offline.value,
              leading: const Icon(Icons.open_with),
              title: Text(tr('Mover')),
              onTap: () => Navigator.pop(context, 'move'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result == 'doubleTap') {
      await _handlePress(
        button,
        profiles ?? controller.profiles.value,
        gesture: 'doubleTap',
      );
    } else if (result == 'edit') {
      _editButton(button, gridRows: gridRows, gridColumns: gridColumns);
    } else {
      await showButtonTransfer(
        context,
        controller: controller,
        source: source,
        button: button,
        duplicate: result == 'duplicate',
      );
    }
  }

  void _editButton(DeckButton button, {int? gridRows, int? gridColumns}) {
    // O diálogo já fechou quando a resposta do PC chega: o aviso usa o messenger da
    // página, não o context do diálogo.
    final messenger = ScaffoldMessenger.of(context);
    var current = button;
    showDialog(
      context: context,
      builder: (context) => ButtonEditorDialog(
        button: button,
        profiles: controller.profiles.value,
        activeProfileId: controller.currentProfile.value?.id,
        gridRows: gridRows,
        gridColumns: gridColumns,
        onMove: button.id.isEmpty
            ? null
            : (newRow, newCol) async {
                final profile = controller.currentProfile.value;
                final latest =
                    profile?.buttons
                        .where((b) => b.id == current.id)
                        .firstOrNull ??
                    current;
                await controller.moveButton(latest, newRow, newCol);
                final updated = controller.currentProfile.value?.buttons
                    .where((b) => b.id == current.id)
                    .firstOrNull;
                current =
                    updated ?? latest.copyWith(row: newRow, column: newCol);
              },
        onSave: (b) async {
          final refused = await controller.updateButton(b);
          if (refused != null) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(refused),
                duration: const Duration(seconds: 6),
              ),
            );
          }
        },
      ),
    );
  }

  /// O celular é a fonte da verdade da grade: reporta ao PC quando ela muda
  /// (ex.: rotação). Só envia se mudou, fora do ciclo de build.
  void _maybeReportLayout(DeckGridFit g) {
    if (kIsWeb) return;
    if (_reportedCols == g.columns && _reportedRows == g.rows) return;
    _reportedCols = g.columns;
    _reportedRows = g.rows;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        Injector.get<CommandClient>().saveLayout(g.rows, g.columns);
      } catch (_) {}
    });
  }

  Future<void> _moveDraggedButton(
    DeckProfile profile,
    DeckButton button,
    int row,
    int column,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _savingDrag = true);
    try {
      await controller.transferButton(
        duplicate: false,
        source: profile,
        target: profile,
        buttonId: button.id,
        row: row,
        column: column,
      );
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(tr('Botão movido.'))));
      }
    } catch (error) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(controller.deckEditError(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _savingDrag = false);
    }
  }

  Future<void> _swapDraggedButtons(
    DeckButton dragged,
    DeckButton target,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _savingDrag = true);
    try {
      controller.actionFailure.value = null;
      await controller.moveButton(dragged, target.row, target.column);
      if (!mounted) return;
      final failure = controller.actionFailure.value;
      messenger.showSnackBar(
        SnackBar(content: Text(failure ?? tr('Botões trocados.'))),
      );
    } finally {
      if (mounted) setState(() => _savingDrag = false);
    }
  }

  Widget _buildDeckGrid(
    DeckProfile profile,
    List<DeckProfile> profiles,
    DeckGridFit grid,
    String? failedButtonId,
  ) {
    return MobileDeckGrid(
      profile: profile,
      grid: grid,
      editMode: _editMode,
      offline: controller.offline.value,
      savingDrag: _savingDrag,
      failedButtonId: failedButtonId,
      onButtonPress: (button, {gesture = 'tap'}) =>
          _handlePress(button, profiles, gesture: gesture),
      onButtonHoldStart: (button) {
        if (!controller.offline.value) {
          unawaited(controller.holdKey(button));
        }
      },
      onButtonHoldEnd: (button) {
        unawaited(controller.releaseKey(button));
      },
      onShowButtonMenu: (button, {gridRows, gridColumns}) => _showButtonMenu(
        button,
        profiles: profiles,
        gridRows: gridRows,
        gridColumns: gridColumns,
      ),
      onEditButton: _editButton,
      onMoveDraggedButton: _moveDraggedButton,
      onSwapDraggedButtons: _swapDraggedButtons,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Só o configurador web (PC) usa o layout de 3 painéis (perfis | grade | props).
    // No celular mostramos sempre a grade de blocos — deitado ou em pé.
    if (kIsWeb) {
      return SteamDeckDesktopLayout(
        controller: controller,
        onToggleFullscreen: widget.onToggleFullscreen,
        isFullscreen: widget.isFullscreen,
      );
    }

    // Monitor signals
    final isLoading = controller.isLoading.watch(context);
    final error = controller.error.watch(context);
    final profiles = controller.profiles.watch(context);
    final currentProfile = controller.currentProfile.watch(context);
    final failedButtonId = controller.failedButtonId.watch(context);

    // Sync PageController with current profile if needed (initial load)
    // Note: Bidirectional sync can be tricky.
    // For now, let PageController drive the selection when swiping.

    final topLevelProfiles = _topLevelProfiles(profiles);
    final activeProfile = profiles.isEmpty
        ? null
        : _navStack.isNotEmpty
        ? (_folderProfile(profiles) ?? currentProfile)
        : (currentProfile != null && !currentProfile.isFolder
              ? currentProfile
              : topLevelProfiles.firstOrNull);

    // Voltar do Android fecha a pasta aberta antes de sair do app.
    return PopScope(
      canPop: _navStack.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack(profiles);
      },
      child: Scaffold(
        backgroundColor: DeckTheme.of(context).background,
        floatingActionButton: FullscreenToggleFab(
          isFullscreen: widget.isFullscreen,
          onPressed: widget.onToggleFullscreen,
        ),
        appBar: widget.isFullscreen
            ? null
            : DeckAppBar(
                title: _navStack.isNotEmpty
                    ? (_folderProfile(profiles)?.name ?? tr('Pasta'))
                    : (activeProfile?.name ?? 'StreamDeck'),
                showBackButton: _navStack.isNotEmpty,
                onBack: () => _goBack(profiles),
                editMode: _editMode,
                hasActiveProfile: activeProfile != null,
                canImportBackup: canPickBackup,
                onOpenConnectionTroubleshooter: _openConnectionTroubleshooter,
                onToggleEditMode: activeProfile == null
                    ? null
                    : () => setState(() => _editMode = !_editMode),
                onManageProfiles: () => ProfileManagerSheet.show(
                  context,
                  controller: controller,
                  onSelectProfile: _openProfileFromManager,
                  onProfileDeleted: _handleProfileDeleted,
                ),
                onManageVariables: () => VariableManagerSheet.show(context),
                onOpenProfileSettings: () =>
                    _openProfileSettings(activeProfile, profiles),
                onOpenStarterTemplates: _openStarterTemplates,
                onImportProfile: _importProfile,
                onOpenSettings: () =>
                    Navigator.of(context).pushNamed('/config'),
              ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              // A grade é o que cabe na tela (dentro da SafeArea: sem câmera/barra).
              final margin = (currentProfile?.margin ?? 0)
                  .clamp(0, 32)
                  .toDouble();
              final gap = (currentProfile?.gap ?? 8).clamp(4, 24).toDouble();
              final customGrid = currentProfile?.useCustomGrid == true;
              final g = fitDeckGrid(
                width: (constraints.maxWidth - margin * 2)
                    .clamp(1, double.infinity)
                    .toDouble(),
                height: (constraints.maxHeight - margin * 2)
                    .clamp(1, double.infinity)
                    .toDouble(),
                customColumns: customGrid ? currentProfile!.columns : null,
                customRows: customGrid ? currentProfile!.rows : null,
                spacing: gap,
              );
              _maybeReportLayout(g);
              return Stack(
                children: [
                  Positioned.fill(
                    child: ProfileBackdrop(profile: currentProfile),
                  ),
                  Padding(
                    padding: EdgeInsets.all(margin),
                    child: Stack(
                      children: [
                        if (isLoading && profiles.isEmpty)
                          DeckSkeletonGrid(grid: g)
                        else if (!isLoading &&
                            profiles.isEmpty &&
                            error == null)
                          ZeroProfilesCard(
                            onChooseTemplate: _openStarterTemplates,
                            onImport: canPickBackup ? _importProfile : null,
                            onCreateProfile: _createProfile,
                            onRefresh: controller.loadProfiles,
                            importing: _importingBackup,
                          )
                        else
                          PageView.builder(
                            controller: _pageController,
                            itemCount: topLevelProfiles.length,
                            onPageChanged: (index) {
                              if (index >= 0 &&
                                  index < topLevelProfiles.length) {
                                if (_navStack.isEmpty) {
                                  controller.currentProfile.value =
                                      topLevelProfiles[index];
                                }
                                if (!_jumping) {
                                  controller.rememberProfile(
                                    topLevelProfiles[index].id,
                                  );
                                }
                                // Mudou de página na mão: a troca automática não volta mais pra cá.
                                if (!_jumping) _profileBeforeAuto = null;
                              }
                            },
                            itemBuilder: (context, pageIndex) {
                              return _buildDeckGrid(
                                topLevelProfiles[pageIndex],
                                profiles,
                                g,
                                failedButtonId,
                              );
                            },
                          ),
                        if (error == null &&
                            profiles.isNotEmpty &&
                            currentProfile != null &&
                            profiles.every(
                              (profile) => profile.buttons.isEmpty,
                            ))
                          Positioned(
                            // Keep the onboarding CTA clear of the fullscreen FAB.
                            bottom: 88,
                            left: 16,
                            right: 16,
                            child: EmptyDeckHint(
                              onEdit: () => setState(() => _editMode = true),
                              onChooseTemplate: _openStarterTemplates,
                              onImport: canPickBackup ? _importProfile : null,
                              importing: _importingBackup,
                              editing: _editMode,
                            ),
                          ),
                        if (error != null)
                          Positioned(
                            // Keep the error banner and retry actions clear of the fullscreen FAB.
                            bottom: 88,
                            left: 16,
                            right: 16,
                            child: DeckErrorBanner(
                              offline: controller.offline.value,
                              onTroubleshoot: _openConnectionTroubleshooter,
                              onRefresh: controller.loadProfiles,
                            ),
                          ),
                        if (isLoading && profiles.isNotEmpty)
                          Container(
                            color: CommandColors.of(context).scrim,
                            child: SectionStateView(
                              kind: SectionStateKind.loading,
                              title: tr('Carregando...'),
                            ),
                          ),
                        // Sobreposição da pasta aberta (perfil empilhado).
                        if (_navStack.isNotEmpty &&
                            _folderProfile(profiles) != null)
                          Positioned.fill(
                            child: Container(
                              color: DeckTheme.of(context).background,
                              child: _buildDeckGrid(
                                _folderProfile(profiles)!,
                                profiles,
                                g,
                                failedButtonId,
                              ),
                            ),
                          ),
                        if (_editMode && activeProfile != null)
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: DeckEditModeBanner(savingDrag: _savingDrag),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  void _openProfileSettings(
    DeckProfile? activeProfile,
    List<DeckProfile> profiles,
  ) {
    if (activeProfile == null) return;
    final target = activeProfile;
    final canToggleFolder =
        target.isFolder || profiles.where((p) => !p.isFolder).length > 1;
    ProfileSettingsDialog.show(context, target, (updated) async {
      await controller.updateProfileFull(updated);
      if (!mounted) return;
      if (!target.isFolder && updated.isFolder && _navStack.isEmpty) {
        final nextTop = _topLevelProfiles(controller.profiles.value);
        if (nextTop.isNotEmpty) {
          controller.currentProfile.value = nextTop.first;
        }
      }
    }, canToggleFolder: canToggleFolder);
  }

  void _openConnectionTroubleshooter() {
    unawaited(
      showConnectionTroubleshooterSheet(
        context: context,
        onReconnect: controller.loadProfiles,
        onOpenSettings: () {
          unawaited(Navigator.of(context).pushNamed('/config'));
        },
      ),
    );
  }

  Future<void> _createProfile() async {
    final result = await showNewProfileDialog(context);
    if (result == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final created = await controller.createProfile(
      name: result.name,
      isFolder: result.isFolder,
    );
    if (!mounted) return;
    if (created == null) {
      final err = controller.actionFailure.value;
      if (err != null) {
        messenger.showSnackBar(SnackBar(content: Text(err)));
      }
      return;
    }
    controller.currentProfile.value = created;
    unawaited(controller.rememberProfile(created.id));
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          created.isFolder ? tr('Pasta criada.') : tr('Perfil criado.'),
        ),
      ),
    );
  }

  Future<void> _openStarterTemplates() async {
    await StarterTemplatesDialog.show(
      context,
      onApplied: (created) async {
        await controller.loadProfiles();
        controller.switchProfile(created.id);
        await controller.rememberProfile(created.id);
      },
    );
  }

  Future<void> _importProfile() async {
    if (_importingBackup) return;
    setState(() => _importingBackup = true);
    try {
      await runBackupImportFlow(context, onImported: controller.loadProfiles);
    } finally {
      if (mounted) setState(() => _importingBackup = false);
    }
  }
}
