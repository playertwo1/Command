import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../routines/routine_shortcut_store.dart';
import '../services/android_shortcut_service.dart';
import '../services/biometric_guard_service.dart';
import '../services/hardware_volume_service.dart';
import '../services/mobile_notification_service.dart';
import '../services/signalr_service.dart';
import '../stream_deck/stream_deck_page.dart';
import '../transfers/batch_transfer_sheet.dart';
import '../transfers/share_push_handler.dart';
import 'actions_page.dart';
import 'activity_page.dart';
import 'audio_page.dart';
import 'friendly_pc_error.dart';
import 'home_controller.dart';
import 'pc_overview_controller.dart';
import 'status_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.controller,
    this.shortcutService,
    this.hardwareVolumeService,
    this.notificationService,
    this.overviewController,
    this.signalRService,
    this.client,
    this.guardService,
  });

  final HomeController? controller;
  final AndroidShortcutService? shortcutService;
  final HardwareVolumeService? hardwareVolumeService;
  final MobileNotificationService? notificationService;
  final PcOverviewController? overviewController;
  final SignalRService? signalRService;
  final CommandClient? client;
  final BiometricGuardService? guardService;

  /// Retorna o índice da aba dona de cada ação de atalho ou toque em notificação.
  static int tabIndexForShortcut(AndroidShortcutAction action) =>
      switch (action) {
        AndroidShortcutAction.captureScreen ||
        AndroidShortcutAction.wolSetup ||
        AndroidShortcutAction.openActions => 1,
        AndroidShortcutAction.deckButton => 2,
        AndroidShortcutAction.openAudio => 3,
        AndroidShortcutAction.statusPc ||
        AndroidShortcutAction.workMode ||
        AndroidShortcutAction.wakeOnLan => 0,
      };

  @override
  HomePageState createState() => HomePageState();
}

class HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final HomeController controller;
  late final bool _ownsController;
  late final AndroidShortcutService _shortcutService;
  late final HardwareVolumeService _hardwareVolumeService;
  late final MobileNotificationService _notificationService;
  final PageController _pageController = PageController();
  final ValueNotifier<AndroidShortcutRequest?> _shortcutRequestNotifier =
      ValueNotifier<AndroidShortcutRequest?>(null);
  final ValueNotifier<int> _selectedIndexNotifier = ValueNotifier<int>(0);
  final ValueNotifier<bool> _showRoutineBindingPromptNotifier =
      ValueNotifier<bool>(false);
  PcOverviewController? _ownedOverviewController;
  late final ReadonlySignal<bool> _isAuthError;
  late final ReadonlySignal<bool> _isCertMismatch;
  SystemUiMode? _lastSystemUiMode;
  bool _isForeground = true;
  bool _isCurrentRoute = true;
  bool _hardwareVolumeInterceptEnabled = false;
  void Function()? _deckOnlyCleanup;
  void Function()? _systemUiModeCleanup;
  void Function()? _ringDialogCleanup;
  bool _ringDialogOpen = false;
  StreamSubscription<AndroidShortcutRequest>? _shortcutSub;
  StreamSubscription<SharePushPayload>? _sharePushSub;
  SharePushHandler? _sharePushHandler;
  final Set<String> _inFlightSharePushIds = <String>{};
  final Map<String, BatchTransferSession> _activeBatchSessions =
      <String, BatchTransferSession>{};
  String? _openBatchSheetPushId;

  static const int _audioTabIndex = 3;
  static const int _hardwareVolumeStep = 5;

  int get selectedIndex => _selectedIndexNotifier.value;
  set selectedIndex(int value) => _selectedIndexNotifier.value = value;

  PcOverviewController get overviewController =>
      widget.overviewController ?? _ownedOverviewController!;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    controller = widget.controller ?? HomeController();
    _shortcutService =
        widget.shortcutService ?? AndroidShortcutService.instance;
    _hardwareVolumeService =
        widget.hardwareVolumeService ?? HardwareVolumeService.instance;
    _notificationService =
        widget.notificationService ?? MobileNotificationService.instance;
    if (widget.overviewController == null) {
      _ownedOverviewController = PcOverviewController(
        signalRServiceOverride: widget.signalRService,
        clientOverride: widget.client,
      );
    }
    _isAuthError = computed(() {
      final err = controller.error.value ?? '';
      return err.contains('401') || err.contains('403');
    });
    _isCertMismatch = computed(() {
      final err = controller.error.value ?? '';
      return (overviewController.signalR?.isCertMismatch.value == true) ||
          isTlsCertificateMismatchError(err);
    });
    if (!kIsWeb) {
      WidgetsBinding.instance.addObserver(this);
      _hardwareVolumeService.setVolumeKeyHandler(_handleHardwareVolumeKey);
    }
    // Modo só deck abre em tela cheia (e sai dela quando é desligado). Roda já na
    // primeira vez, com o valor carregado no startup.
    _deckOnlyCleanup = effect(() {
      final deckOnly = ThemeController.instance.deckOnly.value;
      untracked(() {
        controller.isFullscreen.value = deckOnly;
        _syncHardwareVolumeIntercept(deckOnly: deckOnly);
      });
    });
    if (!kIsWeb) {
      _systemUiModeCleanup = effect(() {
        if (_isAuthError.value) return;
        final nextMode = controller.isFullscreen.value
            ? SystemUiMode.immersiveSticky
            : SystemUiMode.edgeToEdge;
        if (_lastSystemUiMode == nextMode) return;
        _lastSystemUiMode = nextMode;
        unawaited(SystemChrome.setEnabledSystemUIMode(nextMode));
      });
    }
    // No web o foco é configurar o deck; não precisa do polling de mixer.
    if (!kIsWeb) {
      if (_ownsController) controller.startPolling();
      overviewController.initialize();
      _initAndroidBridges();
      final signalR = _resolveSignalRService();
      if (signalR != null) {
        _ringDialogCleanup = effect(() {
          final ringing = signalR.isPhoneRinging.value;
          untracked(() => _syncRingDialog(signalR, ringing));
        });
      }
    }
  }

  SignalRService? _resolveSignalRService() {
    if (widget.signalRService != null) return widget.signalRService;
    try {
      return Injector.get<SignalRService>();
    } catch (_) {
      return null;
    }
  }

  void _syncRingDialog(SignalRService signalR, bool ringing) {
    if (!mounted) return;
    if (ringing && !_ringDialogOpen) {
      _ringDialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !signalR.isPhoneRinging.value) {
          _ringDialogOpen = false;
          return;
        }
        unawaited(_showRingDialog(signalR));
      });
    } else if (!ringing && _ringDialogOpen) {
      _ringDialogOpen = false;
      Navigator.of(context, rootNavigator: true).maybePop();
    }
  }

  Future<void> _showRingDialog(SignalRService signalR) async {
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.notifications_active, size: 36),
          title: Text(tr('Encontrando este dispositivo')),
          content: Text(tr('O PC acionou o alarme deste celular.')),
          actions: [
            FilledButton.icon(
              onPressed: () {
                unawaited(signalR.stopPhoneRing());
              },
              icon: const Icon(Icons.alarm_off),
              label: Text(tr('Parar alarme')),
            ),
          ],
        ),
      );
    } finally {
      _ringDialogOpen = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (kIsWeb) return;
    _isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    _syncHardwareVolumeIntercept();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (kIsWeb) return;
    _isForeground = state == AppLifecycleState.resumed;
    _syncHardwareVolumeIntercept();
  }

  bool _shouldInterceptHardwareVolume({bool? deckOnly}) {
    final isDeckOnly = deckOnly ?? ThemeController.instance.deckOnly.value;
    return !kIsWeb &&
        _isForeground &&
        _isCurrentRoute &&
        !isDeckOnly &&
        selectedIndex == _audioTabIndex;
  }

  void _syncHardwareVolumeIntercept({bool? deckOnly}) {
    if (kIsWeb) return;
    final shouldIntercept = _shouldInterceptHardwareVolume(deckOnly: deckOnly);
    if (_hardwareVolumeInterceptEnabled == shouldIntercept) return;
    _hardwareVolumeInterceptEnabled = shouldIntercept;
    unawaited(_hardwareVolumeService.setInterceptEnabled(shouldIntercept));
  }

  void _handleHardwareVolumeKey(String direction) {
    if (!mounted || !_shouldInterceptHardwareVolume()) return;
    if (direction == 'up') {
      unawaited(controller.stepDefaultOutputVolume(_hardwareVolumeStep));
    } else if (direction == 'down') {
      unawaited(controller.stepDefaultOutputVolume(-_hardwareVolumeStep));
    }
  }

  void _initAndroidBridges() {
    _sharePushHandler = SharePushHandler(
      clientProvider: () =>
          widget.client ??
          overviewController.client ??
          Injector.get<CommandClient>(),
      notificationService: _notificationService,
    );

    _notificationService.onNotificationTap = (payload) {
      if (payload != null &&
          payload.startsWith(
            MobileNotificationService.sharePushPayloadPrefix,
          )) {
        unawaited(_handleSharePushNotification(payloadUri: payload));
        return;
      }
      _shortcutService.emitUri(
        payload ?? MobileNotificationService.statusTapPayload,
      );
    };
    _notificationService.onSharePushAction = (actionId, payload) {
      if (payload != null &&
          payload.startsWith(
            MobileNotificationService.sharePushPayloadPrefix,
          )) {
        unawaited(
          _handleSharePushNotification(payloadUri: payload, actionId: actionId),
        );
      }
    };
    unawaited(_notificationService.initialize(requestPermission: true));

    SignalRService? signalR = widget.signalRService;
    if (signalR == null) {
      try {
        signalR = Injector.get<SignalRService>();
      } catch (_) {
        signalR = null;
      }
    }
    if (signalR != null) {
      _sharePushSub = signalR.sharePushStream.listen((push) {
        if (!push.isUrl || !push.hasValidHttpUrl) return;
        unawaited(_maybeAutoOpenSharedUrl(push));
      });
    }

    _shortcutService.startListening();
    _shortcutSub = _shortcutService.requests.listen(_handleShortcutRequest);
    unawaited(_consumeInitialShortcut());
    unawaited(RoutineShortcutStore.syncAndroidWidget());
  }

  Future<void> _maybeAutoOpenSharedUrl(SharePushPayload push) async {
    final autoOpen = await SharePushHandler.isAutoOpenUrlsEnabled();
    if (!autoOpen || !mounted) return;
    await _sharePushHandler?.handleSharePush(
      push,
      actionId: MobileNotificationService.sharePushActionOpenUrl,
    );
  }

  Future<void> _handleSharePushNotification({
    required String payloadUri,
    String? actionId,
  }) async {
    final handler = _sharePushHandler;
    if (handler == null) return;

    final pushId = MobileNotificationService.parseSharePushIdFromPayload(
      payloadUri,
    );
    if (pushId != null) {
      if (_openBatchSheetPushId == pushId ||
          _inFlightSharePushIds.contains(pushId)) {
        return;
      }

      final push = _notificationService.getSharePush(pushId);
      if (push != null && push.isFileBatch) {
        final session = _activeBatchSessions.putIfAbsent(
          pushId,
          () => handler.createBatchSession(push),
        );
        _openBatchSheetPushId = pushId;
        try {
          final result = await showBatchTransferSheet(
            context: context,
            session: session,
          );
          if (session.isCompleted || session.isCancelled) {
            _activeBatchSessions.remove(pushId);
            session.dispose();
          }
          if (!mounted || result == null) return;
          _showSharePushResultSnackBar(result);
        } finally {
          if (_openBatchSheetPushId == pushId) {
            _openBatchSheetPushId = null;
          }
        }
        return;
      }
      _inFlightSharePushIds.add(pushId);
    }

    try {
      final result = await handler.handlePayloadUri(
        payloadUri: payloadUri,
        actionId: actionId,
      );
      if (!mounted) return;
      _showSharePushResultSnackBar(result);
    } finally {
      if (pushId != null) {
        _inFlightSharePushIds.remove(pushId);
      }
    }
  }

  void _showSharePushResultSnackBar(SharePushActionResult result) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final status = StatusTheme.of(context);
    final bg = result.success ? status.success : status.error;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.message,
          style: TextStyle(color: bestForegroundColor(bg)),
        ),
        backgroundColor: bg,
      ),
    );
  }

  void _openActionsTab({bool promptRoutineBinding = false}) {
    if (!mounted) return;
    if (_pageController.hasClients) {
      _pageController.jumpToPage(1);
    }
    _selectedIndexNotifier.value = 1;
    if (promptRoutineBinding) {
      _showRoutineBindingPromptNotifier.value = true;
    }
    _syncHardwareVolumeIntercept();
  }

  Future<void> _consumeInitialShortcut() async {
    final initial = await _shortcutService.consumeInitialShortcut();
    if (initial != null && mounted) {
      _handleShortcutRequest(initial);
    }
  }

  void _handleShortcutRequest(AndroidShortcutRequest request) {
    if (!mounted) return;
    final targetIndex = HomePage.tabIndexForShortcut(request.action);
    if (selectedIndex != targetIndex) {
      if (_pageController.hasClients) {
        _pageController.jumpToPage(targetIndex);
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _pageController.hasClients &&
              selectedIndex == targetIndex &&
              _pageController.page?.round() != targetIndex) {
            _pageController.jumpToPage(targetIndex);
          }
        });
      }
      _selectedIndexNotifier.value = targetIndex;
      _syncHardwareVolumeIntercept();
    }
    _shortcutRequestNotifier.value =
        request.action == AndroidShortcutAction.openAudio ? null : request;
  }

  @override
  void dispose() {
    if (!kIsWeb) {
      WidgetsBinding.instance.removeObserver(this);
      _hardwareVolumeService.setVolumeKeyHandler(null);
      if (_hardwareVolumeInterceptEnabled) {
        _hardwareVolumeInterceptEnabled = false;
        unawaited(_hardwareVolumeService.setInterceptEnabled(false));
      }
    }
    _sharePushSub?.cancel();
    for (final session in _activeBatchSessions.values) {
      session.dispose();
    }
    _activeBatchSessions.clear();
    _shortcutSub?.cancel();
    _shortcutRequestNotifier.dispose();
    _selectedIndexNotifier.dispose();
    _showRoutineBindingPromptNotifier.dispose();
    _deckOnlyCleanup?.call();
    _systemUiModeCleanup?.call();
    _ringDialogCleanup?.call();
    if (_ownsController) controller.dispose();
    _ownedOverviewController?.dispose();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // No navegador (configurador no PC), abre direto no editor de deck.
    if (kIsWeb) {
      return StreamDeckPage(onToggleFullscreen: () {}, isFullscreen: false);
    }
    final pageBody = Watch((context) {
      final deckOnly = ThemeController.instance.deckOnly.value;
      final isAuthError = _isAuthError.value;
      final isCertMismatch = _isCertMismatch.value;
      final isFullscreen = controller.isFullscreen.value;
      // 401/403 = pareamento invalido: retry so falha de novo. Oferece voltar
      // ao pareamento pra nao prender o usuario nesta tela. Outros erros (PC
      // desligado) nao bloqueiam: o deck abre com o ultimo perfil salvo.
      if (isAuthError) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  tr(
                    'O PC não reconheceu este aparelho (a chave mudou ou é de outro PC).\nPareie de novo pelo QR.',
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                TextButton.icon(
                  onPressed: () =>
                      Navigator.of(context).pushReplacementNamed('/config'),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(tr('Refazer pareamento')),
                ),
              ],
            ),
          ),
        );
      }

      final Widget content = deckOnly
          ? StreamDeckPage(
              onToggleFullscreen: controller.toggleFullscreen,
              isFullscreen: isFullscreen,
              guardService: widget.guardService,
              shortcutRequestNotifier: _shortcutRequestNotifier,
            )
          : PageView(
              controller: _pageController,
              onPageChanged: (index) {
                _selectedIndexNotifier.value = index;
                _syncHardwareVolumeIntercept();
              },
              children: [
                StatusPage(
                  controller: overviewController,
                  isFullscreen: isFullscreen,
                  onToggleFullscreen: controller.toggleFullscreen,
                  shortcutRequestNotifier: _shortcutRequestNotifier,
                  guardService: widget.guardService,
                  onOpenActionsTab: _openActionsTab,
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: _showRoutineBindingPromptNotifier,
                  builder: (context, showRoutineBindingPrompt, _) {
                    return ActionsPage(
                      controller: overviewController,
                      isFullscreen: isFullscreen,
                      onToggleFullscreen: controller.toggleFullscreen,
                      guardService: widget.guardService,
                      showRoutineBindingPrompt: showRoutineBindingPrompt,
                      onRoutineBindingPromptHandled: () {
                        if (_showRoutineBindingPromptNotifier.value &&
                            mounted) {
                          _showRoutineBindingPromptNotifier.value = false;
                        }
                      },
                      shortcutRequestNotifier: _shortcutRequestNotifier,
                    );
                  },
                ),
                StreamDeckPage(
                  onToggleFullscreen: controller.toggleFullscreen,
                  isFullscreen: isFullscreen,
                  guardService: widget.guardService,
                  shortcutRequestNotifier: _shortcutRequestNotifier,
                ),
                _HomeAudioTab(
                  controller: controller,
                  isCertMismatch: _isCertMismatch,
                ),
                ActivityPage(
                  controller: overviewController,
                  isFullscreen: isFullscreen,
                  onToggleFullscreen: controller.toggleFullscreen,
                ),
              ],
            );

      if (!isCertMismatch) return content;

      return Column(
        children: [
          SafeArea(
            bottom: false,
            child: AccessibleStatusRegion(
              announcement: tr(
                'O certificado TLS do PC mudou e não corresponde ao pareamento salvo.\nRefaça o pareamento pelo QR.',
              ),
              assertiveness: Assertiveness.assertive,
              child: MaterialBanner(
                key: const Key('tls_cert_mismatch_banner'),
                leading: Icon(
                  Icons.gpp_maybe_outlined,
                  color: Theme.of(context).colorScheme.error,
                ),
                content: Text(
                  tr(
                    'O certificado TLS do PC mudou e não corresponde ao pareamento salvo.\nRefaça o pareamento pelo QR.',
                  ),
                ),
                actions: [
                  TextButton.icon(
                    key: const Key('btn_repair_tls_mismatch'),
                    onPressed: () =>
                        Navigator.of(context).pushReplacementNamed('/config'),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(tr('Refazer pareamento')),
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: content),
        ],
      );
    });

    return _HomeChromeLayout(
      controller: controller,
      selectedIndexNotifier: _selectedIndexNotifier,
      onSelectTab: _goToTab,
      pageBody: pageBody,
    );
  }

  void _goToTab(int index) {
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
    _selectedIndexNotifier.value = index;
    _syncHardwareVolumeIntercept();
  }
}

class _HomeAudioTab extends StatelessWidget {
  const _HomeAudioTab({required this.controller, required this.isCertMismatch});

  final HomeController controller;
  final ReadonlySignal<bool> isCertMismatch;

  @override
  Widget build(BuildContext context) {
    return Watch((context) {
      final isAudioLoading =
          controller.isLoading.value &&
          controller.outputs.value.isEmpty &&
          controller.inputs.value.isEmpty;
      final err = controller.error.value ?? '';
      final certMismatch = isCertMismatch.value;
      final isFullscreen = controller.isFullscreen.value;
      return Column(
        children: [
          if (err.isNotEmpty && !certMismatch)
            AccessibleStatusRegion(
              announcement: tr(
                'O PC não respondeu. Confira se o Command está aberto nele.',
              ),
              assertiveness: Assertiveness.polite,
              child: MaterialBanner(
                leading: const Icon(Icons.wifi_off),
                content: Text(
                  tr(
                    'O PC não respondeu. Confira se o Command está aberto nele.',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: controller.refreshAudio,
                    child: Text(tr('Tentar novamente')),
                  ),
                ],
              ),
            ),
          Expanded(
            child: isAudioLoading
                ? SectionStateView(
                    kind: SectionStateKind.loading,
                    title: tr('Carregando mixer de áudio...'),
                  )
                : AudioPage(
                    controller: controller,
                    isFullscreen: isFullscreen,
                    onToggleFullscreen: controller.toggleFullscreen,
                  ),
          ),
        ],
      );
    });
  }
}

class _HomeChromeLayout extends StatelessWidget {
  const _HomeChromeLayout({
    required this.controller,
    required this.selectedIndexNotifier,
    required this.onSelectTab,
    required this.pageBody,
  });

  final HomeController controller;
  final ValueNotifier<int> selectedIndexNotifier;
  final ValueChanged<int> onSelectTab;
  final Widget pageBody;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final compactLandscape = size.width > size.height && size.height < 600;
    final compactRail = size.height < 420 || textScale > 1.15;
    final destinationPadding = compactRail
        ? const EdgeInsets.symmetric(vertical: 2)
        : null;

    NavigationRailDestination railDestination({
      required IconData icon,
      required IconData selectedIcon,
      required String label,
    }) {
      return NavigationRailDestination(
        padding: destinationPadding,
        icon: Tooltip(message: label, child: Icon(icon)),
        selectedIcon: Tooltip(message: label, child: Icon(selectedIcon)),
        label: Text(label),
      );
    }

    return Scaffold(
      body: compactLandscape
          ? Row(
              children: [
                Watch((context) {
                  if (controller.isFullscreen.value ||
                      ThemeController.instance.deckOnly.value) {
                    return const SizedBox.shrink();
                  }
                  return ValueListenableBuilder<int>(
                    valueListenable: selectedIndexNotifier,
                    builder: (context, selectedIndex, _) {
                      return SafeArea(
                        right: false,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            return SingleChildScrollView(
                              key: const Key('home_navigation_rail_scroll'),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: constraints.maxHeight,
                                ),
                                child: IntrinsicHeight(
                                  child: NavigationRail(
                                    selectedIndex: selectedIndex,
                                    onDestinationSelected: onSelectTab,
                                    minWidth: compactRail ? 64 : null,
                                    labelType: compactRail
                                        ? NavigationRailLabelType.selected
                                        : NavigationRailLabelType.all,
                                    destinations: [
                                      railDestination(
                                        icon: Icons.home_outlined,
                                        selectedIcon: Icons.home,
                                        label: tr('Início'),
                                      ),
                                      railDestination(
                                        icon: Icons.bolt_outlined,
                                        selectedIcon: Icons.bolt,
                                        label: tr('Ações'),
                                      ),
                                      railDestination(
                                        icon: Icons.grid_view,
                                        selectedIcon: Icons.grid_view_rounded,
                                        label: 'Deck',
                                      ),
                                      railDestination(
                                        icon: Icons.volume_up_outlined,
                                        selectedIcon: Icons.volume_up,
                                        label: tr('Áudio'),
                                      ),
                                      railDestination(
                                        icon: Icons.timeline_outlined,
                                        selectedIcon: Icons.timeline,
                                        label: tr('Atividade'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      );
                    },
                  );
                }),
                Expanded(child: pageBody),
              ],
            )
          : pageBody,
      bottomNavigationBar: compactLandscape
          ? null
          : Watch((context) {
              if (controller.isFullscreen.value ||
                  ThemeController.instance.deckOnly.value) {
                return const SizedBox.shrink();
              }
              return ValueListenableBuilder<int>(
                valueListenable: selectedIndexNotifier,
                builder: (context, selectedIndex, _) {
                  return BottomNavigationBar(
                    type: BottomNavigationBarType.fixed,
                    items: <BottomNavigationBarItem>[
                      BottomNavigationBarItem(
                        icon: const Icon(Icons.home_outlined),
                        activeIcon: const Icon(Icons.home),
                        label: tr('Início'),
                      ),
                      BottomNavigationBarItem(
                        icon: const Icon(Icons.bolt_outlined),
                        activeIcon: const Icon(Icons.bolt),
                        label: tr('Ações'),
                      ),
                      const BottomNavigationBarItem(
                        icon: Icon(Icons.grid_view),
                        activeIcon: Icon(Icons.grid_view_rounded),
                        label: 'Deck',
                      ),
                      BottomNavigationBarItem(
                        icon: const Icon(Icons.volume_up_outlined),
                        activeIcon: const Icon(Icons.volume_up),
                        label: tr('Áudio'),
                      ),
                      BottomNavigationBarItem(
                        icon: const Icon(Icons.timeline_outlined),
                        activeIcon: const Icon(Icons.timeline),
                        label: tr('Atividade'),
                      ),
                    ],
                    currentIndex: selectedIndex,
                    onTap: onSelectTab,
                  );
                },
              );
            }),
    );
  }
}
