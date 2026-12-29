import 'dart:async';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/pc_store.dart';
import '../routines/pc_routines_card.dart';
import '../services/android_shortcut_service.dart';
import '../services/biometric_guard_service.dart';
import '../services/signalr_service.dart';
import '../transfers/android_share_upload_helper.dart';
import 'actions_quick_controls_section.dart';
import 'actions_screen_files_section.dart';
import 'pc_overview_controller.dart';
import 'pc_overview_controller_owner_mixin.dart';
import 'pc_switcher_modal.dart';

/// Dedicated Ações tab containing quick controls, screen/file tools, and
/// automation routines grouped into clear operational sections.
class ActionsPage extends StatefulWidget {
  const ActionsPage({
    super.key,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    this.controller,
    this.signalRService,
    this.client,
    this.clientForPc,
    this.guardService,
    this.showRoutineBindingPrompt = false,
    this.onRoutineBindingPromptHandled,
    this.shortcutRequestNotifier,
  });

  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final BiometricGuardService? guardService;
  final bool showRoutineBindingPrompt;
  final VoidCallback? onRoutineBindingPromptHandled;
  final ValueNotifier<AndroidShortcutRequest?>? shortcutRequestNotifier;

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage>
    with PcOverviewControllerOwnerMixin<ActionsPage> {
  int _routinesRefreshTick = 0;
  final GlobalKey<PowerControlCardState> _powerCardKey =
      GlobalKey<PowerControlCardState>();
  final GlobalKey _screenshotCardKey = GlobalKey();
  bool _shortcutReady = false;
  bool _capturedViaShortcut = false;

  @override
  PcOverviewController? get externalOverviewController => widget.controller;

  Future<void> _handleRefresh() async {
    await overviewController.refreshAll();
    if (mounted) {
      setState(() => _routinesRefreshTick++);
    }
  }

  @override
  SignalRService? get overviewSignalRService => widget.signalRService;

  @override
  CommandClient? get overviewClient => widget.client;

  @override
  CommandClient Function(SavedPc pc)? get overviewClientForPc =>
      widget.clientForPc;

  @override
  bool get autoInitializeOwnedController => false;

  @override
  void initState() {
    super.initState();
    widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
    _initialize();
  }

  Future<void> _initialize() async {
    await overviewController.initialize();
    _shortcutReady = true;
    _consumePendingShortcutRequest();
  }

  @override
  void didUpdateWidget(covariant ActionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shortcutRequestNotifier != widget.shortcutRequestNotifier) {
      oldWidget.shortcutRequestNotifier?.removeListener(
        _onShortcutRequestChanged,
      );
      widget.shortcutRequestNotifier?.addListener(_onShortcutRequestChanged);
      if (_shortcutReady) _consumePendingShortcutRequest();
    }
  }

  @override
  void dispose() {
    widget.shortcutRequestNotifier?.removeListener(_onShortcutRequestChanged);
    super.dispose();
  }

  static bool _isActionsShortcut(AndroidShortcutAction action) =>
      action == AndroidShortcutAction.captureScreen ||
      action == AndroidShortcutAction.wolSetup ||
      action == AndroidShortcutAction.openActions;

  void _onShortcutRequestChanged() {
    if (!_shortcutReady) return;
    _consumePendingShortcutRequest();
  }

  void _consumePendingShortcutRequest() {
    final notifier = widget.shortcutRequestNotifier;
    final request = notifier?.value;
    if (request == null || !mounted || !_isActionsShortcut(request.action)) {
      return;
    }
    notifier!.value = null;
    unawaited(_executeShortcutRequest(request));
  }

  Future<void> _executeShortcutRequest(AndroidShortcutRequest request) async {
    if (!mounted) return;
    switch (request.action) {
      case AndroidShortcutAction.captureScreen:
        _scrollToKey(_screenshotCardKey);
        if (overviewController.targetClient == null) {
          showShareErrorSnackBar(
            context,
            tr('Nenhum PC conectado está selecionado.'),
          );
          await overviewController.captureScreenshot();
          return;
        }
        await overviewController.captureScreenshot();
        if (mounted &&
            overviewController.screenshotError == null &&
            overviewController.lastScreenshot != null) {
          setState(() => _capturedViaShortcut = true);
        }
        return;
      case AndroidShortcutAction.wolSetup:
        _scrollToKey(_powerCardKey);
        await _triggerWolSetupDialog();
        return;
      case AndroidShortcutAction.openActions:
        _scrollToKey(_screenshotCardKey);
        return;
      case AndroidShortcutAction.statusPc:
      case AndroidShortcutAction.workMode:
      case AndroidShortcutAction.wakeOnLan:
      case AndroidShortcutAction.openAudio:
      case AndroidShortcutAction.deckButton:
        return;
    }
  }

  void _scrollToKey(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = key.currentContext;
      if (mounted && ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          alignment: 0.1,
        );
      }
    });
  }

  Future<void> _triggerWolSetupDialog() async {
    final state = _powerCardKey.currentState;
    if (state != null) {
      await state.openWakeConfigDialog(sendAfterSave: false);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          _powerCardKey.currentState?.openWakeConfigDialog(
            sendAfterSave: false,
          ),
        );
      }
    });
  }

  Future<void> _triggerManualScreenshot() async {
    if (_capturedViaShortcut && mounted) {
      setState(() => _capturedViaShortcut = false);
    }
    await overviewController.captureScreenshot();
  }

  Future<void> _handleSwitchPc(SavedPc pc) async {
    final switched = await overviewController.switchPc(pc);
    if (switched && mounted) {
      setState(() {
        _capturedViaShortcut = false;
        _routinesRefreshTick++;
      });
      final status = StatusTheme.of(context);
      final snackFg = bestForegroundColor(status.success);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Alternado com sucesso para "{name}".', {'name': pc.name}),
            style: TextStyle(color: snackFg),
          ),
          backgroundColor: status.success,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _openPcSwitcher(BuildContext context) {
    showPcSwitcherModal(
      context: context,
      savedPcs: overviewController.savedPcs,
      currentPc: overviewController.targetPc ?? overviewController.currentPc,
      onSelectPc: _handleSwitchPc,
      onManagePcs: () async {
        await Navigator.of(context).pushNamed('/config');
        await overviewController.loadPc();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final signalR = overviewController.signalR;

    return ListenableBuilder(
      listenable: overviewController,
      builder: (context, _) {
        final targetPc = overviewController.targetPc;
        final activePc = overviewController.currentPc;

        final showPcSwitcher =
            targetPc != null || overviewController.savedPcs.isNotEmpty;

        return Scaffold(
          floatingActionButton: FullscreenToggleFab(
            isFullscreen: widget.isFullscreen,
            onPressed: widget.onToggleFullscreen,
          ),
          appBar: widget.isFullscreen
              ? null
              : AppBar(
                  toolbarHeight: showPcSwitcher ? 80 : null,
                  title: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Ações')),
                      if (showPcSwitcher)
                        AccessibleSurface(
                          key: const ValueKey('actions_pc_switcher_button'),
                          minWidth: 48,
                          minHeight: 48,
                          alignment: Alignment.centerLeft,
                          borderRadius: BorderRadius.circular(8),
                          enableInkSplash: true,
                          semanticLabel: tr('Alternar PC ativo'),
                          onTap: () => _openPcSwitcher(context),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    targetPc?.name ?? tr('Selecione um PC'),
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.keyboard_arrow_down,
                                  size: 16,
                                  color: theme.colorScheme.primary,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.settings),
                      tooltip: tr('Configurações'),
                      onPressed: () async {
                        await Navigator.of(context).pushNamed('/config');
                        await overviewController.loadPc();
                      },
                    ),
                  ],
                ),
          body: RefreshIndicator(
            onRefresh: _handleRefresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              // ignore: deprecated_member_use (o Flutter do CI ainda não tem scrollCacheExtent)
              cacheExtent: 3000,
              padding: const EdgeInsets.all(16),
              children: [
                ActionsQuickControlsSection(
                  controller: overviewController,
                  targetPc: targetPc,
                  activePc: activePc,
                  signalR: signalR,
                  powerCardKey: _powerCardKey,
                  guardService: widget.guardService,
                ),
                const SizedBox(height: 24),
                ActionsScreenFilesSection(
                  controller: overviewController,
                  targetPc: targetPc,
                  signalR: signalR,
                  screenshotCardKey: _screenshotCardKey,
                  capturedViaShortcut: _capturedViaShortcut,
                  onTriggerManualScreenshot: _triggerManualScreenshot,
                ),
                const SizedBox(height: 24),
                ActionsSectionHeader(
                  key: const Key('actions_section_automation'),
                  title: tr('Automação'),
                ),
                const SizedBox(height: 8),
                PcRoutinesCard(
                  client: overviewController.targetClient,
                  targetPc: targetPc,
                  guardService: widget.guardService,
                  refreshTick: _routinesRefreshTick,
                  showBindingPrompt: widget.showRoutineBindingPrompt,
                  onBindingPromptHandled: widget.onRoutineBindingPromptHandled,
                  onRoutineExecuted: () =>
                      unawaited(overviewController.fetchJobs()),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
