import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/connection_troubleshooter_sheet.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/backup/backup_file.dart';
import 'package:command/src/stream_deck/layout/desktop_layout.dart';
import 'package:command/src/stream_deck/stream_deck_action_coordinator.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_edit_flows.dart';
import 'package:command/src/stream_deck/stream_deck_sync_coordinator.dart';
import 'package:command/src/stream_deck/triggers/triggers_page.dart';
import 'package:command/src/stream_deck/widgets/deck_app_bar.dart';
import 'package:command/src/stream_deck/widgets/mobile_deck_body.dart';
import 'package:command/src/stream_deck/widgets/profile_manager_sheet.dart';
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
  late final PageController _pageController;
  late final StreamDeckSyncCoordinator _sync;
  late final StreamDeckActionCoordinator _actions;
  late final StreamDeckEditFlows _editFlows;

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

  bool _editMode = false;
  bool _savingDrag = false;
  bool _importingBackup = false;

  @override
  void initState() {
    super.initState();
    controller.loadProfiles();
    ActionCatalog.instance.load();

    _pageController = PageController();
    _sync = StreamDeckSyncCoordinator(
      controller: controller,
      signalR: Injector.get<SignalRService>(),
      pageController: _pageController,
      isMounted: () => mounted,
      onNavigationChanged: () {
        if (mounted) setState(() {});
      },
    )..attach();

    _actions = StreamDeckActionCoordinator(
      controller: controller,
      sync: _sync,
      guardProvider: () => _guard,
      isMounted: () => mounted,
    );

    _editFlows = StreamDeckEditFlows(
      controller: controller,
      sync: _sync,
      isMounted: () => mounted,
      setSavingDrag: (saving) => setState(() => _savingDrag = saving),
      setImportingBackup: (importing) =>
          setState(() => _importingBackup = importing),
      isImportingBackup: () => _importingBackup,
    );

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

  void _onShortcutRequestChanged() => _consumePendingShortcutRequest();

  void _consumePendingShortcutRequest() {
    final notifier = widget.shortcutRequestNotifier;
    final request = notifier?.value;
    if (request == null ||
        !mounted ||
        request.action != AndroidShortcutAction.deckButton) {
      return;
    }
    notifier!.value = null;
    unawaited(_actions.handleDeckButtonShortcut(context, request));
  }

  Future<void> _openConnectionTroubleshooter() async {
    SavedPc? activePc;
    try {
      activePc = await PcStore.current();
    } catch (_) {}
    if (!mounted) return;
    await showConnectionTroubleshooterSheet(
      context: context,
      pc: activePc,
      targetIp: activePc?.ip,
      onReconnect: controller.loadProfiles,
      onOpenSettings: () {
        unawaited(Navigator.of(context).pushNamed('/config'));
      },
    );
  }

  @override
  void dispose() {
    widget.shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
    controller.dispose();
    _sync.dispose();
    _pageController.dispose();
    super.dispose();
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

    final isLoading = controller.isLoading.watch(context);
    final error = controller.error.watch(context);
    final profiles = controller.profiles.watch(context);
    final currentProfile = controller.currentProfile.watch(context);
    final failedButtonId = controller.failedButtonId.watch(context);
    final canUndo = controller.canUndo.watch(context);
    final canRedo = controller.canRedo.watch(context);
    final clipboardButton = controller.clipboardButton.watch(context);
    final offline = controller.offline.watch(context);

    final topLevelProfiles = _sync.topLevelProfiles(profiles);
    final folder = _sync.folderProfile(profiles);
    final activeProfile = profiles.isEmpty
        ? null
        : _sync.hasOpenFolder
        ? (folder ?? currentProfile)
        : (currentProfile != null && !currentProfile.isFolder
              ? currentProfile
              : topLevelProfiles.firstOrNull);

    return PopScope(
      canPop: !_sync.hasOpenFolder,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _sync.goBack(profiles);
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
                title: _sync.hasOpenFolder
                    ? (folder?.name ?? tr('Pasta'))
                    : (activeProfile?.name ?? 'StreamDeck'),
                showBackButton: _sync.hasOpenFolder,
                onBack: () => _sync.goBack(profiles),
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
                  onSelectProfile: _sync.openProfileFromManager,
                  onProfileDeleted: _sync.handleProfileDeleted,
                ),
                onOpenProfileSettings: () => _editFlows.openProfileSettings(
                  context,
                  activeProfile,
                  profiles,
                ),
                onOpenStarterTemplates: () =>
                    _editFlows.openStarterTemplates(context),
                onImportProfile: () => _editFlows.importProfile(context),
                onOpenTriggers: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TriggersPage(initialProfiles: profiles),
                  ),
                ),
                onManageVariables: () => VariableManagerSheet.show(context),
                onOpenSettings: () =>
                    Navigator.of(context).pushNamed('/config'),
              ),
        body: MobileDeckBody(
          controller: controller,
          pageController: _pageController,
          isLoading: isLoading,
          error: error,
          profiles: profiles,
          topLevelProfiles: topLevelProfiles,
          currentProfile: currentProfile,
          activeProfile: activeProfile,
          folderProfile: folder,
          failedButtonId: failedButtonId,
          editMode: _editMode,
          savingDrag: _savingDrag || isLoading,
          canUndo: canUndo && !offline,
          canRedo: canRedo && !offline,
          clipboardButton: clipboardButton,
          onUndo: () =>
              _editFlows.undoWithFeedback(ScaffoldMessenger.of(context)),
          onRedo: () =>
              _editFlows.redoWithFeedback(ScaffoldMessenger.of(context)),
          onClearClipboard: controller.clearClipboard,
          onEmptySlotTap: (row, column, {gridRows, gridColumns}) =>
              _editFlows.handleEmptySlotTap(
                context,
                row,
                column,
                gridRows: gridRows,
                gridColumns: gridColumns,
              ),
          importingBackup: _importingBackup,
          canImportBackup: canPickBackup,
          onPageChanged: (index) =>
              _sync.onPageChanged(index, topLevelProfiles),
          onButtonPress: (button, {gesture = 'tap'}) =>
              _actions.handlePress(context, button, profiles, gesture: gesture),
          onShowButtonMenu: (button, {gridRows, gridColumns}) =>
              _editFlows.showButtonMenu(
                context,
                button,
                onExecutePress: (b, p, {gesture = 'tap'}) =>
                    _actions.handlePress(context, b, p, gesture: gesture),
                profiles: profiles,
                gridRows: gridRows,
                gridColumns: gridColumns,
              ),
          onEditButton: (button, {gridRows, gridColumns}) =>
              _editFlows.editButton(
                context,
                button,
                gridRows: gridRows,
                gridColumns: gridColumns,
              ),
          onMoveDraggedButton: (profile, button, row, column) => _editFlows
              .moveDraggedButton(context, profile, button, row, column),
          onSwapDraggedButtons: (dragged, target) =>
              _editFlows.swapDraggedButtons(context, dragged, target),
          onEnableEditMode: () => setState(() => _editMode = true),
          onChooseTemplate: () => _editFlows.openStarterTemplates(context),
          onImportProfile: () => _editFlows.importProfile(context),
          onCreateProfile: () => _editFlows.createProfile(context),
          onTroubleshoot: _openConnectionTroubleshooter,
        ),
      ),
    );
  }
}
