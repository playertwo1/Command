import 'dart:async';
import 'dart:convert';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:command/src/remote_input/presenter_page.dart';
import 'package:command/src/remote_input/trackpad_bottom_actions.dart';
import 'package:command/src/remote_input/trackpad_gesture_controller.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:command/src/remote_input/trackpad_keyboard_panel.dart';
import 'package:command/src/remote_input/trackpad_session_coordinator.dart';
import 'package:command/src/remote_input/trackpad_surface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

export 'trackpad_keyboard_panel.dart' show KeyboardInputMode;
export 'trackpad_session_coordinator.dart' show RemoteInputStatus;

final trackpadRouteObserver = RouteObserver<PageRoute<dynamic>>();

class _TrackpadOrientation {
  static Object? _owner;
  static bool _updating = false;
  static bool _dirty = false;

  static void update(Object owner, bool visible) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!visible && _owner != owner) return;
    _owner = visible ? owner : null;
    _dirty = true;
    if (_updating) return;
    _updating = true;
    unawaited(_drain());
  }

  static Future<void> _drain() async {
    try {
      while (_dirty) {
        _dirty = false;
        final target = _owner == null
            ? const <DeviceOrientation>[] // Command's default: use the platform orientation policy.
            : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight];
        try {
          await SystemChrome.setPreferredOrientations(target);
        } on PlatformException {
          // The responsive layout also works when the platform denies rotation.
        }
      }
    } finally {
      _updating = false;
    }
  }
}

/// Tela de Controle Remoto via Trackpad e Teclado Virtual (Fase R1 + R3 Live Screen).
class TrackpadPage extends StatefulWidget {
  final CommandClient? client;
  final SavedPc? initialPc;
  final List<SavedPc>? availablePcs;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final DesktopStreamController? streamController;

  const TrackpadPage({
    super.key,
    this.client,
    this.initialPc,
    this.availablePcs,
    this.clientForPc,
    this.streamController,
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
  late final Listenable _controllersListenable;

  PageRoute<dynamic>? _route;
  bool _createdLocalController = false;
  bool _clipboardBusy = false;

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

    _controllersListenable = Listenable.merge([
      _sessionCoordinator,
      _gestureController,
      _keyboardController,
    ]);

    unawaited(_sessionCoordinator.bootstrapAndStartSession());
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

  @override
  void didPush() => _TrackpadOrientation.update(this, _route?.isCurrent ?? false);

  @override
  void didPopNext() => _TrackpadOrientation.update(this, true);

  @override
  void didPushNext() {
    unawaited(_gestureController.releaseDragLockIfActive());
    _TrackpadOrientation.update(this, false);
  }

  @override
  void didPop() {
    unawaited(_gestureController.releaseDragLockIfActive());
    _TrackpadOrientation.update(this, false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_gestureController.releaseDragLockIfActive());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    trackpadRouteObserver.unsubscribe(this);
    _TrackpadOrientation.update(this, false);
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
    try {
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
      _showClipboardSnackBar(tr('O texto excede o limite de 64 KiB.'));
    } on ClipboardUnauthorizedException {
      _showClipboardSnackBar(
        tr('Permissão expirada. Confira o pareamento com o PC.'),
      );
    } catch (_) {
      _showClipboardSnackBar(
        tr('Não foi possível enviar o texto para o PC. Confira a conexão.'),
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
      if (!payload.hasText || payload.text == null || payload.text!.isEmpty) {
        _showClipboardSnackBar(
          tr('A área de transferência do PC não contém texto.'),
        );
        return;
      }
      await Clipboard.setData(ClipboardData(text: payload.text!));
      _showClipboardSnackBar(
        tr('Texto do PC copiado: "{preview}"', {
          'preview': _clipboardPreview(payload.text!),
        }),
        isSuccess: true,
      );
    } on ClipboardTooLargeException {
      _showClipboardSnackBar(
        tr('A área de transferência do PC excede o limite de 64 KiB.'),
      );
    } on ClipboardUnauthorizedException {
      _showClipboardSnackBar(
        tr('Permissão expirada. Confira o pareamento com o PC.'),
      );
    } catch (_) {
      _showClipboardSnackBar(
        tr('Não foi possível ler a área de transferência do PC. Confira a conexão.'),
      );
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Widget _buildKeyboardPanel({bool wrapShortcuts = false}) {
    if (!_keyboardController.showPanel) return const SizedBox.shrink();
    return TrackpadKeyboardPanel(
      controller: _keyboardController,
      wrapShortcuts: wrapShortcuts,
      onSendClipboard: _sendClipboardToPc,
      onPullClipboard: _pullPcClipboard,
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

        return Scaffold(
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
            onSelectPreset: _sessionCoordinator.setStreamPreset,
            onToggleStream: _sessionCoordinator.toggleStream,
            onToggleInputMode: _gestureController.toggleDirectTouchMode,
            onOpenPresenter: () => unawaited(_openPresenter()),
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
                final sideKeyboard = showKeyboardPanel &&
                    (constraints.maxWidth >= 600 || constraints.maxHeight < 300);
                final trackpad = Column(
                  children: [
                    if (_sessionCoordinator.shouldShowStatusBanner)
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.32),
                        child: SingleChildScrollView(
                          child: TrackpadErrorBanner(
                            status: _sessionCoordinator.status,
                            statusMessage: _sessionCoordinator.statusMessage,
                            visible: _sessionCoordinator.shouldShowStatusBanner,
                            onReconnect: () => unawaited(_sessionCoordinator.startSession()),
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
                        onPointerScroll: _sessionCoordinator.sendMouseScroll,
                        onMouseClick: (button, {action = 'click'}) => unawaited(
                          _sessionCoordinator.sendMouseClick(button, action: action),
                        ),
                      ),
                    ),
                    if (!sideKeyboard && showKeyboardPanel)
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.45),
                        child: SingleChildScrollView(child: _buildKeyboardPanel()),
                      ),
                    if (constraints.maxHeight >= 100)
                      TrackpadBottomActions(
                        showKeyboardPanel: showKeyboardPanel,
                        isDragLocked: _gestureController.isDragLocked,
                        onLeftClick: _gestureController.handleLeftButtonTap,
                        onToggleDragLock: () => unawaited(_gestureController.toggleDragLock()),
                        onMiddleClick: () => unawaited(_sessionCoordinator.sendMouseClick('middle')),
                        onRightClick: () => unawaited(_sessionCoordinator.sendMouseClick('right')),
                        onToggleKeyboard: _keyboardController.togglePanel,
                        onScroll: _sessionCoordinator.sendMouseScroll,
                      ),
                  ],
                );
                if (!sideKeyboard) return trackpad;

                return Row(
                  children: [
                    Expanded(child: trackpad),
                    SizedBox(
                      width: (constraints.maxWidth * 0.42).clamp(0.0, 360.0),
                      child: SingleChildScrollView(
                        child: _buildKeyboardPanel(wrapShortcuts: constraints.maxHeight >= 360),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
