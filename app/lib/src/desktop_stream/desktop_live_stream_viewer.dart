import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import 'desktop_fullscreen_viewer_page.dart';
import 'desktop_stream_controller.dart';
import 'desktop_stream_video_surface.dart';

export 'desktop_fullscreen_viewer_page.dart'
    show DesktopFullScreenViewerPage, DesktopFullScreenInteractionMode;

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
      unawaited(
        controller.start(
          baseUrl: baseUrl,
          apiKey: apiKey,
          displayId: display.id,
        ),
      );
    }
  }

  void _handleSelectPreset(StreamQualityPreset preset) {
    controller.setPreset(preset);
    if (controller.isPlaying) {
      controller.start(baseUrl: baseUrl, apiKey: apiKey);
    }
  }

  void _handleToggleAudio(bool enabled) {
    unawaited(
      controller.setAudioEnabled(
        enabled,
        baseUrl: baseUrl,
        apiKey: apiKey,
        bearerToken: client?.bearerToken,
        certificatePin: client?.certificatePin,
      ),
    );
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
            _LiveStreamCardHeader(
              controller: controller,
              compactHeaderBreakpoint: compactHeaderBreakpoint,
              effectiveDisplaysFor: _effectiveDisplaysFor,
              effectiveDisplayIdFor: _effectiveDisplayIdFor,
              onSelectDisplay: _handleSelectDisplay,
              onSelectPreset: _handleSelectPreset,
              onOpenFullscreen: () => _openFullscreen(context),
              onToggleAudio: _handleToggleAudio,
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
            _LiveStreamCardErrorBanner(controller: controller),
            _LiveStreamCardAudioErrorBanner(
              controller: controller,
              onRetry: () => _handleToggleAudio(true),
              onDismiss: controller.clearAudioError,
            ),
            _LiveStreamCardPreview(
              controller: controller,
              onOpenFullscreen: () => _openFullscreen(context),
            ),
            const SizedBox(height: 12),
            _LiveStreamCardActionBar(
              controller: controller,
              baseUrl: baseUrl,
              apiKey: apiKey,
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveStreamCardHeader extends StatelessWidget {
  const _LiveStreamCardHeader({
    required this.controller,
    required this.compactHeaderBreakpoint,
    required this.effectiveDisplaysFor,
    required this.effectiveDisplayIdFor,
    required this.onSelectDisplay,
    required this.onSelectPreset,
    required this.onOpenFullscreen,
    required this.onToggleAudio,
  });

  final DesktopStreamController controller;
  final double compactHeaderBreakpoint;
  final List<DisplayInfo> Function(DesktopStreamControlState)
      effectiveDisplaysFor;
  final String? Function(DesktopStreamControlState) effectiveDisplayIdFor;
  final ValueChanged<DisplayInfo> onSelectDisplay;
  final ValueChanged<StreamQualityPreset> onSelectPreset;
  final VoidCallback onOpenFullscreen;
  final ValueChanged<bool> onToggleAudio;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final primary = theme.colorScheme.primary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompactHeader = constraints.maxWidth < compactHeaderBreakpoint;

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
            final availableDisplays = effectiveDisplaysFor(state);
            if (availableDisplays.length <= 1) {
              return const SizedBox.shrink();
            }
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DisplaySelectorMenu(
                  key: const Key('live-stream-display-selector'),
                  displays: availableDisplays,
                  selectedDisplayId: effectiveDisplayIdFor(state),
                  onSelectDisplay: onSelectDisplay,
                  variant: DisplaySelectorVariant.compactPill,
                ),
                const SizedBox(width: 4),
              ],
            );
          },
        );

        final qualityMenu = ValueListenableBuilder<DesktopStreamControlState>(
          valueListenable: controller.controlStateListenable,
          builder: (context, state, _) {
            return PopupMenuButton<StreamQualityPreset>(
              tooltip: tr('Qualidade do Stream'),
              icon: const Icon(Icons.tune, size: 20),
              onSelected: onSelectPreset,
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
            if (!controller.supportsPcAudio || !state.isPlaying) {
              return const SizedBox.shrink();
            }
            final isPlaying = state.audioState == PcAudioPlaybackState.playing;
            final isConnecting =
                state.audioState == PcAudioPlaybackState.connecting;
            return AccessibleIconButton(
              key: const Key('live-stream-audio-toggle'),
              toggled: isPlaying,
              icon: isConnecting
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: primary,
                        semanticsLabel: tr('Conectando áudio do PC...'),
                      ),
                    )
                  : Icon(
                      isPlaying ? Icons.volume_up : Icons.volume_off,
                      size: 20,
                      color: isPlaying ? primary : null,
                    ),
              tooltip: isConnecting
                  ? tr('Conectando áudio do PC...')
                  : isPlaying
                      ? tr('Silenciar áudio do PC')
                      : tr('Ouvir áudio do PC'),
              onPressed: () => onToggleAudio(!(isPlaying || isConnecting)),
            );
          },
        );

        final fullscreenButton = IconButton(
          icon: const Icon(Icons.fullscreen, size: 22),
          tooltip: tr('Tela Cheia com Toque'),
          onPressed: onOpenFullscreen,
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
    );
  }
}

class _LiveStreamCardErrorBanner extends StatelessWidget {
  const _LiveStreamCardErrorBanner({required this.controller});

  final DesktopStreamController controller;

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);

    return ValueListenableBuilder<DesktopStreamControlState>(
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
    );
  }
}

class _LiveStreamCardAudioErrorBanner extends StatelessWidget {
  const _LiveStreamCardAudioErrorBanner({
    required this.controller,
    required this.onRetry,
    required this.onDismiss,
  });

  final DesktopStreamController controller;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);

    return ValueListenableBuilder<DesktopStreamControlState>(
      valueListenable: controller.controlStateListenable,
      builder: (context, state, _) {
        final audioErrorMessage = state.audioErrorMessage;
        if (audioErrorMessage == null) return const SizedBox.shrink();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AccessibleStatusRegion(
              announcement: audioErrorMessage,
              assertiveness: Assertiveness.assertive,
              child: Container(
                key: const Key('live-stream-audio-error-banner'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: colors.danger.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.volume_off,
                      color: colors.danger,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        audioErrorMessage,
                        style: TextStyle(
                          color: colors.danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      key: const Key('live-stream-audio-retry-button'),
                      onPressed: onRetry,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.danger,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      child: Text(
                        tr('Tentar novamente'),
                        style: TextStyle(
                          color: colors.danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    AccessibleIconButton(
                      key: const Key('live-stream-audio-dismiss-button'),
                      icon: Icon(
                        Icons.close,
                        color: colors.danger,
                        size: 18,
                      ),
                      tooltip: tr('Dispensar aviso de áudio'),
                      onPressed: onDismiss,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
        );
      },
    );
  }
}

class _LiveStreamCardPreview extends StatelessWidget {
  const _LiveStreamCardPreview({
    required this.controller,
    required this.onOpenFullscreen,
  });

  final DesktopStreamController controller;
  final VoidCallback onOpenFullscreen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final primary = theme.colorScheme.primary;

    return ValueListenableBuilder<DesktopStreamControlState>(
      valueListenable: controller.controlStateListenable,
      builder: (context, state, _) {
        return AccessibleSurface(
          key: const ValueKey('desktop_live_stream_preview_surface'),
          onTap: state.isPlaying ? onOpenFullscreen : null,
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
                    DesktopStreamVideoSurface(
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
                          color: colors.onScrimMuted.withValues(alpha: 0.6),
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
    );
  }
}

class _LiveStreamCardActionBar extends StatelessWidget {
  const _LiveStreamCardActionBar({
    required this.controller,
    required this.baseUrl,
    required this.apiKey,
  });

  final DesktopStreamController controller;
  final String baseUrl;
  final String? apiKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final primary = theme.colorScheme.primary;

    return ValueListenableBuilder<DesktopStreamControlState>(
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
    );
  }
}
