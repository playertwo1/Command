import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:command/core/core.dart';
import 'desktop_stream_controller.dart';
import 'live_screen_viewport_controller.dart';
import 'live_screen_zoom_reset_chip.dart';
import 'screen_coordinate_mapper.dart';
import '../home/friendly_pc_error.dart';

class DesktopLiveStreamViewer extends StatelessWidget {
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

  List<DisplayInfo> get _effectiveDisplays =>
      displays ?? controller.displays;

  String? get _effectiveDisplayId =>
      selectedDisplayId ?? controller.displayId;

  DisplayInfo? get _activeDisplay {
    final list = _effectiveDisplays;
    if (list.isEmpty) return null;
    final id = _effectiveDisplayId;
    if (id != null && id.isNotEmpty) {
      for (final d in list) {
        if (d.id == id) return d;
      }
    }
    for (final d in list) {
      if (d.isPrimary) return d;
    }
    return list.first;
  }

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

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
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
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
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
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (controller.isPlaying) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: colors.success.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: colors.success.withValues(alpha: 0.4)),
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
                                Text(
                                  '${controller.fps} FPS',
                                  style: TextStyle(
                                    color: colors.success,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (_effectiveDisplays.length > 1) ...[
                          PopupMenuButton<DisplayInfo>(
                            key: const Key('live-stream-display-selector'),
                            tooltip: tr('Selecionar monitor'),
                            onSelected: _handleSelectDisplay,
                            itemBuilder: (context) => [
                              for (final display in _effectiveDisplays)
                                PopupMenuItem<DisplayInfo>(
                                  value: display,
                                  child: Row(
                                    children: [
                                      if (display.id == _activeDisplay?.id)
                                        Icon(Icons.check, size: 16, color: primary)
                                      else
                                        const SizedBox(width: 16),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          display.isPrimary
                                              ? '${display.name} (${tr("Principal")}) · ${display.resolutionLabel}'
                                              : '${display.name} · ${display.resolutionLabel}',
                                          overflow: TextOverflow.ellipsis,
                                          maxLines: 1,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.monitor, size: 14, color: primary),
                                  const SizedBox(width: 4),
                                  Text(
                                    _activeDisplay?.shortLabel ?? '1',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const Icon(Icons.arrow_drop_down, size: 14),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        PopupMenuButton<StreamQualityPreset>(
                          tooltip: tr('Qualidade do Stream'),
                          icon: const Icon(Icons.tune, size: 20),
                          onSelected: (preset) {
                            controller.setPreset(preset);
                            if (controller.isPlaying) {
                              controller.start(baseUrl: baseUrl, apiKey: apiKey);
                            }
                          },
                          itemBuilder: (context) => [
                            for (final preset in StreamQualityPreset.values)
                              PopupMenuItem(
                                value: preset,
                                child: Row(
                                  children: [
                                    if (preset == controller.preset)
                                      Icon(Icons.check, size: 16, color: primary)
                                    else
                                      const SizedBox(width: 16),
                                    const SizedBox(width: 8),
                                    Text(tr(preset.label)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.fullscreen, size: 22),
                          tooltip: tr('Tela Cheia com Toque'),
                          onPressed: () => _openFullscreen(context),
                        ),
                      ],
                    ),
                  ],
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
                if (controller.errorMessage != null) ...[
                  AccessibleStatusRegion(
                    announcement: controller.errorMessage,
                    assertiveness: Assertiveness.assertive,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: colors.danger.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline, color: colors.danger, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              controller.errorMessage!,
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

                // Área do Vídeo/Frame
                AccessibleSurface(
                  key: const ValueKey('desktop_live_stream_preview_surface'),
                  onTap: controller.isPlaying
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
                          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (controller.latestFrame != null)
                            AccessibleImage.memory(
                              controller.latestFrame!,
                              semanticLabel:
                                  tr('Transmissão ao vivo da tela do PC'),
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              width: double.infinity,
                              height: double.infinity,
                            )
                          else if (controller.isPlaying)
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                CircularProgressIndicator(color: primary),
                                const SizedBox(height: 12),
                                Text(
                                  tr('Conectando ao stream do PC...'),
                                  style: TextStyle(color: colors.onScrimMuted, fontSize: 12),
                                ),
                              ],
                            )
                          else
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.tv_off, size: 40, color: colors.onScrimMuted.withValues(alpha: 0.6)),
                                const SizedBox(height: 8),
                                Text(
                                  tr('Transmissão pausada'),
                                  style: TextStyle(color: colors.onScrimMuted, fontSize: 13),
                                ),
                              ],
                            ),
                          if (controller.latestFrame != null)
                            Positioned(
                              bottom: 8,
                              right: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: colors.scrim,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.touch_app, size: 14, color: colors.onScrimMuted),
                                    const SizedBox(width: 4),
                                    Text(
                                      tr('Toque para tela cheia'),
                                      style: TextStyle(color: colors.onScrimMuted, fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Barra de Ação
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: controller.isPlaying
                          ? colors.danger.withValues(alpha: 0.15)
                          : primary,
                      foregroundColor: controller.isPlaying
                          ? colors.danger
                          : theme.colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: Icon(controller.isPlaying ? Icons.pause : Icons.play_arrow, size: 20),
                    label: Text(
                      controller.isPlaying ? tr('Pausar Transmissão') : tr('Assistir Tela ao Vivo'),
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
                ),
              ],
            ),
          ),
        );
      },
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
  late Listenable _viewerListenable;

  bool _touchToClickEnabled = true;
  Offset? _tapRipplePosition;
  Timer? _rippleTimer;
  String? _statusBannerMessage;
  bool _statusBannerIsError = true;
  bool _sessionStarted = false;

  int _pointerCount = 0;
  int _maxPointerCountInGesture = 0;
  bool _multiFingerGestureUsed = false;
  bool _suppressNextTap = false;

  @override
  void initState() {
    super.initState();
    _viewerListenable = Listenable.merge([widget.controller, _viewportController]);
    _initSessionIfNeeded();
  }

  @override
  void didUpdateWidget(covariant DesktopFullScreenViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _viewerListenable = Listenable.merge([widget.controller, _viewportController]);
      _viewportController.reset();
    } else if (oldWidget.baseUrl != widget.baseUrl) {
      _viewportController.reset();
    }
  }

  Future<void> _initSessionIfNeeded() async {
    if (widget.client != null && _touchToClickEnabled) {
      try {
        await widget.client!.startRemoteInputSession();
        _sessionStarted = true;
      } on RemoteInputLockedException catch (e) {
        _setStatusMessage(e.message, isError: true);
      } on RemoteInputForbiddenException catch (e) {
        _setStatusMessage(e.message, isError: true);
      } on RemoteInputConflictException catch (e) {
        _setStatusMessage(e.message, isError: true);
      } catch (_) {}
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
    _rippleTimer?.cancel();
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
    final primary = theme.colorScheme.primary;
    final bannerColor = _statusBannerIsError ? colors.danger : colors.success;
    final orientation = MediaQuery.maybeOrientationOf(context);
    return Scaffold(
      backgroundColor: colors.mediaCanvas,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _viewerListenable,
          builder: (context, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                final containerSize = Size(constraints.maxWidth, constraints.maxHeight);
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
                      child: widget.controller.latestFrame != null
                          ? Listener(
                              onPointerDown: _handlePointerDown,
                              onPointerUp: _handlePointerUp,
                              onPointerCancel: _handlePointerCancel,
                              child: GestureDetector(
                                key: const ValueKey('desktop_preview_gesture_detector'),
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
                                      child: Transform(
                                        key: const ValueKey('desktop_viewport_transform'),
                                        transform: _viewportController.transform,
                                        child: AccessibleImage.memory(
                                          widget.controller.latestFrame!,
                                          semanticLabel: tr(
                                            'Transmissão ao vivo da tela do PC',
                                          ),
                                          fit: BoxFit.contain,
                                          gaplessPlayback: true,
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
                                              color: primary.withValues(alpha: 0.4),
                                              border: Border.all(color: primary, width: 2),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: primary.withValues(alpha: 0.6),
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
                            )
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (widget.controller.isPlaying)
                                  CircularProgressIndicator(color: primary)
                                else
                                  Icon(
                                    Icons.tv_off,
                                    size: 48,
                                    color: colors.onScrimMuted.withValues(alpha: 0.6),
                                  ),
                                const SizedBox(height: 12),
                                Text(
                                  widget.controller.isPlaying
                                      ? tr('Carregando stream...')
                                      : tr('Transmissão pausada'),
                                  style: TextStyle(color: colors.onScrimMuted),
                                ),
                              ],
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
                          CircleAvatar(
                            backgroundColor: colors.scrim,
                            child: AccessibleIconButton(
                              icon: Icon(Icons.arrow_back, color: colors.onScrim),
                              tooltip: tr('Voltar'),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              reverse: true,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_viewportController.isZoomed)
                                    LiveScreenZoomResetChip(
                                      key: const ValueKey('desktop_zoom_reset_chip'),
                                      scale: _viewportController.scale,
                                      onReset: _viewportController.reset,
                                      margin: const EdgeInsets.only(right: 8),
                                    ),
                                  if (widget.controller.isPlaying)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: colors.scrim,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(color: colors.success),
                                      ),
                                      child: Text(
                                        '${widget.controller.fps} FPS',
                                        style: TextStyle(
                                          color: colors.success,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(width: 8),

                                  // Alternador de Modo: Toque para Clicar vs Zoom/Navegação
                                  CircleAvatar(
                                    backgroundColor: _touchToClickEnabled
                                        ? primary.withValues(alpha: 0.3)
                                        : colors.scrim,
                                    child: AccessibleIconButton(
                                      key: const ValueKey('desktop_mode_toggle_button'),
                                      toggled: _touchToClickEnabled,
                                      icon: Icon(
                                        _touchToClickEnabled ? Icons.touch_app : Icons.pan_tool_outlined,
                                        color: _touchToClickEnabled ? primary : colors.onScrimMuted,
                                        size: 20,
                                      ),
                                      tooltip: _touchToClickEnabled
                                          ? tr('Toque-para-clicar ativo')
                                          : tr('Zoom/Navegação ativo'),
                                      onPressed: () {
                                        setState(() {
                                          _touchToClickEnabled = !_touchToClickEnabled;
                                        });
                                        if (_touchToClickEnabled) {
                                          _initSessionIfNeeded();
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),

                                  // Alternador de monitor (visível somente com múltiplos monitores)
                                  if ((widget.displays ?? widget.controller.displays).length > 1) ...[
                                    Builder(
                                      builder: (context) {
                                        final availableDisplays =
                                            widget.displays ?? widget.controller.displays;
                                        final currentId = widget.controller.displayId ??
                                            widget.selectedDisplayId;
                                        final currentDisplay = availableDisplays.firstWhere(
                                          (d) => d.id == currentId,
                                          orElse: () => availableDisplays.firstWhere(
                                            (d) => d.isPrimary,
                                            orElse: () => availableDisplays.first,
                                          ),
                                        );
                                        return CircleAvatar(
                                          backgroundColor: colors.scrim,
                                          child: PopupMenuButton<DisplayInfo>(
                                            key: const Key('fullscreen-display-selector'),
                                            tooltip: tr('Selecionar monitor'),
                                            onSelected: (display) {
                                              _viewportController.reset();
                                              widget.controller.setDisplayId(display.id);
                                              widget.onSelectDisplay?.call(display);
                                              if (widget.controller.isPlaying) {
                                                unawaited(widget.controller.start(
                                                  baseUrl: widget.baseUrl,
                                                  apiKey: widget.apiKey,
                                                  displayId: display.id,
                                                ));
                                              }
                                            },
                                            itemBuilder: (context) => [
                                              for (final display in availableDisplays)
                                                PopupMenuItem<DisplayInfo>(
                                                  value: display,
                                                  child: Row(
                                                    children: [
                                                      if (display.id == currentDisplay.id)
                                                        Icon(Icons.check, size: 16, color: primary)
                                                      else
                                                        const SizedBox(width: 16),
                                                      const SizedBox(width: 8),
                                                      Flexible(
                                                        child: Text(
                                                          display.isPrimary
                                                              ? '${display.name} (${tr("Principal")}) · ${display.resolutionLabel}'
                                                              : '${display.name} · ${display.resolutionLabel}',
                                                          overflow: TextOverflow.ellipsis,
                                                          maxLines: 1,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                            ],
                                            child: Center(
                                              child: Text(
                                                currentDisplay.shortLabel,
                                                style: TextStyle(
                                                  color: colors.onScrim,
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                    const SizedBox(width: 8),
                                  ],

                                  // Menu de qualidade
                                  CircleAvatar(
                                    backgroundColor: colors.scrim,
                                    child: PopupMenuButton<StreamQualityPreset>(
                                      tooltip: tr('Qualidade'),
                                      icon: Icon(Icons.tune, color: colors.onScrim, size: 20),
                                      onSelected: (preset) {
                                        widget.controller.setPreset(preset);
                                        if (widget.controller.isPlaying) {
                                          widget.controller.start(baseUrl: widget.baseUrl, apiKey: widget.apiKey);
                                        }
                                      },
                                      itemBuilder: (context) => [
                                        for (final preset in StreamQualityPreset.values)
                                          PopupMenuItem(
                                            value: preset,
                                            child: Row(
                                              children: [
                                                if (preset == widget.controller.preset)
                                                  Icon(Icons.check, size: 16, color: primary)
                                                else
                                                  const SizedBox(width: 16),
                                                const SizedBox(width: 8),
                                                Text(tr(preset.label)),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),

                                  CircleAvatar(
                                    backgroundColor: colors.scrim,
                                    child: AccessibleIconButton(
                                      icon: Icon(
                                        widget.controller.isPlaying ? Icons.pause : Icons.play_arrow,
                                        color: colors.onScrim,
                                      ),
                                      tooltip: widget.controller.isPlaying
                                          ? tr('Pausar transmissão')
                                          : tr('Iniciar transmissão'),
                                      toggled: widget.controller.isPlaying,
                                      onPressed: () {
                                        if (widget.controller.isPlaying) {
                                          widget.controller.stop();
                                        } else {
                                          widget.controller.start(baseUrl: widget.baseUrl, apiKey: widget.apiKey);
                                        }
                                      },
                                    ),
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
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: bannerColor.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: bannerColor.withValues(alpha: 0.5)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.lock_outline, size: 18, color: bannerColor),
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
                    if (_touchToClickEnabled && widget.controller.latestFrame != null)
                      Positioned(
                        bottom: 16,
                        left: 24,
                        right: 24,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              color: colors.scrim,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: colors.onScrim.withValues(alpha: 0.24)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.touch_app, size: 16, color: primary),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    tr('Toque: Clique esquerdo | Toque longo: Direito'),
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: colors.onScrim, fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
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
