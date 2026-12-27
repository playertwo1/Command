import 'dart:async';
import 'dart:math' as math;
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/desktop_stream_video_surface.dart';
import 'package:command/src/remote_input/presenter_controls_widgets.dart';
import 'package:command/src/remote_input/presenter_gyro_controller.dart';
import 'package:command/src/remote_input/presenter_options_sheet.dart';
import 'package:command/src/remote_input/presenter_platform_controls.dart';
import 'package:command/src/remote_input/presenter_pointer_controls.dart';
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
  static const String slidePreviewPrefKey = 'presenter.slidePreviewEnabled';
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
  bool _slidePreviewEnabled = true;
  bool _nudgePadExpanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (widget.streamController != null) {
      _streamController = widget.streamController!;
    } else {
      _streamController = DesktopStreamController(
        initialPreset: StreamQualityPreset.low,
        decodePreview: true,
      );
      _ownsStreamController = true;
    }

    _sessionCoordinator = TrackpadSessionCoordinator(
      client: widget.client,
      initialPc: widget.initialPc,
      availablePcs: widget.availablePcs,
      clientForPc: widget.clientForPc,
      streamController: _streamController,
      initialStreamEnabled: _slidePreviewEnabled,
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
      final slidePreviewEnabled =
          prefs.getBool(PresenterPage.slidePreviewPrefKey) ?? true;
      final changed =
          _motionPointerEnabled != motionEnabled ||
          _volumeKeysNavigateSlides != volumeKeysEnabled ||
          _slidePreviewEnabled != slidePreviewEnabled;
      _gyroController.setMotionEnabled(motionEnabled);
      if (_volumeKeysNavigateSlides != volumeKeysEnabled && _platformActive) {
        unawaited(_platformControls.setVolumeKeyIntercept(volumeKeysEnabled));
      }
      if (_slidePreviewEnabled != slidePreviewEnabled) {
        if (_sessionCoordinator.streamEnabled != slidePreviewEnabled) {
          _sessionCoordinator.toggleStream();
        }
      }
      if (changed) {
        setState(() {
          _motionPointerEnabled = motionEnabled;
          _volumeKeysNavigateSlides = volumeKeysEnabled;
          _slidePreviewEnabled = slidePreviewEnabled;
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
    unawaited(_persistBoolPreference(PresenterPage.volumeKeysPrefKey, enabled));
  }

  void _setSlidePreviewEnabled(bool enabled) {
    if (_slidePreviewEnabled == enabled) return;
    setState(() {
      _slidePreviewEnabled = enabled;
    });
    if (_sessionCoordinator.streamEnabled != enabled) {
      _sessionCoordinator.toggleStream();
    } else if (!enabled) {
      _streamController.stop();
    }
    unawaited(
      _persistBoolPreference(PresenterPage.slidePreviewPrefKey, enabled),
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
    if (_slidePreviewEnabled &&
        _sessionCoordinator.status == RemoteInputStatus.connected) {
      _sessionCoordinator.startStream();
    }
  }

  void _deactivatePlatformControls() {
    _gyroController.stopPointing();
    _streamController.stop();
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

  Future<void> _openPresenterOptionsSheet() {
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return showPresenterOptionsSheet(
      context: context,
      isAndroid: isAndroid,
      motionPointerEnabled: _motionPointerEnabled,
      volumeKeysNavigateSlides: _volumeKeysNavigateSlides,
      slidePreviewEnabled: _slidePreviewEnabled,
      onMotionPointerChanged: _setMotionPointerEnabled,
      onVolumeKeysChanged: _setVolumeKeysNavigateSlides,
      onSlidePreviewChanged: _setSlidePreviewEnabled,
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

  PreferredSizeWidget _buildAppBar({
    required CommandColors colors,
    required double maxPcSelectorWidth,
    required double maxStatusBadgeWidth,
  }) {
    return AppBar(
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
              onSelectPc: (pc) => unawaited(_sessionCoordinator.switchPc(pc)),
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
                child: TrackpadStatusBadge(status: _sessionCoordinator.status),
              ),
            ),
          ),
        ),
        AccessibleIconButton(
          key: const Key('presenter-options-button'),
          tooltip: tr('Opções do apresentador'),
          icon: Icon(Icons.tune_rounded, color: colors.foreground, size: 20),
          onPressed: () => unawaited(_openPresenterOptionsSheet()),
        ),
      ],
    );
  }

  Widget _buildSlidePreviewCard({
    required CommandColors colors,
    required Color accent,
    required bool compact,
  }) {
    final displays = _sessionCoordinator.displays;
    final selectedDisplayId = _sessionCoordinator.selectedDisplayId;
    final selectedDisplay = displays.where((d) => d.id == selectedDisplayId);
    final displayLabel = selectedDisplay.isNotEmpty
        ? selectedDisplay.first.name
        : (displays.isNotEmpty ? displays.first.name : tr('Monitor'));

    return Container(
      key: const Key('presenter-slide-preview-card'),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Icon(Icons.slideshow_rounded, size: 16, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tr('Prévia ao vivo do slide'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.foreground,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (displays.length > 1)
                  PopupMenuButton<String>(
                    key: const Key('presenter-slide-preview-display-selector'),
                    tooltip: tr('Selecionar monitor da prévia'),
                    onSelected: (displayId) =>
                        _sessionCoordinator.selectDisplay(displayId),
                    itemBuilder: (_) => [
                      for (final display in displays)
                        PopupMenuItem<String>(
                          value: display.id,
                          child: Text(display.name),
                        ),
                    ],
                    child: Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(
                        Icons.desktop_windows_outlined,
                        size: 14,
                        color: accent,
                      ),
                      label: Text(
                        displayLabel,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: compact ? 150 : 190),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Container(
                color: colors.shell,
                child: ValueListenableBuilder<DesktopStreamControlState>(
                  valueListenable: _streamController.controlStateListenable,
                  builder: (context, controlState, _) {
                    final error = controlState.errorMessage;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        DesktopStreamVideoSurface(
                          controller: _streamController,
                          expand: true,
                        ),
                        if (error != null && error.isNotEmpty)
                          Container(
                            color: colors.shell.withValues(alpha: 0.88),
                            padding: const EdgeInsets.all(12),
                            child: Center(
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      color: colors.warning,
                                      size: 24,
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      error,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: colors.foreground,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    OutlinedButton.icon(
                                      key: const Key(
                                        'presenter-slide-preview-retry',
                                      ),
                                      onPressed: () =>
                                          _sessionCoordinator.startStream(),
                                      icon: const Icon(Icons.refresh, size: 16),
                                      label: Text(tr('Tentar novamente')),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else if (!controlState.hasFrame)
                          Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (controlState.isPlaying)
                                  SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: AccessibleProgressIndicator(
                                      strokeWidth: 2,
                                      semanticsLabel: tr(
                                        'Conectando à prévia do slide...',
                                      ),
                                    ),
                                  )
                                else
                                  Icon(
                                    Icons.slideshow_outlined,
                                    size: 24,
                                    color: colors.muted,
                                  ),
                                const SizedBox(height: 8),
                                Text(
                                  controlState.isPlaying
                                      ? tr('Conectando à prévia do slide...')
                                      : tr('Aguardando prévia do slide...'),
                                  style: TextStyle(
                                    color: colors.muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildTopChrome({
    required CommandColors colors,
    required Color accent,
    required bool blocked,
    required bool wideActionRow,
  }) {
    return <Widget>[
      if (_sessionCoordinator.shouldShowStatusBanner) ...[
        TrackpadErrorBanner(
          status: _sessionCoordinator.status,
          statusMessage: _sessionCoordinator.statusMessage,
          visible: _sessionCoordinator.shouldShowStatusBanner,
          onReconnect: () => unawaited(_sessionCoordinator.startSession()),
        ),
        const SizedBox(height: 8),
      ],
      if (_slidePreviewEnabled) ...[
        _buildSlidePreviewCard(
          colors: colors,
          accent: accent,
          compact: wideActionRow,
        ),
        const SizedBox(height: 12),
      ],
      PresenterTimerBar(controller: _timerController, accent: accent),
      const SizedBox(height: 12),
      PresenterSlideshowActionRow(
        wideLayout: wideActionRow,
        enabled: !blocked,
        accent: accent,
        startShortcut: PresenterKeys.startFromBeginning,
        currentShortcut: PresenterKeys.startFromCurrent,
        blankShortcut: PresenterKeys.blankScreen,
        endShortcut: PresenterKeys.endSlideshow,
        onStartBeginning: () =>
            _sendActionKey(PresenterKeys.startFromBeginning),
        onStartCurrent: () => _sendActionKey(PresenterKeys.startFromCurrent),
        onBlankScreen: () => _sendActionKey(PresenterKeys.blankScreen),
        onEndSlideshow: () => _sendActionKey(PresenterKeys.endSlideshow),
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
                        child: PresenterGyroPointerButton(
                          key: const Key('presenter-pointer-button'),
                          enabled: !blocked,
                          isPointing: _gyroController.isPointing,
                          accent: accent,
                          onStartPointing: _startGyroPointing,
                          onStopPointing: _gyroController.stopPointing,
                        ),
                      ),
                      const SizedBox(width: 8),
                      AccessibleIconButton(
                        key: const Key('presenter-nudge-pad-toggle'),
                        tooltip: _nudgePadExpanded
                            ? tr('Ocultar controle direcional do ponteiro')
                            : tr('Mostrar controle direcional do ponteiro'),
                        toggled: _nudgePadExpanded,
                        icon: Icon(
                          Icons.gamepad_outlined,
                          color: _nudgePadExpanded ? accent : colors.foreground,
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
                  PresenterPointerNudgePad(
                    key: const Key('presenter-nudge-pad'),
                    enabled: !blocked,
                    accent: accent,
                    step: PresenterPage.pointerNudgeStep,
                    onNudge: _sendPointerNudge,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    ];
  }

  Widget _buildVolumeHint(CommandColors colors) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.volume_up_outlined, size: 14, color: colors.muted),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              tr('Botões de volume navegam os slides'),
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.muted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrevButton({
    required bool compact,
    required bool blocked,
    required Color accent,
  }) {
    return PresenterSlideNavButton(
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

  Widget _buildNextButton({
    required bool compact,
    required bool blocked,
    required Color accent,
  }) {
    return PresenterSlideNavButton(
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

  Widget _buildLandscapeBody({
    required List<Widget> topChrome,
    required Widget? volumeHint,
    required bool blocked,
    required Color accent,
  }) {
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
                children: [...topChrome, ?volumeHint],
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
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 2,
                        child: _buildPrevButton(
                          compact: compact,
                          blocked: blocked,
                          accent: accent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: _buildNextButton(
                          compact: compact,
                          blocked: blocked,
                          accent: accent,
                        ),
                      ),
                    ],
                  );
                }

                final useEqualFlex = paneHeight < 232;
                final prevFlex = useEqualFlex ? 1 : 2;
                final nextFlex = useEqualFlex ? 1 : 3;
                final totalFlex = prevFlex + nextFlex;
                final usableHeight = paneHeight - 12;
                final prevHeight = usableHeight * prevFlex / totalFlex;
                final nextHeight = usableHeight * nextFlex / totalFlex;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: prevFlex,
                      child: _buildPrevButton(
                        compact: prevHeight < 96,
                        blocked: blocked,
                        accent: accent,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      flex: nextFlex,
                      child: _buildNextButton(
                        compact: nextHeight < 96,
                        blocked: blocked,
                        accent: accent,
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

  Widget _buildPortraitBody({
    required BoxConstraints viewportConstraints,
    required double contentWidth,
    required double minContentHeight,
    required List<Widget> topChrome,
    required Widget? volumeHint,
    required bool blocked,
    required Color accent,
  }) {
    final compactPortraitPrev = viewportConstraints.maxHeight < 520.0;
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
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: 2,
                            child: _buildPrevButton(
                              compact: compactPortraitPrev,
                              blocked: blocked,
                              accent: accent,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 3,
                            child: _buildNextButton(
                              compact: false,
                              blocked: blocked,
                              accent: accent,
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: 2,
                            child: _buildPrevButton(
                              compact: compactPortraitPrev,
                              blocked: blocked,
                              accent: accent,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Expanded(
                            flex: 3,
                            child: _buildNextButton(
                              compact: false,
                              blocked: blocked,
                              accent: accent,
                            ),
                          ),
                        ],
                      ),
              ),
              ?volumeHint,
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxPcSelectorWidth = screenWidth < 400 ? 104.0 : 130.0;
    final maxStatusBadgeWidth = screenWidth < 400 ? 104.0 : 140.0;

    return ListenableBuilder(
      listenable: _sessionCoordinator,
      builder: (context, _) {
        final blocked = _sessionCoordinator.isInputBlocked;

        return Scaffold(
          backgroundColor: colors.canvas,
          appBar: _buildAppBar(
            colors: colors,
            maxPcSelectorWidth: maxPcSelectorWidth,
            maxStatusBadgeWidth: maxStatusBadgeWidth,
          ),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, viewportConstraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                final contentWidth = math.max(
                  0.0,
                  viewportConstraints.maxWidth - 32.0,
                );
                final minContentHeight = math.max(
                  0.0,
                  viewportConstraints.maxHeight - 28.0,
                );
                final isLandscapeTwoPane =
                    viewportConstraints.maxWidth >= 560.0 &&
                    viewportConstraints.maxHeight < 480.0;
                final actionAreaWidth = isLandscapeTwoPane
                    ? math.max(0.0, (contentWidth - 16.0) * 5 / 9)
                    : contentWidth;
                final wideActionRow =
                    actionAreaWidth >= 520.0 && textScale <= 1.2;

                final topChrome = _buildTopChrome(
                  colors: colors,
                  accent: accent,
                  blocked: blocked,
                  wideActionRow: wideActionRow,
                );
                final volumeHint = (isAndroid && _volumeKeysNavigateSlides)
                    ? _buildVolumeHint(colors)
                    : null;

                if (isLandscapeTwoPane) {
                  return _buildLandscapeBody(
                    topChrome: topChrome,
                    volumeHint: volumeHint,
                    blocked: blocked,
                    accent: accent,
                  );
                }

                return _buildPortraitBody(
                  viewportConstraints: viewportConstraints,
                  contentWidth: contentWidth,
                  minContentHeight: minContentHeight,
                  topChrome: topChrome,
                  volumeHint: volumeHint,
                  blocked: blocked,
                  accent: accent,
                );
              },
            ),
          ),
        );
      },
    );
  }
}
