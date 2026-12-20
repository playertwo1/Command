import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

/// Status claro da conexão no configurador e no deck, combinando cor, ícone
/// distinto e rótulo localizado para acessibilidade.
class ConnectionChip extends StatelessWidget {
  const ConnectionChip({
    super.key,
    this.onTap,
    this.compact = false,
    this.signalRService,
  });

  final VoidCallback? onTap;
  final bool compact;
  final SignalRService? signalRService;

  @override
  Widget build(BuildContext context) {
    final service = signalRService ?? Injector.get<SignalRService>();
    final status = service.connectionStatus.watch(context);
    final connected = status == 'Connected';
    final connecting =
        status == 'Connecting...' || status.startsWith('Reconnecting');
    final failed = status == 'Build Error' || status.startsWith('Conn Error');

    final label = switch (status) {
      'Connected' => tr('Conectado ao PC'),
      'Connecting...' => tr('Conectando…'),
      _ when status.startsWith('Reconnecting') => tr('Reconectando…'),
      'URL Empty' => tr('PC não configurado'),
      'Build Error' => tr('Falha ao iniciar conexão'),
      _ when status.startsWith('Conn Error') => tr('Erro de conexão'),
      'Suspended' => tr('Conexão suspensa'),
      _ => tr('Sem conexão com o PC'),
    };
    final visibleLabel = !compact
        ? label
        : switch (status) {
            'Connected' => tr('Online'),
            'Connecting...' => tr('Conectando…'),
            _ when status.startsWith('Reconnecting') => tr('Reconectando…'),
            'Build Error' => tr('Erro'),
            _ when status.startsWith('Conn Error') => tr('Erro'),
            _ => tr('Offline'),
          };
    final statusTheme = StatusTheme.of(context);
    final color = connected
        ? statusTheme.success
        : connecting
        ? statusTheme.warning
        : failed
        ? statusTheme.error
        : statusTheme.mutedText;
    final fgColor = StatusTheme.onTintedSurface(
      color,
      Theme.of(context).colorScheme.surface,
      tintAlpha: 0.1,
      minRatio: kWcagMinNormalTextContrast,
    );
    final icon = connected
        ? Icons.link
        : connecting
        ? Icons.sync
        : Icons.link_off;

    final pill = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: 6,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        border: Border.all(
          color: ensureMinContrast(
            color.withValues(alpha: 0.35),
            Theme.of(context).colorScheme.surface,
            minRatio: kWcagMinNonTextContrast,
          ),
        ),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fgColor),
          const SizedBox(width: 6),
          Text(
            visibleLabel,
            style: (Theme.of(context).textTheme.labelMedium ??
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))
                .copyWith(color: fgColor),
          ),
        ],
      ),
    );

    if (onTap == null) {
      return Semantics(
        label: label,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          child: pill,
        ),
      );
    }

    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(999),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: pill,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
