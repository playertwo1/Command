import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/trackpad_session_coordinator.dart';
import 'package:material_ui/material_ui.dart';

class TrackpadAppBar extends StatelessWidget implements PreferredSizeWidget {
  final bool streamEnabled;
  final bool directTouchMode;
  final StreamQualityPreset streamPreset;
  final SavedPc? activePc;
  final List<SavedPc> availablePcs;
  final List<DisplayInfo> displays;
  final String? selectedDisplayId;
  final RemoteInputStatus status;
  final bool announceStatus;
  final ValueChanged<StreamQualityPreset> onSelectPreset;
  final VoidCallback onToggleStream;
  final VoidCallback onToggleInputMode;
  final VoidCallback? onOpenPresenter;
  final ValueChanged<SavedPc> onSelectPc;
  final ValueChanged<DisplayInfo>? onSelectDisplay;

  const TrackpadAppBar({
    super.key,
    required this.streamEnabled,
    required this.directTouchMode,
    required this.streamPreset,
    required this.activePc,
    required this.availablePcs,
    this.displays = const [],
    this.selectedDisplayId,
    required this.status,
    this.announceStatus = true,
    required this.onSelectPreset,
    required this.onToggleStream,
    required this.onToggleInputMode,
    this.onOpenPresenter,
    required this.onSelectPc,
    this.onSelectDisplay,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cmd = CommandTheme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 480;
        return AppBar(
      backgroundColor: cmd.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      titleSpacing: 8,
      title: Text(
        tr('Trackpad & Teclado'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.bold,
          color: scheme.onSurface,
        ),
      ),
      actions: [
        if (displays.length > 1 && onSelectDisplay != null)
          Padding(
            padding: const EdgeInsets.only(right: 4.0),
            child: TrackpadDisplaySelector(
              displays: displays,
              selectedDisplayId: selectedDisplayId,
              onSelectDisplay: onSelectDisplay!,
            ),
          ),
        if (streamEnabled)
          PopupMenuButton<StreamQualityPreset>(
            tooltip: tr('Qualidade do vídeo'),
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              minimumSize: const Size(32, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: EdgeInsets.zero,
            ),
            icon: const Icon(Icons.tune, size: 18),
            initialValue: streamPreset,
            onSelected: onSelectPreset,
            itemBuilder: (_) => [
              for (final preset in StreamQualityPreset.values)
                PopupMenuItem(value: preset, child: Text(tr(preset.label))),
            ],
          ),
        AccessibleIconButton(
          key: const Key('toggle-stream-button'),
          toggled: streamEnabled,
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          tooltip: streamEnabled ? tr('Pausar vídeo') : tr('Transmitir vídeo'),
          icon: Icon(
            streamEnabled ? Icons.videocam : Icons.videocam_off,
            color: streamEnabled ? cmd.success : cmd.muted,
            size: 20,
          ),
          onPressed: onToggleStream,
        ),
        AccessibleIconButton(
          key: const Key('toggle-input-mode-button'),
          toggled: directTouchMode,
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          tooltip: directTouchMode
              ? tr('Mudar para Trackpad')
              : tr('Mudar para Toque Direto'),
          icon: Icon(
            directTouchMode ? Icons.touch_app : Icons.mouse,
            color: directTouchMode ? cmd.success : scheme.primary,
            size: 20,
          ),
          onPressed: onToggleInputMode,
        ),
        if (onOpenPresenter != null)
          IconButton(
            key: const Key('open-presenter-appbar-button'),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            tooltip: tr('Abrir Modo Apresentador'),
            icon: Icon(
              Icons.slideshow_outlined,
              color: scheme.primary,
              size: 20,
            ),
            onPressed: onOpenPresenter,
          ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: isCompact ? 2.0 : 4.0),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isCompact ? 68 : 96),
            child: TrackpadPcSelector(
              activePc: activePc,
              availablePcs: availablePcs,
              onSelectPc: onSelectPc,
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(right: isCompact ? 4.0 : 8.0),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isCompact ? 104 : double.infinity,
              ),
              child: TrackpadStatusBadge(
                status: status,
                announce: announceStatus,
              ),
            ),
          ),
        ),
      ],
        );
      },
    );
  }
}

class TrackpadStatusBadge extends StatelessWidget {
  final RemoteInputStatus status;
  final bool announce;

  const TrackpadStatusBadge({
    super.key,
    required this.status,
    this.announce = true,
  });

  @override
  Widget build(BuildContext context) {
    final cmd = CommandTheme.of(context);
    final statusTheme = StatusTheme.of(context);
    Color color;
    String text;
    IconData icon;

    switch (status) {
      case RemoteInputStatus.connecting:
        color = statusTheme.warning;
        text = tr('Conectando');
        icon = Icons.sync;
        break;
      case RemoteInputStatus.connected:
        color = statusTheme.success;
        text = tr('Conectado');
        icon = Icons.check_circle_outline;
        break;
      case RemoteInputStatus.locked:
        color = statusTheme.error;
        text = 'Bloqueado (423)';
        icon = Icons.lock_outline;
        break;
      case RemoteInputStatus.forbidden:
        color = statusTheme.warning;
        text = 'ViewerOnly (403)';
        icon = Icons.visibility_outlined;
        break;
      case RemoteInputStatus.conflict:
        color = statusTheme.error;
        text = 'Conflito (409)';
        icon = Icons.warning_amber_rounded;
        break;
      case RemoteInputStatus.expired:
        color = statusTheme.warning;
        text = tr('Expirada');
        icon = Icons.timer_off_outlined;
        break;
      case RemoteInputStatus.error:
        color = statusTheme.error;
        text = tr('Erro');
        icon = Icons.error_outline;
        break;
    }

    final fg = StatusTheme.onTintedSurface(
      color,
      cmd.surface,
      tintAlpha: 0.15,
    );

    return AccessibleStatusRegion(
      announcement: text,
      assertiveness: Assertiveness.polite,
      announce: announce,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class TrackpadDisplaySelector extends StatelessWidget {
  final List<DisplayInfo> displays;
  final String? selectedDisplayId;
  final ValueChanged<DisplayInfo> onSelectDisplay;

  const TrackpadDisplaySelector({
    super.key,
    required this.displays,
    required this.selectedDisplayId,
    required this.onSelectDisplay,
  });

  DisplayInfo get _activeDisplay {
    if (selectedDisplayId != null) {
      for (final d in displays) {
        if (d.id == selectedDisplayId) return d;
      }
    }
    for (final d in displays) {
      if (d.isPrimary) return d;
    }
    return displays.first;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final current = _activeDisplay;
    return PopupMenuButton<DisplayInfo>(
      key: const Key('display-selector-button'),
      tooltip: tr('Selecionar monitor'),
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.border),
      ),
      onSelected: onSelectDisplay,
      itemBuilder: (context) => displays.map((display) {
        final isSelected = display.id == current.id;
        return PopupMenuItem<DisplayInfo>(
          value: display,
          child: Row(
            children: [
              Icon(
                Icons.monitor,
                size: 16,
                color: isSelected ? scheme.primary : colors.muted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  display.isPrimary
                      ? '${display.name} (${tr("Principal")}) · ${display.resolutionLabel}'
                      : '${display.name} · ${display.resolutionLabel}',
                  style: TextStyle(
                    color: isSelected ? scheme.primary : colors.foreground,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    fontSize: 13,
                  ),
                ),
              ),
              if (isSelected)
                Icon(Icons.check, size: 16, color: scheme.primary),
            ],
          ),
        );
      }).toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.monitor, size: 14, color: scheme.primary),
            const SizedBox(width: 3),
            Text(
              current.shortLabel,
              style: TextStyle(
                color: colors.foreground,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
            Icon(Icons.arrow_drop_down, size: 14, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

class TrackpadPcSelector extends StatelessWidget {
  final SavedPc? activePc;
  final List<SavedPc> availablePcs;
  final ValueChanged<SavedPc> onSelectPc;

  const TrackpadPcSelector({
    super.key,
    required this.activePc,
    required this.availablePcs,
    required this.onSelectPc,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cmd = CommandTheme.of(context);
    if (availablePcs.length <= 1) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: cmd.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cmd.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.computer, size: 14, color: scheme.primary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                activePc?.name ?? 'PC',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: cmd.muted, fontSize: 12),
              ),
            ),
          ],
        ),
      );
    }

    return PopupMenuButton<SavedPc>(
      key: const Key('pc-selector-button'),
      tooltip: tr('Selecionar PC'),
      color: cmd.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: cmd.border),
      ),
      itemBuilder: (context) => availablePcs.map((pc) {
        final isSelected = pc.id == activePc?.id;
        return PopupMenuItem<SavedPc>(
          value: pc,
          child: Row(
            children: [
              Icon(
                Icons.computer,
                size: 16,
                color: isSelected ? scheme.primary : cmd.muted,
              ),
              const SizedBox(width: 8),
              Text(
                pc.name,
                style: TextStyle(
                  color: isSelected ? scheme.primary : scheme.onSurface,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        );
      }).toList(),
      onSelected: onSelectPc,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: cmd.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cmd.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.computer, size: 14, color: scheme.primary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                activePc?.name ?? 'PC',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down, size: 16, color: cmd.muted),
          ],
        ),
      ),
    );
  }
}

class TrackpadErrorBanner extends StatelessWidget {
  final RemoteInputStatus status;
  final String? statusMessage;
  final bool visible;
  final VoidCallback onReconnect;

  const TrackpadErrorBanner({
    super.key,
    required this.status,
    required this.statusMessage,
    required this.visible,
    required this.onReconnect,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) {
      return const SizedBox.shrink();
    }

    final statusTheme = StatusTheme.of(context);
    final String message;
    final Color bannerColor;
    final IconData icon;
    final Assertiveness assertiveness;

    if (status == RemoteInputStatus.locked) {
      bannerColor = statusTheme.error;
      message = statusMessage ?? tr('Sessão do Windows bloqueada ou sem display ativo. Desbloqueie o PC localmente para habilitar o controle.');
      icon = Icons.lock_outline;
      assertiveness = Assertiveness.assertive;
    } else if (status == RemoteInputStatus.forbidden) {
      bannerColor = statusTheme.warning;
      message = statusMessage ?? tr('Dispositivo com permissão somente leitura (ViewerOnly). Controle remoto não permitido.');
      icon = Icons.visibility_outlined;
      assertiveness = Assertiveness.polite;
    } else if (status == RemoteInputStatus.conflict) {
      bannerColor = statusTheme.error;
      message = statusMessage ?? tr('Outro dispositivo já está controlando esta sessão.');
      icon = Icons.warning_amber_rounded;
      assertiveness = Assertiveness.assertive;
    } else if (status == RemoteInputStatus.expired) {
      bannerColor = statusTheme.warning;
      message = statusMessage ?? tr('Sessão expirada por inatividade (60s). Toque para reconectar.');
      icon = Icons.timer_off_outlined;
      assertiveness = Assertiveness.polite;
    } else {
      bannerColor = statusTheme.error;
      message = statusMessage ?? tr('Ocorreu um erro na sessão remota.');
      icon = Icons.error_outline;
      assertiveness = Assertiveness.assertive;
    }

    final bannerFg = StatusTheme.onTintedSurface(
      bannerColor,
      Theme.of(context).scaffoldBackgroundColor,
      tintAlpha: 0.12,
    );

    return AccessibleStatusRegion(
      announcement: message,
      assertiveness: assertiveness,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: bannerColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: bannerColor.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            Icon(icon, color: bannerFg, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: bannerFg,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.refresh, size: 18),
              color: bannerFg,
              tooltip: tr('Tentar reconectar'),
              onPressed: onReconnect,
            ),
          ],
        ),
      ),
    );
  }
}
