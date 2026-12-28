import '../widgets/button_transfer_dialog.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:command/src/stream_deck/widgets/dynamic_deck_button.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/config/appearance_settings_page.dart';
import 'package:command/src/config/integrations_page.dart';
import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/widgets/profile_settings_dialog.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:command/src/stream_deck/widgets/connection_chip.dart';
import 'package:command/src/stream_deck/widgets/pairing_qr_dialog.dart';
import 'package:command/src/stream_deck/widgets/share_profile_dialog.dart';
import 'package:command/src/stream_deck/widgets/share_push_dialog.dart';
import 'package:command/src/stream_deck/backup/backup_buttons.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:command/src/stream_deck/triggers/triggers_page.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class SteamDeckDesktopLayout extends StatefulWidget {
  final StreamDeckController controller;
  final VoidCallback onToggleFullscreen;
  final bool isFullscreen;

  const SteamDeckDesktopLayout({
    super.key,
    required this.controller,
    required this.onToggleFullscreen,
    required this.isFullscreen,
  });

  @override
  State<SteamDeckDesktopLayout> createState() => _SteamDeckDesktopLayoutState();
}

class _SteamDeckDesktopLayoutState extends State<SteamDeckDesktopLayout> {
  DeckButton? _selectedButton;
  var _panelKey = GlobalKey<ButtonPropertyPanelState>();
  final _editorFocusNode = FocusNode(debugLabel: 'DeckDesktopEditor');

  @override
  void dispose() {
    _editorFocusNode.dispose();
    super.dispose();
  }

  bool _shouldIgnoreShortcut() {
    if (!mounted) return true;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return true;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext != null) {
      if (focusContext.widget is EditableText ||
          focusContext.findAncestorWidgetOfExactType<EditableText>() != null) {
        return true;
      }
    }
    return false;
  }

  void _reconcileSelection({
    int? preferredRow,
    int? preferredCol,
    String? preferredId,
  }) {
    if (!mounted) return;
    final profile = widget.controller.currentProfile.value;
    if (profile == null) {
      setState(() {
        _selectedButton = null;
        _panelKey = GlobalKey<ButtonPropertyPanelState>();
      });
      return;
    }

    DeckButton? next;
    final lookupId = preferredId ?? _selectedButton?.id;
    if (lookupId != null && lookupId.isNotEmpty) {
      next = profile.buttons.where((b) => b.id == lookupId).firstOrNull;
    }
    final targetRow = preferredRow ?? _selectedButton?.row;
    final targetCol = preferredCol ?? _selectedButton?.column;
    if (next == null && targetRow != null && targetCol != null) {
      next = profile.buttons
          .where((b) => b.row == targetRow && b.column == targetCol)
          .firstOrNull;
    }

    setState(() {
      _selectedButton = next;
      _panelKey = GlobalKey<ButtonPropertyPanelState>();
    });
  }

  Future<void> _handleUndo() async {
    if (!widget.controller.canUndo.value) return;
    await _guardDirty(() async {
      await widget.controller.undo();
      if (mounted) {
        _reconcileSelection();
      }
    });
  }

  Future<void> _handleRedo() async {
    if (!widget.controller.canRedo.value) return;
    await _guardDirty(() async {
      await widget.controller.redo();
      if (mounted) {
        _reconcileSelection();
      }
    });
  }

  void _handleCopy() {
    final selected = _selectedButton;
    if (selected == null || selected.id.isEmpty) return;
    widget.controller.copyButton(selected);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('Botão copiado.'))));
  }

  Future<void> _handleCut() async {
    final selected = _selectedButton;
    if (selected == null || selected.id.isEmpty) return;
    await _guardDirty(() async {
      widget.controller.copyButton(selected);
      final err = await widget.controller.updateButton(
        DeckButton(
          id: '',
          row: selected.row,
          column: selected.column,
          label: '',
          backgroundColor: '',
        ),
      );
      if (!mounted) return;
      if (err != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(err)));
        return;
      }
      _reconcileSelection();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Botão recortado.')),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: tr('Desfazer'), onPressed: _handleUndo),
        ),
      );
    });
  }

  Future<void> _handlePaste() async {
    final clip = widget.controller.clipboardButton.value;
    final selected = _selectedButton;
    final profile = widget.controller.currentProfile.value;
    if (clip == null || selected == null || profile == null) return;
    await _guardDirty(() async {
      final err = await widget.controller.pasteButtonAt(
        selected.row,
        selected.column,
      );
      if (!mounted) return;
      if (err != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(err)));
        return;
      }
      final pasted = widget.controller.currentProfile.value?.buttons
          .where((b) => b.row == selected.row && b.column == selected.column)
          .firstOrNull;
      _reconcileSelection(
        preferredId: pasted?.id,
        preferredRow: selected.row,
        preferredCol: selected.column,
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('Botão colado.'))));
    });
  }

  Future<void> _handleDelete() async {
    final selected = _selectedButton;
    if (selected == null || selected.id.isEmpty) return;
    await _guardDirty(() async {
      await _clearWithUndo(selected);
      if (mounted) {
        _reconcileSelection();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final profiles = widget.controller.profiles.watch(context);
    final currentProfile = widget.controller.currentProfile.watch(context);
    final currentPageIndex = widget.controller.currentPageIndex.watch(context);
    final isLoading = widget.controller.isLoading.watch(context);
    final canUndo = widget.controller.canUndo.watch(context);
    final canRedo = widget.controller.canRedo.watch(context);
    final editFailure = widget.controller.editFailure.watch(context);
    final lay = Injector.get<SignalRService>().deckLayout.watch(context);
    final gridCols = ((lay['columns'] as num?)?.toInt() ?? 5).clamp(1, 10);
    final gridRows = ((lay['rows'] as num?)?.toInt() ?? 3).clamp(1, 10);

    if (isLoading && profiles.isEmpty) {
      return SectionStateView(
        kind: SectionStateKind.loading,
        title: tr('Carregando...'),
      );
    }

    final compactDesktop = MediaQuery.sizeOf(context).width < 1200;
    final leftSidebarWidth = compactDesktop ? 210.0 : 250.0;
    final rightSidebarWidth = compactDesktop ? 290.0 : 350.0;

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.keyZ, control: true):
            _UndoDeckIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _UndoDeckIntent(),
        SingleActivator(LogicalKeyboardKey.keyY, control: true):
            _RedoDeckIntent(),
        SingleActivator(LogicalKeyboardKey.keyY, meta: true): _RedoDeckIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true):
            _RedoDeckIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
            _RedoDeckIntent(),
        SingleActivator(LogicalKeyboardKey.keyC, control: true):
            _CopyButtonIntent(),
        SingleActivator(LogicalKeyboardKey.keyC, meta: true):
            _CopyButtonIntent(),
        SingleActivator(LogicalKeyboardKey.keyX, control: true):
            _CutButtonIntent(),
        SingleActivator(LogicalKeyboardKey.keyX, meta: true):
            _CutButtonIntent(),
        SingleActivator(LogicalKeyboardKey.keyV, control: true):
            _PasteButtonIntent(),
        SingleActivator(LogicalKeyboardKey.keyV, meta: true):
            _PasteButtonIntent(),
        SingleActivator(LogicalKeyboardKey.delete): _DeleteButtonIntent(),
        SingleActivator(LogicalKeyboardKey.backspace): _DeleteButtonIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _UndoDeckIntent: _GuardedDeckAction<_UndoDeckIntent>(
            shouldIgnore: _shouldIgnoreShortcut,
            onInvoke: _handleUndo,
          ),
          _RedoDeckIntent: _GuardedDeckAction<_RedoDeckIntent>(
            shouldIgnore: _shouldIgnoreShortcut,
            onInvoke: _handleRedo,
          ),
          _CopyButtonIntent: _GuardedDeckAction<_CopyButtonIntent>(
            shouldIgnore: _shouldIgnoreShortcut,
            onInvoke: _handleCopy,
          ),
          _CutButtonIntent: _GuardedDeckAction<_CutButtonIntent>(
            shouldIgnore: _shouldIgnoreShortcut,
            onInvoke: _handleCut,
          ),
          _PasteButtonIntent: _GuardedDeckAction<_PasteButtonIntent>(
            shouldIgnore: _shouldIgnoreShortcut,
            onInvoke: _handlePaste,
          ),
          _DeleteButtonIntent: _GuardedDeckAction<_DeleteButtonIntent>(
            shouldIgnore: _shouldIgnoreShortcut,
            onInvoke: _handleDelete,
          ),
        },
        child: Focus(
          focusNode: _editorFocusNode,
          autofocus: true,
          child: Scaffold(
            body: Row(
              children: [
                // Left Sidebar: Profiles
                SizedBox(
                  width: leftSidebarWidth,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: Border(
                        right: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    child: Material(
                      color: Theme.of(context).colorScheme.surfaceContainer,
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(16.0),
                            child: Text(
                              tr('PERFIS'),
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                    fontWeight: FontWeight.bold,
                                  ),
                            ),
                          ),
                          Expanded(
                            child: ListView.builder(
                              itemCount: profiles.length,
                              itemBuilder: (context, index) {
                                final profile = profiles[index];
                                final isSelected =
                                    profile.id == currentProfile?.id;
                                final canDelete = widget.controller
                                    .canDeleteProfile(profile);
                                final scheme = Theme.of(context).colorScheme;
                                return ListTile(
                                  selected: isSelected,
                                  selectedColor: CommandColors.onTintedPrimary(
                                    scheme,
                                    surfaceColor: scheme.surfaceContainer,
                                    tintAlpha: 0.2,
                                  ),
                                  selectedTileColor: scheme.primary.withValues(
                                    alpha: 0.2,
                                  ),
                                  leading: profile.isFolder
                                      ? const Icon(
                                          Icons.folder_outlined,
                                          size: 18,
                                        )
                                      : null,
                                  title: Text(profile.name),
                                  trailing: PopupMenuButton<String>(
                                    tooltip: tr('Opções do perfil'),
                                    icon: Icon(
                                      Icons.more_vert,
                                      size: 20,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                    onSelected: (action) async {
                                      if (action == 'duplicate') {
                                        final copy = await widget.controller
                                            .duplicateProfile(profile.id);
                                        if (!context.mounted) return;
                                        final msg = copy != null
                                            ? tr('Perfil duplicado.')
                                            : (widget
                                                      .controller
                                                      .actionFailure
                                                      .value ??
                                                  tr(
                                                    'Não foi possível duplicar o perfil.',
                                                  ));
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(content: Text(msg)),
                                        );
                                      } else if (action == 'share') {
                                        await ShareProfileDialog.show(
                                          context,
                                          controller: widget.controller,
                                          profile: profile,
                                        );
                                      } else if (action == 'delete' &&
                                          canDelete) {
                                        _deleteProfile(profile);
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 'duplicate',
                                        child: Text(tr('Duplicar perfil')),
                                      ),
                                      PopupMenuItem(
                                        value: 'share',
                                        child: Text(tr('Compartilhar perfil')),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        enabled: canDelete,
                                        child: Text(tr('Excluir perfil')),
                                      ),
                                    ],
                                  ),
                                  onTap: () => _guardDirty(() {
                                    widget.controller.switchProfile(profile.id);
                                    setState(() {
                                      _selectedButton = null;
                                    });
                                  }),
                                );
                              },
                            ),
                          ),
                          Divider(
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                          Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: ElevatedButton.icon(
                              onPressed: _createNewProfile,
                              icon: const Icon(Icons.add),
                              label: Text(tr('Novo perfil')),
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(double.infinity, 40),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final imported =
                                    await ImportSharedProfileDialog.show(
                                      context,
                                      controller: widget.controller,
                                    );
                                if (!context.mounted || imported == null) {
                                  return;
                                }
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(tr('Perfil importado.')),
                                  ),
                                );
                              },
                              icon: const Icon(
                                Icons.file_download_outlined,
                                size: 18,
                              ),
                              label: Text(tr('Importar por código')),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(double.infinity, 38),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            child: OutlinedButton.icon(
                              onPressed: _openStarterTemplates,
                              icon: const Icon(Icons.auto_awesome, size: 18),
                              label: Text(tr('Modelos prontos')),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(double.infinity, 38),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            child: TextButton.icon(
                              onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const IntegrationsPage(),
                                ),
                              ),
                              icon: const Icon(
                                Icons.extension_outlined,
                                size: 18,
                              ),
                              label: Text(tr('Integrações')),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(double.infinity, 36),
                                foregroundColor: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Divider(
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                          BackupButtons(
                            dense: true,
                            onImported: widget.controller.loadProfiles,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Center: Docked Top Bar + Grid
                Expanded(
                  child: Container(
                    color: DeckTheme.of(context).background,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildTopBar(
                          context,
                          currentProfile,
                          profiles: profiles,
                          canUndo: canUndo,
                          canRedo: canRedo,
                        ),
                        if (currentProfile != null)
                          _buildPageTabStrip(
                            context,
                            currentProfile,
                            currentPageIndex,
                          ),
                        if (editFailure case final failure?)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                            child: StatusBanner(
                              key: const Key('desktop_editor_failure_banner'),
                              tone: failure.isConflict
                                  ? StatusBannerTone.warning
                                  : StatusBannerTone.error,
                              icon: failure.isConflict
                                  ? Icons.warning_amber_rounded
                                  : Icons.error_outline,
                              liveRegion: true,
                              announcement: failure.message,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (failure.isConflict)
                                    TextButton.icon(
                                      key: const Key(
                                        'desktop_editor_conflict_reload',
                                      ),
                                      onPressed: () async {
                                        await widget.controller.loadProfiles();
                                        widget.controller.clearEditFailure();
                                        if (mounted) {
                                          _reconcileSelection();
                                        }
                                      },
                                      icon: const Icon(Icons.refresh, size: 16),
                                      label: Text(tr('Recarregar')),
                                    ),
                                  AccessibleIconButton(
                                    key: const Key(
                                      'desktop_editor_failure_dismiss',
                                    ),
                                    icon: const Icon(Icons.close, size: 18),
                                    tooltip: tr('Dispensar aviso'),
                                    onPressed:
                                        widget.controller.clearEditFailure,
                                  ),
                                ],
                              ),
                              child: Text(
                                failure.message,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          ),
                        Expanded(
                          child: Center(
                            child: currentProfile == null
                                ? Text(tr('Nenhum perfil selecionado'))
                                : _buildDeckGrid(
                                    currentProfile.copyWith(
                                      buttons: currentProfile
                                          .effectivePages[currentPageIndex
                                              .clamp(
                                                0,
                                                currentProfile
                                                        .effectivePages
                                                        .length -
                                                    1,
                                              )]
                                          .buttons,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Right Sidebar: Properties
                SizedBox(
                  width: rightSidebarWidth,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    child: Material(
                      color: Theme.of(context).colorScheme.surfaceContainer,
                      child: _selectedButton == null
                          ? _buildEditorGuide()
                          : Column(
                              children: [
                                if (currentProfile != null &&
                                    currentProfile.revision != null &&
                                    currentProfile.buttons.any(
                                      (b) => b.id == _selectedButton!.id,
                                    ))
                                  OverflowBar(
                                    children: [
                                      for (final duplicate in [true, false])
                                        TextButton.icon(
                                          icon: Icon(
                                            duplicate
                                                ? Icons.copy_outlined
                                                : Icons.open_with,
                                          ),
                                          label: Text(
                                            duplicate
                                                ? tr('Duplicar')
                                                : tr('Mover'),
                                          ),
                                          onPressed: () =>
                                              _guardDirty(() async {
                                                final source = widget
                                                    .controller
                                                    .currentProfile
                                                    .value;
                                                final selectedId =
                                                    _selectedButton?.id;
                                                if (source == null ||
                                                    selectedId == null) {
                                                  return;
                                                }
                                                final matches = source.buttons
                                                    .where(
                                                      (b) => b.id == selectedId,
                                                    );
                                                if (matches.isEmpty) return;
                                                await showButtonTransfer(
                                                  context,
                                                  controller: widget.controller,
                                                  source: source,
                                                  button: matches.first,
                                                  duplicate: duplicate,
                                                );
                                                if (!mounted ||
                                                    _selectedButton?.id !=
                                                        selectedId) {
                                                  return;
                                                }
                                                final updated = widget
                                                    .controller
                                                    .currentProfile
                                                    .value;
                                                if (updated?.id != source.id) {
                                                  return;
                                                }
                                                final selection = updated!
                                                    .buttons
                                                    .where(
                                                      (b) => b.id == selectedId,
                                                    );
                                                setState(
                                                  () => _selectedButton =
                                                      selection.firstOrNull,
                                                );
                                              }),
                                        ),
                                    ],
                                  ),
                                Expanded(
                                  child: ButtonPropertyPanel(
                                    key: _panelKey,
                                    button: _selectedButton!,
                                    profiles: profiles,
                                    activeProfileId: currentProfile?.id,
                                    gridRows: gridRows,
                                    gridColumns: gridCols,
                                    onMove: (newRow, newCol) async {
                                      final selected = _selectedButton;
                                      if (selected == null ||
                                          selected.id.isEmpty) {
                                        return;
                                      }
                                      await widget.controller.moveButton(
                                        selected,
                                        newRow,
                                        newCol,
                                      );
                                      if (!mounted) return;
                                      final updated = widget
                                          .controller
                                          .currentProfile
                                          .value;
                                      final moved = updated?.buttons
                                          .where((b) => b.id == selected.id)
                                          .firstOrNull;
                                      setState(() {
                                        _selectedButton =
                                            moved ??
                                            selected.copyWith(
                                              row: newRow,
                                              column: newCol,
                                            );
                                      });
                                    },
                                    onSave: (btn) {
                                      if (btn.id.isEmpty) {
                                        _clearWithUndo(_selectedButton!);
                                        setState(() => _selectedButton = null);
                                      } else {
                                        widget.controller.updateButton(btn);
                                        setState(() => _selectedButton = btn);
                                      }
                                    },
                                    onCancel: () => _guardDirty(
                                      () => setState(
                                        () => _selectedButton = null,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageTabStrip(
    BuildContext context,
    DeckProfile profile,
    int rawPageIndex,
  ) {
    final pages = profile.effectivePages;
    final activeIdx = rawPageIndex.clamp(0, pages.length - 1);
    final cs = Theme.of(context).colorScheme;

    return Container(
      key: const Key('desktop_page_tab_strip'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: cs.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (int i = 0; i < pages.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AccessibleSurface(
                          key: Key('desktop_page_tab_$i'),
                          selected: i == activeIdx,
                          semanticLabel: pages[i].name,
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _guardDirty(() {
                            widget.controller.setPageIndex(i);
                            setState(() => _selectedButton = null);
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: i == activeIdx
                                  ? cs.primaryContainer
                                  : cs.surfaceContainer,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: i == activeIdx
                                    ? cs.primary
                                    : cs.outlineVariant,
                              ),
                            ),
                            child: Text(
                              pages[i].name,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: i == activeIdx
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: i == activeIdx
                                    ? cs.onPrimaryContainer
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                        PopupMenuButton<String>(
                          key: Key('desktop_page_menu_$i'),
                          tooltip: tr('Opções da página {name}', {
                            'name': pages[i].name,
                          }),
                          icon: const Icon(Icons.more_vert, size: 16),
                          onSelected: (action) async {
                            if (action == 'rename') {
                              await _promptRenamePage(pages[i]);
                            } else if (action == 'move_left' && i > 0) {
                              await widget.controller.reorderPage(i, i - 1);
                            } else if (action == 'move_right' &&
                                i < pages.length - 1) {
                              await widget.controller.reorderPage(i, i + 1);
                            } else if (action == 'delete' && pages.length > 1) {
                              await widget.controller.deletePage(pages[i].id);
                              if (mounted) {
                                setState(() => _selectedButton = null);
                              }
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text(tr('Renomear página')),
                            ),
                            PopupMenuItem(
                              value: 'move_left',
                              enabled: i > 0,
                              child: Text(tr('Mover página para a esquerda')),
                            ),
                            PopupMenuItem(
                              value: 'move_right',
                              enabled: i < pages.length - 1,
                              child: Text(tr('Mover página para a direita')),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              enabled: pages.length > 1,
                              child: Text(tr('Excluir página')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          AccessibleIconButton(
            key: const Key('desktop_add_page_btn'),
            icon: const Icon(Icons.add_rounded, size: 20),
            tooltip: tr('Adicionar página'),
            onPressed: () => _guardDirty(() async {
              await widget.controller.addPage();
              if (mounted) {
                setState(() => _selectedButton = null);
              }
            }),
          ),
        ],
      ),
    );
  }

  Future<void> _promptRenamePage(DeckPage page) async {
    final textController = TextEditingController(text: page.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Renomear página')),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Nome da página')),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, textController.text),
            child: Text(tr('Salvar')),
          ),
        ],
      ),
    );
    textController.dispose();
    if (newName != null && newName.trim().isNotEmpty) {
      await widget.controller.renamePage(page.id, newName.trim());
    }
  }

  Widget _buildTopBar(
    BuildContext context,
    DeckProfile? currentProfile, {
    required List<DeckProfile> profiles,
    required bool canUndo,
    required bool canRedo,
  }) {
    return DecoratedBox(
      key: const ValueKey('desktop_deck_top_bar'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Material(
        key: const ValueKey('desktop-top-bar'),
        color: Theme.of(context).colorScheme.surfaceContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SizedBox(
                width: constraints.maxWidth,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ConnectionChip(compact: constraints.maxWidth < 600),
                    IconButton(
                      key: const ValueKey('deck-undo-button'),
                      icon: const Icon(Icons.undo),
                      tooltip: tr('Desfazer'),
                      onPressed: canUndo ? _handleUndo : null,
                    ),
                    IconButton(
                      key: const ValueKey('deck-redo-button'),
                      icon: const Icon(Icons.redo),
                      tooltip: tr('Refazer'),
                      onPressed: canRedo ? _handleRedo : null,
                    ),
                    AccessibleIconButton(
                      key: const ValueKey('deck-triggers-button'),
                      icon: const Icon(Icons.bolt_outlined),
                      tooltip: tr('Gatilhos do Deck'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              TriggersPage(initialProfiles: profiles),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('send-to-phone-button'),
                      onPressed: () => SharePushDialog.show(context),
                      icon: const Icon(Icons.send_to_mobile, size: 18),
                      label: Text(tr('Enviar para o celular')),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('pair-device-qr-button'),
                      onPressed: () => PairingQrDialog.show(context),
                      icon: const Icon(Icons.qr_code_2, size: 18),
                      label: Text(tr('Parear dispositivo (QR)')),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.palette_outlined),
                      tooltip: tr('Aparência'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const AppearanceSettingsPage(),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit),
                      tooltip: tr('Perfil (nome e troca automática)'),
                      onPressed: () => _renameProfile(currentProfile),
                    ),
                    IconButton(
                      icon: Icon(
                        widget.isFullscreen
                            ? Icons.fullscreen_exit
                            : Icons.fullscreen,
                      ),
                      tooltip: widget.isFullscreen
                          ? tr('Sair da tela cheia')
                          : tr('Tela cheia'),
                      onPressed: widget.onToggleFullscreen,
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

  Widget _buildEditorGuide() {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget step(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(color: muted, height: 1.35)),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            tr('Como configurar o deck'),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          step(
            Icons.add_box_outlined,
            tr('Selecione uma célula vazia para criar um botão.'),
          ),
          step(
            Icons.touch_app_outlined,
            tr('Selecione um botão para editar rótulo, ação e aparência.'),
          ),
          step(
            Icons.open_with,
            tr('Arraste um botão para mover ou trocar de posição.'),
          ),
          step(
            Icons.phone_android,
            tr('As alterações salvas aparecem no celular.'),
          ),
        ],
      ),
    );
  }

  /// Limpa imediatamente e permite restaurar o conteúdo anterior pelo histórico.
  Future<void> _clearWithUndo(DeckButton previous) async {
    final err = await widget.controller.updateButton(
      DeckButton(
        id: '',
        row: previous.row,
        column: previous.column,
        label: '',
        backgroundColor: '',
      ),
    );
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Botão removido.')),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: tr('Desfazer'), onPressed: _handleUndo),
      ),
    );
  }

  /// Protege o rascunho quando a seleção ou o perfil vai mudar.
  Future<void> _guardDirty(VoidCallback proceed) async {
    if (_panelKey.currentState?.isDirty != true) {
      proceed();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Descartar as alterações?')),
        content: Text(tr('O botão tem mudanças que ainda não foram salvas.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Continuar editando')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Descartar')),
          ),
        ],
      ),
    );
    if (discard == true && mounted) proceed();
  }

  Widget _buildDeckGrid(DeckProfile profile) {
    // A grade é definida pelo celular (quantos botões cabem na tela) e reportada
    // ao PC. Aqui só exibimos essa grade — não há seletor de tamanho.
    final lay = Injector.get<SignalRService>().deckLayout.watch(context);
    final cols = (lay['columns'] ?? 5);
    final rows = (lay['rows'] ?? 3);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: [
          Text(
            tr(
              'Grade do celular: {cols} × {rows} (definida pelo aparelho)  ·  arraste para mover/trocar',
              {'cols': cols, 'rows': rows},
            ),
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 16.0;
                  final safeRows = rows.clamp(1, 10);
                  final safeCols = cols.clamp(1, 10);
                  final cell =
                      (constraints.maxWidth - spacing * (safeCols - 1)) /
                      safeCols;
                  final step = cell + spacing;
                  double extent(int span) => span * cell + (span - 1) * spacing;
                  final layout = GridLayout.of(
                    profile.buttons,
                    safeRows,
                    safeCols,
                  );
                  return SizedBox(
                    width: constraints.maxWidth,
                    height: extent(safeRows),
                    child: Stack(
                      children: [
                        for (var row = 0; row < safeRows; row++)
                          for (var col = 0; col < safeCols; col++)
                            if (layout.isFree(row, col))
                              Positioned(
                                left: col * step,
                                top: row * step,
                                width: cell,
                                height: cell,
                                child: _buildSlot(row, col, null),
                              ),
                        for (final placement in layout.placements)
                          Positioned(
                            left: placement.column * step,
                            top: placement.row * step,
                            width: extent(placement.columnSpan),
                            height: extent(placement.rowSpan),
                            child: _buildSlot(
                              placement.row,
                              placement.column,
                              placement.button,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSlot(int row, int col, DeckButton? existing) {
    final isSelectedPos =
        _selectedButton?.row == row && _selectedButton?.column == col;

    void select(DeckButton b) {
      _editorFocusNode.requestFocus();
      if (_selectedButton?.id == b.id &&
          _selectedButton?.row == b.row &&
          _selectedButton?.column == b.column) {
        return;
      }
      _guardDirty(() {
        setState(() {
          _selectedButton = b;
          _panelKey = GlobalKey<ButtonPropertyPanelState>();
        });
      });
    }

    return DragTarget<DeckButton>(
      onWillAcceptWithDetails: (d) => d.data.row != row || d.data.column != col,
      onAcceptWithDetails: (d) {
        _guardDirty(() async {
          await widget.controller.moveButton(d.data, row, col);
          if (mounted) {
            setState(() => _selectedButton = null);
            _reconcileSelection();
          }
        });
      },
      builder: (context, candidate, rejected) {
        final highlight = candidate.isNotEmpty;
        final decoration = BoxDecoration(
          border: Border.all(
            color: highlight
                ? CommandColors.of(context).success
                : (isSelectedPos
                      ? Theme.of(context).colorScheme.primary
                      : Colors.transparent),
            width: 3,
          ),
          borderRadius: BorderRadius.circular(12),
        );

        // Slot vazio: a própria célula seleciona/cria um botão novo.
        if (existing == null) {
          final emptySlotLabel = tr('Espaço vazio linha {row}, coluna {col}', {
            'row': row + 1,
            'col': col + 1,
          });
          return AccessibleSurface(
            onTap: () => select(
              DeckButton(
                id: '',
                row: row,
                column: col,
                label: '',
                action: null,
              ),
            ),
            semanticLabel: emptySlotLabel,
            tooltip: emptySlotLabel,
            selected: isSelectedPos,
            excludeSemantics: true,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              decoration: decoration,
              child: const DeckEmptyTile(),
            ),
          );
        }

        // Botão existente: o PRÓPRIO botão trata o toque (seleciona para editar),
        // já que ele tem gesto interno. Fica arrastável para mover/trocar.
        final buttonWidget = Container(
          decoration: decoration,
          child: DynamicDeckButton(
            button: existing,
            onTap: () => select(existing),
            onLongPress: () => select(existing),
          ),
        );

        return Draggable<DeckButton>(
          data: existing,
          feedback: SizedBox(
            width: 90,
            height: 90,
            child: Opacity(
              opacity: 0.85,
              child: DynamicDeckButton(
                button: existing,
                onTap: () {},
                onLongPress: () {},
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: buttonWidget),
          child: buttonWidget,
        );
      },
    );
  }

  Future<void> _createNewProfile() async {
    final result = await showNewProfileDialog(context);
    if (result == null || !mounted) return;
    final created = await widget.controller.createProfile(
      name: result.name,
      isFolder: result.isFolder,
    );
    if (!mounted) return;
    if (created != null) {
      widget.controller.switchProfile(created.id);
      setState(() => _selectedButton = null);
    } else {
      _reconcileSelection();
    }
  }

  void _deleteProfile(DeckProfile profile) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Excluir perfil?')),
        content: Text(
          tr('Excluir "{name}"? Você poderá desfazer esta ação.', {
            'name': profile.name,
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancelar')),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final err = await widget.controller.deleteProfile(profile.id);
              if (!mounted) return;
              if (err != null) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(err)));
                return;
              }
              _reconcileSelection();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    tr('Perfil "{name}" excluído.', {'name': profile.name}),
                  ),
                  duration: const Duration(seconds: 6),
                  action: SnackBarAction(
                    label: tr('Desfazer'),
                    onPressed: _handleUndo,
                  ),
                ),
              );
            },
            style: TextButton.styleFrom(
              foregroundColor: CommandColors.of(ctx).danger,
            ),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
  }

  void _renameProfile(DeckProfile? profile) {
    if (profile == null) return;
    final canToggleFolder =
        profile.isFolder ||
        widget.controller.profiles.value.where((p) => !p.isFolder).length > 1;
    ProfileSettingsDialog.show(context, profile, (updated) async {
      await widget.controller.updateProfileFull(updated);
      if (mounted) {
        _reconcileSelection();
      }
    }, canToggleFolder: canToggleFolder);
  }

  void _openStarterTemplates() {
    _guardDirty(() {
      StarterTemplatesDialog.show(
        context,
        onApplied: (created) async {
          await widget.controller.loadProfiles();
          widget.controller.switchProfile(created.id);
          if (mounted) {
            setState(() => _selectedButton = null);
          }
        },
      );
    });
  }
}

class _UndoDeckIntent extends Intent {
  const _UndoDeckIntent();
}

class _RedoDeckIntent extends Intent {
  const _RedoDeckIntent();
}

class _CopyButtonIntent extends Intent {
  const _CopyButtonIntent();
}

class _CutButtonIntent extends Intent {
  const _CutButtonIntent();
}

class _PasteButtonIntent extends Intent {
  const _PasteButtonIntent();
}

class _DeleteButtonIntent extends Intent {
  const _DeleteButtonIntent();
}

class _GuardedDeckAction<T extends Intent> extends Action<T> {
  final bool Function() shouldIgnore;
  final VoidCallback onInvoke;

  _GuardedDeckAction({required this.shouldIgnore, required this.onInvoke});

  @override
  bool isEnabled(T intent) => !shouldIgnore();

  @override
  bool consumesKey(T intent) => !shouldIgnore();

  @override
  Object? invoke(T intent) {
    if (shouldIgnore()) return null;
    onInvoke();
    return null;
  }
}
