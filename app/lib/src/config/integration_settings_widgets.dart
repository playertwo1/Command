import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Card expansível com passo a passo numerado para configurar uma integração.
class IntegrationGuideCard extends StatelessWidget {
  final String title;
  final List<String> steps;
  final bool initiallyExpanded;
  final List<Widget> trailing;

  const IntegrationGuideCard({
    super.key,
    required this.title,
    required this.steps,
    this.initiallyExpanded = false,
    this.trailing = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        leading: const Icon(Icons.help_outline),
        title: Text(title),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${i + 1}. ',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Expanded(child: Text(steps[i])),
                ],
              ),
            ),
          ...trailing,
        ],
      ),
    );
  }
}

/// Banner colorido com o status atual da conexão de uma integração.
class IntegrationStatusCard extends StatelessWidget {
  final StatusBannerTone tone;
  final IconData icon;
  final String text;

  const IntegrationStatusCard({
    super.key,
    required this.tone,
    required this.icon,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return StatusBanner(
      tone: tone,
      icon: icon,
      iconSize: 24,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Text(text),
    );
  }
}

/// Linha de ações (secundária opcional + primária com indicador de carregamento).
class IntegrationActionRow extends StatelessWidget {
  final bool busy;
  final String primaryLabel;
  final IconData primaryIcon;
  final VoidCallback? onPrimaryPressed;
  final String? secondaryLabel;
  final IconData? secondaryIcon;
  final VoidCallback? onSecondaryPressed;

  const IntegrationActionRow({
    super.key,
    required this.busy,
    required this.primaryLabel,
    required this.primaryIcon,
    required this.onPrimaryPressed,
    this.secondaryLabel,
    this.secondaryIcon,
    this.onSecondaryPressed,
  }) : assert(
         (secondaryLabel == null &&
                 secondaryIcon == null &&
                 onSecondaryPressed == null) ||
             (secondaryLabel != null && secondaryIcon != null),
         'Provide both secondaryLabel and secondaryIcon when showing a secondary action.',
       );

  @override
  Widget build(BuildContext context) {
    final showSecondary = secondaryLabel != null && secondaryIcon != null;
    return Row(
      children: [
        if (showSecondary) ...[
          Expanded(
            child: OutlinedButton.icon(
              onPressed: busy ? null : onSecondaryPressed,
              icon: Icon(secondaryIcon),
              label: Text(secondaryLabel!),
            ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: ElevatedButton.icon(
            onPressed: busy ? null : onPrimaryPressed,
            icon: busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(primaryIcon),
            label: Text(primaryLabel),
          ),
        ),
      ],
    );
  }
}
