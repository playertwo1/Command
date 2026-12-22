import 'dart:async';

import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/connection_troubleshooter_sheet.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/layout/desktop_layout.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/dynamic_deck_button.dart';
import 'package:command/src/stream_deck/widgets/button_editor_dialog.dart';
import 'package:command/src/stream_deck/widgets/button_transfer_dialog.dart';
import 'package:command/src/stream_deck/widgets/profile_manager_sheet.dart';
import 'package:command/src/stream_deck/widgets/profile_settings_dialog.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:command/src/stream_deck/backup/backup_file.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/buttons/button_look.dart';
import 'package:command/src/stream_deck/buttons/colors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:collection/collection.dart';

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
      oldWidget.shortcutRequestNotifier
          ?.removeListener(_onShortcutRequestChanged);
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
    final button =
        profile?.buttons.where((b) => b.id == buttonId).firstOrNull;
    if (profile == null || button == null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('Botão do Deck não encontrado. Atualize o Deck para sincronizar.'),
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
      final actionTitle =
          operation == 'restart' ? tr('Reiniciar o PC') : tr('Desligar o PC');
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
        controller.executeButtonAction(b, gesture: gesture, confirmed: true).then((ok) {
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
        content: Text(restart
            ? tr('Reiniciar o PC agora?')
            : tr('Desligar o PC agora?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Confirmar'))),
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
    if (message == null) { _offlineNotice(messenger); return; }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 5)));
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
            restored ?? (topLevel.isNotEmpty ? topLevel.first : controller.currentProfile.value);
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
        context, controller: controller, source: source,
        button: button, duplicate: result == 'duplicate',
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
                final latest = profile?.buttons
                        .where((b) => b.id == current.id)
                        .firstOrNull ??
                    current;
                await controller.moveButton(latest, newRow, newCol);
                final updated = controller.currentProfile.value?.buttons
                    .where((b) => b.id == current.id)
                    .firstOrNull;
                current = updated ?? latest.copyWith(row: newRow, column: newCol);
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

  /// Calcula quantos botões (cols×rows) cabem INTEIROS no espaço disponível
  /// (já dentro da SafeArea) e o tamanho de cada botão pra preencher sem rolagem.
  _GridFit _computeGrid(double w, double h, {int? customColumns, int? customRows, double spacing = 8}) {
    final fit = fitDeckGrid(
      width: w,
      height: h,
      customColumns: customColumns,
      customRows: customRows,
      spacing: spacing,
    );
    return _GridFit(cols: fit.columns, rows: fit.rows, cell: fit.cell, spacing: fit.spacing);
  }

  /// O celular é a fonte da verdade da grade: reporta ao PC quando ela muda
  /// (ex.: rotação). Só envia se mudou, fora do ciclo de build.
  void _maybeReportLayout(_GridFit g) {
    if (kIsWeb) return;
    if (_reportedCols == g.cols && _reportedRows == g.rows) return;
    _reportedCols = g.cols;
    _reportedRows = g.rows;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        Injector.get<CommandClient>().saveLayout(g.rows, g.cols);
      } catch (_) {}
    });
  }

  Future<void> _moveDraggedButton(
    DeckProfile profile, DeckButton button, int row, int column,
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

  /// Ajusta a grade ao espaço disponível sem alterar as posições persistidas.
  Widget _buildButtonGrid(
    DeckProfile profile,
    List<DeckProfile> profiles,
    _GridFit g,
  ) {
    final reflow = profile.buttons.any(
      (button) => button.row < 0 ||
          button.column < 0 ||
          button.row >= g.rows ||
          button.column >= g.cols,
    );
    final displayButtons = reflow
        ? reflowButtons(profile.buttons, g.cols)
        : profile.buttons;
    final originalById = {for (final button in profile.buttons) button.id: button};
    var rows = g.rows;
    var columns = g.cols;
    if (profile.buttons.isNotEmpty && !_editMode) {
      rows = 0;
      columns = 0;
      for (final button in displayButtons) {
        final bottom = button.row + button.rowSpan.clamp(1, 4).toInt();
        final right = button.column + button.columnSpan.clamp(1, 4).toInt();
        if (bottom > rows) rows = bottom;
        if (right > columns) columns = right;
      }
    } else if (displayButtons.isNotEmpty) {
      for (final button in displayButtons) {
        final bottom = button.row + button.rowSpan.clamp(1, 4).toInt();
        if (bottom > rows) rows = bottom;
      }
    }
    rows = rows.clamp(1, 200).toInt();
    columns = columns.clamp(1, g.cols).toInt();
    final layout = GridLayout.of(displayButtons, rows, columns);
    final cellStep = g.cell + g.spacing;
    double spanExtent(int span) => span * g.cell + (span - 1) * g.spacing;
    final showEmptySlots = _editMode || profile.buttons.isEmpty;
    final canDrag = _editMode && !reflow && !controller.offline.value &&
        profile.revision != null && !_savingDrag;
    Widget emptyCell(int row, int column) {
      final child = _buildCell(row, column, null, profiles, rows, columns);
      if (!canDrag) return child;
      return DragTarget<({DeckProfile source, DeckButton button})>(
        onWillAcceptWithDetails: (details) {
          final (:source, :button) = details.data;
          return source.id == profile.id && source.revision == profile.revision &&
              row + button.rowSpan <= g.rows && column + button.columnSpan <= columns &&
              !profile.buttons.any((other) =>
                  other.id != button.id &&
                  other.row < row + button.rowSpan && other.row + other.rowSpan > row &&
                  other.column < column + button.columnSpan && other.column + other.columnSpan > column);
        },
        onAcceptWithDetails: (details) =>
            _moveDraggedButton(details.data.source, details.data.button, row, column),
        builder: (context, candidates, _) => DecoratedBox(
          decoration: BoxDecoration(
            color: candidates.isEmpty ? null : Theme.of(context).colorScheme.primaryContainer,
          ),
          child: child,
        ),
      );
    }

    Widget placedCell(GridPlacement placement) {
      final button = originalById[placement.button.id] ?? placement.button;
      final child = _buildCell(
        placement.row,
        placement.column,
        button,
        profiles,
        rows,
        columns,
      );
      if (!canDrag) return child;
      final draggableStack = Stack(
        fit: StackFit.expand,
        children: [
          child,
          Align(
            alignment: AlignmentDirectional.bottomEnd,
            child: LongPressDraggable<({DeckProfile source, DeckButton button})>(
              data: (source: profile, button: button),
              maxSimultaneousDrags: 1,
              hitTestBehavior: HitTestBehavior.opaque,
              dragAnchorStrategy: pointerDragAnchorStrategy,
              feedback: Material(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(button.label ?? tr('Mover botão')),
                ),
              ),
              child: Tooltip(
                message: tr('Arrastar botão'),
                triggerMode: TooltipTriggerMode.manual,
                child: const SizedBox(
                  width: 48,
                  height: 48,
                  child: Align(
                    alignment: AlignmentDirectional.bottomEnd,
                    child: Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.drag_indicator, size: 18),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
      return DragTarget<({DeckProfile source, DeckButton button})>(
        onWillAcceptWithDetails: (details) {
          final (:source, button: dragged) = details.data;
          if (source.id != profile.id || source.revision != profile.revision) {
            return false;
          }
          return canSwapButtons(
            buttons: profile.buttons,
            dragged: dragged,
            target: button,
            maxRows: g.rows,
            maxColumns: columns,
          );
        },
        onAcceptWithDetails: (details) =>
            _swapDraggedButtons(details.data.button, button),
        builder: (context, candidates, rejected) {
          final isAccepted = candidates.isNotEmpty;
          final isRejected = rejected.any(
            (data) => data != null && data.button.id != button.id,
          );
          final scheme = Theme.of(context).colorScheme;
          if (!isAccepted && !isRejected) return draggableStack;
          return Stack(
            fit: StackFit.expand,
            children: [
              draggableStack,
              IgnorePointer(
                child: DecoratedBox(
                  key: ValueKey(
                    isAccepted
                        ? 'swap_accept_${button.id}'
                        : 'swap_reject_${button.id}',
                  ),
                  decoration: BoxDecoration(
                    color: (isAccepted
                            ? scheme.primaryContainer
                            : scheme.errorContainer)
                        .withValues(alpha: 0.35),
                    border: Border.all(
                      color: isAccepted ? scheme.primary : scheme.error,
                      width: 3,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          );
        },
      );
    }

    final grid = SizedBox(
      width: spanExtent(columns),
      height: spanExtent(rows),
      child: Stack(
        children: [
          for (var row = 0; row < rows; row++)
            for (var col = 0; col < columns; col++)
              if (layout.isFree(row, col) && showEmptySlots && !reflow)
                Positioned(
                  left: col * cellStep,
                  top: row * cellStep,
                  width: g.cell,
                  height: g.cell,
                  child: emptyCell(row, col),
                ),
          for (final placement in layout.placements)
            Positioned(
              left: placement.column * cellStep,
              top: placement.row * cellStep,
              width: spanExtent(placement.columnSpan),
              height: spanExtent(placement.rowSpan),
              child: placedCell(placement),
            ),
        ],
      ),
    );

    final centered = Center(child: grid);
    if (rows <= g.rows) return centered;
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(vertical: g.spacing),
      child: centered,
    );
  }

  Widget _buildCell(
    int row,
    int col,
    DeckButton? existing,
    List<DeckProfile> profiles,
    int gridRows,
    int gridColumns,
  ) {
    if (existing == null) {
      final novo = DeckButton(
        id: '',
        label: tr('Novo botão'),
        row: row,
        column: col,
        action: DeckAction(type: 'none'),
      );
      return DeckEmptyTile(
        onTap: () => _editButton(novo, gridRows: gridRows, gridColumns: gridColumns),
        onLongPress: () => _editButton(novo, gridRows: gridRows, gridColumns: gridColumns),
      );
    }
    // Toque longo com ação própria executa a ação; com toque duplo configurado
    // (sem ação própria de toque longo), abre o menu de ações para permitir
    // acionar o toque duplo com um toque; caso contrário (ou no modo de edição),
    // abre o editor como sempre.
    final hasLongPress = existing.longPressAction != null;
    final hasDoubleTap = existing.doubleTapAction != null;
    final isVolumeSlider = existing.dynamicType == 'mixer_slider';
    final failed = controller.failedButtonId.value == existing.id;
    // Só botões com toque duplo registram onDoubleTap (preserva os ~300 ms
    // de latência do gesto simples nos demais botões).
    return DynamicDeckButton(
      button: existing,
      failed: failed,
      onTap: _editMode
          ? () => _showButtonMenu(
                existing,
                profiles: profiles,
                gridRows: gridRows,
                gridColumns: gridColumns,
              )
          : isVolumeSlider
              ? () {}
              : () => _handlePress(existing, profiles),
      onLongPress: !_editMode && hasLongPress
          ? () => _handlePress(existing, profiles, gesture: 'longPress')
          : !_editMode && hasDoubleTap
              ? () => _showButtonMenu(
                    existing,
                    profiles: profiles,
                    gridRows: gridRows,
                    gridColumns: gridColumns,
                  )
              : () => _editButton(existing, gridRows: gridRows, gridColumns: gridColumns),
      onLongPressHint: !_editMode && hasLongPress
          ? tr('Executar ação de toque longo')
          : !_editMode && hasDoubleTap
              ? tr('Opções do botão')
              : null,
      onDoubleTap: !_editMode && hasDoubleTap
          ? () => _handlePress(existing, profiles, gesture: 'doubleTap')
          : null,
      onDoubleTapHint: !_editMode && hasDoubleTap
          ? tr('Executar ação de toque duplo')
          : null,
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
    controller.failedButtonId.watch(context);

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
            : AppBar(
                leading: _navStack.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.arrow_back),
                        tooltip: tr('Voltar'),
                        onPressed: () => _goBack(profiles),
                      )
                    : null,
                title: Text(
                  _navStack.isNotEmpty
                      ? (_folderProfile(profiles)?.name ?? tr('Pasta'))
                      : (activeProfile?.name ?? 'StreamDeck'),
                ),
                actions: [
                  Builder(
                    builder: (context) {
                      final status = Injector.get<SignalRService>()
                          .connectionStatus
                          .watch(context);
                      final info = _connectionIndicatorInfo(context, status);
                      return AccessibleIconButton(
                        key: const ValueKey('deck_connection_status_button'),
                        onPressed: _openConnectionTroubleshooter,
                        tooltip: info.label,
                        icon: Icon(info.icon, color: info.color),
                      );
                    },
                  ),
                  const PcMenuButton(),
                  IconButton(
                    icon: Icon(_editMode ? Icons.check : Icons.edit),
                    tooltip: _editMode ? tr('Concluir edição') : tr('Editar botões'),
                    onPressed: activeProfile == null
                        ? null
                        : () => setState(() => _editMode = !_editMode),
                  ),
                  IconButton(
                    icon: const Icon(Icons.layers_outlined),
                    tooltip: tr('Gerenciar perfis'),
                    onPressed: () => ProfileManagerSheet.show(
                      context,
                      controller: controller,
                      onSelectProfile: _openProfileFromManager,
                      onProfileDeleted: _handleProfileDeleted,
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.tune),
                    tooltip: tr('Perfil'),
                    onSelected: (choice) {
                      switch (choice) {
                        case 'settings':
                          if (activeProfile != null) {
                            final target = activeProfile;
                            final canToggleFolder = target.isFolder ||
                                profiles.where((p) => !p.isFolder).length > 1;
                            ProfileSettingsDialog.show(
                              context,
                              target,
                              (updated) async {
                                await controller.updateProfileFull(updated);
                                if (!mounted) return;
                                if (!target.isFolder &&
                                    updated.isFolder &&
                                    _navStack.isEmpty) {
                                  final nextTop = _topLevelProfiles(
                                    controller.profiles.value,
                                  );
                                  if (nextTop.isNotEmpty) {
                                    controller.currentProfile.value =
                                        nextTop.first;
                                  }
                                }
                              },
                              canToggleFolder: canToggleFolder,
                            );
                          }
                          break;
                        case 'templates':
                          _openStarterTemplates();
                          break;
                        case 'import':
                          _importProfile();
                          break;
                      }
                    },
                    itemBuilder: (ctx) => [
                      if (activeProfile != null)
                        PopupMenuItem(
                          value: 'settings',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.tune),
                            title: Text(tr('Configurar perfil')),
                          ),
                        ),
                      PopupMenuItem(
                        value: 'templates',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.auto_awesome),
                          title: Text(tr('Modelos prontos')),
                        ),
                      ),
                      if (canPickBackup)
                        PopupMenuItem(
                          value: 'import',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.upload_file),
                            title: Text(tr('Importar perfil')),
                          ),
                        ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.settings),
                    tooltip: tr('Configurações'),
                    onPressed: () => Navigator.of(context).pushNamed('/config'),
                  ),
                ],
              ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              // A grade é o que cabe na tela (dentro da SafeArea: sem câmera/barra).
              final margin = (currentProfile?.margin ?? 0).clamp(0, 32).toDouble();
              final gap = (currentProfile?.gap ?? 8).clamp(4, 24).toDouble();
              final customGrid = currentProfile?.useCustomGrid == true;
              final g = _computeGrid(
                (constraints.maxWidth - margin * 2).clamp(1, double.infinity).toDouble(),
                (constraints.maxHeight - margin * 2).clamp(1, double.infinity).toDouble(),
                customColumns: customGrid ? currentProfile!.columns : null,
                customRows: customGrid ? currentProfile!.rows : null,
                spacing: gap,
              );
              _maybeReportLayout(g);
              return Stack(
                children: [
                  Positioned.fill(child: _profileBackdrop(currentProfile)),
                  Padding(
                    padding: EdgeInsets.all(margin),
                    child: Stack(
                children: [
                  if (isLoading && profiles.isEmpty)
                    _DeckSkeletonGrid(grid: g)
                  else if (!isLoading && profiles.isEmpty && error == null)
                    _ZeroProfilesCard(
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
                        if (index >= 0 && index < topLevelProfiles.length) {
                          if (_navStack.isEmpty) {
                            controller.currentProfile.value =
                                topLevelProfiles[index];
                          }
                          if (!_jumping) {
                            controller.rememberProfile(topLevelProfiles[index].id);
                          }
                          // Mudou de página na mão: a troca automática não volta mais pra cá.
                          if (!_jumping) _profileBeforeAuto = null;
                        }
                      },
                      itemBuilder: (context, pageIndex) {
                        return _buildButtonGrid(
                          topLevelProfiles[pageIndex],
                          profiles,
                          g,
                        );
                      },
                    ),
                  if (error == null &&
                      profiles.isNotEmpty &&
                      currentProfile != null &&
                      profiles.every((profile) => profile.buttons.isEmpty))
                    Positioned(
                      // Keep the onboarding CTA clear of the fullscreen FAB.
                      bottom: 88,
                      left: 16,
                      right: 16,
                      child: _EmptyDeckHint(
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
                      child: _DeckErrorBanner(
                        offline: controller.offline.value,
                        onTroubleshoot: _openConnectionTroubleshooter,
                        onRefresh: controller.loadProfiles,
                      ),
                    ),
                  if (isLoading && profiles.isNotEmpty)
                    Container(
                      color: CommandColors.of(context).scrim,
                      child: const Center(child: CircularProgressIndicator()),
                    ),
                  // Sobreposição da pasta aberta (perfil empilhado).
                  if (_navStack.isNotEmpty && _folderProfile(profiles) != null)
                    Positioned.fill(
                      child: Container(
                        color: DeckTheme.of(context).background,
                        child: _buildButtonGrid(
                          _folderProfile(profiles)!,
                          profiles,
                          g,
                        ),
                      ),
                    ),
                  if (_editMode && activeProfile != null)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Material(
                          color: Theme.of(context).colorScheme.primary,
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            child: Text(
                              _savingDrag ? tr('Salvando…') : tr('Modo de edição: toque num botão para editar'),
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context).colorScheme.onPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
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

  ({IconData icon, Color color, String label}) _connectionIndicatorInfo(
    BuildContext context,
    String status,
  ) {
    final statusTheme = StatusTheme.of(context);
    if (status == 'Connected') {
      return (
        icon: Icons.wifi,
        color: statusTheme.success,
        label: tr('Conectado ao PC'),
      );
    }
    if (status == 'Connecting...') {
      return (
        icon: Icons.sync,
        color: statusTheme.warning,
        label: tr('Conectando…'),
      );
    }
    if (status.startsWith('Reconnecting')) {
      return (
        icon: Icons.sync,
        color: statusTheme.warning,
        label: tr('Reconectando…'),
      );
    }
    if (status == 'URL Empty') {
      return (
        icon: Icons.wifi_off,
        color: statusTheme.mutedText,
        label: tr('PC não configurado'),
      );
    }
    if (status == 'Build Error') {
      return (
        icon: Icons.wifi_off,
        color: statusTheme.error,
        label: tr('Falha ao iniciar conexão'),
      );
    }
    if (status.startsWith('Conn Error')) {
      return (
        icon: Icons.wifi_off,
        color: statusTheme.error,
        label: tr('Erro de conexão'),
      );
    }
    if (status == 'Suspended') {
      return (
        icon: Icons.wifi_off,
        color: statusTheme.mutedText,
        label: tr('Conexão suspensa'),
      );
    }
    return (
      icon: Icons.wifi_off,
      color: statusTheme.error,
      label: tr('Sem conexão com o PC'),
    );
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
      await runBackupImportFlow(
        context,
        onImported: controller.loadProfiles,
      );
    } finally {
      if (mounted) setState(() => _importingBackup = false);
    }
  }

  Widget _backdropImage(String image) {
    final bytes = Base64ImageCache.decode(image);
    if (bytes == null) return const SizedBox.shrink();
    if (buttonImageKind(bytes) == ButtonImageKind.svg) {
      return SvgPicture.memory(bytes, fit: BoxFit.cover);
    }
    return AccessibleImage.memory(
      bytes,
      decorative: true,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
  }

  Widget _profileBackdrop(DeckProfile? profile) {
    if (profile == null) return const SizedBox.expand();
    final start = parseHexColor(profile.backgroundColor);
    final end = parseHexColor(profile.backgroundColorEnd);
    final decoration = start == null
        ? null
        : (end != null && end.toARGB32() != start.toARGB32()
            ? BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [start, end]))
            : BoxDecoration(color: start));
    final image = profile.backgroundImageBase64;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (decoration != null) DecoratedBox(decoration: decoration),
        if (image != null && image.isNotEmpty)
          _backdropImage(image),
      ],
    );
  }
}

/// Resultado do cálculo de encaixe da grade na tela.
class _GridFit {
  final int cols;
  final int rows;
  final double cell;
  final double spacing;
  const _GridFit({
    required this.cols,
    required this.rows,
    required this.cell,
    required this.spacing,
  });
}

class _DeckSkeletonGrid extends StatefulWidget {
  final _GridFit grid;

  const _DeckSkeletonGrid({required this.grid});

  @override
  State<_DeckSkeletonGrid> createState() => _DeckSkeletonGridState();
}

class _DeckSkeletonGridState extends State<_DeckSkeletonGrid>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _pulse = CurvedAnimation(parent: _controller, curve: Curves.easeInOut);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      unawaited(_controller.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.grid;
    final deck = DeckTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final cellStep = g.cell + g.spacing;
    final totalWidth = g.cols * g.cell + (g.cols - 1) * g.spacing;
    final totalHeight = g.rows * g.cell + (g.rows - 1) * g.spacing;
    final radius = deck.tileStyle == DeckTileStyle.outline ? 10.0 : 8.0;

    return Semantics(
      label: tr('Carregando deck…'),
      liveRegion: true,
      child: ExcludeSemantics(
        child: Center(
          child: AnimatedBuilder(
            animation: _pulse,
            builder: (context, _) {
              final fillColor = Color.lerp(
                deck.emptyTileColor,
                scheme.surfaceContainerHighest,
                0.25 + (_pulse.value * 0.45),
              );
              final borderColor = deck.outline.withValues(
                alpha: 0.1 + (_pulse.value * 0.12),
              );
              return SizedBox(
                key: const ValueKey('deck_skeleton_grid'),
                width: totalWidth,
                height: totalHeight,
                child: Stack(
                  children: [
                    for (var row = 0; row < g.rows; row++)
                      for (var col = 0; col < g.cols; col++)
                        Positioned(
                          left: col * cellStep,
                          top: row * cellStep,
                          width: g.cell,
                          height: g.cell,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: fillColor,
                              borderRadius: BorderRadius.circular(radius),
                              border: Border.all(color: borderColor),
                            ),
                          ),
                        ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ZeroProfilesCard extends StatelessWidget {
  final VoidCallback onChooseTemplate;
  final VoidCallback? onImport;
  final VoidCallback onCreateProfile;
  final VoidCallback onRefresh;
  final bool importing;

  const _ZeroProfilesCard({
    required this.onChooseTemplate,
    required this.onImport,
    required this.onCreateProfile,
    required this.onRefresh,
    required this.importing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            key: const ValueKey('deck_zero_profiles_card'),
            color: colors.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.grid_off,
                    size: 44,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr('Nenhum perfil encontrado'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr('Escolha um modelo pronto, importe um backup ou crie seu primeiro perfil para começar.'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: onChooseTemplate,
                        icon: const Icon(Icons.auto_awesome, size: 18),
                        label: Text(tr('Escolher modelo')),
                      ),
                      if (onImport != null)
                        OutlinedButton.icon(
                          onPressed: importing ? null : onImport,
                          icon: importing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.upload_file, size: 18),
                          label: Text(tr('Importar perfil')),
                        ),
                      OutlinedButton.icon(
                        onPressed: onCreateProfile,
                        icon: const Icon(Icons.add, size: 18),
                        label: Text(tr('Criar perfil')),
                      ),
                      TextButton.icon(
                        onPressed: onRefresh,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(tr('Atualizar')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeckErrorBanner extends StatelessWidget {
  final bool offline;
  final VoidCallback onTroubleshoot;
  final VoidCallback onRefresh;

  const _DeckErrorBanner({
    required this.offline,
    required this.onTroubleshoot,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          key: const ValueKey('deck_error_banner'),
          color: colors.errorContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: colors.error.withValues(alpha: 0.35),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.wifi_off,
                        color: colors.error,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        offline
                            ? tr('PC desconectado. Mostrando o último deck salvo neste aparelho.')
                            : tr('O PC não respondeu e este aparelho ainda não tem um deck dele salvo. '
                                'Confira se o Command está aberto nele e na mesma rede.'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onErrorContainer,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    TextButton(
                      onPressed: onTroubleshoot,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.onErrorContainer,
                      ),
                      child: Text(tr('Diagnosticar')),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: onRefresh,
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            colors.onErrorContainer.withValues(alpha: 0.16),
                        foregroundColor: colors.onErrorContainer,
                      ),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(tr('Atualizar')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyDeckHint extends StatelessWidget {
  final VoidCallback onEdit;
  final VoidCallback onChooseTemplate;
  final VoidCallback? onImport;
  final bool importing;
  final bool editing;

  const _EmptyDeckHint({
    required this.onEdit,
    required this.onChooseTemplate,
    this.onImport,
    this.importing = false,
    required this.editing,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          color: colors.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Seu deck está vazio'),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  tr('Comece rápido com um modelo pronto, importe um perfil (.command, .droiddeck ou .streamDeckProfile) ou toque em + para criar um botão.'),
                  style: TextStyle(color: colors.onSurfaceVariant, height: 1.35),
                ),
                if (!editing) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      FilledButton.icon(
                        onPressed: onChooseTemplate,
                        icon: const Icon(Icons.auto_awesome, size: 18),
                        label: Text(tr('Escolher modelo')),
                      ),
                      if (onImport != null)
                        OutlinedButton.icon(
                          onPressed: importing ? null : onImport,
                          icon: importing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.upload_file, size: 18),
                          label: Text(tr('Importar perfil')),
                        ),
                      TextButton.icon(
                        onPressed: onEdit,
                        icon: const Icon(Icons.edit, size: 18),
                        label: Text(tr('Criar botão')),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
