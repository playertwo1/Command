import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/layout/desktop_deck_grid.dart';
import 'package:command/src/stream_deck/layout/desktop_profile_flows.dart';
import 'package:command/src/stream_deck/layout/desktop_profile_sidebar.dart';
import 'package:command/src/stream_deck/layout/desktop_property_sidebar.dart';
import 'package:command/src/stream_deck/layout/desktop_shortcuts.dart';
import 'package:command/src/stream_deck/layout/desktop_top_bar.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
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

  Future<void> _guardDirty(VoidCallback proceed) => guardDirtyDeckDraft(
    context,
    isDirty: _panelKey.currentState?.isDirty == true,
    proceed: proceed,
  );

  void _reconcileSelection({int? row, int? col, String? id}) {
    if (!mounted) return;
    setState(() {
      _selectedButton = reconcileDeckSelection(
        widget.controller.currentProfile.value,
        current: _selectedButton,
        preferredId: id,
        preferredRow: row,
        preferredCol: col,
      );
      _panelKey = GlobalKey<ButtonPropertyPanelState>();
    });
  }

  Future<void> _runHistory(Future<void> Function() op, bool enabled) async {
    if (!enabled) return;
    await _guardDirty(() async {
      await op();
      if (mounted) _reconcileSelection();
    });
  }

  Future<void> _handleUndo() =>
      _runHistory(widget.controller.undo, widget.controller.canUndo.value);

  Future<void> _handleRedo() =>
      _runHistory(widget.controller.redo, widget.controller.canRedo.value);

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
    await _guardDirty(
      () => cutDeckButtonWithUndo(
        context,
        controller: widget.controller,
        selected: selected,
        onCut: _reconcileSelection,
        onUndo: _handleUndo,
      ),
    );
  }

  Future<void> _handlePaste() async {
    final selected = _selectedButton;
    if (widget.controller.clipboardButton.value == null ||
        selected == null ||
        widget.controller.currentProfile.value == null) {
      return;
    }
    await _guardDirty(
      () => pasteDeckButtonFlow(
        context,
        controller: widget.controller,
        selected: selected,
        onPasted: (pastedId) => _reconcileSelection(
          id: pastedId,
          row: selected.row,
          col: selected.column,
        ),
      ),
    );
  }

  Future<void> _handleDelete() async {
    final selected = _selectedButton;
    if (selected == null || selected.id.isEmpty) return;
    await _guardDirty(() async {
      await _clearWithUndo(selected);
      if (mounted) _reconcileSelection();
    });
  }

  Future<void> _clearWithUndo(DeckButton previous) => clearDeckButtonWithUndo(
    context,
    controller: widget.controller,
    previous: previous,
    onUndo: _handleUndo,
  );

  void _selectGridButton(DeckButton b) {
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

  void _handleDropButton(DeckButton dragged, int row, int col) {
    _guardDirty(() async {
      await widget.controller.moveButton(dragged, row, col);
      if (!mounted) return;
      setState(() => _selectedButton = null);
      _reconcileSelection();
    });
  }

  Future<void> _handleReloadAfterConflict() async {
    await widget.controller.loadProfiles();
    widget.controller.clearEditFailure();
    if (mounted) _reconcileSelection();
  }

  @override
  Widget build(BuildContext context) {
    final profiles = widget.controller.profiles.watch(context);
    final currentProfile = widget.controller.currentProfile.watch(context);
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
    return Shortcuts(
      shortcuts: deckDesktopShortcuts,
      child: Actions(
        actions: buildDeckDesktopActions(
          shouldIgnore: () =>
              shouldIgnoreDeckShortcut(context, mounted: mounted),
          onUndo: _handleUndo,
          onRedo: _handleRedo,
          onCopy: _handleCopy,
          onCut: _handleCut,
          onPaste: _handlePaste,
          onDelete: _handleDelete,
        ),
        child: Focus(
          focusNode: _editorFocusNode,
          autofocus: true,
          child: Scaffold(
            body: Row(
              children: [
                DesktopProfileSidebar(
                  width: compactDesktop ? 210.0 : 250.0,
                  controller: widget.controller,
                  profiles: profiles,
                  currentProfile: currentProfile,
                  onSelectProfile: (profile) => _guardDirty(() {
                    widget.controller.switchProfile(profile.id);
                    setState(() => _selectedButton = null);
                  }),
                  onDeleteProfile: (profile) => deleteDeckProfileFlow(
                    context,
                    controller: widget.controller,
                    profile: profile,
                    onDeleted: _reconcileSelection,
                    onUndo: _handleUndo,
                  ),
                  onCreateProfile: () => createNewDeckProfileFlow(
                    context,
                    controller: widget.controller,
                    onCreated: () => setState(() => _selectedButton = null),
                    onNotCreated: _reconcileSelection,
                  ),
                  onOpenStarterTemplates: () => openStarterTemplatesFlow(
                    context,
                    controller: widget.controller,
                    guardDirty: _guardDirty,
                    onApplied: () => setState(() => _selectedButton = null),
                  ),
                ),
                Expanded(
                  child: Container(
                    color: DeckTheme.of(context).background,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DesktopTopBar(
                          currentProfile: currentProfile,
                          profiles: profiles,
                          canUndo: canUndo,
                          canRedo: canRedo,
                          isFullscreen: widget.isFullscreen,
                          onUndo: _handleUndo,
                          onRedo: _handleRedo,
                          onRenameProfile: () => renameDeckProfileFlow(
                            context,
                            controller: widget.controller,
                            profile: currentProfile,
                            onUpdated: _reconcileSelection,
                          ),
                          onToggleFullscreen: widget.onToggleFullscreen,
                        ),
                        if (editFailure case final failure?)
                          DesktopEditorFailureBanner(
                            failure: failure,
                            onReload: _handleReloadAfterConflict,
                            onDismiss: widget.controller.clearEditFailure,
                          ),
                        Expanded(
                          child: Center(
                            child: currentProfile == null
                                ? Text(tr('Nenhum perfil selecionado'))
                                : DesktopDeckGrid(
                                    profile: currentProfile,
                                    rows: gridRows,
                                    cols: gridCols,
                                    selectedButton: _selectedButton,
                                    onSelectButton: _selectGridButton,
                                    onDropButton: _handleDropButton,
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                DesktopPropertySidebar(
                  width: compactDesktop ? 290.0 : 350.0,
                  controller: widget.controller,
                  currentProfile: currentProfile,
                  profiles: profiles,
                  selectedButton: _selectedButton,
                  panelKey: _panelKey,
                  gridRows: gridRows,
                  gridCols: gridCols,
                  guardDirty: _guardDirty,
                  onSelectionChanged: (next) =>
                      setState(() => _selectedButton = next),
                  onClearWithUndo: _clearWithUndo,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
