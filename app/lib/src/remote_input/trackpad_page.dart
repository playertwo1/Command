import 'dart:async';
import 'dart:convert';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:command/src/remote_input/clipboard_history_sheet.dart';
import 'package:command/src/remote_input/presenter_gyro_controller.dart';
import 'package:command/src/remote_input/presenter_page.dart';
import 'package:command/src/remote_input/presenter_platform_controls.dart';
import 'package:command/src/remote_input/trackpad_bottom_actions.dart';
import 'package:command/src/remote_input/trackpad_gesture_controller.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:command/src/remote_input/trackpad_keyboard_panel.dart';
import 'package:command/src/remote_input/trackpad_session_coordinator.dart';
import 'package:command/src/remote_input/trackpad_settings.dart';
import 'package:command/src/remote_input/trackpad_settings_sheet.dart';
import 'package:command/src/remote_input/trackpad_surface.dart';
import 'package:command/src/services/clipboard_media_channel.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';

export 'trackpad_keyboard_panel.dart' show KeyboardInputMode;
export 'trackpad_session_coordinator.dart' show RemoteInputStatus;

final trackpadRouteObserver = RouteObserver<PageRoute<dynamic>>();

class _ToggleDragLockIntent extends Intent {
  const _ToggleDragLockIntent();
}

/// Tela de Controle Remoto via Trackpad e Teclado Virtual (Fase R1 + R3 Live Screen).
class TrackpadPage extends StatefulWidget {
  final CommandClient? client;
  final SavedPc? initialPc;
  final List<SavedPc>? availablePcs;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final DesktopStreamController? streamController;
  final TrackpadSettingsStore? settingsStore;
  final Stream<GyroscopeEvent> Function()? gyroStreamFactory;
  final Future<bool?> Function()? checkHardwareGyroscope;
  final bool? initialGyroAvailability;

  const TrackpadPage({
    super.key,
    this.client,
    this.initialPc,
    this.availablePcs,
    this.clientForPc,
    this.streamController,
    this.settingsStore,
    this.gyroStreamFactory,
    this.checkHardwareGyroscope,
    this.initialGyroAvailability,
  });

  @override
  State<TrackpadPage> createState() => _TrackpadPageState();
}

class _TrackpadPageState extends State<TrackpadPage>
    with RouteAware, WidgetsBindingObserver {
  late final DesktopStreamController _streamController;
  late final TrackpadSessionCoordinator _sessionCoordinator;
  late final LiveScreenViewportController _viewportController;
  late final TrackpadGestureController _gestureController;
  late final TrackpadKeyboardController _keyboardController;
  late final TrackpadSettingsStore _settingsStore;
  late final PresenterPlatformControls _platformControls;
  late final PresenterGyroController _gyroController;
  late final Listenable _controllersListenable;

  PageRoute<dynamic>? _route;
  bool _createdLocalController = false;
  bool _clipboardBusy = false;
  bool _routePaused = false;
  bool _appPaused = false;
  bool _syncingGyro = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.streamController != null) {
      _streamController = widget.streamController!;
    } else {
      _streamController = DesktopStreamController(
        initialPreset: StreamQualityPreset.fluid,
        decodePreview: true,
      );
      _createdLocalController = true;
    }

    _sessionCoordinator = TrackpadSessionCoordinator(
      client: widget.client,
      initialPc: widget.initialPc,
      availablePcs: widget.availablePcs,
      clientForPc: widget.clientForPc,
      streamController: _streamController,
      onFeedback: _handleFeedback,
      onInputBlocked: () => _gestureController.clearDragLockState(),
    );

    _viewportController = LiveScreenViewportController();

    _gestureController = TrackpadGestureController(
      onMouseMove: _sessionCoordinator.sendMouseMove,
      onMouseScroll: _sessionCoordinator.sendMouseScroll,
      onMouseClick: _sessionCoordinator.sendMouseClick,
      onDirectTap: _sessionCoordinator.sendDirectMouseClick,
      isInputBlocked: () => _sessionCoordinator.isInputBlocked,
      getAspectRatio: () => _streamController.aspectRatio,
      viewportController: _viewportController,
    );

    _keyboardController = TrackpadKeyboardController(
      isInputBlocked: () => _sessionCoordinator.isInputBlocked,
      onSendKey: _sessionCoordinator.sendKey,
      onEnqueueText: _sessionCoordinator.enqueueText,
      onSendComposeText: _sessionCoordinator.sendText,
      onResetQueue: _sessionCoordinator.resetKeyboardQueue,
    );

    _settingsStore = widget.settingsStore ?? const TrackpadSettingsStore();
    _platformControls = PresenterPlatformControls();
    _gyroController = PresenterGyroController(
      onMove: _sessionCoordinator.sendMouseMove,
      isInputBlocked: () => _sessionCoordinator.isInputBlocked,
      gyroStreamFactory: widget.gyroStreamFactory,
      checkHardwareGyroscope:
          widget.checkHardwareGyroscope ?? _platformControls.hasGyroscope,
      initialAvailability: widget.initialGyroAvailability,
    );

    _sessionCoordinator.addListener(_syncGyroAirMouse);
    _gestureController.addListener(_syncGyroAirMouse);
    _gyroController.addListener(_syncGyroAirMouse);

    _controllersListenable = Listenable.merge([
      _sessionCoordinator,
      _gestureController,
      _keyboardController,
      _gyroController,
    ]);

    unawaited(_gyroController.probeAvailability());
    unawaited(_loadTrackpadSettings());
    unawaited(_sessionCoordinator.bootstrapAndStartSession());
  }

  void _syncGyroAirMouse() {
    if (_syncingGyro || !mounted) return;
    _syncingGyro = true;
    try {
      final settings = _gestureController.settings;
      _gyroController.setSensitivity(
        PresenterGyroController.defaultSensitivity * settings.gyroSensitivity,
      );
      final shouldPoint =
          !_routePaused &&
          !_appPaused &&
          _gyroController.isAvailable &&
          settings.gyroMouseEnabled &&
          !_sessionCoordinator.isInputBlocked &&
          _gestureController.pointerCount == 0;
      if (shouldPoint) {
        if (!_gyroController.isPointing) {
          _gyroController.startPointing();
        }
      } else if (_gyroController.isPointing) {
        _gyroController.stopPointing();
      }
    } finally {
      _syncingGyro = false;
    }
  }

  void _toggleGyroMouse() {
    final current = _gestureController.settings;
    _updateTrackpadSettings(
      current.copyWith(gyroMouseEnabled: !current.gyroMouseEnabled),
    );
  }

  Future<void> _loadTrackpadSettings() async {
    final loaded = await _settingsStore.load();
    if (!mounted) return;
    _gestureController.setSettings(loaded);
    _syncGyroAirMouse();
  }

  void _updateTrackpadSettings(TrackpadSettings updated) {
    _gestureController.setSettings(updated);
    _syncGyroAirMouse();
    unawaited(_settingsStore.save(updated));
  }

  Future<void> _resetTrackpadSettings() async {
    final defaults = await _settingsStore.reset();
    if (!mounted) return;
    _gestureController.setSettings(defaults);
    _syncGyroAirMouse();
  }

  Future<void> _openTrackpadSettings() {
    return showTrackpadSettingsSheet(
      context: context,
      initialSettings: _gestureController.settings,
      onChanged: _updateTrackpadSettings,
      onReset: _resetTrackpadSettings,
      gyroAvailable: _gyroController.isAvailable,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _route) {
      trackpadRouteObserver.unsubscribe(this);
      _route = route;
      trackpadRouteObserver.subscribe(this, route);
    }
  }

  static const Map<ShortcutActivator, Intent> _pageShortcuts = {
    SingleActivator(LogicalKeyboardKey.keyD, control: true, shift: true):
        _ToggleDragLockIntent(),
    SingleActivator(LogicalKeyboardKey.keyD, meta: true, shift: true):
        _ToggleDragLockIntent(),
  };

  @override
  void didPushNext() {
    _routePaused = true;
    _gyroController.stopPointing();
    unawaited(_gestureController.releaseDragLockIfActive());
  }

  @override
  void didPopNext() {
    _routePaused = false;
    _syncGyroAirMouse();
  }

  @override
  void didPop() {
    _routePaused = true;
    _gyroController.stopPointing();
    unawaited(_gestureController.releaseDragLockIfActive());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _appPaused = true;
      _gyroController.stopPointing();
      unawaited(_gestureController.releaseDragLockIfActive());
    } else if (state == AppLifecycleState.resumed) {
      _appPaused = false;
      _syncGyroAirMouse();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    trackpadRouteObserver.unsubscribe(this);
    _sessionCoordinator.removeListener(_syncGyroAirMouse);
    _gestureController.removeListener(_syncGyroAirMouse);
    _gyroController.removeListener(_syncGyroAirMouse);
    _gyroController.dispose();
    _platformControls.dispose();
    _gestureController.clearDragLockState();
    _keyboardController.dispose();
    _gestureController.dispose();
    _viewportController.dispose();
    _sessionCoordinator.dispose();
    if (_createdLocalController) {
      _streamController.dispose();
    }
    super.dispose();
  }

  void _handleFeedback(TrackpadFeedbackMessage feedback) {
    if (!mounted) return;
    final cmd = CommandTheme.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (feedback.replaceCurrent) {
      messenger.removeCurrentSnackBar();
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(feedback.message),
        backgroundColor: feedback.severity == TrackpadFeedbackSeverity.warning
            ? cmd.warning
            : cmd.danger,
      ),
    );
  }

  Future<void> _openPresenter() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PresenterPage(
          client: _sessionCoordinator.client,
          initialPc: _sessionCoordinator.activePc,
          availablePcs: _sessionCoordinator.availablePcs,
          clientForPc: widget.clientForPc,
        ),
      ),
    );
    if (mounted) {
      unawaited(_sessionCoordinator.startSession());
    }
  }

  String _clipboardPreview(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.length <= 48) return compact;
    return '${compact.substring(0, 48)}…';
  }

  void _showClipboardSnackBar(String message, {bool isSuccess = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isSuccess ? StatusTheme.of(context).success : null,
      ),
    );
  }

  Future<void> _sendClipboardToPc() async {
    final client = _sessionCoordinator.client;
    if (_clipboardBusy || client == null) return;
    setState(() => _clipboardBusy = true);
    var sendingImage = false;
    try {
      final image = await ClipboardMediaChannel.instance.readClipboardImage();
      if (image != null && image.bytes.isNotEmpty) {
        sendingImage = true;
        final normalizedMime = normalizeAllowedClipboardImageMimeType(
          image.mimeType,
        );
        if (normalizedMime == null) {
          _showClipboardSnackBar(
            tr('Formato de imagem da área de transferência não suportado.'),
          );
          return;
        }
        if (image.bytes.length > kMaxClipboardImageBytes) {
          _showClipboardSnackBar(tr('A imagem excede o limite de 10 MiB.'));
          return;
        }
        await client.setClipboardImage(image.bytes, mimeType: normalizedMime);
        final sizeKb = (image.bytes.length / 1024).ceil();
        _showClipboardSnackBar(
          tr('Imagem enviada para o PC ({size} KiB).', {'size': '$sizeKb'}),
          isSuccess: true,
        );
        return;
      }

      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (text == null || text.isEmpty) {
        _showClipboardSnackBar(
          tr('A área de transferência deste dispositivo está vazia.'),
        );
        return;
      }
      if (utf8.encode(text).length > kMaxClipboardUtf8Bytes) {
        _showClipboardSnackBar(tr('O texto excede o limite de 64 KiB.'));
        return;
      }
      await client.setClipboardText(text);
      _showClipboardSnackBar(
        tr('Área de transferência enviada para o PC ({chars} caracteres).', {
          'chars': '${text.length}',
        }),
        isSuccess: true,
      );
    } on ClipboardTooLargeException {
      _showClipboardSnackBar(
        sendingImage
            ? tr('A imagem excede o limite de 10 MiB.')
            : tr('O texto excede o limite de 64 KiB.'),
      );
    } on ClipboardUnsupportedMediaTypeException {
      _showClipboardSnackBar(
        tr('Formato de imagem da área de transferência não suportado.'),
      );
    } on ClipboardUnauthorizedException {
      _showClipboardSnackBar(
        tr('Permissão expirada. Confira o pareamento com o PC.'),
      );
    } catch (_) {
      _showClipboardSnackBar(
        sendingImage
            ? tr(
                'Não foi possível enviar a imagem para o PC. Confira a conexão.',
              )
            : tr(
                'Não foi possível enviar o texto para o PC. Confira a conexão.',
              ),
      );
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Future<void> _pullPcClipboard() async {
    final client = _sessionCoordinator.client;
    if (_clipboardBusy || client == null) return;
    setState(() => _clipboardBusy = true);
    try {
      final payload = await client.getClipboardText();
      if (payload.hasText && payload.text != null && payload.text!.isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: payload.text!));
        _showClipboardSnackBar(
          tr('Texto do PC copiado: "{preview}"', {
            'preview': _clipboardPreview(payload.text!),
          }),
          isSuccess: true,
        );
        return;
      }

      final imagePayload = await client.getClipboardImage();
      if (imagePayload != null && imagePayload.bytes.isNotEmpty) {
        final ok = await ClipboardMediaChannel.instance.writeClipboardImage(
          imagePayload.bytes,
          mimeType: imagePayload.mimeType,
        );
        if (ok) {
          _showClipboardSnackBar(
            tr('Imagem do PC copiada para este dispositivo.'),
            isSuccess: true,
          );
        } else {
          _showClipboardSnackBar(
            tr('Não foi possível copiar a imagem neste dispositivo.'),
          );
        }
        return;
      }

      _showClipboardSnackBar(
        tr('A área de transferência do PC não contém texto nem imagem.'),
      );
    } on ClipboardTooLargeException {
      _showClipboardSnackBar(
        tr('A área de transferência do PC excede o limite permitido.'),
      );
    } on ClipboardUnauthorizedException {
      _showClipboardSnackBar(
        tr('Permissão expirada. Confira o pareamento com o PC.'),
      );
    } catch (_) {
      _showClipboardSnackBar(
        tr(
          'Não foi possível ler a área de transferência do PC. Confira a conexão.',
        ),
      );
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Future<void> _openClipboardHistory() async {
    final client = _sessionCoordinator.client;
    if (_clipboardBusy || client == null) return;
    await showClipboardHistorySheet(
      context: context,
      client: client,
      onFeedback: _showClipboardSnackBar,
    );
  }

  Widget _buildKeyboardPanel({bool wrapShortcuts = false}) {
    if (!_keyboardController.showPanel) return const SizedBox.shrink();
    return TrackpadKeyboardPanel(
      controller: _keyboardController,
      wrapShortcuts: wrapShortcuts,
      onSendClipboard: _sendClipboardToPc,
      onPullClipboard: _pullPcClipboard,
      onOpenClipboardHistory: () => unawaited(_openClipboardHistory()),
      clipboardEnabled: !_clipboardBusy && _sessionCoordinator.client != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controllersListenable,
      builder: (context, _) {
        final streamEnabled = _sessionCoordinator.streamEnabled;
        final directTouchMode = _gestureController.directTouchMode;
        final showKeyboardPanel = _keyboardController.showPanel;

        return ViewportZoomShortcuts(
          enabled: streamEnabled || _viewportController.isZoomed,
          wrapWithFocus: false,
          onZoomIn: _viewportController.zoomIn,
          onZoomOut: _viewportController.zoomOut,
          onZoomReset: _viewportController.reset,
          child: Shortcuts(
            shortcuts: _pageShortcuts,
            child: Actions(
              actions: <Type, Action<Intent>>{
                _ToggleDragLockIntent: CallbackAction<_ToggleDragLockIntent>(
                  onInvoke: (_) {
                    unawaited(_gestureController.toggleDragLock());
                    return null;
                  },
                ),
              },
              child: Focus(
                autofocus: true,
                skipTraversal: true,
                child: Scaffold(
                  backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                  appBar: TrackpadAppBar(
                    streamEnabled: streamEnabled,
                    directTouchMode: directTouchMode,
                    streamPreset: _streamController.preset,
                    activePc: _sessionCoordinator.activePc,
                    availablePcs: _sessionCoordinator.availablePcs,
                    displays: _sessionCoordinator.displays,
                    selectedDisplayId: _sessionCoordinator.selectedDisplayId,
                    status: _sessionCoordinator.status,
                    announceStatus: !_sessionCoordinator.shouldShowStatusBanner,
                    onSelectPreset: _sessionCoordinator.setStreamPreset,
                    onToggleStream: _sessionCoordinator.toggleStream,
                    onToggleInputMode: _gestureController.toggleDirectTouchMode,
                    onOpenPresenter: () => unawaited(_openPresenter()),
                    onOpenTrackpadSettings: () =>
                        unawaited(_openTrackpadSettings()),
                    gyroAvailable: _gyroController.isAvailable,
                    gyroMouseEnabled:
                        _gestureController.settings.gyroMouseEnabled,
                    onToggleGyroMouse: _toggleGyroMouse,
                    onSelectPc: (pc) {
                      _viewportController.reset();
                      unawaited(_sessionCoordinator.switchPc(pc));
                    },
                    onSelectDisplay: (display) {
                      _viewportController.reset();
                      _sessionCoordinator.selectDisplay(display.id);
                    },
                  ),
                  body: SafeArea(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final sideKeyboard =
                            showKeyboardPanel &&
                            (constraints.maxWidth >= 600 ||
                                constraints.maxHeight < 300);
                        final trackpad = Column(
                          children: [
                            if (_sessionCoordinator.shouldShowStatusBanner)
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: constraints.maxHeight * 0.32,
                                ),
                                child: SingleChildScrollView(
                                  child: TrackpadErrorBanner(
                                    status: _sessionCoordinator.status,
                                    statusMessage:
                                        _sessionCoordinator.statusMessage,
                                    visible: _sessionCoordinator
                                        .shouldShowStatusBanner,
                                    onReconnect: () => unawaited(
                                      _sessionCoordinator.startSession(),
                                    ),
                                  ),
                                ),
                              ),
                            Expanded(
                              child: TrackpadSurface(
                                streamController: _streamController,
                                gestureController: _gestureController,
                                viewportController: _viewportController,
                                streamEnabled: streamEnabled,
                                targetId: _sessionCoordinator.activePc?.id,
                                canMarkRendered: () =>
                                    mounted &&
                                    _sessionCoordinator.streamEnabled &&
                                    (_route?.isCurrent ?? true),
                                onPointerScroll:
                                    _sessionCoordinator.sendMouseScroll,
                                onMouseClick: (button, {action = 'click'}) =>
                                    unawaited(
                                      _sessionCoordinator.sendMouseClick(
                                        button,
                                        action: action,
                                      ),
                                    ),
                              ),
                            ),
                            if (!sideKeyboard && showKeyboardPanel)
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: constraints.maxHeight * 0.45,
                                ),
                                child: SingleChildScrollView(
                                  child: _buildKeyboardPanel(),
                                ),
                              ),
                            if (constraints.maxHeight >= 100)
                              TrackpadBottomActions(
                                showKeyboardPanel: showKeyboardPanel,
                                isDragLocked: _gestureController.isDragLocked,
                                directTouchMode: directTouchMode,
                                onLeftClick:
                                    _gestureController.handleLeftButtonTap,
                                onToggleDragLock: () => unawaited(
                                  _gestureController.toggleDragLock(),
                                ),
                                onMiddleClick: () => unawaited(
                                  _sessionCoordinator.sendMouseClick('middle'),
                                ),
                                onRightClick: () => unawaited(
                                  _sessionCoordinator.sendMouseClick('right'),
                                ),
                                onToggleKeyboard:
                                    _keyboardController.togglePanel,
                                onScroll: _sessionCoordinator.sendMouseScroll,
                              ),
                          ],
                        );
                        if (!sideKeyboard) return trackpad;

                        return Row(
                          children: [
                            Expanded(child: trackpad),
                            SizedBox(
                              width: (constraints.maxWidth * 0.42).clamp(
                                0.0,
                                360.0,
                              ),
                              child: SingleChildScrollView(
                                child: _buildKeyboardPanel(
                                  wrapShortcuts: constraints.maxHeight >= 360,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
