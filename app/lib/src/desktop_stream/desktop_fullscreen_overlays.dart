import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import 'desktop_stream_controller.dart';
import 'live_screen_viewport_controller.dart';
import 'live_screen_zoom_reset_chip.dart';
import '../remote_input/trackpad_keyboard_panel.dart';

/// Three-state interaction mode for [DesktopFullScreenViewerPage].
enum DesktopFullScreenInteractionMode {
  /// Direct tap-to-click mapped to exact screen coordinates.
  touch,

  /// Relative cursor movement, multi-finger clicks, drag-lock, and two-finger scroll.
  mouse,

  /// View-only pinch-zoom and pan without sending remote pointer clicks.
  view,
}

/// Host system actions exposed in the fullscreen remote session top bar.
enum DesktopSystemMenuAction {
  taskManager,
  showDesktop,
  lockPc,
  displayOff,
}

class DesktopFullScreenTopBar extends StatelessWidget {
  const DesktopFullScreenTopBar({
    super.key,
    required this.controller,
    required this.viewportController,
    required this.showKeyboardPanel,
    required this.showStatsOverlay,
    required this.interactionMode,
    required this.isDragLocked,
    required this.displays,
    required this.selectedDisplayId,
    required this.onBack,
    required this.onToggleKeyboard,
    required this.onToggleStats,
    required this.onToggleAudio,
    required this.onCycleMode,
    required this.onToggleDragLock,
    required this.onSelectDisplay,
    required this.onSelectPreset,
    required this.onTogglePlayback,
    this.onOpenWindowSwitcher,
    this.onSelectSystemAction,
  });

  final DesktopStreamController controller;
  final LiveScreenViewportController viewportController;
  final bool showKeyboardPanel;
  final bool showStatsOverlay;
  final DesktopFullScreenInteractionMode interactionMode;
  final bool isDragLocked;
  final List<DisplayInfo>? displays;
  final String? selectedDisplayId;
  final VoidCallback onBack;
  final VoidCallback onToggleKeyboard;
  final VoidCallback onToggleStats;
  final ValueChanged<bool> onToggleAudio;
  final VoidCallback onCycleMode;
  final VoidCallback onToggleDragLock;
  final ValueChanged<DisplayInfo> onSelectDisplay;
  final ValueChanged<StreamQualityPreset> onSelectPreset;
  final VoidCallback onTogglePlayback;
  final VoidCallback? onOpenWindowSwitcher;
  final ValueChanged<DesktopSystemMenuAction>? onSelectSystemAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final cmd = CommandTheme.of(context);
    final primary = theme.colorScheme.primary;

    final bool modeActive =
        interactionMode != DesktopFullScreenInteractionMode.view;
    final IconData modeIcon;
    final String modeTooltip;
    switch (interactionMode) {
      case DesktopFullScreenInteractionMode.touch:
        modeIcon = Icons.touch_app;
        modeTooltip = tr('Toque-para-clicar ativo');
      case DesktopFullScreenInteractionMode.mouse:
        modeIcon = Icons.mouse_outlined;
        modeTooltip = tr('Modo Mouse ativo');
      case DesktopFullScreenInteractionMode.view:
        modeIcon = Icons.pan_tool_outlined;
        modeTooltip = tr('Zoom/Navegação ativo');
    }

    return Positioned(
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
                  onPressed: onBack,
                ),
              ),
              ListenableBuilder(
                listenable: viewportController,
                builder: (context, _) {
                  if (!viewportController.isZoomed) {
                    return const SizedBox.shrink();
                  }
                  return LiveScreenZoomResetChip(
                    key: const ValueKey('desktop_zoom_reset_chip'),
                    scale: viewportController.scale,
                    onReset: viewportController.reset,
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
                  ValueListenableBuilder<DesktopStreamControlState>(
                    valueListenable: controller.controlStateListenable,
                    builder: (context, state, _) {
                      if (!state.isPlaying) {
                        return const SizedBox.shrink();
                      }
                      final statsTooltip = showStatsOverlay
                          ? tr('Ocultar estatísticas do stream')
                          : tr('Mostrar estatísticas do stream');
                      return AccessibleSurface(
                        key: const ValueKey('desktop_stats_toggle_button'),
                        onTap: onToggleStats,
                        toggled: showStatsOverlay,
                        tooltip: statsTooltip,
                        semanticLabel: statsTooltip,
                        borderRadius: BorderRadius.circular(16),
                        focusBackgroundColor: colors.scrim,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: showStatsOverlay
                                ? colors.success.withValues(alpha: 0.25)
                                : colors.scrim,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: colors.success,
                              width: showStatsOverlay ? 1.5 : 1,
                            ),
                          ),
                          child: ValueListenableBuilder<int>(
                            valueListenable: controller.fpsListenable,
                            builder: (context, fps, _) => Text(
                              '$fps FPS',
                              style: TextStyle(
                                color: colors.success,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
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
                      key: const ValueKey('desktop_keyboard_toggle_button'),
                      toggled: showKeyboardPanel,
                      icon: Icon(
                        Icons.keyboard,
                        color:
                            showKeyboardPanel ? primary : colors.onScrimMuted,
                        size: 20,
                      ),
                      tooltip: tr('Alternar Teclado'),
                      onPressed: onToggleKeyboard,
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Alternador de Modo: Toque -> Zoom/Navegação -> Mouse Relativo
                  CircleAvatar(
                    backgroundColor: modeActive
                        ? primary.withValues(alpha: 0.3)
                        : colors.scrim,
                    child: AccessibleIconButton(
                      key: const ValueKey('desktop_mode_toggle_button'),
                      toggled: modeActive,
                      icon: Icon(
                        modeIcon,
                        color: modeActive ? primary : colors.onScrimMuted,
                        size: 20,
                      ),
                      tooltip: modeTooltip,
                      onPressed: onCycleMode,
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Trava de arraste (visível apenas no Modo Mouse)
                  if (interactionMode ==
                      DesktopFullScreenInteractionMode.mouse) ...[
                    CircleAvatar(
                      backgroundColor: isDragLocked
                          ? cmd.warning.withValues(alpha: 0.3)
                          : colors.scrim,
                      child: AccessibleIconButton(
                        key: const ValueKey('desktop_drag_lock_toggle_button'),
                        toggled: isDragLocked,
                        icon: Icon(
                          isDragLocked ? Icons.lock : Icons.lock_open_outlined,
                          color: isDragLocked
                              ? cmd.warning
                              : colors.onScrimMuted,
                          size: 20,
                        ),
                        tooltip: isDragLocked
                            ? tr('Soltar arraste')
                            : tr('Travar arraste'),
                        onPressed: onToggleDragLock,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],

                  // Alternador de monitor (visível somente com múltiplos monitores)
                  ValueListenableBuilder<DesktopStreamControlState>(
                    valueListenable: controller.controlStateListenable,
                    builder: (context, state, _) {
                      final availableDisplays = displays ?? state.displays;
                      if (availableDisplays.length <= 1) {
                        return const SizedBox.shrink();
                      }
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DisplaySelectorMenu(
                            key: const Key('fullscreen-display-selector'),
                            displays: availableDisplays,
                            selectedDisplayId:
                                state.displayId ?? selectedDisplayId,
                            variant: DisplaySelectorVariant.circularFullscreen,
                            onSelectDisplay: onSelectDisplay,
                          ),
                          const SizedBox(width: 8),
                        ],
                      );
                    },
                  ),

                  // Alternador de janelas abertas
                  if (onOpenWindowSwitcher != null) ...[
                    CircleAvatar(
                      backgroundColor: colors.scrim,
                      child: AccessibleIconButton(
                        key: const ValueKey('desktop_window_switcher_button'),
                        icon: Icon(
                          Icons.view_carousel_outlined,
                          color: colors.onScrim,
                          size: 20,
                        ),
                        tooltip: tr('Alternar janelas'),
                        onPressed: onOpenWindowSwitcher,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],

                  // Menu de ações do sistema
                  if (onSelectSystemAction != null) ...[
                    CircleAvatar(
                      backgroundColor: colors.scrim,
                      child: PopupMenuButton<DesktopSystemMenuAction>(
                        key: const ValueKey('desktop_system_menu_button'),
                        tooltip: tr('Ações do sistema'),
                        icon: Icon(
                          Icons.computer_outlined,
                          color: colors.onScrim,
                          size: 20,
                        ),
                        onSelected: onSelectSystemAction,
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            key: const ValueKey(
                              'desktop_system_action_task_manager',
                            ),
                            value: DesktopSystemMenuAction.taskManager,
                            child: Row(
                              children: [
                                const Icon(Icons.monitor_heart_outlined, size: 18),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    tr('Gerenciador de Tarefas (Ctrl+Shift+Esc)'),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            key: const ValueKey(
                              'desktop_system_action_show_desktop',
                            ),
                            value: DesktopSystemMenuAction.showDesktop,
                            child: Row(
                              children: [
                                const Icon(Icons.desktop_windows_outlined, size: 18),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    tr('Mostrar área de trabalho (Win+D)'),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            key: const ValueKey('desktop_system_action_lock'),
                            value: DesktopSystemMenuAction.lockPc,
                            child: Row(
                              children: [
                                const Icon(Icons.lock_outline, size: 18),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    tr('Bloquear PC'),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            key: const ValueKey(
                              'desktop_system_action_display_off',
                            ),
                            value: DesktopSystemMenuAction.displayOff,
                            child: Row(
                              children: [
                                const Icon(Icons.tv_off_outlined, size: 18),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    tr('Desligar tela'),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],

                  // Alternador de áudio do PC (visível durante transmissão ativa)
                  ValueListenableBuilder<DesktopStreamControlState>(
                    valueListenable: controller.controlStateListenable,
                    builder: (context, state, _) {
                      if (!state.isPlaying) {
                        return const SizedBox.shrink();
                      }
                      final audioEnabled = state.audioEnabled;
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            backgroundColor: audioEnabled
                                ? primary.withValues(alpha: 0.3)
                                : colors.scrim,
                            child: AccessibleIconButton(
                              key: const ValueKey(
                                'desktop_audio_toggle_button',
                              ),
                              toggled: audioEnabled,
                              icon: Icon(
                                audioEnabled
                                    ? Icons.volume_up
                                    : Icons.volume_off,
                                color: audioEnabled
                                    ? primary
                                    : colors.onScrimMuted,
                                size: 20,
                              ),
                              tooltip: audioEnabled
                                  ? tr('Silenciar áudio do PC')
                                  : tr('Ouvir áudio do PC'),
                              onPressed: () => onToggleAudio(!audioEnabled),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      );
                    },
                  ),

                  // Menu de qualidade
                  ValueListenableBuilder<DesktopStreamControlState>(
                    valueListenable: controller.controlStateListenable,
                    builder: (context, state, _) {
                      return CircleAvatar(
                        backgroundColor: colors.scrim,
                        child: PopupMenuButton<StreamQualityPreset>(
                          tooltip: tr('Qualidade'),
                          icon: Icon(
                            Icons.tune,
                            color: colors.onScrim,
                            size: 20,
                          ),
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
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 8),

                  ValueListenableBuilder<DesktopStreamControlState>(
                    valueListenable: controller.controlStateListenable,
                    builder: (context, state, _) {
                      return CircleAvatar(
                        backgroundColor: colors.scrim,
                        child: AccessibleIconButton(
                          icon: Icon(
                            state.isPlaying ? Icons.pause : Icons.play_arrow,
                            color: colors.onScrim,
                          ),
                          tooltip: state.isPlaying
                              ? tr('Pausar transmissão')
                              : tr('Iniciar transmissão'),
                          toggled: state.isPlaying,
                          onPressed: onTogglePlayback,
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
    );
  }
}

class DesktopFullScreenStatsOverlay extends StatelessWidget {
  const DesktopFullScreenStatsOverlay({
    super.key,
    required this.controller,
    this.hasStatusBanner = false,
  });

  final DesktopStreamController controller;
  final bool hasStatusBanner;

  static String formatBitrate(int bitrateBps) {
    if (bitrateBps <= 0) return '--';
    if (bitrateBps >= 1000000) {
      return '${(bitrateBps / 1000000).toStringAsFixed(1)} Mbps';
    }
    if (bitrateBps >= 1000) {
      return '${(bitrateBps / 1000).round()} kbps';
    }
    return '$bitrateBps bps';
  }

  static String formatResolution(int? width, int? height) {
    if (width == null || height == null || width <= 0 || height <= 0) {
      return '--';
    }
    return '$width×$height';
  }

  static String formatFrameInterval(double? avgFrameIntervalMs) {
    if (avgFrameIntervalMs == null || !avgFrameIntervalMs.isFinite) {
      return '--';
    }
    return '${avgFrameIntervalMs.round()} ms';
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);

    return Positioned(
      top: hasStatusBanner ? 124 : 68,
      left: 12,
      child: IgnorePointer(
        key: const ValueKey('desktop_stats_overlay'),
        child: ValueListenableBuilder<DesktopStreamStats>(
          valueListenable: controller.statsListenable,
          builder: (context, stats, _) {
            return ValueListenableBuilder<DesktopStreamControlState>(
              valueListenable: controller.controlStateListenable,
              builder: (context, state, _) {
                final labelStyle = TextStyle(
                  color: colors.onScrimMuted,
                  fontSize: 12,
                );
                final valueStyle = TextStyle(
                  color: colors.onScrim,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                );

                Widget row(String label, String value) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1.5),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(label, style: labelStyle),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            value,
                            style: valueStyle,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  );
                }

                return ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 204,
                    maxWidth: 272,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: colors.scrim,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: colors.onScrim.withValues(alpha: 0.2),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          tr('Diagnóstico do Stream'),
                          style: TextStyle(
                            color: colors.success,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        row(tr('FPS recebido'), '${stats.fps} FPS'),
                        row(tr('FPS renderizado'), '${stats.renderedFps} FPS'),
                        row(
                          tr('Resolução'),
                          formatResolution(stats.width, stats.height),
                        ),
                        row(tr('Bitrate'), formatBitrate(stats.bitrateBps)),
                        row(
                          tr('Intervalo'),
                          formatFrameInterval(stats.avgFrameIntervalMs),
                        ),
                        row(tr('Qualidade'), tr(state.preset.label)),
                        row(
                          tr('Áudio'),
                          state.audioEnabled ? tr('Ativo') : tr('Mudo'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class DesktopFullScreenStatusBanner extends StatelessWidget {
  const DesktopFullScreenStatusBanner({
    super.key,
    required this.message,
    required this.isError,
  });

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final bannerColor = isError ? colors.danger : colors.success;

    return Positioned(
      top: 68,
      left: 16,
      right: 16,
      child: AccessibleStatusRegion(
        announcement: message,
        assertiveness:
            isError ? Assertiveness.assertive : Assertiveness.polite,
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
                  message,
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
    );
  }
}

class DesktopFullScreenModeHint extends StatelessWidget {
  const DesktopFullScreenModeHint({
    super.key,
    required this.controller,
    required this.interactionMode,
  });

  final DesktopStreamController controller;
  final DesktopFullScreenInteractionMode interactionMode;

  @override
  Widget build(BuildContext context) {
    if (interactionMode == DesktopFullScreenInteractionMode.view) {
      return const SizedBox.shrink();
    }

    final colors = CommandColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final isMouse = interactionMode == DesktopFullScreenInteractionMode.mouse;

    return Positioned(
      bottom: 16,
      left: 24,
      right: 24,
      child: ValueListenableBuilder<DesktopStreamControlState>(
        valueListenable: controller.controlStateListenable,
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
                  color: colors.onScrim.withValues(alpha: 0.24),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isMouse ? Icons.mouse_outlined : Icons.touch_app,
                    size: 16,
                    color: primary,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      isMouse
                          ? tr(
                              'Arraste: Mover cursor | 2 dedos: Rolar/Zoom | Toque: Clique',
                            )
                          : tr(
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
    );
  }
}

class DesktopFullScreenTapRipple extends StatelessWidget {
  const DesktopFullScreenTapRipple({
    super.key,
    required this.position,
  });

  final Offset position;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Positioned(
      left: position.dx - 18,
      top: position.dy - 18,
      child: IgnorePointer(
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: primary.withValues(alpha: 0.4),
            border: Border.all(
              color: primary,
              width: 2,
            ),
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
    );
  }
}

class DesktopFullScreenKeyboardDock extends StatelessWidget {
  const DesktopFullScreenKeyboardDock({
    super.key,
    required this.keyboardController,
    required this.outerConstraints,
    required this.videoArea,
  });

  final TrackpadKeyboardController keyboardController;
  final BoxConstraints outerConstraints;
  final Widget videoArea;

  @override
  Widget build(BuildContext context) {
    final cmd = CommandTheme.of(context);
    final sideKeyboard = outerConstraints.maxWidth >= 600 ||
        outerConstraints.maxHeight < 300;

    if (sideKeyboard) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: videoArea),
          SizedBox(
            key: const ValueKey('desktop_keyboard_side_dock'),
            width: (outerConstraints.maxWidth * 0.42).clamp(0.0, 360.0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cmd.surface,
                border: Border(
                  left: BorderSide(color: cmd.border),
                ),
              ),
              child: SingleChildScrollView(
                child: TrackpadKeyboardPanel(
                  controller: keyboardController,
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
              controller: keyboardController,
            ),
          ),
        ),
      ],
    );
  }
}
