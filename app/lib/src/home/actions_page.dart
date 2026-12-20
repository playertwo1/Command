import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../connection/pc_store.dart';
import '../desktop_stream/desktop_live_stream_viewer.dart';
import '../dock/dock_dashboard_page.dart';
import '../power/power_control_card.dart';
import '../remote_input/remote_input_card.dart';
import '../remote_input/trackpad_page.dart';
import '../routines/pc_routines_card.dart';
import '../services/android_shortcut_service.dart';
import '../services/biometric_guard_service.dart';
import '../services/signalr_service.dart';
import '../transfers/android_share_upload_helper.dart';
import '../transfers/remote_file_manager_page.dart';
import 'local_quick_command_bar.dart';
import 'pc_overview_controller.dart';
import 'pc_overview_controller_owner_mixin.dart';
import 'pc_switcher_modal.dart';
import 'status_screenshot_card.dart';
import 'status_transfer_card.dart';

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
      final snackFg =
          contrastRatio(Colors.white, status.success) >=
              contrastRatio(Colors.black, status.success)
          ? Colors.white
          : Colors.black;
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

  Future<void> _pickAndSendFile() async {
    final client = overviewController.targetClient;
    final target = overviewController.targetPc;
    if (client == null || overviewController.uploadingInbound) return;

    overviewController.setUploadingInbound(true);
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final source = await androidShareUploadChannel
            .invokeMapMethod<String, dynamic>('pick');
        if (source != null) {
          if (!mounted) {
            await releaseAndroidSharedFile(source['id'] as String);
            return;
          }
          await showAndroidShareUpload(
            context: context,
            source: source,
            client: client,
            targetPc: target,
            onCompleted: overviewController.fetchJobs,
          );
        }
        return;
      }
      final picked =
          (await FilePicker.pickFiles(withData: false))?.files.single;
      final path = picked?.path;
      if (picked == null || path == null || !mounted) return;
      final file = File(path);
      final original = await file.stat();
      if (!mounted) return;
      await showShareUploadSheet(
        context: context,
        client: client,
        targetPc: target,
        fileName: picked.name,
        fileSize: original.size,
        onCompleted: overviewController.fetchJobs,
        openRead: (start, end) async* {
          final current = await file.stat();
          if (current.size != original.size ||
              current.modified != original.modified) {
            throw const FormatException('O arquivo escolhido foi alterado.');
          }
          yield* file.openRead(start, end);
        },
      );
    } catch (e) {
      debugPrint('[ActionsPage] Failed to upload picked file: $e');
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Não foi possível abrir o arquivo escolhido.'),
        );
      }
    } finally {
      if (mounted) {
        overviewController.setUploadingInbound(false);
      }
    }
  }

  Future<void> _handleDownloadFile(TransferItem file) async {
    final result = await overviewController.downloadFile(file);
    if (!mounted || result == null) return;
    final status = StatusTheme.of(context);
    Color onBg(Color bg) =>
        contrastRatio(Colors.white, bg) >= contrastRatio(Colors.black, bg)
        ? Colors.white
        : Colors.black;
    if (result.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Falha ao baixar o arquivo: {error}', {
              'error': result.errorMessage,
            }),
            style: TextStyle(color: onBg(status.error)),
          ),
          backgroundColor: status.error,
        ),
      );
      return;
    }
    if (result.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              '{fileName}: Download concluído! SHA-256 verificado ({v}...)',
              {'fileName': result.fileName, 'v': result.shaPrefix ?? ''},
            ),
            style: TextStyle(color: onBg(status.success)),
          ),
          backgroundColor: status.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'AVISO DE SEGURANÇA: Divergência de checksum SHA-256 no arquivo {fileName}!',
              {'fileName': result.fileName},
            ),
            style: TextStyle(color: onBg(status.error)),
          ),
          backgroundColor: status.error,
        ),
      );
    }
  }

  Widget _buildLiveStreamCard() {
    final pc = overviewController.targetPc ?? overviewController.currentPc;
    final client = overviewController.targetClient ?? overviewController.client;
    String baseUrl = '';
    if (pc != null && pc.ip.isNotEmpty) {
      baseUrl = 'http://${pc.ip}:${pc.port}';
    } else if (client != null) {
      try {
        baseUrl = client.baseUrl;
      } catch (e) {
        debugPrint('[ActionsPage] Failed to read client baseUrl: $e');
        baseUrl = '';
      }
    }
    String? apiKey = pc?.apiKey;
    if (apiKey == null && client != null) {
      try {
        apiKey = client.apiKey;
      } catch (e) {
        debugPrint('[ActionsPage] Failed to read client apiKey: $e');
        apiKey = null;
      }
    }

    return DesktopLiveStreamViewer(
      controller: overviewController.streamController,
      baseUrl: baseUrl,
      apiKey: apiKey,
      client: client,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final signalR = overviewController.signalR;

    return ListenableBuilder(
      listenable: overviewController,
      builder: (context, _) {
        final targetPc = overviewController.targetPc;
        final activePc = overviewController.currentPc;

        return Scaffold(
          floatingActionButton: FullscreenToggleFab(
            isFullscreen: widget.isFullscreen,
            onPressed: widget.onToggleFullscreen,
          ),
          appBar: widget.isFullscreen
              ? null
              : AppBar(
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Ações')),
                      if (targetPc != null ||
                          overviewController.savedPcs.isNotEmpty)
                        Semantics(
                          button: true,
                          label: tr('Alternar PC ativo'),
                          child: InkWell(
                            key: const ValueKey('actions_pc_switcher_button'),
                            borderRadius: BorderRadius.circular(8),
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
                                        color: status.accent,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    Icons.keyboard_arrow_down,
                                    size: 16,
                                    color: status.accent,
                                  ),
                                ],
                              ),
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
                _ActionsSectionHeader(
                  key: const Key('actions_section_quick_controls'),
                  title: tr('Controles rápidos'),
                ),
                const SizedBox(height: 8),
                LocalQuickCommandBar(
                  targetPcName: targetPc?.name ?? tr('Nenhum PC selecionado'),
                  onTriggerAction:
                      overviewController.executeConfirmedQuickCommand,
                ),
                const SizedBox(height: 12),
                PowerControlCard(
                  key: _powerCardKey,
                  client: overviewController.targetClient,
                  targetPc: targetPc,
                  targetPcName: targetPc?.name,
                  savedMacAddress: targetPc?.wolConfig?.macAddress,
                  guardService: widget.guardService,
                  onWakeConfigSaved: (_) => overviewController.loadPc(),
                  onOpenDockMode: () {
                    final hasTargetClient =
                        overviewController.targetClient != null;
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => DockDashboardPage(
                          initialStats: signalR?.systemStats.value,
                          signalRService: signalR,
                          pcName:
                              targetPc?.name ?? activePc?.name ?? 'Command PC',
                          onLockPc: hasTargetClient
                              ? overviewController.lockTargetPc
                              : null,
                          onCaptureScreen: hasTargetClient
                              ? () => overviewController.captureScreenshot(
                                  rethrowOnError: true,
                                )
                              : null,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                RemoteInputCard(
                  client: overviewController.targetClient,
                  targetPc: targetPc,
                  onOpenTrackpad: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TrackpadPage(
                          client: overviewController.targetClient,
                          initialPc: targetPc,
                          availablePcs: overviewController.activityPcs,
                          clientForPc: overviewController.clientForPc,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 24),
                _ActionsSectionHeader(
                  key: const Key('actions_section_screen_and_files'),
                  title: tr('Tela e arquivos'),
                ),
                const SizedBox(height: 8),
                _buildLiveStreamCard(),
                const SizedBox(height: 12),
                StatusScreenshotCard(
                  key: _screenshotCardKey,
                  lastScreenshot: overviewController.lastScreenshot,
                  lastScreenshotBytes: overviewController.lastScreenshotBytes,
                  capturing: overviewController.capturingScreenshot,
                  error: overviewController.screenshotError,
                  onCapture: overviewController.targetClient != null
                      ? _triggerManualScreenshot
                      : null,
                  capturedViaShortcut: _capturedViaShortcut,
                ),
                const SizedBox(height: 12),
                StatusTransferCard(
                  targetPcName: targetPc?.name,
                  outboundFiles: overviewController.outboundFiles,
                  loading: overviewController.loadingTransfers,
                  error: overviewController.transferError,
                  pendingDownloads: overviewController.pendingDownloads,
                  uploadingInbound: overviewController.uploadingInbound,
                  onOpenRemoteFileManager: () {
                    final pc = overviewController.currentPc;
                    final effectiveClient =
                        overviewController.client ??
                        CommandClient(
                          baseUrl: pc != null
                              ? 'http://${pc.ip}:${pc.port}'
                              : 'http://10.0.2.2:4787',
                        );
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => RemoteFileManagerPage(
                          client:
                              overviewController.targetClient ??
                              effectiveClient,
                          deviceId: targetPc?.id,
                          targetPcName: targetPc?.name,
                        ),
                      ),
                    );
                  },
                  onRefresh: overviewController.fetchTransfers,
                  onDownloadFile: _handleDownloadFile,
                  onPickAndSendFile: _pickAndSendFile,
                ),
                const SizedBox(height: 24),
                _ActionsSectionHeader(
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

class _ActionsSectionHeader extends StatelessWidget {
  const _ActionsSectionHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          title.toUpperCase(),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
