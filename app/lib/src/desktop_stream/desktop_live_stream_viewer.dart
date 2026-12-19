import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:command/core/core.dart';
import 'desktop_stream_controller.dart';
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
    final status = StatusTheme.of(context);
    final surface = theme.colorScheme.surface;
    final successOnTint = StatusTheme.onTintedSurface(
      status.success,
      surface,
      tintAlpha: 0.15,
    );
    final errorOnTint = StatusTheme.onTintedSurface(
      status.error,
      surface,
      tintAlpha: 0.12,
    );
    final pauseBtnFg = StatusTheme.onTintedSurface(
      status.error,
      surface,
      tintAlpha: 0.15,
    );
    final playBtnFg =
        contrastRatio(Colors.white, status.accent) >=
            contrastRatio(Colors.black, status.accent)
        ? Colors.white
        : Colors.black;
    final accentOnBlack = ensureMinContrast(
      status.accent,
      Colors.black,
      minRatio: 4.5,
    );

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
                          Icon(Icons.videocam_outlined, size: 20, color: status.accent),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              tr('Tela ao Vivo'),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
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
                              color: status.success.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: status.success.withValues(alpha: 0.4)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: successOnTint,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '${controller.fps} FPS',
                                  style: TextStyle(
                                    color: successOnTint,
                                    fontSize: 11,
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
                                        Icon(Icons.check, size: 16, color: status.accent)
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
                                  Icon(Icons.monitor, size: 14, color: status.accent),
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
                                      Icon(Icons.check, size: 16, color: status.accent)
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
                        color: status.error.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: status.error.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline, color: errorOnTint, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              controller.errorMessage!,
                              style: TextStyle(
                                color: errorOnTint,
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
                        color: Colors.black,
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
                                CircularProgressIndicator(color: accentOnBlack),
                                const SizedBox(height: 12),
                                Text(
                                  tr('Conectando ao stream do PC...'),
                                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                                ),
                              ],
                            )
                          else
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.tv_off, size: 40, color: Colors.white38),
                                const SizedBox(height: 8),
                                Text(
                                  tr('Transmissão pausada'),
                                  style: const TextStyle(color: Colors.white70, fontSize: 13),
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
                                  color: Colors.black.withValues(alpha: 0.6),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.touch_app, size: 14, color: Colors.white70),
                                    const SizedBox(width: 4),
                                    Text(
                                      tr('Toque para tela cheia'),
                                      style: const TextStyle(color: Colors.white70, fontSize: 10),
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
                          ? status.error.withValues(alpha: 0.15)
                          : status.accent,
                      foregroundColor: controller.isPlaying ? pauseBtnFg : playBtnFg,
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
  bool _touchToClickEnabled = true;
  Offset? _tapRipplePosition;
  Timer? _rippleTimer;
  String? _statusBannerMessage;
  bool _statusBannerIsError = true;
  bool _sessionStarted = false;

  @override
  void initState() {
    super.initState();
    _initSessionIfNeeded();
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
    // R2.1: Encerrar stream ao sair da tela
    widget.controller.stop();
    if (_sessionStarted && widget.client != null) {
      widget.client!.endRemoteInputSession().catchError((_) => null);
    }
    super.dispose();
  }

  Future<void> _handleTapAt(Offset localPosition, Size containerSize, {String button = 'left'}) async {
    if (!_touchToClickEnabled) return;

    final client = widget.client;
    if (client == null) {
      _setStatusMessage(tr('Cliente de controle não configurado.'), isError: true);
      return;
    }

    final norm = ScreenCoordinateMapper.mapContainerToNormalized(
      localPosition: localPosition,
      containerSize: containerSize,
      imageAspectRatio: widget.controller.aspectRatio,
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
    final status = StatusTheme.of(context);
    final accentOnBlack = ensureMinContrast(
      status.accent,
      Colors.black,
      minRatio: 4.5,
    );
    final successOnBlack = ensureMinContrast(
      status.success,
      Colors.black,
      minRatio: 4.5,
    );
    final errorOnBlack = ensureMinContrast(
      status.error,
      Colors.black,
      minRatio: 4.5,
    );
    final statusBannerColor = _statusBannerIsError
        ? errorOnBlack
        : successOnBlack;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            return Stack(
              children: [
                Center(
                  child: widget.controller.latestFrame != null
                      ? (_touchToClickEnabled
                          ? LayoutBuilder(
                              builder: (context, constraints) {
                                final containerSize = Size(constraints.maxWidth, constraints.maxHeight);
                                return GestureDetector(
                                  key: const ValueKey('desktop_preview_gesture_detector'),
                                  behavior: HitTestBehavior.opaque,
                                  onTapUp: (details) {
                                    _handleTapAt(details.localPosition, containerSize, button: 'left');
                                  },
                                  onSecondaryTapUp: (details) {
                                    _handleTapAt(details.localPosition, containerSize, button: 'right');
                                  },
                                  onLongPressStart: (details) {
                                    HapticFeedback.mediumImpact();
                                    _handleTapAt(details.localPosition, containerSize, button: 'right');
                                  },
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      AccessibleImage.memory(
                                        widget.controller.latestFrame!,
                                        semanticLabel: tr(
                                            'Transmissão ao vivo da tela do PC'),
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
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
                                                color: accentOnBlack.withValues(alpha: 0.4),
                                                border: Border.all(color: accentOnBlack, width: 2),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: accentOnBlack.withValues(alpha: 0.6),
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
                                );
                              },
                            )
                          : InteractiveViewer(
                              minScale: 0.5,
                              maxScale: 6.0,
                              child: AccessibleImage.memory(
                                widget.controller.latestFrame!,
                                semanticLabel:
                                    tr('Transmissão ao vivo da tela do PC'),
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ))
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (widget.controller.isPlaying)
                              CircularProgressIndicator(color: accentOnBlack)
                            else
                              const Icon(Icons.tv_off, size: 48, color: Colors.white38),
                            const SizedBox(height: 12),
                            Text(
                              widget.controller.isPlaying
                                  ? tr('Carregando stream...')
                                  : tr('Transmissão pausada'),
                              style: const TextStyle(color: Colors.white70),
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
                        backgroundColor: Colors.black54,
                        child: AccessibleIconButton(
                          icon: const Icon(Icons.arrow_back, color: Colors.white),
                          tooltip: tr('Voltar'),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ),
                      Row(
                        children: [
                          if (widget.controller.isPlaying)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.black87,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: successOnBlack),
                              ),
                              child: Text(
                                '${widget.controller.fps} FPS',
                                style: TextStyle(
                                  color: successOnBlack,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          const SizedBox(width: 8),

                          // Alternador de Modo: Toque para Clicar vs Zoom/Navegação
                          CircleAvatar(
                            backgroundColor: _touchToClickEnabled
                                ? accentOnBlack.withValues(alpha: 0.3)
                                : Colors.black54,
                            child: IconButton(
                              key: const ValueKey('desktop_mode_toggle_button'),
                              icon: Icon(
                                _touchToClickEnabled ? Icons.touch_app : Icons.pan_tool_outlined,
                                color: _touchToClickEnabled ? accentOnBlack : Colors.white70,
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
                                  backgroundColor: Colors.black54,
                                  child: PopupMenuButton<DisplayInfo>(
                                    key: const Key('fullscreen-display-selector'),
                                    tooltip: tr('Selecionar monitor'),
                                    onSelected: (display) {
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
                                                Icon(Icons.check, size: 16, color: status.accent)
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
                                        style: const TextStyle(
                                          color: Colors.white,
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
                            backgroundColor: Colors.black54,
                            child: PopupMenuButton<StreamQualityPreset>(
                              tooltip: tr('Qualidade'),
                              icon: const Icon(Icons.tune, color: Colors.white, size: 20),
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
                                          Icon(Icons.check, size: 16, color: status.accent)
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
                            backgroundColor: Colors.black54,
                            child: AccessibleIconButton(
                              icon: Icon(
                                widget.controller.isPlaying ? Icons.pause : Icons.play_arrow,
                                color: Colors.white,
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
                          color: statusBannerColor.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: statusBannerColor.withValues(alpha: 0.5)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.lock_outline, size: 18, color: statusBannerColor),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _statusBannerMessage!,
                                style: TextStyle(
                                  color: statusBannerColor,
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
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.touch_app, size: 16, color: accentOnBlack),
                            const SizedBox(width: 8),
                            Text(
                              tr('Toque: Clique esquerdo | Toque longo: Direito'),
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
