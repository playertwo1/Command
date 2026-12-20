import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'power_card_colors.dart';

class LidPolicySection extends StatelessWidget {
  const LidPolicySection({
    super.key,
    required this.isConnected,
    required this.status,
    required this.isLoading,
    required this.fetchError,
    required this.isProcessing,
    required this.isUpdating,
    required this.onRetryLoad,
    required this.onToggle,
  });

  final bool isConnected;
  final LidPowerPolicyStatus? status;
  final bool isLoading;
  final String? fetchError;
  final bool isProcessing;
  final bool isUpdating;
  final VoidCallback onRetryLoad;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final accent = PowerCardColors.accentOf(context);
    final success = PowerCardColors.successOf(context);
    final warning = PowerCardColors.warningOf(context);
    final error = PowerCardColors.errorOf(context);
    final current = status;

    Widget content;
    if (!isConnected) {
      content = Text(
        tr('Conecte-se ao PC para consultar a política da tampa.'),
        style: const TextStyle(color: Colors.white60, fontSize: 12),
      );
    } else if (isLoading && current == null) {
      content = Text(
        tr('Consultando política da tampa...'),
        style: const TextStyle(color: Colors.white60, fontSize: 12),
      );
    } else if (fetchError != null && current == null) {
      content = Row(
        children: [
          Icon(Icons.error_outline, size: 15, color: error),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              fetchError!,
              style: TextStyle(color: error, fontSize: 12),
            ),
          ),
          TextButton(
            onPressed: onRetryLoad,
            child: Text(
              tr('Tentar novamente'),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      );
    } else if (current == null) {
      content = const SizedBox.shrink();
    } else if (current.state == 'unsupported_old_backend') {
      content = Text(
        current.errorMessage ??
            tr(
              'Host desatualizado: atualize o Command no PC para controlar a tampa.',
            ),
        style: const TextStyle(color: Colors.white60, fontSize: 12),
      );
    } else if (!current.lidPresent || current.state == 'unsupported_no_lid') {
      content = Text(
        tr('PC sem tampa (desktop ou hardware incompatível).'),
        style: const TextStyle(color: Colors.white60, fontSize: 12),
      );
    } else if (current.state == 'blocked_by_policy' ||
        current.state == 'permission_denied') {
      final msg =
          current.errorMessage ??
          (current.state == 'blocked_by_policy'
              ? tr('Bloqueado por política corporativa (GPO) no Windows.')
              : tr('Sem permissão nativa para alterar a política da tampa.'));
      content = Row(
        children: [
          Icon(Icons.gpp_maybe_outlined, size: 16, color: warning),
          const SizedBox(width: 6),
          Expanded(
            child: Text(msg, style: TextStyle(color: warning, fontSize: 12)),
          ),
        ],
      );
    } else {
      final isSwitchEnabled =
          current.canModify &&
          !isProcessing &&
          !isUpdating &&
          current.state != 'configured_externally';
      final acLabel = current.acActionLabel ?? tr('Desconhecido');
      final dcLabel = current.dcActionLabel ?? tr('Desconhecido');

      final subtitleChildren = <Widget>[
        if (current.state == 'active_by_command' &&
            current.previousAcActionLabel != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              tr('Ao desativar, restaura: {action}', {
                'action': current.previousAcActionLabel,
              }),
              style: TextStyle(color: success, fontSize: 12),
            ),
          ),
        if (current.state == 'configured_externally')
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              tr(
                'Já configurado externamente no Windows (não gerenciado pelo Command).',
              ),
              style: TextStyle(color: warning, fontSize: 12),
            ),
          ),
      ];

      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LabeledSwitchRow(
            switchKey: const ValueKey('lid-policy-switch'),
            label: tr('Na tomada: {ac} · Na bateria: {dc}', {
              'ac': acLabel,
              'dc': dcLabel,
            }),
            labelStyle: const TextStyle(color: Colors.white70, fontSize: 12),
            subtitle: subtitleChildren.isEmpty
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: subtitleChildren,
                  ),
            value: current.keepAwakeOnAc,
            activeThumbColor: accent,
            onChanged: isSwitchEnabled ? onToggle : null,
          ),
          if (current.requiresLocalIntervention)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Icon(Icons.error_outline, size: 15, color: error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      current.errorMessage ??
                          tr(
                            'Intervenção local necessária: verifique as Opções de Energia no Windows.',
                          ),
                      style: TextStyle(color: error, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          if (current.warningMessage != null &&
              current.warningMessage!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                current.warningMessage!,
                style: TextStyle(color: warning, fontSize: 12),
              ),
            ),
          if (current.keepAwakeOnAc)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                tr('Não guarde o notebook ligado em bolsa fechada.'),
                style: TextStyle(color: warning, fontSize: 12),
              ),
            ),
        ],
      );
    }

    return Container(
      key: const ValueKey('lid-policy-section'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: PowerCardColors.buttonBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.laptop_windows, size: 16, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Ao fechar a tampa'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  tr('Somente na tomada'),
                  style: TextStyle(
                    color: accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          content,
        ],
      ),
    );
  }
}
