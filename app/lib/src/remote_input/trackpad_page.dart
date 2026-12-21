import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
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
  late final TrackpadGestureController _gestureController;
  late final TrackpadKeyboardController _keyboardController;
  late final Listenable _controllersListenable;

  PageRoute<dynamic>? _route;
  bool _createdLocalController = false;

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

    _gestureController = TrackpadGestureController(
      onMouseMove: _sessionCoordinator.sendMouseMove,
      onMouseScroll: _sessionCoordinator.sendMouseScroll,
      onMouseClick: _sessionCoordinator.sendMouseClick,
      onDirectTap: _sessionCoordinator.sendDirectMouseClick,
      isInputBlocked: () => _sessionCoordinator.isInputBlocked,
      getAspectRatio: () => _streamController.aspectRatio,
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
    _sessionCoordinator.dispose();
    if (_createdLocalController) {
      _streamController.dispose();
    }
    super.dispose();
  }

  void _handleFeedback(TrackpadFeedbackMessage feedback) {
    if (!mounted) return;
    final colors = CommandColors.of(context);
    final isWarning = feedback.severity == TrackpadFeedbackSeverity.warning;
    final messenger = ScaffoldMessenger.of(context);
    if (feedback.replaceCurrent) {
      messenger.removeCurrentSnackBar();
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          feedback.message,
          style: TextStyle(
            color: isWarning ? colors.onWarning : colors.onDanger,
          ),
        ),
        backgroundColor: isWarning ? colors.warning : colors.danger,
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

  Widget _buildKeyboardPanel({bool wrapShortcuts = false}) {
    if (!_keyboardController.showPanel) return const SizedBox.shrink();
    return TrackpadKeyboardPanel(
      controller: _keyboardController,
      wrapShortcuts: wrapShortcuts,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controllersListenable,
      builder: (context, _) {
        final colors = CommandColors.of(context);
        final streamEnabled = _sessionCoordinator.streamEnabled;
        final directTouchMode = _gestureController.directTouchMode;
        final showKeyboardPanel = _keyboardController.showPanel;

        return Scaffold(
          backgroundColor: colors.canvas,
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
            onSelectPc: (pc) => unawaited(_sessionCoordinator.switchPc(pc)),
            onSelectDisplay: (display) => _sessionCoordinator.selectDisplay(display.id),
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
                        streamEnabled: streamEnabled,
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
