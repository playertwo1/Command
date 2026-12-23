import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:command/core/core.dart';
import 'desktop_stream_controller.dart';
import 'live_screen_viewport_controller.dart';
import 'live_screen_zoom_reset_chip.dart';
import 'screen_coordinate_mapper.dart';
import '../home/friendly_pc_error.dart';
import '../remote_input/keyboard_input_queue.dart';
import '../remote_input/trackpad_keyboard_panel.dart';

class DesktopLiveStreamViewer extends StatelessWidget {
  static const double compactHeaderBreakpoint = 360;

  final DesktopStreamController controller;
  final String baseUrl;
  final String? apiKey;
  final CommandClient? client;
  final List<DisplayInfo>? displays;
  final String? selectedDisplayId;
  final ValueChanged<DisplayInfo>? onSelectDisplay;

  const DesktopLiveStreamViewer({
    super.key,
    required this.controller,
    required this.baseUrl,
    this.apiKey,
    this.client,
    this.displays,
    this.selectedDisplayId,
    this.onSelectDisplay,
  });

  List<DisplayInfo> _effectiveDisplaysFor(DesktopStreamControlState state) =>
      displays ?? state.displays;

  String? _effectiveDisplayIdFor(DesktopStreamControlState state) =>
      selectedDisplayId ?? state.displayId;

  void _handleSelectDisplay(DisplayInfo display) {
    controller.setDisplayId(display.id);
    onSelectDisplay?.call(display);
    if (controller.isPlaying) {
      unawaited(controller.start(
        baseUrl: baseUrl,
        apiKey: apiKey,
        displayId: display.id,
      ));
    }
  }

  void _openFullscreen(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DesktopFullScreenViewerPage(
          controller: controller,
          baseUrl: baseUrl,
          apiKey: apiKey,
          client: client,
          displays: displays,
          selectedDisplayId: selectedDisplayId,
          onSelectDisplay: onSelectDisplay,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final primary = theme.colorScheme.primary;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Cabeçalho do Card
            LayoutBuilder(
              builder: (context, constraints) {
                final isCompactHeader =
                    constraints.maxWidth < compactHeaderBreakpoint;

                final titleRow = Row(
                  children: [
                    Icon(Icons.videocam_outlined, size: 20, color: primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        tr('Tela ao Vivo'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                );

                final fpsBadge = ValueListenableBuilder<DesktopStreamControlState>(
                  valueListenable: controller.controlStateListenable,
                  builder: (context, state, _) {
                    if (!state.isPlaying) return const SizedBox.shrink();
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.success.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: colors.success.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: colors.success,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              ValueListenableBuilder<int>(
                                valueListenable: controller.fpsListenable,
                                builder: (context, fps, _) => Text(
                                  '$fps FPS',
                                  style: TextStyle(
                                    color: colors.success,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    );
                  },
                );

                final displaySelector =
                    ValueListenableBuilder<DesktopStreamControlState>(
                  valueListenable: controller.controlStateListenable,
                  builder: (context, state, _) {
                    final availableDisplays = _effectiveDisplaysFor(state);
                    if (availableDisplays.length <= 1) {
                      return const SizedBox.shrink();
                    }
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DisplaySelectorMenu(
                          key: const Key('live-stream-display-selector'),
                          displays: availableDisplays,
                          selectedDisplayId: _effectiveDisplayIdFor(state),
                          onSelectDisplay: _handleSelectDisplay,
                          variant: DisplaySelectorVariant.compactPill,
                        ),
                        const SizedBox(width: 4),
                      ],
                    );
                  },
                );

                final qualityMenu =
                    ValueListenableBuilder<DesktopStreamControlState>(
                  valueListenable: controller.controlStateListenable,
                  builder: (context, state, _) {
                    return PopupMenuButton<StreamQualityPreset>(
                      tooltip: tr('Qualidade do Stream'),
                      icon: const Icon(Icons.tune, size: 20),
                      onSelected: (preset) {
                        controller.setPreset(preset);
                        if (controller.isPlaying) {
                          controller.start(
                            baseUrl: baseUrl,
                            apiKey: apiKey,
                          );
                        }
                      },
                      itemBuilder: (context) => [
                        for (final preset in StreamQualityPreset.values)
                          PopupMenuItem(
                            value: preset,
                            child: Row(
                              children: [
                                if (preset == state.preset)
                                  Icon(
                                    Icons.check,
                                    size: 16,
                                    color: primary,
                                  )
                                else
                                  const SizedBox(width: 16),
                                const SizedBox(width: 8),
                                Text(tr(preset.label)),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                );

                final audioToggleButton =
                    ValueListenableBuilder<DesktopStreamControlState>(
                  valueListenable: controller.controlStateListenable,
                  builder: (context, state, _) {
                    if (!state.isPlaying) return const SizedBox.shrink();
                    final enabled = state.audioEnabled;
                    return IconButton(
                      key: const Key('live-stream-audio-toggle'),
                      icon: Icon(
                        enabled ? Icons.volume_up : Icons.volume_off,
                        size: 20,
                        color: enabled ? primary : null,
                      ),
                      tooltip: enabled
                          ? tr('Silenciar áudio do PC')
                          : tr('Ouvir áudio do PC'),
                      onPressed: () {
                        unawaited(
                          controller.setAudioEnabled(
                            !enabled,
                            baseUrl: baseUrl,
                            apiKey: apiKey,
                            bearerToken: client?.bearerToken,
                            certificatePin: client?.certificatePin,
                          ),
                        );
                      },
                    );
                  },
                );

                final fullscreenButton = IconButton(
                  icon: const Icon(Icons.fullscreen, size: 22),
                  tooltip: tr('Tela Cheia com Toque'),
                  onPressed: () => _openFullscreen(context),
                );

                if (isCompactHeader) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(child: titleRow),
                          const SizedBox(width: 8),
                          audioToggleButton,
                          fullscreenButton,
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          fpsBadge,
                          displaySelector,
                          const Spacer(),
                          qualityMenu,
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: titleRow),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        fpsBadge,
                        displaySelector,
                        audioToggleButton,
                        qualityMenu,
                        fullscreenButton,
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 6),
            Text(
              tr('Transmissão contínua em tempo real do monitor principal'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 12),

            // Caixa de erro, se houver
            ValueListenableBuilder<DesktopStreamControlState>(
              valueListenable: controller.controlStateListenable,
              builder: (context, state, _) {
                final errorMessage = state.errorMessage;
                if (errorMessage == null) return const SizedBox.shrink();
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AccessibleStatusRegion(
                      announcement: errorMessage,
                      assertiveness: Assertiveness.assertive,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colors.danger.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: colors.danger.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline,
                              color: colors.danger,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                errorMessage,
                                style: TextStyle(
                                  color: colors.danger,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                );
              },
            ),

            // Área do Vídeo/Frame
            ValueListenableBuilder<DesktopStreamControlState>(
              valueListenable: controller.controlStateListenable,
              builder: (context, state, _) {
                return AccessibleSurface(
                  key: const ValueKey('desktop_live_stream_preview_surface'),
                  onTap: state.isPlaying
                      ? () => _openFullscreen(context)
                      : null,
                  semanticLabel: tr('Abrir tela ao vivo em tela cheia'),
                  borderRadius: BorderRadius.circular(10),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      height: 200,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: colors.mediaCanvas,
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant
                              .withValues(alpha: 0.4),
                        ),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (state.hasFrame)
                            _DesktopStreamVideoSurface(
                              controller: controller,
                              expand: true,
                            )
                          else if (state.isPlaying)
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                CircularProgressIndicator(color: primary),
                                const SizedBox(height: 12),
                                Text(
                                  tr('Conectando ao stream do PC...'),
                                  style: TextStyle(
                                    color: colors.onScrimMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            )
                          else
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.tv_off,
                                  size: 40,
                                  color: colors.onScrimMuted
                                      .withValues(alpha: 0.6),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  tr('Transmissão pausada'),
                                  style: TextStyle(
                                    color: colors.onScrimMuted,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          if (state.hasFrame)
                            Positioned(
                              bottom: 8,
                              right: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.scrim,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.touch_app,
                                      size: 14,
                                      color: colors.onScrimMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      tr('Toque para tela cheia'),
                                      style: TextStyle(
                                        color: colors.onScrimMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),

            // Barra de Ação
            ValueListenableBuilder<DesktopStreamControlState>(
              valueListenable: controller.controlStateListenable,
              builder: (context, state, _) {
                return SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: state.isPlaying
                          ? colors.danger.withValues(alpha: 0.15)
                          : primary,
                      foregroundColor: state.isPlaying
                          ? colors.danger
                          : theme.colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: Icon(
                      state.isPlaying ? Icons.pause : Icons.play_arrow,
                      size: 20,
                    ),
                    label: Text(
                      state.isPlaying
                          ? tr('Pausar Transmissão')
                          : tr('Assistir Tela ao Vivo'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onPressed: () {
                      if (controller.isPlaying) {
                        controller.stop();
                      } else {
                        controller.start(baseUrl: baseUrl, apiKey: apiKey);
                      }
                    },
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class DesktopFullScreenViewerPage extends StatefulWidget {
  final DesktopStreamController controller;
  final String baseUrl;
  final String? apiKey;
  final CommandClient? client;
  final List<DisplayInfo>? displays;
  final String? selectedDisplayId;
  final ValueChanged<DisplayInfo>? onSelectDisplay;

  const DesktopFullScreenViewerPage({
    super.key,
    required this.controller,
    required this.baseUrl,
    this.apiKey,
    this.client,
    this.displays,
    this.selectedDisplayId,
    this.onSelectDisplay,
  });

  @override
  State<DesktopFullScreenViewerPage> createState() => _DesktopFullScreenViewerPageState();
}

class _DesktopFullScreenViewerPageState extends State<DesktopFullScreenViewerPage> {
  final LiveScreenViewportController _viewportController = LiveScreenViewportController();
  late final KeyboardInputQueue _keyboardQueue;
  late final TrackpadKeyboardController _keyboardController;

  bool _touchToClickEnabled = true;
  Offset? _tapRipplePosition;
  Timer? _rippleTimer;
  String? _statusBannerMessage;
  bool _statusBannerIsError = true;
  bool _sessionStarted = false;
  Future<void>? _sessionStartFuture;

  Size? _lastContainerSize;
  Orientation? _lastOrientation;

  int _pointerCount = 0;
  int _maxPointerCountInGesture = 0;
  bool _multiFingerGestureUsed = false;
  bool _suppressNextTap = false;

  void _handleStreamChanged() {
    final containerSize = _lastContainerSize;
    if (containerSize == null) return;
    _viewportController.syncLayout(
      viewportSize: containerSize,
      aspectRatio: widget.controller.aspectRatio,
      orientation: _lastOrientation,
      targetId: widget.baseUrl,
      notify: true,
    );
  }

  @override
  void initState() {
    super.initState();
    _keyboardQueue = KeyboardInputQueue(
      onSendText: _dispatchTextInput,
      onSendKey: _dispatchKeyInput,
      onError: _handleKeyboardError,
    );
    _keyboardController = TrackpadKeyboardController(
      isInputBlocked: () => false,
      onSendKey: _sendKeyboardKey,
      onEnqueueText: _enqueueKeyboardText,
      onSendComposeText: _sendComposeText,
      onResetQueue: _keyboardQueue.reset,
    );
    widget.controller.addListener(_handleStreamChanged);
    _initSessionIfNeeded();
  }

  @override
  void didUpdateWidget(covariant DesktopFullScreenViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleStreamChanged);
      widget.controller.addListener(_handleStreamChanged);
      _viewportController.reset();
    } else if (oldWidget.baseUrl != widget.baseUrl) {
      _viewportController.reset();
    }
    if (oldWidget.client != widget.client || oldWidget.baseUrl != widget.baseUrl) {
      _keyboardQueue.reset();
      _sessionStarted = false;
    }
  }

  Future<void> _initSessionIfNeeded() async {
    final client = widget.client;
    if (client == null || _sessionStarted) return;
    if (!_touchToClickEnabled && !_keyboardController.showPanel) return;
    if (_sessionStartFuture != null) {
      await _sessionStartFuture;
      return;
    }
    final future = _startSession(client);
    _sessionStartFuture = future;
    try {
      await future;
    } finally {
      if (identical(_sessionStartFuture, future)) {
        _sessionStartFuture = null;
      }
    }
  }

  Future<void> _startSession(CommandClient client) async {
    try {
      await client.startRemoteInputSession();
      _sessionStarted = true;
    } on RemoteInputLockedException catch (e) {
      _setStatusMessage(e.message, isError: true);
    } on RemoteInputForbiddenException catch (e) {
      _setStatusMessage(e.message, isError: true);
    } on RemoteInputConflictException catch (e) {
      _setStatusMessage(e.message, isError: true);
    } on RemoteInputSessionExpiredException catch (e) {
      _setStatusMessage(e.message, isError: true);
    } catch (_) {}
  }

  void _toggleKeyboardPanel() {
    _keyboardController.togglePanel();
    if (_keyboardController.showPanel) {
      unawaited(_initSessionIfNeeded());
    }
  }

  void _sendKeyboardKey(String key) {
    if (widget.client == null) {
      _setStatusMessage(tr('Cliente de controle não configurado.'), isError: true);
      return;
    }
    _keyboardQueue.enqueueKey(key);
  }

  void _enqueueKeyboardText(String text) {
    if (widget.client == null) {
      _setStatusMessage(tr('Cliente de controle não configurado.'), isError: true);
      return;
    }
    _keyboardQueue.enqueueText(text);
  }

  bool _sendComposeText(String text) {
    if (text.isEmpty) return false;
    if (widget.client == null) {
      _setStatusMessage(tr('Cliente de controle não configurado.'), isError: true);
      return false;
    }
    if (text.length > KeyboardInputQueue.maxTextLengthPerRequest) {
      _setStatusMessage(
        tr('Texto excede o limite máximo permitido de 500 caracteres.'),
        isError: true,
      );
      return false;
    }
    _keyboardQueue.enqueueText(text);
    return true;
  }

  Future<void> _dispatchTextInput(String text) async {
    final client = widget.client;
    if (client == null) return;
    if (!_sessionStarted) {
      await _initSessionIfNeeded();
      if (!_sessionStarted) return;
    }
    await client.sendTextInput(text);
    _clearStatusMessage();
  }

  Future<void> _dispatchKeyInput(String key) async {
    final client = widget.client;
    if (client == null) return;
    if (!_sessionStarted) {
      await _initSessionIfNeeded();
      if (!_sessionStarted) return;
    }
    await client.sendKeyInput(key);
    _clearStatusMessage();
  }

  void _handleKeyboardError(Object error) {
    if (error is RemoteInputLockedException) {
      _keyboardQueue.reset();
      _setStatusMessage(error.message, isError: true);
    } else if (error is RemoteInputForbiddenException) {
      _keyboardQueue.reset();
      _setStatusMessage(error.message, isError: true);
    } else if (error is RemoteInputConflictException) {
      _keyboardQueue.reset();
      _setStatusMessage(error.message, isError: true);
    } else if (error is RemoteInputSessionExpiredException) {
      _sessionStarted = false;
      _keyboardQueue.reset();
      final raw = error.message.trim();
      final message = (raw.isEmpty || raw.toUpperCase() == 'NO_ACTIVE_SESSION')
          ? tr('Sessão expirada por inatividade (60s). Toque para reconectar.')
          : error.message;
      _setStatusMessage(message, isError: true);
    } else if (error is RemoteInputTextTooLargeException) {
      _setStatusMessage(error.message, isError: true);
    } else if (error is RemoteInputRateLimitException) {
      _setStatusMessage(error.message, isError: true);
    } else {
      _setStatusMessage(
        '${tr("Falha ao enviar entrada de teclado")}: ${friendlyPcError(error)}',
        isError: true,
      );
    }
  }

  void _setStatusMessage(String message, {bool isError = true}) {
    if (!mounted) return;
    setState(() {
      _statusBannerMessage = message;
      _statusBannerIsError = isError;
    });
  }

  void _clearStatusMessage() {
    if (_statusBannerMessage != null && mounted) {
      setState(() {
        _statusBannerMessage = null;
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleStreamChanged);
    _rippleTimer?.cancel();
    _keyboardController.textFocusNode.unfocus();
    _keyboardQueue.dispose();
    _keyboardController.dispose();
    _viewportController.dispose();
    // R2.1: Encerrar stream ao sair da tela
    widget.controller.stop();
    if (_sessionStarted && widget.client != null) {
      widget.client!.endRemoteInputSession().catchError((_) => null);
    }
    super.dispose();
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_pointerCount == 0) {
      _maxPointerCountInGesture = 0;
      _multiFingerGestureUsed = false;
      _suppressNextTap = false;
    }
    _pointerCount++;
    if (_pointerCount > _maxPointerCountInGesture) {
      _maxPointerCountInGesture = _pointerCount;
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (_pointerCount > 0) {
      _pointerCount--;
    }
    if (_pointerCount == 0) {
      if (_multiFingerGestureUsed || _maxPointerCountInGesture >= 2) {
        _suppressNextTap = true;
      }
      _maxPointerCountInGesture = 0;
      _multiFingerGestureUsed = false;
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (_pointerCount > 0) {
      _pointerCount--;
    }
    if (_pointerCount == 0) {
      if (_multiFingerGestureUsed || _maxPointerCountInGesture >= 2) {
        _suppressNextTap = true;
      }
      _maxPointerCountInGesture = 0;
      _multiFingerGestureUsed = false;
    }
  }

  void _handleScaleStart(ScaleStartDetails details) {
    if (details.pointerCount >= 2 || _viewportController.isZoomed) {
      _viewportController.beginGesture(details.localFocalPoint);
    }
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2) {
      _multiFingerGestureUsed = true;
      _viewportController.updateGesture(
        scale: details.scale,
        focalPoint: details.localFocalPoint,
      );
      return;
    }

    if (_maxPointerCountInGesture >= 2 || _multiFingerGestureUsed) {
      return;
    }

    if (_viewportController.isZoomed) {
      _viewportController.panBy(details.focalPointDelta);
    }
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    if (_multiFingerGestureUsed) {
      _suppressNextTap = true;
    }
  }

  Future<void> _handleTapAt(Offset localPosition, Size containerSize, {String button = 'left'}) async {
    if (!_touchToClickEnabled) return;
    if (_suppressNextTap) {
      _suppressNextTap = false;
      return;
    }
    if (_pointerCount >= 2 || _multiFingerGestureUsed) {
      return;
    }

    final client = widget.client;
    if (client == null) {
      _setStatusMessage(tr('Cliente de controle não configurado.'), isError: true);
      return;
    }

    final norm = ScreenCoordinateMapper.mapContainerToNormalized(
      localPosition: localPosition,
      containerSize: containerSize,
      imageAspectRatio: widget.controller.aspectRatio,
      viewportTransform: _viewportController.transform,
    );

    if (norm == null) {
      // Toque ocorreu na barra preta (letterbox/pillarbox)
      return;
    }

    // Feedback visual animado na coordenada exata do toque
    setState(() {
      _tapRipplePosition = localPosition;
    });
    _rippleTimer?.cancel();
    _rippleTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        setState(() {
          _tapRipplePosition = null;
        });
      }
    });

    try {
      await client.sendMouseClick(
        button,
        normalizedX: norm.dx,
        normalizedY: norm.dy,
        displayId: widget.controller.displayId ?? widget.selectedDisplayId,
      );
      _clearStatusMessage();
    } on RemoteInputLockedException catch (e) {
      _setStatusMessage(e.message, isError: true);
    } on RemoteInputForbiddenException catch (e) {
      _setStatusMessage(e.message, isError: true);
    } on RemoteInputConflictException catch (e) {
      _setStatusMessage(e.message, isError: true);
    } catch (e) {
      _setStatusMessage('${tr("Falha ao enviar clique")}: ${friendlyPcError(e)}', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final cmd = CommandTheme.of(context);
    final primary = theme.colorScheme.primary;
    final bannerColor = _statusBannerIsError ? colors.danger : colors.success;
    final orientation = MediaQuery.maybeOrientationOf(context);
    return Scaffold(
      backgroundColor: colors.mediaCanvas,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _keyboardController,
          builder: (context, _) {
            final showKeyboardPanel = _keyboardController.showPanel;
            return LayoutBuilder(
              builder: (context, outerConstraints) {
                final sideKeyboard = showKeyboardPanel &&
                    (outerConstraints.maxWidth >= 600 ||
                        outerConstraints.maxHeight < 300);

                final videoArea = LayoutBuilder(
                  builder: (context, constraints) {
                    final containerSize =
                        Size(constraints.maxWidth, constraints.maxHeight);
                    _lastContainerSize = containerSize;
                    _lastOrientation = orientation;
                    _viewportController.syncLayout(
                      viewportSize: containerSize,
                      aspectRatio: widget.controller.aspectRatio,
                      orientation: orientation,
                      targetId: widget.baseUrl,
                      notify: false,
                    );

                    return Stack(
                      children: [
                        Center(
                          child: ValueListenableBuilder<DesktopStreamControlState>(
                            valueListenable:
                                widget.controller.controlStateListenable,
                            builder: (context, state, _) {
                              if (!state.hasFrame) {
                                return Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (state.isPlaying)
                                      CircularProgressIndicator(color: primary)
                                    else
                                      Icon(
                                        Icons.tv_off,
                                        size: 48,
                                        color: colors.onScrimMuted
                                            .withValues(alpha: 0.6),
                                      ),
                                    const SizedBox(height: 12),
                                    Text(
                                      state.isPlaying
                                          ? tr('Carregando stream...')
                                          : tr('Transmissão pausada'),
                                      style:
                                          TextStyle(color: colors.onScrimMuted),
                                    ),
                                  ],
                                );
                              }

                              return Listener(
                                onPointerDown: _handlePointerDown,
                                onPointerUp: _handlePointerUp,
                                onPointerCancel: _handlePointerCancel,
                                child: GestureDetector(
                                  key: const ValueKey(
                                    'desktop_preview_gesture_detector',
                                  ),
                                  behavior: HitTestBehavior.opaque,
                                  onScaleStart: _handleScaleStart,
                                  onScaleUpdate: _handleScaleUpdate,
                                  onScaleEnd: _handleScaleEnd,
                                  onTapUp: _touchToClickEnabled
                                      ? (details) {
                                          _handleTapAt(
                                            details.localPosition,
                                            containerSize,
                                            button: 'left',
                                          );
                                        }
                                      : null,
                                  onSecondaryTapUp: _touchToClickEnabled
                                      ? (details) {
                                          _handleTapAt(
                                            details.localPosition,
                                            containerSize,
                                            button: 'right',
                                          );
                                        }
                                      : null,
                                  onLongPressStart: _touchToClickEnabled
                                      ? (details) {
                                          if (_suppressNextTap ||
                                              _pointerCount >= 2 ||
                                              _multiFingerGestureUsed) {
                                            return;
                                          }
                                          HapticFeedback.mediumImpact();
                                          _handleTapAt(
                                            details.localPosition,
                                            containerSize,
                                            button: 'right',
                                          );
                                        }
                                      : null,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      ClipRect(
                                        child: ListenableBuilder(
                                          listenable: _viewportController,
                                          child: _DesktopStreamVideoSurface(
                                            controller: widget.controller,
                                          ),
                                          builder: (context, child) => Transform(
                                            key: const ValueKey(
                                              'desktop_viewport_transform',
                                            ),
                                            transform:
                                                _viewportController.transform,
                                            child: child,
                                          ),
                                        ),
                                      ),
                                      if (_tapRipplePosition != null)
                                        Positioned(
                                          left: _tapRipplePosition!.dx - 18,
                                          top: _tapRipplePosition!.dy - 18,
                                          child: IgnorePointer(
                                            child: Container(
                                              width: 36,
                                              height: 36,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: primary.withValues(
                                                  alpha: 0.4,
                                                ),
                                                border: Border.all(
                                                  color: primary,
                                                  width: 2,
                                                ),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: primary.withValues(
                                                      alpha: 0.6,
                                                    ),
                                                    blurRadius: 10,
                                                    spreadRadius: 2,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),

                        // Barra superior de ações
                        Positioned(
                          top: 12,
                          left: 12,
                          right: 12,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircleAvatar(
                                    backgroundColor: colors.scrim,
                                    child: AccessibleIconButton(
                                      icon: Icon(
                                        Icons.arrow_back,
                                        color: colors.onScrim,
                                      ),
                                      tooltip: tr('Voltar'),
                                      onPressed: () =>
                                          Navigator.of(context).pop(),
                                    ),
                                  ),
                                  ListenableBuilder(
                                    listenable: _viewportController,
                                    builder: (context, _) {
                                      if (!_viewportController.isZoomed) {
                                        return const SizedBox.shrink();
                                      }
                                      return LiveScreenZoomResetChip(
                                        key: const ValueKey(
                                          'desktop_zoom_reset_chip',
                                        ),
                                        scale: _viewportController.scale,
                                        onReset: _viewportController.reset,
                                        margin: const EdgeInsets.only(left: 8),
                                      );
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  reverse: true,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ValueListenableBuilder<
                                          DesktopStreamControlState>(
                                        valueListenable: widget
                                            .controller.controlStateListenable,
                                        builder: (context, state, _) {
                                          if (!state.isPlaying) {
                                            return const SizedBox.shrink();
                                          }
                                          return Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colors.scrim,
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              border: Border.all(
                                                color: colors.success,
                                              ),
                                            ),
                                            child: ValueListenableBuilder<int>(
                                              valueListenable:
                                                  widget.controller.fpsListenable,
                                              builder: (context, fps, _) => Text(
                                                '$fps FPS',
                                                style: TextStyle(
                                                  color: colors.success,
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 8),

                                      // Alternador do painel de teclado virtual
                                      CircleAvatar(
                                        backgroundColor: showKeyboardPanel
                                            ? primary.withValues(alpha: 0.3)
                                            : colors.scrim,
                                        child: AccessibleIconButton(
                                          key: const ValueKey(
                                            'desktop_keyboard_toggle_button',
                                          ),
                                          toggled: showKeyboardPanel,
                                          icon: Icon(
                                            Icons.keyboard,
                                            color: showKeyboardPanel
                                                ? primary
                                                : colors.onScrimMuted,
                                            size: 20,
                                          ),
                                          tooltip: tr('Alternar Teclado'),
                                          onPressed: _toggleKeyboardPanel,
                                        ),
                                      ),
                                      const SizedBox(width: 8),

                                      // Alternador de Modo: Toque para Clicar vs Zoom/Navegação
                                      CircleAvatar(
                                        backgroundColor: _touchToClickEnabled
                                            ? primary.withValues(alpha: 0.3)
                                            : colors.scrim,
                                        child: AccessibleIconButton(
                                          key: const ValueKey(
                                            'desktop_mode_toggle_button',
                                          ),
                                          toggled: _touchToClickEnabled,
                                          icon: Icon(
                                            _touchToClickEnabled
                                                ? Icons.touch_app
                                                : Icons.pan_tool_outlined,
                                            color: _touchToClickEnabled
                                                ? primary
                                                : colors.onScrimMuted,
                                            size: 20,
                                          ),
                                          tooltip: _touchToClickEnabled
                                              ? tr('Toque-para-clicar ativo')
                                              : tr('Zoom/Navegação ativo'),
                                          onPressed: () {
                                            setState(() {
                                              _touchToClickEnabled =
                                                  !_touchToClickEnabled;
                                            });
                                            if (_touchToClickEnabled) {
                                              _initSessionIfNeeded();
                                            }
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),

                                      // Alternador de monitor (visível somente com múltiplos monitores)
                                      ValueListenableBuilder<
                                          DesktopStreamControlState>(
                                        valueListenable: widget
                                            .controller.controlStateListenable,
                                        builder: (context, state, _) {
                                          final availableDisplays =
                                              widget.displays ?? state.displays;
                                          if (availableDisplays.length <= 1) {
                                            return const SizedBox.shrink();
                                          }
                                          return Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              DisplaySelectorMenu(
                                                key: const Key(
                                                  'fullscreen-display-selector',
                                                ),
                                                displays: availableDisplays,
                                                selectedDisplayId:
                                                    state.displayId ??
                                                    widget.selectedDisplayId,
                                                variant: DisplaySelectorVariant
                                                    .circularFullscreen,
                                                onSelectDisplay: (display) {
                                                  _viewportController.reset();
                                                  widget.controller.setDisplayId(
                                                    display.id,
                                                  );
                                                  widget.onSelectDisplay
                                                      ?.call(display);
                                                  if (widget
                                                      .controller.isPlaying) {
                                                    unawaited(
                                                      widget.controller.start(
                                                        baseUrl: widget.baseUrl,
                                                        apiKey: widget.apiKey,
                                                        displayId: display.id,
                                                      ),
                                                    );
                                                  }
                                                },
                                              ),
                                              const SizedBox(width: 8),
                                            ],
                                          );
                                        },
                                      ),

                                      // Menu de qualidade
                                      ValueListenableBuilder<
                                          DesktopStreamControlState>(
                                        valueListenable: widget
                                            .controller.controlStateListenable,
                                        builder: (context, state, _) {
                                          return CircleAvatar(
                                            backgroundColor: colors.scrim,
                                            child: PopupMenuButton<
                                                StreamQualityPreset>(
                                              tooltip: tr('Qualidade'),
                                              icon: Icon(
                                                Icons.tune,
                                                color: colors.onScrim,
                                                size: 20,
                                              ),
                                              onSelected: (preset) {
                                                widget.controller
                                                    .setPreset(preset);
                                                if (widget
                                                    .controller.isPlaying) {
                                                  widget.controller.start(
                                                    baseUrl: widget.baseUrl,
                                                    apiKey: widget.apiKey,
                                                  );
                                                }
                                              },
                                              itemBuilder: (context) => [
                                                for (final preset
                                                    in StreamQualityPreset
                                                        .values)
                                                  PopupMenuItem(
                                                    value: preset,
                                                    child: Row(
                                                      children: [
                                                        if (preset ==
                                                            state.preset)
                                                          Icon(
                                                            Icons.check,
                                                            size: 16,
                                                            color: primary,
                                                          )
                                                        else
                                                          const SizedBox(
                                                            width: 16,
                                                          ),
                                                        const SizedBox(width: 8),
                                                        Text(tr(preset.label)),
                                                      ],
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 8),

                                      ValueListenableBuilder<
                                          DesktopStreamControlState>(
                                        valueListenable: widget
                                            .controller.controlStateListenable,
                                        builder: (context, state, _) {
                                          return CircleAvatar(
                                            backgroundColor: colors.scrim,
                                            child: AccessibleIconButton(
                                              icon: Icon(
                                                state.isPlaying
                                                    ? Icons.pause
                                                    : Icons.play_arrow,
                                                color: colors.onScrim,
                                              ),
                                              tooltip: state.isPlaying
                                                  ? tr('Pausar transmissão')
                                                  : tr('Iniciar transmissão'),
                                              toggled: state.isPlaying,
                                              onPressed: () {
                                                if (widget
                                                    .controller.isPlaying) {
                                                  widget.controller.stop();
                                                } else {
                                                  widget.controller.start(
                                                    baseUrl: widget.baseUrl,
                                                    apiKey: widget.apiKey,
                                                  );
                                                }
                                              },
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Mensagem de bloqueio / erro em banner
                        if (_statusBannerMessage != null)
                          Positioned(
                            top: 68,
                            left: 16,
                            right: 16,
                            child: AccessibleStatusRegion(
                              announcement: _statusBannerMessage,
                              assertiveness: _statusBannerIsError
                                  ? Assertiveness.assertive
                                  : Assertiveness.polite,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: bannerColor.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: bannerColor.withValues(alpha: 0.5),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.lock_outline,
                                      size: 18,
                                      color: bannerColor,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _statusBannerMessage!,
                                        style: TextStyle(
                                          color: bannerColor,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        // Legenda de instrução de toque na base
                        if (_touchToClickEnabled && !showKeyboardPanel)
                          Positioned(
                            bottom: 16,
                            left: 24,
                            right: 24,
                            child: ValueListenableBuilder<
                                DesktopStreamControlState>(
                              valueListenable:
                                  widget.controller.controlStateListenable,
                              builder: (context, state, _) {
                                if (!state.hasFrame) {
                                  return const SizedBox.shrink();
                                }
                                return Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.scrim,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: colors.onScrim
                                            .withValues(alpha: 0.24),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.touch_app,
                                          size: 16,
                                          color: primary,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            tr(
                                              'Toque: Clique esquerdo | Toque longo: Direito',
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: colors.onScrim,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    );
                  },
                );

                if (!showKeyboardPanel) {
                  return videoArea;
                }

                if (sideKeyboard) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: videoArea),
                      SizedBox(
                        key: const ValueKey('desktop_keyboard_side_dock'),
                        width: (outerConstraints.maxWidth * 0.42).clamp(
                          0.0,
                          360.0,
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: cmd.surface,
                            border: Border(
                              left: BorderSide(color: cmd.border),
                            ),
                          ),
                          child: SingleChildScrollView(
                            child: TrackpadKeyboardPanel(
                              controller: _keyboardController,
                              wrapShortcuts: outerConstraints.maxHeight >= 360,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }

                return Column(
                  children: [
                    Expanded(child: videoArea),
                    ConstrainedBox(
                      key: const ValueKey('desktop_keyboard_bottom_dock'),
                      constraints: BoxConstraints(
                        maxHeight: outerConstraints.maxHeight * 0.45,
                      ),
                      child: SingleChildScrollView(
                        child: TrackpadKeyboardPanel(
                          controller: _keyboardController,
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _DesktopStreamVideoSurface extends StatelessWidget {
  const _DesktopStreamVideoSurface({
    required this.controller,
    this.expand = false,
  });

  final DesktopStreamController controller;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final semanticLabel = tr('Transmissão ao vivo da tela do PC');
    return RepaintBoundary(
      child: ValueListenableBuilder<DesktopStreamFrame>(
        valueListenable: controller.frameListenable,
        builder: (context, frame, _) {
          final preview = frame.previewImage;
          if (preview != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              controller.markRendered(preview);
            });
            return Semantics(
              image: true,
              label: semanticLabel,
              child: RawImage(
                image: preview,
                fit: BoxFit.contain,
                width: expand ? double.infinity : null,
                height: expand ? double.infinity : null,
              ),
            );
          }

          final rawBytes = frame.rawBytes;
          if (rawBytes != null) {
            return AccessibleImage.memory(
              rawBytes,
              semanticLabel: semanticLabel,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              width: expand ? double.infinity : null,
              height: expand ? double.infinity : null,
            );
          }

          return const SizedBox.shrink();
        },
      ),
    );
  }
}
