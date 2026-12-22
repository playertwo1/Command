import 'dart:async';
import 'dart:math' as math;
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
import 'package:shared_preferences/shared_preferences.dart';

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
  static const String motionPointerPrefKey = 'presenter.motionPointerEnabled';
  static const String volumeKeysPrefKey = 'presenter.volumeKeysNavigateSlides';
  static const double pointerNudgeStep = 36.0;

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
  bool _motionPointerEnabled = true;
  bool _volumeKeysNavigateSlides = true;
  bool _nudgePadExpanded = false;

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
      onInputBlocked: () => _gyroController.stopPointing(),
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

    _sessionCoordinator.addListener(_handleSessionChanged);
    _activatePlatformControls();
    unawaited(_loadPresenterPreferences());
    unawaited(_gyroController.probeAvailability());
    unawaited(_sessionCoordinator.bootstrapAndStartSession());
  }

  Future<void> _loadPresenterPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final motionEnabled =
          prefs.getBool(PresenterPage.motionPointerPrefKey) ?? true;
      final volumeKeysEnabled =
          prefs.getBool(PresenterPage.volumeKeysPrefKey) ?? true;
      final changed =
          _motionPointerEnabled != motionEnabled ||
          _volumeKeysNavigateSlides != volumeKeysEnabled;
      _gyroController.setMotionEnabled(motionEnabled);
      if (_volumeKeysNavigateSlides != volumeKeysEnabled && _platformActive) {
        unawaited(
          _platformControls.setVolumeKeyIntercept(volumeKeysEnabled),
        );
      }
      if (changed) {
        setState(() {
          _motionPointerEnabled = motionEnabled;
          _volumeKeysNavigateSlides = volumeKeysEnabled;
        });
      }
    } catch (_) {
      // Widget tests or environments without SharedPreferences keep defaults.
    }
  }

  Future<void> _persistBoolPreference(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {
      // Keep UI responsive if SharedPreferences is unavailable.
    }
  }

  void _setMotionPointerEnabled(bool enabled) {
    if (_motionPointerEnabled == enabled) return;
    setState(() {
      _motionPointerEnabled = enabled;
    });
    _gyroController.setMotionEnabled(enabled);
    unawaited(
      _persistBoolPreference(PresenterPage.motionPointerPrefKey, enabled),
    );
  }

  void _setVolumeKeysNavigateSlides(bool enabled) {
    if (_volumeKeysNavigateSlides == enabled) return;
    setState(() {
      _volumeKeysNavigateSlides = enabled;
    });
    if (_platformActive) {
      unawaited(_platformControls.setVolumeKeyIntercept(enabled));
    }
    unawaited(
      _persistBoolPreference(PresenterPage.volumeKeysPrefKey, enabled),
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
    unawaited(
      _platformControls.setVolumeKeyIntercept(_volumeKeysNavigateSlides),
    );
  }

  void _deactivatePlatformControls() {
    _gyroController.stopPointing();
    if (!_platformActive) return;
    _platformActive = false;
    unawaited(_platformControls.setVolumeKeyIntercept(false));
    unawaited(_platformControls.setKeepScreenOn(false));
  }

  void _handleVolumeKey(PresenterVolumeKey key) {
    if (!mounted || !_platformActive || !_volumeKeysNavigateSlides) return;
    switch (key) {
      case PresenterVolumeKey.up:
        _sendSlideKey(PresenterKeys.previousSlide);
        break;
      case PresenterVolumeKey.down:
        _sendSlideKey(PresenterKeys.nextSlide);
        break;
    }
  }

  void _sendPointerNudge(double dx, double dy) {
    if (_sessionCoordinator.isInputBlocked) return;
    final clampedDx = dx
        .clamp(
          -PresenterGyroController.maxAxisDelta,
          PresenterGyroController.maxAxisDelta,
        )
        .toDouble();
    final clampedDy = dy
        .clamp(
          -PresenterGyroController.maxAxisDelta,
          PresenterGyroController.maxAxisDelta,
        )
        .toDouble();
    unawaited(HapticFeedback.selectionClick());
    _sessionCoordinator.sendMouseMove(clampedDx, clampedDy);
  }

  Future<void> _openPresenterOptionsSheet() async {
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final colors = CommandColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('Opções do apresentador'),
                            style: TextStyle(
                              color: colors.foreground,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        AccessibleIconButton(
                          key: const Key('presenter-options-close'),
                          tooltip: tr('Fechar opções do apresentador'),
                          icon: Icon(
                            Icons.close_rounded,
                            color: colors.muted,
                          ),
                          onPressed: () => Navigator.of(sheetContext).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LabeledSwitchRow(
                      switchKey: const Key('presenter-option-motion-switch'),
                      label: tr('Ponteiro por movimento (giroscópio)'),
                      labelStyle: TextStyle(
                        color: colors.foreground,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      subtitle: Text(
                        tr(
                          'Permite apontar movendo o celular. Desative para usar apenas os botões direcionais.',
                        ),
                        style: TextStyle(
                          color: colors.muted,
                          fontSize: 12,
                        ),
                      ),
                      activeThumbColor: accent,
                      value: _motionPointerEnabled,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      onChanged: (value) {
                        _setMotionPointerEnabled(value);
                        setSheetState(() {});
                      },
                    ),
                    if (isAndroid) ...[
                      Divider(color: colors.border, height: 16),
                      LabeledSwitchRow(
                        switchKey: const Key('presenter-option-volume-switch'),
                        label: tr('Botões de volume navegam os slides'),
                        labelStyle: TextStyle(
                          color: colors.foreground,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        subtitle: Text(
                          tr(
                            'Desative para usar as teclas de volume no volume do sistema e do TalkBack.',
                          ),
                          style: TextStyle(
                            color: colors.muted,
                            fontSize: 12,
                          ),
                        ),
                        activeThumbColor: accent,
                        value: _volumeKeysNavigateSlides,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        onChanged: (value) {
                          _setVolumeKeysNavigateSlides(value);
                          setSheetState(() {});
                        },
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _sendSlideKey(String key) {
    if (_sessionCoordinator.isInputBlocked) return;
    unawaited(HapticFeedback.mediumImpact());
    _sessionCoordinator.sendKey(key);
  }

  void _handleSessionChanged() {
    if (_sessionCoordinator.isInputBlocked && _gyroController.isPointing) {
      _gyroController.stopPointing();
    }
  }

  void _startGyroPointing() {
    if (_sessionCoordinator.isInputBlocked) return;
    unawaited(HapticFeedback.selectionClick());
    _gyroController.startPointing();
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
    _sessionCoordinator.removeListener(_handleSessionChanged);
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
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxPcSelectorWidth = screenWidth < 400 ? 104.0 : 130.0;
    final maxStatusBadgeWidth = screenWidth < 400 ? 104.0 : 140.0;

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
                  constraints: BoxConstraints(maxWidth: maxPcSelectorWidth),
                  child: TrackpadPcSelector(
                    activePc: _sessionCoordinator.activePc,
                    availablePcs: _sessionCoordinator.availablePcs,
                    onSelectPc: (pc) =>
                        unawaited(_sessionCoordinator.switchPc(pc)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 4.0),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxStatusBadgeWidth),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: TrackpadStatusBadge(
                        status: _sessionCoordinator.status,
                      ),
                    ),
                  ),
                ),
              ),
              AccessibleIconButton(
                key: const Key('presenter-options-button'),
                tooltip: tr('Opções do apresentador'),
                icon: Icon(
                  Icons.tune_rounded,
                  color: colors.foreground,
                  size: 20,
                ),
                onPressed: () => unawaited(_openPresenterOptionsSheet()),
              ),
            ],
          ),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, viewportConstraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                final contentWidth =
                    math.max(0.0, viewportConstraints.maxWidth - 32.0);
                final minContentHeight =
                    math.max(0.0, viewportConstraints.maxHeight - 28.0);
                final isLandscapeTwoPane =
                    viewportConstraints.maxWidth >= 560.0 &&
                    viewportConstraints.maxHeight < 480.0;
                final actionAreaWidth = isLandscapeTwoPane
                    ? math.max(0.0, (contentWidth - 16.0) * 5 / 9)
                    : contentWidth;
                final wideActionRow =
                    actionAreaWidth >= 520.0 && textScale <= 1.2;

                final topChrome = <Widget>[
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
                    wideLayout: wideActionRow,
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
                      final showGyroButton =
                          _gyroController.isAvailable && _motionPointerEnabled;
                      final showNudgePad = !showGyroButton || _nudgePadExpanded;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showGyroButton)
                              Row(
                                children: [
                                  Expanded(
                                    child: _GyroPointerButton(
                                      key: const Key(
                                        'presenter-pointer-button',
                                      ),
                                      enabled: !blocked,
                                      isPointing: _gyroController.isPointing,
                                      accent: accent,
                                      onStartPointing: _startGyroPointing,
                                      onStopPointing:
                                          _gyroController.stopPointing,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  AccessibleIconButton(
                                    key: const Key(
                                      'presenter-nudge-pad-toggle',
                                    ),
                                    tooltip: _nudgePadExpanded
                                        ? tr(
                                            'Ocultar controle direcional do ponteiro',
                                          )
                                        : tr(
                                            'Mostrar controle direcional do ponteiro',
                                          ),
                                    toggled: _nudgePadExpanded,
                                    icon: Icon(
                                      Icons.gamepad_outlined,
                                      color: _nudgePadExpanded
                                          ? accent
                                          : colors.foreground,
                                    ),
                                    onPressed: () {
                                      setState(() {
                                        _nudgePadExpanded = !_nudgePadExpanded;
                                      });
                                    },
                                  ),
                                ],
                              ),
                            if (showNudgePad) ...[
                              if (showGyroButton) const SizedBox(height: 8),
                              _PointerNudgePad(
                                key: const Key('presenter-nudge-pad'),
                                enabled: !blocked,
                                accent: accent,
                                onNudge: _sendPointerNudge,
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ];

                final volumeHint = Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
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
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: colors.muted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                );

                Widget buildPrevButton({required bool compact}) {
                  return _SlideNavButton(
                    key: const Key('presenter-prev-button'),
                    label: tr('Anterior'),
                    semanticLabel: tr('Slide anterior'),
                    icon: Icons.arrow_back_rounded,
                    enabled: !blocked,
                    isPrimary: false,
                    compact: compact,
                    accent: accent,
                    onPressed: () => _sendSlideKey(PresenterKeys.previousSlide),
                  );
                }

                Widget buildNextButton({required bool compact}) {
                  return _SlideNavButton(
                    key: const Key('presenter-next-button'),
                    label: tr('Próximo'),
                    semanticLabel: tr('Próximo slide'),
                    icon: Icons.arrow_forward_rounded,
                    enabled: !blocked,
                    isPrimary: true,
                    compact: compact,
                    accent: accent,
                    onPressed: () => _sendSlideKey(PresenterKeys.nextSlide),
                  );
                }

                if (isLandscapeTwoPane) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 5,
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ...topChrome,
                                if (isAndroid && _volumeKeysNavigateSlides)
                                  volumeHint,
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: 4,
                          child: LayoutBuilder(
                            builder: (context, rightConstraints) {
                              final paneHeight = rightConstraints.maxHeight;
                              if (paneHeight < 188) {
                                final compact = paneHeight < 96;
                                return Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      flex: 2,
                                      child: buildPrevButton(compact: compact),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      flex: 3,
                                      child: buildNextButton(compact: compact),
                                    ),
                                  ],
                                );
                              }

                              final useEqualFlex = paneHeight < 232;
                              final prevFlex = useEqualFlex ? 1 : 2;
                              final nextFlex = useEqualFlex ? 1 : 3;
                              final totalFlex = prevFlex + nextFlex;
                              final usableHeight = paneHeight - 12;
                              final prevHeight =
                                  usableHeight * prevFlex / totalFlex;
                              final nextHeight =
                                  usableHeight * nextFlex / totalFlex;

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    flex: prevFlex,
                                    child: buildPrevButton(
                                      compact: prevHeight < 96,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Expanded(
                                    flex: nextFlex,
                                    child: buildNextButton(
                                      compact: nextHeight < 96,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  );
                }

                final compactPortraitPrev =
                    viewportConstraints.maxHeight < 520.0;
                final widePortraitButtons = contentWidth >= 560.0;

                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: minContentHeight),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...topChrome,
                          Expanded(
                            child: widePortraitButtons
                                ? Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        flex: 2,
                                        child: buildPrevButton(
                                          compact: compactPortraitPrev,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        flex: 3,
                                        child: buildNextButton(compact: false),
                                      ),
                                    ],
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        flex: 2,
                                        child: buildPrevButton(
                                          compact: compactPortraitPrev,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Expanded(
                                        flex: 3,
                                        child: buildNextButton(compact: false),
                                      ),
                                    ],
                                  ),
                          ),
                          if (isAndroid && _volumeKeysNavigateSlides)
                            volumeHint,
                        ],
                      ),
                    ),
                  ),
                );
              },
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
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.elevated,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.timer_outlined,
                  color: running ? accent : colors.muted,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('Cronômetro da apresentação'),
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
                        fontSize: 28,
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
  final bool wideLayout;
  final bool enabled;
  final Color accent;
  final VoidCallback onStartBeginning;
  final VoidCallback onStartCurrent;
  final VoidCallback onBlankScreen;
  final VoidCallback onEndSlideshow;

  const _SlideshowActionRow({
    required this.wideLayout,
    required this.enabled,
    required this.accent,
    required this.onStartBeginning,
    required this.onStartCurrent,
    required this.onBlankScreen,
    required this.onEndSlideshow,
  });

  @override
  Widget build(BuildContext context) {
    final startTile = _SecondaryActionTile(
      key: const Key('presenter-action-start'),
      icon: Icons.play_arrow_rounded,
      label: tr('Iniciar do início'),
      shortcut: PresenterKeys.startFromBeginning,
      enabled: enabled,
      accent: accent,
      onPressed: onStartBeginning,
    );
    final currentTile = _SecondaryActionTile(
      key: const Key('presenter-action-current'),
      icon: Icons.slideshow_rounded,
      label: tr('Slide atual'),
      shortcut: PresenterKeys.startFromCurrent,
      enabled: enabled,
      accent: accent,
      onPressed: onStartCurrent,
    );
    final blankTile = _SecondaryActionTile(
      key: const Key('presenter-action-blank'),
      icon: Icons.visibility_off_outlined,
      label: tr('Tela preta'),
      shortcut: PresenterKeys.blankScreen,
      enabled: enabled,
      accent: accent,
      onPressed: onBlankScreen,
    );
    final endTile = _SecondaryActionTile(
      key: const Key('presenter-action-end'),
      icon: Icons.stop_circle_outlined,
      label: tr('Encerrar'),
      shortcut: PresenterKeys.endSlideshow,
      enabled: enabled,
      accent: accent,
      onPressed: onEndSlideshow,
    );

    if (wideLayout) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: startTile),
            const SizedBox(width: 8),
            Expanded(child: currentTile),
            const SizedBox(width: 8),
            Expanded(child: blankTile),
            const SizedBox(width: 8),
            Expanded(child: endTile),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: startTile),
              const SizedBox(width: 8),
              Expanded(child: currentTile),
            ],
          ),
        ),
        const SizedBox(height: 8),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: blankTile),
              const SizedBox(width: 8),
              Expanded(child: endTile),
            ],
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
    final semanticText = '$label ($shortcut)';
    final borderRadius = BorderRadius.circular(12);

    final tileContent = Container(
      alignment: Alignment.centerLeft,
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.elevated,
        borderRadius: borderRadius,
        border: Border.all(color: colors.border),
      ),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Row(
          children: [
            Icon(icon, size: 20, color: accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    softWrap: true,
                    style: TextStyle(
                      color: colors.foreground,
                      fontSize: 13,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    shortcut,
                    style: TextStyle(
                      color: colors.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return AccessibleSurface(
      onTap: enabled ? onPressed : null,
      semanticLabel: semanticText,
      excludeSemantics: true,
      enableInkSplash: true,
      minHeight: 56,
      borderRadius: borderRadius,
      focusBackgroundColor: colors.canvas,
      child: tileContent,
    );
  }
}

class _GyroPointerButton extends StatefulWidget {
  static const Duration holdThreshold = Duration(milliseconds: 250);

  final bool enabled;
  final bool isPointing;
  final Color accent;
  final VoidCallback onStartPointing;
  final VoidCallback onStopPointing;

  const _GyroPointerButton({
    super.key,
    required this.enabled,
    required this.isPointing,
    required this.accent,
    required this.onStartPointing,
    required this.onStopPointing,
  });

  @override
  State<_GyroPointerButton> createState() => _GyroPointerButtonState();
}

class _GyroPointerButtonState extends State<_GyroPointerButton> {
  Timer? _holdTimer;
  bool _pointerDown = false;
  bool _wasPointingOnDown = false;
  bool _heldLongEnough = false;
  bool _handledByPointer = false;

  @override
  void didUpdateWidget(covariant _GyroPointerButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled) {
      _cancelHoldTimer();
      _pointerDown = false;
      _heldLongEnough = false;
      _handledByPointer = false;
    }
  }

  @override
  void dispose() {
    _cancelHoldTimer();
    super.dispose();
  }

  void _cancelHoldTimer() {
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!widget.enabled) return;
    _cancelHoldTimer();
    _pointerDown = true;
    _wasPointingOnDown = widget.isPointing;
    _heldLongEnough = false;
    _handledByPointer = false;

    if (!_wasPointingOnDown) {
      widget.onStartPointing();
      _holdTimer = Timer(_GyroPointerButton.holdThreshold, () {
        if (_pointerDown) {
          _heldLongEnough = true;
        }
      });
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (!_pointerDown) return;
    _cancelHoldTimer();
    _pointerDown = false;
    _handledByPointer = true;
    Future<void>.microtask(() {
      _handledByPointer = false;
    });

    if (_wasPointingOnDown || _heldLongEnough) {
      widget.onStopPointing();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (!_pointerDown) return;
    _cancelHoldTimer();
    _pointerDown = false;
    _handledByPointer = false;
    if (!_wasPointingOnDown) {
      widget.onStopPointing();
    }
  }

  void _handleAccessibleActivate() {
    if (!widget.enabled) return;
    if (_handledByPointer) {
      _handledByPointer = false;
      return;
    }
    if (widget.isPointing) {
      widget.onStopPointing();
    } else {
      widget.onStartPointing();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isPointing = widget.isPointing;
    final enabled = widget.enabled;
    final accent = widget.accent;
    final borderRadius = BorderRadius.circular(14);

    final bgColor = isPointing
        ? accent.withValues(alpha: 0.22)
        : colors.elevated;
    final borderColor = isPointing ? accent : colors.border;
    final subtitleText = isPointing
        ? tr('Apontando…')
        : tr('Segure ou toque para apontar');
    final pillText = isPointing ? tr('Ativo') : tr('Pronto');
    final semanticText = '${tr('Ponteiro')} — $subtitleText';
    final semanticHint = isPointing
        ? tr('Ative novamente para parar de apontar')
        : tr('Segure para apontar ou ative para alternar');

    final buttonBody = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: enabled ? _handlePointerDown : null,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerCancel,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: borderRadius,
          border: Border.all(
            color: borderColor,
            width: isPointing ? 2 : 1,
          ),
        ),
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isPointing
                      ? accent
                      : accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  isPointing
                      ? Icons.gps_fixed_rounded
                      : Icons.my_location_rounded,
                  color: isPointing ? scheme.onPrimary : accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('Ponteiro'),
                      style: TextStyle(
                        color: colors.foreground,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      subtitleText,
                      style: TextStyle(
                        color: isPointing ? colors.foreground : colors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isPointing
                      ? accent.withValues(alpha: 0.2)
                      : colors.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isPointing
                        ? accent.withValues(alpha: 0.5)
                        : colors.border,
                  ),
                ),
                child: Text(
                  pillText,
                  style: TextStyle(
                    color: isPointing ? accent : colors.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return AccessibleSurface(
      onTap: enabled ? _handleAccessibleActivate : null,
      semanticLabel: semanticText,
      semanticHint: semanticHint,
      toggled: isPointing,
      excludeSemantics: true,
      enableInkSplash: true,
      minHeight: 56,
      borderRadius: borderRadius,
      focusBackgroundColor: colors.canvas,
      child: buttonBody,
    );
  }
}

class _PointerNudgePad extends StatelessWidget {
  final bool enabled;
  final Color accent;
  final void Function(double dx, double dy) onNudge;

  const _PointerNudgePad({
    super.key,
    required this.enabled,
    required this.accent,
    required this.onNudge,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    const step = PresenterPage.pointerNudgeStep;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Icon(
            Icons.open_with_rounded,
            size: 18,
            color: enabled ? accent : colors.muted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tr('Mover ponteiro'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.foreground,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          _PointerNudgeButton(
            key: const Key('presenter-nudge-left'),
            icon: Icons.keyboard_arrow_left_rounded,
            semanticLabel: tr('Mover ponteiro para a esquerda'),
            enabled: enabled,
            accent: accent,
            onPressed: () => onNudge(-step, 0),
          ),
          const SizedBox(width: 6),
          _PointerNudgeButton(
            key: const Key('presenter-nudge-up'),
            icon: Icons.keyboard_arrow_up_rounded,
            semanticLabel: tr('Mover ponteiro para cima'),
            enabled: enabled,
            accent: accent,
            onPressed: () => onNudge(0, -step),
          ),
          const SizedBox(width: 6),
          _PointerNudgeButton(
            key: const Key('presenter-nudge-down'),
            icon: Icons.keyboard_arrow_down_rounded,
            semanticLabel: tr('Mover ponteiro para baixo'),
            enabled: enabled,
            accent: accent,
            onPressed: () => onNudge(0, step),
          ),
          const SizedBox(width: 6),
          _PointerNudgeButton(
            key: const Key('presenter-nudge-right'),
            icon: Icons.keyboard_arrow_right_rounded,
            semanticLabel: tr('Mover ponteiro para a direita'),
            enabled: enabled,
            accent: accent,
            onPressed: () => onNudge(step, 0),
          ),
        ],
      ),
    );
  }
}

class _PointerNudgeButton extends StatelessWidget {
  final IconData icon;
  final String semanticLabel;
  final bool enabled;
  final Color accent;
  final VoidCallback onPressed;

  const _PointerNudgeButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.enabled,
    required this.accent,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return AccessibleSurface(
      semanticLabel: semanticLabel,
      excludeSemantics: true,
      enableInkSplash: true,
      minWidth: 44,
      minHeight: 44,
      borderRadius: BorderRadius.circular(10),
      focusBackgroundColor: colors.surface,
      onTap: enabled ? onPressed : null,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: colors.elevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.border),
        ),
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Icon(icon, size: 22, color: accent),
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
  final bool compact;
  final Color accent;
  final VoidCallback onPressed;

  const _SlideNavButton({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.icon,
    required this.enabled,
    required this.isPrimary,
    this.compact = false,
    required this.accent,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final useCompact = compact || textScale > 1.2;
    final borderRadius = BorderRadius.circular(20);
    final minHeight = isPrimary ? 92.0 : 88.0;
    final bgColor = isPrimary
        ? accent.withValues(alpha: 0.22)
        : colors.elevated;
    final borderColor = isPrimary
        ? accent.withValues(alpha: 0.7)
        : colors.border;

    final buttonBody = Container(
      alignment: Alignment.center,
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: borderRadius,
        border: Border.all(
          color: borderColor,
          width: isPrimary ? 2 : 1.5,
        ),
      ),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: useCompact
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: isPrimary ? 28 : 24,
                    color: isPrimary ? colors.foreground : accent,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.foreground,
                        fontSize: isPrimary ? 20 : 18,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: isPrimary ? 36 : 28,
                    color: isPrimary ? accent : colors.muted,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.foreground,
                      fontSize: isPrimary ? 22 : 18,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
      ),
    );

    return AccessibleSurface(
      onTap: enabled ? onPressed : null,
      semanticLabel: semanticLabel,
      excludeSemantics: true,
      enableInkSplash: true,
      minHeight: minHeight,
      borderRadius: borderRadius,
      focusBackgroundColor: colors.canvas,
      child: buttonBody,
    );
  }
}
