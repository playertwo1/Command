import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/presenter_gyro_controller.dart';
import 'package:command/src/remote_input/presenter_platform_controls.dart';
import 'package:command/src/remote_input/presenter_timer_controller.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:command/src/remote_input/trackpad_session_coordinator.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// Allowlisted keys sent by [PresenterPage] via `POST /api/v1/input/key`.
abstract final class PresenterKeys {
  static const String nextSlide = 'PgDn';
  static const String previousSlide = 'PgUp';
  static const String startFromBeginning = 'F5';
  static const String startFromCurrent = 'Shift+F5';
  static const String blankScreen = 'B';
  static const String endSlideshow = 'Esc';
}

/// Dedicated portrait-friendly presenter mode with large haptic slide buttons,
/// slideshow actions, elapsed timer, Android keep-awake + volume-key navigation,
/// and hold-to-point gyroscope pointer.
class PresenterPage extends StatefulWidget {
  final CommandClient? client;
  final SavedPc? initialPc;
  final List<SavedPc>? availablePcs;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final DesktopStreamController? streamController;
  final PresenterPlatformControls? platformControls;
  final PresenterTimerController? timerController;
  final PresenterGyroController? gyroController;
  final Stream<GyroscopeEvent> Function()? gyroStreamFactory;
  final bool? initialGyroAvailability;

  const PresenterPage({
    super.key,
    this.client,
    this.initialPc,
    this.availablePcs,
    this.clientForPc,
    this.streamController,
    this.platformControls,
    this.timerController,
    this.gyroController,
    this.gyroStreamFactory,
    this.initialGyroAvailability,
  });

  @override
  State<PresenterPage> createState() => _PresenterPageState();
}

class _PresenterPageState extends State<PresenterPage>
    with WidgetsBindingObserver, RouteAware {
  late final DesktopStreamController _streamController;
  late final TrackpadSessionCoordinator _sessionCoordinator;
  late final PresenterPlatformControls _platformControls;
  late final PresenterTimerController _timerController;
  late final PresenterGyroController _gyroController;

  PageRoute<dynamic>? _route;
  bool _ownsStreamController = false;
  bool _ownsPlatformControls = false;
  bool _ownsTimerController = false;
  bool _ownsGyroController = false;
  bool _platformActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (widget.streamController != null) {
      _streamController = widget.streamController!;
    } else {
      _streamController = DesktopStreamController(
        initialPreset: StreamQualityPreset.fluid,
        decodePreview: false,
      );
      _ownsStreamController = true;
    }

    _sessionCoordinator = TrackpadSessionCoordinator(
      client: widget.client,
      initialPc: widget.initialPc,
      availablePcs: widget.availablePcs,
      clientForPc: widget.clientForPc,
      streamController: _streamController,
      initialStreamEnabled: false,
      onFeedback: _handleFeedback,
    );

    if (widget.platformControls != null) {
      _platformControls = widget.platformControls!;
    } else {
      _platformControls = PresenterPlatformControls();
      _ownsPlatformControls = true;
    }
    _platformControls.setVolumeKeyHandler(_handleVolumeKey);

    if (widget.timerController != null) {
      _timerController = widget.timerController!;
    } else {
      _timerController = PresenterTimerController();
      _ownsTimerController = true;
    }

    if (widget.gyroController != null) {
      _gyroController = widget.gyroController!;
    } else {
      _gyroController = PresenterGyroController(
        onMove: _sessionCoordinator.sendMouseMove,
        isInputBlocked: () => _sessionCoordinator.isInputBlocked,
        gyroStreamFactory: widget.gyroStreamFactory,
        checkHardwareGyroscope: _platformControls.hasGyroscope,
        initialAvailability: widget.initialGyroAvailability,
      );
      _ownsGyroController = true;
    }

    _activatePlatformControls();
    unawaited(_gyroController.probeAvailability());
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
  void didPush() {
    if (_route?.isCurrent ?? true) {
      _activatePlatformControls();
    }
  }

  @override
  void didPopNext() {
    _activatePlatformControls();
  }

  @override
  void didPushNext() {
    _deactivatePlatformControls();
  }

  @override
  void didPop() {
    _deactivatePlatformControls();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_route?.isCurrent ?? true) {
        _activatePlatformControls();
      }
    } else {
      _deactivatePlatformControls();
    }
  }

  void _activatePlatformControls() {
    if (_platformActive) return;
    _platformActive = true;
    unawaited(_platformControls.setKeepScreenOn(true));
    unawaited(_platformControls.setVolumeKeyIntercept(true));
  }

  void _deactivatePlatformControls() {
    _gyroController.stopPointing();
    if (!_platformActive) return;
    _platformActive = false;
    unawaited(_platformControls.setVolumeKeyIntercept(false));
    unawaited(_platformControls.setKeepScreenOn(false));
  }

  void _handleVolumeKey(PresenterVolumeKey key) {
    if (!mounted || !_platformActive) return;
    switch (key) {
      case PresenterVolumeKey.up:
        _sendSlideKey(PresenterKeys.previousSlide);
        break;
      case PresenterVolumeKey.down:
        _sendSlideKey(PresenterKeys.nextSlide);
        break;
    }
  }

  void _sendSlideKey(String key) {
    if (_sessionCoordinator.isInputBlocked) return;
    unawaited(HapticFeedback.mediumImpact());
    _sessionCoordinator.sendKey(key);
  }

  void _sendActionKey(String key) {
    if (_sessionCoordinator.isInputBlocked) return;
    unawaited(HapticFeedback.lightImpact());
    _sessionCoordinator.sendKey(key);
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    trackpadRouteObserver.unsubscribe(this);
    _deactivatePlatformControls();
    _platformControls.setVolumeKeyHandler(null);
    if (_ownsGyroController) {
      _gyroController.dispose();
    }
    if (_ownsTimerController) {
      _timerController.dispose();
    }
    if (_ownsPlatformControls) {
      _platformControls.dispose();
    }
    _sessionCoordinator.dispose();
    if (_ownsStreamController) {
      _streamController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    return ListenableBuilder(
      listenable: _sessionCoordinator,
      builder: (context, _) {
        final blocked = _sessionCoordinator.isInputBlocked;

        return Scaffold(
          backgroundColor: colors.canvas,
          appBar: AppBar(
            backgroundColor: colors.shell,
            elevation: 0,
            titleSpacing: 8,
            title: Text(
              tr('Apresentador'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: colors.foreground,
              ),
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4.0),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: TrackpadPcSelector(
                    activePc: _sessionCoordinator.activePc,
                    availablePcs: _sessionCoordinator.availablePcs,
                    onSelectPc: (pc) =>
                        unawaited(_sessionCoordinator.switchPc(pc)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Center(
                  child: TrackpadStatusBadge(status: _sessionCoordinator.status),
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_sessionCoordinator.shouldShowStatusBanner) ...[
                    TrackpadErrorBanner(
                      status: _sessionCoordinator.status,
                      statusMessage: _sessionCoordinator.statusMessage,
                      visible: _sessionCoordinator.shouldShowStatusBanner,
                      onReconnect: () =>
                          unawaited(_sessionCoordinator.startSession()),
                    ),
                    const SizedBox(height: 8),
                  ],
                  _PresenterTimerBar(
                    controller: _timerController,
                    accent: accent,
                  ),
                  const SizedBox(height: 12),
                  _SlideshowActionRow(
                    enabled: !blocked,
                    accent: accent,
                    onStartBeginning: () =>
                        _sendActionKey(PresenterKeys.startFromBeginning),
                    onStartCurrent: () =>
                        _sendActionKey(PresenterKeys.startFromCurrent),
                    onBlankScreen: () =>
                        _sendActionKey(PresenterKeys.blankScreen),
                    onEndSlideshow: () =>
                        _sendActionKey(PresenterKeys.endSlideshow),
                  ),
                  const SizedBox(height: 12),
                  ListenableBuilder(
                    listenable: _gyroController,
                    builder: (context, _) {
                      if (!_gyroController.isAvailable) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _GyroPointerButton(
                          enabled: !blocked,
                          isPointing: _gyroController.isPointing,
                          accent: accent,
                          onStartPointing: () {
                            if (blocked) return;
                            unawaited(HapticFeedback.selectionClick());
                            _gyroController.startPointing();
                          },
                          onStopPointing: _gyroController.stopPointing,
                        ),
                      );
                    },
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final sideBySide = constraints.maxWidth >= 560 &&
                            constraints.maxHeight < 280;
                        final prevButton = _SlideNavButton(
                          key: const Key('presenter-prev-button'),
                          label: tr('Anterior'),
                          semanticLabel: tr('Slide anterior'),
                          icon: Icons.arrow_back_rounded,
                          enabled: !blocked,
                          isPrimary: false,
                          accent: accent,
                          onPressed: () =>
                              _sendSlideKey(PresenterKeys.previousSlide),
                        );
                        final nextButton = _SlideNavButton(
                          key: const Key('presenter-next-button'),
                          label: tr('Próximo'),
                          semanticLabel: tr('Próximo slide'),
                          icon: Icons.arrow_forward_rounded,
                          enabled: !blocked,
                          isPrimary: true,
                          accent: accent,
                          onPressed: () =>
                              _sendSlideKey(PresenterKeys.nextSlide),
                        );

                        if (sideBySide) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(flex: 2, child: prevButton),
                              const SizedBox(width: 12),
                              Expanded(flex: 3, child: nextButton),
                            ],
                          );
                        }

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 2, child: prevButton),
                            const SizedBox(height: 12),
                            Expanded(flex: 3, child: nextButton),
                          ],
                        );
                      },
                    ),
                  ),
                  if (isAndroid) ...[
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.volume_up_outlined,
                          size: 14,
                          color: colors.muted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            tr('Botões de volume navegam os slides'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PresenterTimerBar extends StatelessWidget {
  final PresenterTimerController controller;
  final Color accent;

  const _PresenterTimerBar({
    required this.controller,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final running = controller.isRunning;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Icon(
                Icons.timer_outlined,
                color: running ? accent : colors.muted,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('Cronômetro da apresentação'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      controller.formattedTime,
                      key: const Key('presenter-timer-display'),
                      style: TextStyle(
                        color: colors.foreground,
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              AccessibleIconButton(
                key: const Key('presenter-timer-toggle'),
                tooltip: running
                    ? tr('Pausar cronômetro')
                    : tr('Iniciar cronômetro'),
                toggled: running,
                icon: Icon(
                  running ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: running ? accent : colors.foreground,
                ),
                onPressed: controller.toggle,
              ),
              AccessibleIconButton(
                key: const Key('presenter-timer-reset'),
                tooltip: tr('Zerar cronômetro'),
                icon: Icon(
                  Icons.replay_rounded,
                  color: colors.muted,
                ),
                onPressed: controller.reset,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SlideshowActionRow extends StatelessWidget {
  final bool enabled;
  final Color accent;
  final VoidCallback onStartBeginning;
  final VoidCallback onStartCurrent;
  final VoidCallback onBlankScreen;
  final VoidCallback onEndSlideshow;

  const _SlideshowActionRow({
    required this.enabled,
    required this.accent,
    required this.onStartBeginning,
    required this.onStartCurrent,
    required this.onBlankScreen,
    required this.onEndSlideshow,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _SecondaryActionTile(
            key: const Key('presenter-action-start'),
            icon: Icons.play_circle_outline_rounded,
            label: tr('Iniciar do início'),
            shortcut: PresenterKeys.startFromBeginning,
            enabled: enabled,
            accent: accent,
            onPressed: onStartBeginning,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _SecondaryActionTile(
            key: const Key('presenter-action-current'),
            icon: Icons.slideshow_rounded,
            label: tr('Slide atual'),
            shortcut: PresenterKeys.startFromCurrent,
            enabled: enabled,
            accent: accent,
            onPressed: onStartCurrent,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _SecondaryActionTile(
            key: const Key('presenter-action-blank'),
            icon: Icons.visibility_off_outlined,
            label: tr('Tela preta'),
            shortcut: PresenterKeys.blankScreen,
            enabled: enabled,
            accent: accent,
            onPressed: onBlankScreen,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _SecondaryActionTile(
            key: const Key('presenter-action-end'),
            icon: Icons.stop_circle_outlined,
            label: tr('Encerrar'),
            shortcut: PresenterKeys.endSlideshow,
            enabled: enabled,
            accent: accent,
            onPressed: onEndSlideshow,
          ),
        ),
      ],
    );
  }
}

class _SecondaryActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String shortcut;
  final bool enabled;
  final Color accent;
  final VoidCallback onPressed;

  const _SecondaryActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.shortcut,
    required this.enabled,
    required this.accent,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return Semantics(
      button: true,
      enabled: enabled,
      label: '$label ($shortcut)',
      child: Material(
        color: colors.elevated,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: enabled ? onPressed : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Opacity(
              opacity: enabled ? 1.0 : 0.45,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: accent),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.foreground,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    shortcut,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.muted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GyroPointerButton extends StatelessWidget {
  final bool enabled;
  final bool isPointing;
  final Color accent;
  final VoidCallback onStartPointing;
  final VoidCallback onStopPointing;

  const _GyroPointerButton({
    required this.enabled,
    required this.isPointing,
    required this.accent,
    required this.onStartPointing,
    required this.onStopPointing,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final bgColor = isPointing
        ? accent.withValues(alpha: 0.24)
        : colors.elevated;
    final borderColor = isPointing ? accent : colors.border;

    return Semantics(
      button: true,
      enabled: enabled,
      label: '${tr('Ponteiro')} — ${tr('Segure para apontar')}',
      child: Listener(
        key: const Key('presenter-pointer-button'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: enabled ? (_) => onStartPointing() : null,
        onPointerUp: (_) => onStopPointing(),
        onPointerCancel: (_) => onStopPointing(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: borderColor,
              width: isPointing ? 2 : 1,
            ),
          ),
          child: Opacity(
            opacity: enabled ? 1.0 : 0.45,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isPointing ? Icons.gps_fixed_rounded : Icons.adjust_rounded,
                  color: isPointing ? colors.foreground : accent,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr('Ponteiro'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.foreground,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        isPointing
                            ? tr('Apontando…')
                            : tr('Segure para apontar'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isPointing ? colors.foreground : colors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SlideNavButton extends StatelessWidget {
  final String label;
  final String semanticLabel;
  final IconData icon;
  final bool enabled;
  final bool isPrimary;
  final Color accent;
  final VoidCallback onPressed;

  const _SlideNavButton({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.icon,
    required this.enabled,
    required this.isPrimary,
    required this.accent,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final bgColor = isPrimary
        ? accent.withValues(alpha: 0.22)
        : colors.elevated;
    final borderColor = isPrimary
        ? accent.withValues(alpha: 0.7)
        : colors.border;

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel,
      child: Material(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: enabled ? onPressed : null,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: borderColor,
                width: isPrimary ? 2 : 1.5,
              ),
            ),
            child: Opacity(
              opacity: enabled ? 1.0 : 0.45,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: isPrimary ? 44 : 34,
                      color: isPrimary ? colors.foreground : accent,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      label,
                      style: TextStyle(
                        color: colors.foreground,
                        fontSize: isPrimary ? 24 : 20,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
