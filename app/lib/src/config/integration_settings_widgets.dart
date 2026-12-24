import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Shell compartilhado das telas de configuração de integrações.
/// Centraliza o conteúdo em `maxWidth: 560` e gerencia os estados iniciais
/// de carregamento e erro com retry via [SectionStateView].
class IntegrationSettingsScaffold extends StatelessWidget {
  final String title;
  final bool loading;
  final String? errorMessage;
  final VoidCallback? onRetry;
  final String? loadingTitle;
  final String? errorTitle;
  final EdgeInsetsGeometry padding;
  final List<Widget> children;

  const IntegrationSettingsScaffold({
    super.key,
    required this.title,
    this.loading = false,
    this.errorMessage,
    this.onRetry,
    this.loadingTitle,
    this.errorTitle,
    this.padding = const EdgeInsets.all(16),
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (loading) {
      body = SectionStateView(
        kind: SectionStateKind.loading,
        title: loadingTitle ?? tr('Carregando…'),
      );
    } else if (errorMessage != null) {
      body = SectionStateView(
        kind: SectionStateKind.error,
        title: errorTitle ?? tr('Não foi possível carregar a integração'),
        message: errorMessage,
        actionLabel: onRetry != null ? tr('Tentar novamente') : null,
        onAction: onRetry,
      );
    } else {
      body = ListView(
        padding: padding,
        children: children,
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: body,
        ),
      ),
    );
  }
}

/// Campo de texto para credenciais sensíveis (senha, token, secret) baseado em
/// [LabeledTextField] com botão acessível para alternar visibilidade.
class IntegrationSecretField extends StatefulWidget {
  final TextEditingController controller;
  final String labelText;
  final String? hintText;
  final FloatingLabelBehavior? floatingLabelBehavior;
  final String? showTooltip;
  final String? hideTooltip;
  final bool? enabled;

  const IntegrationSecretField({
    super.key,
    required this.controller,
    required this.labelText,
    this.hintText,
    this.floatingLabelBehavior,
    this.showTooltip,
    this.hideTooltip,
    this.enabled,
  });

  @override
  State<IntegrationSecretField> createState() => _IntegrationSecretFieldState();
}

class _IntegrationSecretFieldState extends State<IntegrationSecretField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    final showTip = widget.showTooltip ?? tr('Mostrar segredo');
    final hideTip = widget.hideTooltip ?? tr('Ocultar segredo');
    return LabeledTextField(
      controller: widget.controller,
      labelText: widget.labelText,
      hintText: widget.hintText,
      obscureText: _obscure,
      autocorrect: false,
      enableSuggestions: false,
      enabled: widget.enabled,
      decoration: InputDecoration(
        floatingLabelBehavior: widget.floatingLabelBehavior,
        border: const OutlineInputBorder(),
        suffixIcon: AccessibleIconButton(
          icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
          tooltip: _obscure ? showTip : hideTip,
          toggled: !_obscure,
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
    );
  }
}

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
      liveRegion: true,
      announcement: text,
      announceOnMount: false,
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
                ? const ExcludeSemantics(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : Icon(primaryIcon),
            label: Text(primaryLabel),
          ),
        ),
      ],
    );
  }
}
