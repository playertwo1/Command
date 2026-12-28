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

  Widget _buildDeckGrid(
    DeckProfile profile,
    DeckGridFit grid,
    int currentPageIndex,
  ) {
    final pages = profile.effectivePages;
    final isCurrent = widget.currentProfile?.id == profile.id;
    final pageIndex = isCurrent
        ? currentPageIndex.clamp(0, pages.length - 1)
        : 0;
    final activePage = pages[pageIndex];
    final effectiveProfile = pages.length > 1
        ? profile.copyWith(buttons: activePage.buttons)
        : profile;

    final gridWidget = MobileDeckGrid(
      profile: effectiveProfile,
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

    if (pages.length <= 1) return gridWidget;

    return Column(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (velocity < -250) {
                widget.controller.nextPage();
              } else if (velocity > 250) {
                widget.controller.prevPage();
              }
            },
            child: gridWidget,
          ),
        ),
        _buildMobilePageIndicator(context, pages, pageIndex),
      ],
    );
  }

  Widget _buildMobilePageIndicator(
    BuildContext context,
    List<DeckPage> pages,
    int activeIndex,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: tr('Página {current} de {total}', {
        'current': activeIndex + 1,
        'total': pages.length,
      }),
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AccessibleIconButton(
              key: const Key('mobile_deck_prev_page'),
              icon: const Icon(Icons.chevron_left_rounded, size: 20),
              tooltip: tr('Página anterior'),
              onPressed: widget.controller.prevPage,
            ),
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (int i = 0; i < pages.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: AccessibleSurface(
                          key: Key('mobile_deck_page_pill_$i'),
                          selected: i == activeIndex,
                          semanticLabel: pages[i].name,
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => widget.controller.setPageIndex(i),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: i == activeIndex
                                  ? cs.primaryContainer
                                  : cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: i == activeIndex
                                    ? cs.primary
                                    : cs.outlineVariant,
                              ),
                            ),
                            child: Text(
                              pages[i].name,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: i == activeIndex
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: i == activeIndex
                                    ? cs.onPrimaryContainer
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            AccessibleIconButton(
              key: const Key('mobile_deck_next_page'),
              icon: const Icon(Icons.chevron_right_rounded, size: 20),
              tooltip: tr('Próxima página'),
              onPressed: widget.controller.nextPage,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentProfile = widget.currentProfile;
    final profiles = widget.profiles;
    final topLevelProfiles = widget.topLevelProfiles;
    final currentPageIndex = widget.controller.currentPageIndex.watch(context);

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final margin = (currentProfile?.margin ?? 0).clamp(0, 32).toDouble();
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
              Positioned.fill(child: ProfileBackdrop(profile: currentProfile)),
              Padding(
                padding: EdgeInsets.all(margin),
                child: Stack(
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
                            currentPageIndex,
                          );
                        },
                      ),
                    if (widget.error == null &&
                        profiles.isNotEmpty &&
                        currentProfile != null &&
                        profiles.every((profile) => profile.allButtons.isEmpty))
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
                            currentPageIndex,
                          ),
                        ),
                      ),
                    if (widget.editMode && widget.activeProfile != null)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: DeckEditModeBanner(
                          savingDrag: widget.savingDrag,
                          canUndo: widget.canUndo,
                          canRedo: widget.canRedo,
                          onUndo: widget.onUndo,
                          onRedo: widget.onRedo,
                          clipboardButton: widget.clipboardButton,
                          onClearClipboard: widget.onClearClipboard,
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
