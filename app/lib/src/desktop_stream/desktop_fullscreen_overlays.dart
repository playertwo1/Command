import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import 'desktop_stream_controller.dart';
import 'live_screen_viewport_controller.dart';
import 'stream_quality_preset_menu.dart';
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
  privacyMode,
  pcMicUplink,
  lockPc,
  displayOff,
}

class DesktopFullScreenTopBar extends StatelessWidget {
  const DesktopFullScreenTopBar({
    super.key,
    required this.controller,
    required this.viewportController,
    required this.showKeyboardPanel,
    required this.interactionMode,
    required this.isDragLocked,
    required this.displays,
    required this.selectedDisplayId,
    required this.onBack,
    required this.onToggleKeyboard,
    required this.onCycleMode,
    required this.onToggleDragLock,
    required this.onSelectDisplay,
    required this.onSelectPreset,
    required this.onTogglePlayback,
    this.onToggleAudio,
    this.onOpenWindowSwitcher,
    this.onSelectSystemAction,
    this.showDiagnosticsHud = false,
    this.onToggleDiagnosticsHud,
    this.onCaptureSnapshot,
    this.onToggleRecording,
    this.isPrivacyModeEnabled = false,
    this.isMicUplinkActive = false,
    this.isTogglingPrivacyMode = false,
    this.isTogglingMicUplink = false,
    this.onTogglePrivacyMode,
    this.onToggleMicUplink,
    this.showCursor = true,
    this.onToggleCursor,
  });

  final DesktopStreamController controller;
  final LiveScreenViewportController viewportController;
  final bool showKeyboardPanel;
  final DesktopFullScreenInteractionMode interactionMode;
  final bool isDragLocked;
  final List<DisplayInfo>? displays;
  final String? selectedDisplayId;
  final VoidCallback onBack;
  final VoidCallback onToggleKeyboard;
  final VoidCallback onCycleMode;
  final VoidCallback onToggleDragLock;
  final ValueChanged<DisplayInfo> onSelectDisplay;
  final ValueChanged<StreamQualityPreset> onSelectPreset;
  final VoidCallback onTogglePlayback;
  final VoidCallback? onToggleAudio;
  final VoidCallback? onOpenWindowSwitcher;
  final ValueChanged<DesktopSystemMenuAction>? onSelectSystemAction;
  final bool showDiagnosticsHud;
  final VoidCallback? onToggleDiagnosticsHud;
  final VoidCallback? onCaptureSnapshot;
  final VoidCallback? onToggleRecording;
  final bool isPrivacyModeEnabled;
  final bool isMicUplinkActive;
  final bool isTogglingPrivacyMode;
  final bool isTogglingMicUplink;
  final VoidCallback? onTogglePrivacyMode;
  final VoidCallback? onToggleMicUplink;
  final bool showCursor;
  final VoidCallback? onToggleCursor;

  String _formatRecordingDuration(Duration d) {
    final minutes = d.inMinutes.toString().padLeft(2, '0');
    final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final scrimPrimary = colors.onScrimPrimary;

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

    final zoomControls = ListenableBuilder(
      listenable: viewportController,
      builder: (context, _) => ViewportZoomControls(
        key: const ValueKey('desktop_viewport_zoom_controls'),
        zoomOutKey: const ValueKey('desktop_zoom_out_button'),
        resetKey: const ValueKey('desktop_zoom_reset_chip'),
        zoomInKey: const ValueKey('desktop_zoom_in_button'),
        scale: viewportController.scale,
        canZoomIn: viewportController.canZoomIn,
        canZoomOut: viewportController.canZoomOut,
        canReset: viewportController.isZoomed,
        onZoomIn: viewportController.zoomIn,
        onZoomOut: viewportController.zoomOut,
        onReset: viewportController.reset,
      ),
    );

    return Positioned(
      top: 12,
      left: 12,
      right: 12,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wrapZoomControls = constraints.maxWidth < 600;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        backgroundColor: colors.scrim,
                        child: AccessibleIconButton(
                          icon: Icon(Icons.arrow_back, color: colors.onScrim),
                          tooltip: tr('Voltar'),
                          onPressed: onBack,
                        ),
                      ),
                      if (!wrapZoomControls)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: zoomControls,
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
                              final pill = Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: showDiagnosticsHud
                                      ? Color.alphaBlend(
                                          colors.onScrimSuccess.withValues(
                                            alpha: 0.2,
                                          ),
                                          colors.scrim,
                                        )
                                      : colors.scrim,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: colors.onScrimSuccess,
                                    width: showDiagnosticsHud ? 1.5 : 1,
                                  ),
                                ),
                                child: ValueListenableBuilder<int>(
                                  valueListenable: controller.fpsListenable,
                                  builder: (context, fps, _) => Text(
                                    '$fps FPS',
                                    style: TextStyle(
                                      color: colors.onScrimSuccess,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              );
                              if (onToggleDiagnosticsHud == null) {
                                return pill;
                              }
                              final statsTooltip = showDiagnosticsHud
                                  ? tr('Ocultar estatísticas do stream')
                                  : tr('Mostrar estatísticas do stream');
                              return AccessibleSurface(
                                key: const ValueKey(
                                  'desktop_stats_toggle_button',
                                ),
                                onTap: onToggleDiagnosticsHud,
                                toggled: showDiagnosticsHud,
                                tooltip: statsTooltip,
                                semanticLabel: statsTooltip,
                                borderRadius: BorderRadius.circular(16),
                                focusBackgroundColor: colors.scrim,
                                child: pill,
                              );
                            },
                          ),
                          const SizedBox(width: 8),

                          // Indicador interativo de Microfone Remoto ativo ou alternando
                          if (isMicUplinkActive || isTogglingMicUplink) ...[
                            Builder(
                              builder: (context) {
                                final micTooltip = isTogglingMicUplink
                                    ? (isMicUplinkActive
                                          ? tr(
                                              'Desativando microfone remoto...',
                                            )
                                          : tr('Ativando microfone remoto...'))
                                    : tr('Desativar microfone remoto');
                                final pill = Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.scrim,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: colors.onScrimSuccess,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (isTogglingMicUplink)
                                        AccessibleProgressIndicator.decorative(
                                          size: 14,
                                          strokeWidth: 2,
                                          color: colors.onScrimSuccess,
                                        )
                                      else
                                        Icon(
                                          Icons.mic_rounded,
                                          size: 14,
                                          color: colors.onScrimSuccess,
                                        ),
                                      const SizedBox(width: 4),
                                      Text(
                                        tr('Mic PC'),
                                        style: TextStyle(
                                          color: colors.onScrimSuccess,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                        ),
                                      ),
                                      if (isMicUplinkActive &&
                                          !isTogglingMicUplink &&
                                          onToggleMicUplink != null) ...[
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.close,
                                          size: 14,
                                          color: colors.onScrimSuccess,
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                                return AccessibleSurface(
                                  key: const ValueKey(
                                    'desktop_mic_uplink_badge',
                                  ),
                                  onTap: isTogglingMicUplink
                                      ? null
                                      : onToggleMicUplink,
                                  toggled: isMicUplinkActive,
                                  tooltip: micTooltip,
                                  semanticLabel: micTooltip,
                                  borderRadius: BorderRadius.circular(16),
                                  focusBackgroundColor: colors.scrim,
                                  child: pill,
                                );
                              },
                            ),
                            const SizedBox(width: 8),
                          ],

                          // Indicador interativo de Modo Privacidade ativo ou alternando
                          if (isPrivacyModeEnabled ||
                              isTogglingPrivacyMode) ...[
                            Builder(
                              builder: (context) {
                                final privacyTooltip = isTogglingPrivacyMode
                                    ? (isPrivacyModeEnabled
                                          ? tr(
                                              'Desativando modo privacidade...',
                                            )
                                          : tr('Ativando modo privacidade...'))
                                    : tr('Desativar modo privacidade');
                                final pill = Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.scrim,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: colors.onScrimWarning,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (isTogglingPrivacyMode)
                                        AccessibleProgressIndicator.decorative(
                                          size: 14,
                                          strokeWidth: 2,
                                          color: colors.onScrimWarning,
                                        )
                                      else
                                        Icon(
                                          Icons.visibility_off_outlined,
                                          size: 14,
                                          color: colors.onScrimWarning,
                                        ),
                                      const SizedBox(width: 4),
                                      Text(
                                        tr('Privacidade'),
                                        style: TextStyle(
                                          color: colors.onScrimWarning,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                        ),
                                      ),
                                      if (isPrivacyModeEnabled &&
                                          !isTogglingPrivacyMode &&
                                          onTogglePrivacyMode != null) ...[
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.close,
                                          size: 14,
                                          color: colors.onScrimWarning,
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                                return AccessibleSurface(
                                  key: const ValueKey(
                                    'desktop_privacy_mode_badge',
                                  ),
                                  onTap: isTogglingPrivacyMode
                                      ? null
                                      : onTogglePrivacyMode,
                                  toggled: isPrivacyModeEnabled,
                                  tooltip: privacyTooltip,
                                  semanticLabel: privacyTooltip,
                                  borderRadius: BorderRadius.circular(16),
                                  focusBackgroundColor: colors.scrim,
                                  child: pill,
                                );
                              },
                            ),
                            const SizedBox(width: 8),
                          ],

                          // Indicador de tempo de gravação H.264
                          ValueListenableBuilder<DesktopStreamControlState>(
                            valueListenable: controller.controlStateListenable,
                            builder: (context, state, _) {
                              if (!state.isRecording) {
                                return const SizedBox.shrink();
                              }
                              return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    key: const ValueKey(
                                      'desktop_recording_badge',
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.scrim,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: colors.onScrimDanger,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.fiber_manual_record,
                                          size: 12,
                                          color: colors.onScrimDanger,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          _formatRecordingDuration(
                                            state.recordingDuration,
                                          ),
                                          style: TextStyle(
                                            color: colors.onScrimDanger,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                              );
                            },
                          ),

                          // Captura de snapshot da tela
                          if (onCaptureSnapshot != null)
                            ValueListenableBuilder<DesktopStreamControlState>(
                              valueListenable:
                                  controller.controlStateListenable,
                              builder: (context, state, _) {
                                if (!state.hasFrame && !state.isPlaying) {
                                  return const SizedBox.shrink();
                                }
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircleAvatar(
                                      backgroundColor: colors.scrim,
                                      child: AccessibleIconButton(
                                        key: const ValueKey(
                                          'desktop_snapshot_button',
                                        ),
                                        icon: state.isCapturingSnapshot
                                            ? SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    AccessibleProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: scrimPrimary,
                                                      semanticsLabel: tr(
                                                        'Capturando tela...',
                                                      ),
                                                    ),
                                              )
                                            : Icon(
                                                Icons.photo_camera_outlined,
                                                color: colors.onScrim,
                                                size: 20,
                                              ),
                                        tooltip: tr('Capturar snapshot'),
                                        onPressed: state.isCapturingSnapshot
                                            ? null
                                            : onCaptureSnapshot,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                );
                              },
                            ),

                          // Gravação MP4 da transmissão H.264
                          if (onToggleRecording != null)
                            ValueListenableBuilder<DesktopStreamControlState>(
                              valueListenable:
                                  controller.controlStateListenable,
                              builder: (context, state, _) {
                                if (!controller.canRecord &&
                                    !state.isRecording) {
                                  return const SizedBox.shrink();
                                }
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircleAvatar(
                                      backgroundColor: state.isRecording
                                          ? Color.alphaBlend(
                                              colors.onScrimDanger.withValues(
                                                alpha: 0.3,
                                              ),
                                              colors.scrim,
                                            )
                                          : colors.scrim,
                                      child: AccessibleIconButton(
                                        key: const ValueKey(
                                          'desktop_record_toggle_button',
                                        ),
                                        toggled: state.isRecording,
                                        icon: Icon(
                                          state.isRecording
                                              ? Icons.stop_circle_outlined
                                              : Icons
                                                    .fiber_manual_record_outlined,
                                          color: state.isRecording
                                              ? colors.onScrimDanger
                                              : colors.onScrim,
                                          size: 20,
                                        ),
                                        tooltip: state.isRecording
                                            ? tr('Parar gravação')
                                            : tr('Gravar transmissão'),
                                        onPressed: onToggleRecording,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                );
                              },
                            ),

                          // Diagnóstico da transmissão
                          if (onToggleDiagnosticsHud != null) ...[
                            CircleAvatar(
                              backgroundColor: showDiagnosticsHud
                                  ? Color.alphaBlend(
                                      scrimPrimary.withValues(alpha: 0.3),
                                      colors.scrim,
                                    )
                                  : colors.scrim,
                              child: AccessibleIconButton(
                                key: const ValueKey(
                                  'desktop_diagnostics_hud_button',
                                ),
                                toggled: showDiagnosticsHud,
                                icon: Icon(
                                  Icons.monitor_heart_outlined,
                                  color: showDiagnosticsHud
                                      ? scrimPrimary
                                      : colors.onScrim,
                                  size: 20,
                                ),
                                tooltip: tr('Diagnóstico da transmissão'),
                                onPressed: onToggleDiagnosticsHud,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],

                          // Alternador de visibilidade do cursor remoto
                          if (onToggleCursor != null) ...[
                            CircleAvatar(
                              backgroundColor: showCursor
                                  ? Color.alphaBlend(
                                      scrimPrimary.withValues(alpha: 0.3),
                                      colors.scrim,
                                    )
                                  : colors.scrim,
                              child: AccessibleIconButton(
                                key: const ValueKey(
                                  'desktop_cursor_toggle_button',
                                ),
                                toggled: showCursor,
                                icon: Icon(
                                  showCursor
                                      ? Icons.near_me_outlined
                                      : Icons.near_me_disabled_outlined,
                                  color: showCursor
                                      ? scrimPrimary
                                      : colors.onScrimMuted,
                                  size: 20,
                                ),
                                tooltip: showCursor
                                    ? tr('Ocultar cursor remoto')
                                    : tr('Mostrar cursor remoto'),
                                onPressed: onToggleCursor,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],

                          // Alternador do painel de teclado virtual
                          CircleAvatar(
                            backgroundColor: showKeyboardPanel
                                ? Color.alphaBlend(
                                    scrimPrimary.withValues(alpha: 0.3),
                                    colors.scrim,
                                  )
                                : colors.scrim,
                            child: AccessibleIconButton(
                              key: const ValueKey(
                                'desktop_keyboard_toggle_button',
                              ),
                              toggled: showKeyboardPanel,
                              icon: Icon(
                                Icons.keyboard,
                                color: showKeyboardPanel
                                    ? scrimPrimary
                                    : colors.onScrimMuted,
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
                                ? Color.alphaBlend(
                                    scrimPrimary.withValues(alpha: 0.3),
                                    colors.scrim,
                                  )
                                : colors.scrim,
                            child: AccessibleIconButton(
                              key: const ValueKey('desktop_mode_toggle_button'),
                              toggled: modeActive,
                              icon: Icon(
                                modeIcon,
                                color: modeActive
                                    ? scrimPrimary
                                    : colors.onScrimMuted,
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
                                  ? Color.alphaBlend(
                                      colors.onScrimWarning.withValues(
                                        alpha: 0.3,
                                      ),
                                      colors.scrim,
                                    )
                                  : colors.scrim,
                              child: AccessibleIconButton(
                                key: const ValueKey(
                                  'desktop_drag_lock_toggle_button',
                                ),
                                toggled: isDragLocked,
                                icon: Icon(
                                  isDragLocked
                                      ? Icons.lock
                                      : Icons.lock_open_outlined,
                                  color: isDragLocked
                                      ? colors.onScrimWarning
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
                              final availableDisplays =
                                  displays ?? state.displays;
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
                                        state.displayId ?? selectedDisplayId,
                                    variant: DisplaySelectorVariant
                                        .circularFullscreen,
                                    onSelectDisplay: onSelectDisplay,
                                  ),
                                  const SizedBox(width: 8),
                                ],
                              );
                            },
                          ),

                          // Alternador de áudio do PC (apenas Android / plataformas suportadas)
                          if (onToggleAudio != null &&
                              controller.isAudioSupported)
                            ValueListenableBuilder<DesktopStreamControlState>(
                              valueListenable:
                                  controller.controlStateListenable,
                              builder: (context, state, _) {
                                if (!state.isPlaying) {
                                  return const SizedBox.shrink();
                                }
                                final isConnecting =
                                    state.audioState ==
                                    PcAudioStreamState.connecting;
                                final enabled =
                                    state.audioEnabled ||
                                    state.audioState ==
                                        PcAudioStreamState.playing;
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircleAvatar(
                                      backgroundColor: enabled
                                          ? Color.alphaBlend(
                                              scrimPrimary.withValues(
                                                alpha: 0.3,
                                              ),
                                              colors.scrim,
                                            )
                                          : colors.scrim,
                                      child: AccessibleIconButton(
                                        key: const ValueKey(
                                          'desktop_fullscreen_audio_toggle_button',
                                        ),
                                        toggled: enabled,
                                        icon: isConnecting
                                            ? SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    AccessibleProgressIndicator.decorative(
                                                      strokeWidth: 2,
                                                      color: scrimPrimary,
                                                    ),
                                              )
                                            : Icon(
                                                enabled
                                                    ? Icons.volume_up
                                                    : Icons.volume_off,
                                                color: enabled
                                                    ? scrimPrimary
                                                    : colors.onScrimMuted,
                                                size: 20,
                                              ),
                                        tooltip: isConnecting
                                            ? tr('Conectando ao áudio do PC...')
                                            : enabled
                                            ? tr('Silenciar áudio do PC')
                                            : tr('Ouvir áudio do PC'),
                                        onPressed: onToggleAudio,
                                      ),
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
                                key: const ValueKey(
                                  'desktop_window_switcher_button',
                                ),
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
                                key: const ValueKey(
                                  'desktop_system_menu_button',
                                ),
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
                                        const Icon(
                                          Icons.monitor_heart_outlined,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            tr(
                                              'Gerenciador de Tarefas (Ctrl+Shift+Esc)',
                                            ),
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
                                        const Icon(
                                          Icons.desktop_windows_outlined,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            tr(
                                              'Mostrar área de trabalho (Win+D)',
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem(
                                    key: const ValueKey(
                                      'desktop_system_action_privacy_mode',
                                    ),
                                    enabled: !isTogglingPrivacyMode,
                                    value: DesktopSystemMenuAction.privacyMode,
                                    child: Row(
                                      children: [
                                        Icon(
                                          isPrivacyModeEnabled
                                              ? Icons.visibility_outlined
                                              : Icons.visibility_off_outlined,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            isPrivacyModeEnabled
                                                ? tr(
                                                    'Desativar modo privacidade',
                                                  )
                                                : tr('Ativar modo privacidade'),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    key: const ValueKey(
                                      'desktop_system_action_pc_mic_uplink',
                                    ),
                                    enabled: !isTogglingMicUplink,
                                    value: DesktopSystemMenuAction.pcMicUplink,
                                    child: Row(
                                      children: [
                                        Icon(
                                          isMicUplinkActive
                                              ? Icons.mic_off_rounded
                                              : Icons.mic_rounded,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            isMicUplinkActive
                                                ? tr('Parar microfone no PC')
                                                : tr(
                                                    'Usar celular como microfone',
                                                  ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem(
                                    key: const ValueKey(
                                      'desktop_system_action_lock',
                                    ),
                                    value: DesktopSystemMenuAction.lockPc,
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.lock_outline,
                                          size: 18,
                                        ),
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
                                        const Icon(
                                          Icons.tv_off_outlined,
                                          size: 18,
                                        ),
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

                          // Menu de qualidade
                          ValueListenableBuilder<DesktopStreamControlState>(
                            valueListenable: controller.controlStateListenable,
                            builder: (context, state, _) {
                              return CircleAvatar(
                                backgroundColor: colors.scrim,
                                child: StreamQualityPresetMenu(
                                  selectedPreset: state.preset,
                                  onSelected: onSelectPreset,
                                  tooltip: tr('Qualidade'),
                                  iconColor: colors.onScrim,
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
                                    state.isPlaying
                                        ? Icons.pause
                                        : Icons.play_arrow,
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
              if (wrapZoomControls)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: zoomControls,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class DesktopFullScreenStatusBanner extends StatelessWidget {
  const DesktopFullScreenStatusBanner({
    super.key,
    required this.message,
    required this.isError,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.onDismiss,
  });

  final String message;
  final bool isError;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final bannerColor = isError ? colors.onScrimDanger : colors.onScrimSuccess;
    final resolvedIcon =
        icon ?? (isError ? Icons.error_outline : Icons.check_circle_outline);

    return Positioned(
      top: 68,
      left: 16,
      right: 16,
      child: AccessibleStatusRegion(
        announcement: message,
        assertiveness: isError ? Assertiveness.assertive : Assertiveness.polite,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              bannerColor.withValues(alpha: 0.2),
              colors.scrim,
            ),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: bannerColor.withValues(alpha: 0.6)),
          ),
          child: Row(
            children: [
              Icon(resolvedIcon, size: 18, color: bannerColor),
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
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(width: 8),
                TextButton(
                  key: const ValueKey(
                    'desktop_fullscreen_banner_action_button',
                  ),
                  onPressed: onAction,
                  style: TextButton.styleFrom(
                    foregroundColor: bannerColor,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                  child: Text(
                    actionLabel!,
                    style: TextStyle(
                      color: bannerColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (onDismiss != null) ...[
                const SizedBox(width: 4),
                AccessibleIconButton(
                  key: const ValueKey(
                    'desktop_fullscreen_banner_dismiss_button',
                  ),
                  icon: Icon(Icons.close, size: 16, color: bannerColor),
                  tooltip: tr('Fechar aviso'),
                  onPressed: onDismiss,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  padding: EdgeInsets.zero,
                ),
              ],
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
    final scrimPrimary = colors.onScrimPrimary;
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
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                    color: scrimPrimary,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      isMouse
                          ? tr(
                              'Arraste: Mover cursor | 2 dedos: Rolar | Zoom: Controles ou pinça | Toque: Clique',
                            )
                          : tr('Toque: Clique esquerdo | Toque longo: Direito'),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colors.onScrim, fontSize: 12),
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
  const DesktopFullScreenTapRipple({super.key, required this.position});

  final Offset position;

  @override
  Widget build(BuildContext context) {
    final scrimPrimary = CommandColors.of(context).onScrimPrimary;
    return Positioned(
      left: position.dx - 18,
      top: position.dy - 18,
      child: IgnorePointer(
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scrimPrimary.withValues(alpha: 0.4),
            border: Border.all(color: scrimPrimary, width: 2),
            boxShadow: [
              BoxShadow(
                color: scrimPrimary.withValues(alpha: 0.6),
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
    final sideKeyboard =
        outerConstraints.maxWidth >= 600 || outerConstraints.maxHeight < 300;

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
                border: Border(left: BorderSide(color: cmd.border)),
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
            child: TrackpadKeyboardPanel(controller: keyboardController),
          ),
        ),
      ],
    );
  }
}
