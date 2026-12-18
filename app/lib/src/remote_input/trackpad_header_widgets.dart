import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/trackpad_session_coordinator.dart';
import 'package:material_ui/material_ui.dart';

abstract final class TrackpadPalette {
  static const Color amethystAccent = Color(0xFFA78BFA);
  static const Color background = Color(0xFF0F0D17);
  static const Color surface = Color(0xFF161424);
  static const Color trackpadColor = Color(0xFF13101C);
  static const Color buttonBg = Color(0xFF1E1B2E);
  static const Color borderColor = Color(0xFF2E2A4A);
}

class TrackpadAppBar extends StatelessWidget implements PreferredSizeWidget {
  final bool streamEnabled;
  final bool directTouchMode;
  final StreamQualityPreset streamPreset;
  final SavedPc? activePc;
  final List<SavedPc> availablePcs;
  final RemoteInputStatus status;
  final ValueChanged<StreamQualityPreset> onSelectPreset;
  final VoidCallback onToggleStream;
  final VoidCallback onToggleInputMode;
  final ValueChanged<SavedPc> onSelectPc;

  const TrackpadAppBar({
    super.key,
    required this.streamEnabled,
    required this.directTouchMode,
    required this.streamPreset,
    required this.activePc,
    required this.availablePcs,
    required this.status,
    required this.onSelectPreset,
    required this.onToggleStream,
    required this.onToggleInputMode,
    required this.onSelectPc,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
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
            color: streamEnabled ? const Color(0xFF34D5A0) : Colors.white60,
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
            color: directTouchMode
                ? const Color(0xFF34D5A0)
                : TrackpadPalette.amethystAccent,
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
    Color color;
    String text;
    IconData icon;

    switch (status) {
      case RemoteInputStatus.connecting:
        color = Colors.amber;
        text = tr('Conectando');
        icon = Icons.sync;
        break;
      case RemoteInputStatus.connected:
        color = const Color(0xFF4ADE80);
        text = tr('Conectado');
        icon = Icons.check_circle_outline;
        break;
      case RemoteInputStatus.locked:
        color = const Color(0xFFF87171);
        text = 'Bloqueado (423)';
        icon = Icons.lock_outline;
        break;
      case RemoteInputStatus.forbidden:
        color = const Color(0xFFFBBF24);
        text = 'ViewerOnly (403)';
        icon = Icons.visibility_outlined;
        break;
      case RemoteInputStatus.conflict:
        color = const Color(0xFFF87171);
        text = 'Conflito (409)';
        icon = Icons.warning_amber_rounded;
        break;
      case RemoteInputStatus.expired:
        color = const Color(0xFFFBBF24);
        text = tr('Expirada');
        icon = Icons.timer_off_outlined;
        break;
      case RemoteInputStatus.error:
        color = const Color(0xFFEF4444);
        text = tr('Erro');
        icon = Icons.error_outline;
        break;
    }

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
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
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
            const Icon(Icons.computer, size: 14, color: TrackpadPalette.amethystAccent),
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
                color: isSelected ? TrackpadPalette.amethystAccent : Colors.white60,
              ),
              const SizedBox(width: 8),
              Text(
                pc.name,
                style: TextStyle(
                  color: isSelected ? TrackpadPalette.amethystAccent : Colors.white,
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
            const Icon(Icons.computer, size: 14, color: TrackpadPalette.amethystAccent),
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

    final String message;
    final Color bannerColor;
    final IconData icon;

    if (status == RemoteInputStatus.locked) {
      bannerColor = const Color(0xFFF87171);
      message = statusMessage ?? tr('Sessão do Windows bloqueada ou sem display ativo. Desbloqueie o PC localmente para habilitar o controle.');
      icon = Icons.lock_outline;
    } else if (status == RemoteInputStatus.forbidden) {
      bannerColor = const Color(0xFFFBBF24);
      message = statusMessage ?? tr('Dispositivo com permissão somente leitura (ViewerOnly). Controle remoto não permitido.');
      icon = Icons.visibility_outlined;
    } else if (status == RemoteInputStatus.conflict) {
      bannerColor = const Color(0xFFF87171);
      message = statusMessage ?? tr('Outro dispositivo já está controlando esta sessão.');
      icon = Icons.warning_amber_rounded;
    } else if (status == RemoteInputStatus.expired) {
      bannerColor = const Color(0xFFFBBF24);
      message = statusMessage ?? tr('Sessão expirada por inatividade (60s). Toque para reconectar.');
      icon = Icons.timer_off_outlined;
    } else {
      bannerColor = const Color(0xFFEF4444);
      message = statusMessage ?? tr('Ocorreu um erro na sessão remota.');
      icon = Icons.error_outline;
    }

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
          Icon(icon, color: bannerColor, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: bannerColor,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh, size: 18),
            color: bannerColor,
            tooltip: tr('Tentar reconectar'),
            onPressed: onReconnect,
          ),
        ],
      ),
    );
  }
}
