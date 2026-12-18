import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

/// Status claro da conexão no configurador, sem expor detalhes técnicos do SignalR.
class ConnectionChip extends StatelessWidget {
  const ConnectionChip({super.key});

  @override
  Widget build(BuildContext context) {
    final status = Injector.get<SignalRService>().connectionStatus.watch(
      context,
    );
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

    return Semantics(
      label: label,
      child: Tooltip(
        message: label,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                label,
                style: TextStyle(
                  color: fgColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
