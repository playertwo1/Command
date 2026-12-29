import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/deck_state_overlays.dart';
import 'package:command/src/stream_deck/widgets/mobile_deck_grid.dart';
import 'package:command/src/stream_deck/widgets/profile_backdrop.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Mobile Stream Deck body widget owning responsive grid calculation, PC layout
/// reporting, [ProfileBackdrop], [PageView], and all state overlays.
class MobileDeckBody extends StatefulWidget {
  const MobileDeckBody({
    super.key,
    required this.controller,
    required this.pageController,
    required this.isLoading,
    required this.error,
    required this.profiles,
    required this.topLevelProfiles,
    required this.currentProfile,
    required this.activeProfile,
    required this.folderProfile,
    required this.failedButtonId,
    required this.editMode,
    required this.savingDrag,
    this.canUndo = false,
    this.canRedo = false,
    this.clipboardButton,
    this.onUndo,
    this.onRedo,
    this.onClearClipboard,
    this.onEmptySlotTap,
    required this.importingBackup,
    required this.canImportBackup,
    required this.onPageChanged,
    required this.onButtonPress,
    required this.onShowButtonMenu,
    required this.onEditButton,
    required this.onMoveDraggedButton,
    required this.onSwapDraggedButtons,
    required this.onEnableEditMode,
    required this.onChooseTemplate,
    required this.onImportProfile,
    required this.onCreateProfile,
    required this.onTroubleshoot,
  });

  final StreamDeckController controller;
  final PageController pageController;
  final bool isLoading;
  final String? error;
  final List<DeckProfile> profiles;
  final List<DeckProfile> topLevelProfiles;
  final DeckProfile? currentProfile;
  final DeckProfile? activeProfile;
  final DeckProfile? folderProfile;
  final String? failedButtonId;
  final bool editMode;
  final bool savingDrag;
  final bool canUndo;
  final bool canRedo;
  final DeckButton? clipboardButton;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final VoidCallback? onClearClipboard;
  final void Function(int row, int column, {int? gridRows, int? gridColumns})?
  onEmptySlotTap;
  final bool importingBackup;
  final bool canImportBackup;
  final ValueChanged<int> onPageChanged;
  final Future<void> Function(DeckButton button, {String gesture})
  onButtonPress;
  final Future<void> Function(
    DeckButton button, {
    int? gridRows,
    int? gridColumns,
  })
  onShowButtonMenu;
  final void Function(DeckButton button, {int? gridRows, int? gridColumns})
  onEditButton;
  final Future<void> Function(
    DeckProfile profile,
    DeckButton button,
    int row,
    int column,
  )
  onMoveDraggedButton;
  final Future<void> Function(DeckButton dragged, DeckButton target)
  onSwapDraggedButtons;
  final VoidCallback onEnableEditMode;
  final VoidCallback onChooseTemplate;
  final VoidCallback onImportProfile;
  final VoidCallback onCreateProfile;
  final VoidCallback onTroubleshoot;

  @override
  State<MobileDeckBody> createState() => _MobileDeckBodyState();
}

class _MobileDeckBodyState extends State<MobileDeckBody> {
  int? _reportedCols;
  int? _reportedRows;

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

  Widget _buildDeckGrid(DeckProfile profile, DeckGridFit grid) {
    return MobileDeckGrid(
      profile: profile,
      grid: grid,
      editMode: widget.editMode,
      offline: widget.controller.offline.value,
      savingDrag: widget.savingDrag,
      failedButtonId: widget.failedButtonId,
      onButtonPress: widget.onButtonPress,
      onButtonHoldStart: (button) {
        if (!widget.controller.offline.value) {
          unawaited(widget.controller.holdKey(button));
        }
      },
      onButtonHoldEnd: (button) {
        unawaited(widget.controller.releaseKey(button));
      },
      onShowButtonMenu: widget.onShowButtonMenu,
      onEditButton: widget.onEditButton,
      onEmptySlotTap: widget.onEmptySlotTap,
      onMoveDraggedButton: widget.onMoveDraggedButton,
      onSwapDraggedButtons: widget.onSwapDraggedButtons,
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentProfile = widget.currentProfile;
    final profiles = widget.profiles;
    final topLevelProfiles = widget.topLevelProfiles;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final margin = (currentProfile?.margin ?? 0).clamp(0, 32).toDouble();
          final gap = (currentProfile?.gap ?? 8).clamp(4, 24).toDouble();
          final customGrid = currentProfile?.useCustomGrid == true;
          final fullGrid = fitDeckGrid(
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
          _maybeReportLayout(fullGrid);
          final showEditBanner =
              widget.editMode && widget.activeProfile != null;
          return Stack(
            children: [
              Positioned.fill(child: ProfileBackdrop(profile: currentProfile)),
              Padding(
                padding: EdgeInsets.all(margin),
                child: Column(
                  children: [
                    if (showEditBanner)
                      DeckEditModeBanner(
                        savingDrag: widget.savingDrag,
                        canUndo: widget.canUndo,
                        canRedo: widget.canRedo,
                        onUndo: widget.onUndo,
                        onRedo: widget.onRedo,
                        clipboardButton: widget.clipboardButton,
                        onClearClipboard: widget.onClearClipboard,
                      ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, gridConstraints) {
                          final g = showEditBanner
                              ? fitDeckGrid(
                                  width: gridConstraints.maxWidth
                                      .clamp(1, double.infinity)
                                      .toDouble(),
                                  height: gridConstraints.maxHeight
                                      .clamp(1, double.infinity)
                                      .toDouble(),
                                  customColumns: customGrid
                                      ? currentProfile!.columns
                                      : null,
                                  customRows: customGrid
                                      ? currentProfile!.rows
                                      : null,
                                  spacing: gap,
                                )
                              : fullGrid;
                          return Stack(
                            children: [
                              if (widget.isLoading && profiles.isEmpty)
                                DeckSkeletonGrid(grid: g)
                              else if (!widget.isLoading &&
                                  profiles.isEmpty &&
                                  widget.error == null)
                                ZeroProfilesCard(
                                  onChooseTemplate: widget.onChooseTemplate,
                                  onImport: widget.canImportBackup
                                      ? widget.onImportProfile
                                      : null,
                                  onCreateProfile: widget.onCreateProfile,
                                  onRefresh: widget.controller.loadProfiles,
                                  importing: widget.importingBackup,
                                )
                              else
                                PageView.builder(
                                  controller: widget.pageController,
                                  itemCount: topLevelProfiles.length,
                                  onPageChanged: widget.onPageChanged,
                                  itemBuilder: (context, pageIndex) {
                                    return _buildDeckGrid(
                                      topLevelProfiles[pageIndex],
                                      g,
                                    );
                                  },
                                ),
                              if (widget.error == null &&
                                  profiles.isNotEmpty &&
                                  currentProfile != null &&
                                  profiles.every(
                                    (profile) => profile.buttons.isEmpty,
                                  ))
                                Positioned(
                                  bottom: 88,
                                  left: 16,
                                  right: 16,
                                  child: EmptyDeckHint(
                                    onEdit: widget.onEnableEditMode,
                                    onChooseTemplate: widget.onChooseTemplate,
                                    onImport: widget.canImportBackup
                                        ? widget.onImportProfile
                                        : null,
                                    importing: widget.importingBackup,
                                    editing: widget.editMode,
                                  ),
                                ),
                              if (widget.error != null)
                                Positioned(
                                  bottom: 88,
                                  left: 16,
                                  right: 16,
                                  child: DeckErrorBanner(
                                    offline: widget.controller.offline.value,
                                    onTroubleshoot: widget.onTroubleshoot,
                                    onRefresh: widget.controller.loadProfiles,
                                  ),
                                ),
                              if (widget.isLoading && profiles.isNotEmpty)
                                Container(
                                  color: CommandColors.of(context).scrim,
                                  child: SectionStateView(
                                    kind: SectionStateKind.loading,
                                    title: tr('Carregando...'),
                                  ),
                                ),
                              if (widget.folderProfile != null)
                                Positioned.fill(
                                  child: Container(
                                    color: DeckTheme.of(context).background,
                                    child: _buildDeckGrid(
                                      widget.folderProfile!,
                                      g,
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
