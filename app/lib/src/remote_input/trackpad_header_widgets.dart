import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/trackpad_session_coordinator.dart';
import 'package:material_ui/material_ui.dart';

abstract final class TrackpadPalette {
  static const Color background = Color(0xFF0F0D17);
  static const Color surface = Color(0xFF161424);
  static const Color trackpadColor = Color(0xFF13101C);
  static const Color buttonBg = Color(0xFF1E1B2E);
  static const Color borderColor = Color(0xFF2E2A4A);

  static Color onDark(
    Color color,
    Color bg, {
    double minRatio = kWcagMinNormalTextContrast,
  }) =>
      ensureMinContrast(color, bg, minRatio: minRatio);

  static Color accentOn(
    BuildContext context,
    Color bg, {
    double minRatio = kWcagMinNormalTextContrast,
  }) =>
      ensureMinContrast(
        StatusTheme.of(context).accent,
        bg,
        minRatio: minRatio,
      );
}

class TrackpadAppBar extends StatelessWidget implements PreferredSizeWidget {
  final bool streamEnabled;
  final bool directTouchMode;
  final StreamQualityPreset streamPreset;
  final SavedPc? activePc;
  final List<SavedPc> availablePcs;
  final List<DisplayInfo> displays;
  final String? selectedDisplayId;
  final RemoteInputStatus status;
  final ValueChanged<StreamQualityPreset> onSelectPreset;
  final VoidCallback onToggleStream;
  final VoidCallback onToggleInputMode;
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
    required this.onSelectPreset,
    required this.onToggleStream,
    required this.onToggleInputMode,
    required this.onSelectPc,
    this.onSelectDisplay,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final statusTheme = StatusTheme.of(context);
    final successColor = TrackpadPalette.onDark(
      statusTheme.success,
      TrackpadPalette.surface,
      minRatio: kWcagMinNonTextContrast,
    );
    final accentColor = TrackpadPalette.onDark(
      statusTheme.accent,
      TrackpadPalette.surface,
      minRatio: kWcagMinNonTextContrast,
    );
    return AppBar(
      backgroundColor: TrackpadPalette.surface,
      elevation: 0,
      titleSpacing: 8,
      title: Text(
        tr('Trackpad & Teclado'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.bold,
          color: Colors.white,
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
            icon: const Icon(Icons.tune, size: 20),
            initialValue: streamPreset,
            onSelected: onSelectPreset,
            itemBuilder: (_) => [
              for (final preset in StreamQualityPreset.values)
                PopupMenuItem(value: preset, child: Text(tr(preset.label))),
            ],
          ),
        IconButton(
          key: const Key('toggle-stream-button'),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          tooltip: streamEnabled ? tr('Pausar vídeo') : tr('Transmitir vídeo'),
          icon: Icon(
            streamEnabled ? Icons.videocam : Icons.videocam_off,
            color: streamEnabled ? successColor : Colors.white60,
            size: 20,
          ),
          onPressed: onToggleStream,
        ),
        IconButton(
          key: const Key('toggle-input-mode-button'),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          tooltip: directTouchMode
              ? tr('Mudar para Trackpad')
              : tr('Mudar para Toque Direto'),
          icon: Icon(
            directTouchMode ? Icons.touch_app : Icons.mouse,
            color: directTouchMode ? successColor : accentColor,
            size: 20,
          ),
          onPressed: onToggleInputMode,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4.0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: TrackpadPcSelector(
              activePc: activePc,
              availablePcs: availablePcs,
              onSelectPc: onSelectPc,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8.0),
          child: Center(
            child: TrackpadStatusBadge(status: status),
          ),
        ),
      ],
    );
  }
}

class TrackpadStatusBadge extends StatelessWidget {
  final RemoteInputStatus status;

  const TrackpadStatusBadge({
    super.key,
    required this.status,
  });

  @override
  Widget build(BuildContext context) {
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
      TrackpadPalette.surface,
      tintAlpha: 0.15,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
          Text(
            text,
            style: TextStyle(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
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
    final accent = TrackpadPalette.accentOn(context, TrackpadPalette.surface);
    final current = _activeDisplay;
    return PopupMenuButton<DisplayInfo>(
      key: const Key('display-selector-button'),
      tooltip: tr('Selecionar monitor'),
      color: TrackpadPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: TrackpadPalette.borderColor),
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
                color: isSelected ? accent : Colors.white60,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  display.isPrimary
                      ? '${display.name} (${tr("Principal")}) · ${display.resolutionLabel}'
                      : '${display.name} · ${display.resolutionLabel}',
                  style: TextStyle(
                    color: isSelected ? accent : Colors.white,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    fontSize: 13,
                  ),
                ),
              ),
              if (isSelected)
                Icon(Icons.check, size: 16, color: accent),
            ],
          ),
        );
      }).toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: TrackpadPalette.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: TrackpadPalette.borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.monitor, size: 14, color: accent),
            const SizedBox(width: 3),
            Text(
              current.shortLabel,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 14, color: Colors.white70),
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
    final accent = TrackpadPalette.accentOn(context, TrackpadPalette.surface);
    if (availablePcs.length <= 1) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: TrackpadPalette.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: TrackpadPalette.borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.computer, size: 14, color: accent),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                activePc?.name ?? 'PC',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          ],
        ),
      );
    }

    return PopupMenuButton<SavedPc>(
      key: const Key('pc-selector-button'),
      tooltip: tr('Selecionar PC'),
      color: TrackpadPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: TrackpadPalette.borderColor),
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
                color: isSelected ? accent : Colors.white60,
              ),
              const SizedBox(width: 8),
              Text(
                pc.name,
                style: TextStyle(
                  color: isSelected ? accent : Colors.white,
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
          color: TrackpadPalette.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: TrackpadPalette.borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.computer, size: 14, color: accent),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                activePc?.name ?? 'PC',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.arrow_drop_down, size: 16, color: Colors.white70),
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

    if (status == RemoteInputStatus.locked) {
      bannerColor = statusTheme.error;
      message = statusMessage ?? tr('Sessão do Windows bloqueada ou sem display ativo. Desbloqueie o PC localmente para habilitar o controle.');
      icon = Icons.lock_outline;
    } else if (status == RemoteInputStatus.forbidden) {
      bannerColor = statusTheme.warning;
      message = statusMessage ?? tr('Dispositivo com permissão somente leitura (ViewerOnly). Controle remoto não permitido.');
      icon = Icons.visibility_outlined;
    } else if (status == RemoteInputStatus.conflict) {
      bannerColor = statusTheme.error;
      message = statusMessage ?? tr('Outro dispositivo já está controlando esta sessão.');
      icon = Icons.warning_amber_rounded;
    } else if (status == RemoteInputStatus.expired) {
      bannerColor = statusTheme.warning;
      message = statusMessage ?? tr('Sessão expirada por inatividade (60s). Toque para reconectar.');
      icon = Icons.timer_off_outlined;
    } else {
      bannerColor = statusTheme.error;
      message = statusMessage ?? tr('Ocorreu um erro na sessão remota.');
      icon = Icons.error_outline;
    }

    final bannerFg = StatusTheme.onTintedSurface(
      bannerColor,
      TrackpadPalette.background,
      tintAlpha: 0.12,
    );

    return Container(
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
    );
  }
}
