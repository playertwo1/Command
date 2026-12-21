import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/buttons/button_icons.dart';
import 'package:command/src/stream_deck/buttons/colors.dart';
import 'package:material_ui/material_ui.dart';

/// Diálogo para visualizar e aplicar um ou mais modelos iniciais (starter templates) prontos.
class StarterTemplatesDialog extends StatefulWidget {
  final ValueChanged<DeckProfile>? onApplied;
  final ValueChanged<List<DeckProfile>>? onAppliedMultiple;
  final bool onboardingMode;

  const StarterTemplatesDialog({
    super.key,
    this.onApplied,
    this.onAppliedMultiple,
    this.onboardingMode = false,
  });

  static Future<DeckProfile?> show(
    BuildContext context, {
    ValueChanged<DeckProfile>? onApplied,
    ValueChanged<List<DeckProfile>>? onAppliedMultiple,
    bool onboardingMode = false,
  }) =>
      showDialog<DeckProfile>(
        context: context,
        builder: (_) => StarterTemplatesDialog(
          onApplied: onApplied,
          onAppliedMultiple: onAppliedMultiple,
          onboardingMode: onboardingMode,
        ),
      );

  @override
  State<StarterTemplatesDialog> createState() => _StarterTemplatesDialogState();
}

class _StarterTemplatesDialogState extends State<StarterTemplatesDialog> {
  List<StarterTemplateSummary> _templates = const [];
  final Set<String> _selectedIds = {};
  String? _previewId;
  bool _loading = true;
  bool _applying = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await Injector.get<CommandClient>().getStarterTemplates();
      if (!mounted) return;
      setState(() {
        _templates = list;
        _selectedIds.clear();
        if (list.isNotEmpty) {
          _previewId = list.first.id;
          if (!widget.onboardingMode) {
            _selectedIds.add(list.first.id);
          }
        } else {
          _previewId = null;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = tr('Não foi possível carregar os modelos do PC.');
        _loading = false;
      });
    }
  }

  void _toggleTemplate(StarterTemplateSummary template) {
    setState(() {
      _previewId = template.id;
      if (_selectedIds.contains(template.id)) {
        _selectedIds.remove(template.id);
      } else {
        _selectedIds.add(template.id);
      }
    });
  }

  Future<void> _applySelected() async {
    final chosen =
        _templates.where((t) => _selectedIds.contains(t.id)).toList();
    if (chosen.isEmpty) return;

    setState(() => _applying = true);
    try {
      final client = Injector.get<CommandClient>();
      final created = <DeckProfile>[];
      for (final template in chosen) {
        final profile = await client.applyStarterTemplate(template.id);
        created.add(profile);
        widget.onApplied?.call(profile);
      }
      widget.onAppliedMultiple?.call(created);
      if (!mounted) return;
      Navigator.pop(context, created.last);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Não deu certo: {error}', {'error': e})),
        ),
      );
      setState(() => _applying = false);
    }
  }

  static String _integrationDisplayName(String integration) {
    switch (integration.toLowerCase()) {
      case 'obs':
        return 'OBS WebSocket';
      case 'discord':
        return 'Discord RPC';
      case 'spotify':
        return 'Spotify OAuth';
      default:
        return integration;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final preview = _templates
        .where((t) => t.id == _previewId)
        .firstOrNull;
    final selectedCount = _selectedIds.length;

    return AlertDialog(
      title: Text(
        widget.onboardingMode
            ? tr('Comece com modelos prontos')
            : tr('Modelos prontos'),
      ),
      content: SizedBox(
        width: 560,
        child: _loading
            ? SizedBox(
                height: 180,
                child: SectionStateView(
                  kind: SectionStateKind.loading,
                  title: tr('Carregando modelos...'),
                ),
              )
            : _error != null
                ? SectionStateView(
                    kind: SectionStateKind.error,
                    title: tr('Não foi possível carregar os modelos'),
                    message: _error,
                    actionLabel: tr('Tentar novamente'),
                    onAction: _load,
                  )
                : _templates.isEmpty
                    ? SectionStateView(
                        kind: SectionStateKind.empty,
                        icon: Icons.auto_awesome_outlined,
                        title: tr('Nenhum modelo disponível'),
                        message: tr(
                          'O PC não retornou modelos prontos no momento.',
                        ),
                        actionLabel: tr('Tentar novamente'),
                        onAction: _load,
                      )
                    : SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.onboardingMode
                                  ? tr('Escolha um ou mais modelos para criar perfis prontos no seu PC. Perfis de apps ativam automaticamente quando o app está em foco.')
                                  : tr('Escolha um ou mais modelos para criar perfis prontos com botões já configurados.'),
                              style: TextStyle(color: colors.onSurfaceVariant),
                            ),
                            const SizedBox(height: 12),
                            for (final template in _templates)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _TemplateTile(
                                  template: template,
                                  selected: _selectedIds.contains(template.id),
                                  integrationLabel:
                                      template.requiredIntegration != null
                                          ? _integrationDisplayName(
                                              template.requiredIntegration!,
                                            )
                                          : null,
                                  onTap: () => _toggleTemplate(template),
                                ),
                              ),
                            if (preview != null &&
                                preview.requiredIntegration != null) ...[
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: colors.secondaryContainer
                                      .withValues(alpha: 0.35),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: colors.outlineVariant,
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.info_outline,
                                      size: 16,
                                      color: colors.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        tr(
                                          'Este modelo usa {integration}. Se ainda não estiver conectado, configure em Configurações > Integrações.',
                                          {
                                            'integration':
                                                _integrationDisplayName(
                                              preview.requiredIntegration!,
                                            ),
                                          },
                                        ),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (preview != null &&
                                preview.previewButtons.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              AccessibleSectionHeader.section(
                                headingLevel: 3,
                                title: tr('Prévia dos botões ({n})', {
                                  'n': preview.buttonCount,
                                }),
                                titleStyle: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final btn in preview.previewButtons)
                                    _ButtonPreviewChip(button: btn),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
      ),
      actions: [
        TextButton(
          onPressed: _applying ? null : () => Navigator.pop(context),
          child: Text(widget.onboardingMode ? tr('Pular') : tr('Cancelar')),
        ),
        FilledButton.icon(
          onPressed: (_applying || selectedCount == 0) ? null : _applySelected,
          icon: _applying
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome, size: 18),
          label: Text(
            selectedCount > 1
                ? tr('Aplicar {n} modelos', {'n': selectedCount})
                : tr('Aplicar modelo'),
          ),
        ),
      ],
    );
  }
}

class _TemplateTile extends StatelessWidget {
  final StarterTemplateSummary template;
  final bool selected;
  final String? integrationLabel;
  final VoidCallback onTap;

  const _TemplateTile({
    required this.template,
    required this.selected,
    required this.integrationLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? colors.primaryContainer.withValues(alpha: 0.45)
          : colors.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(12),
      child: AccessibleSurface(
        selected: selected,
        borderRadius: BorderRadius.circular(12),
        enableInkSplash: true,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? colors.primary : colors.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.check_circle
                    : Icons.radio_button_unchecked,
                color: selected ? colors.primary : colors.onSurfaceVariant,
                size: 20,
              ),
              const SizedBox(width: 10),
              CircleAvatar(
                backgroundColor: colors.primary.withValues(alpha: 0.15),
                foregroundColor: colors.primary,
                child: Icon(buttonIconData(template.icon)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      template.name,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      template.description,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (template.autoSwitchApps.isNotEmpty ||
                        integrationLabel != null) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (template.autoSwitchApps.isNotEmpty)
                            _MetaBadge(
                              icon: Icons.sync,
                              label: tr('Auto: {apps}', {
                                'apps': template.autoSwitchApps.join(', '),
                              }),
                              backgroundColor:
                                  colors.primary.withValues(alpha: 0.14),
                              foregroundColor: colors.primary,
                            ),
                          if (integrationLabel != null)
                            _MetaBadge(
                              icon: Icons.extension,
                              label: tr('Configurar: {integration}', {
                                'integration': integrationLabel!,
                              }),
                              backgroundColor: colors.tertiaryContainer
                                  .withValues(alpha: 0.55),
                              foregroundColor: colors.onTertiaryContainer,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Chip(
                label: Text(tr('{n} botões', {'n': template.buttonCount})),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  const _MetaBadge({
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: foregroundColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: foregroundColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _ButtonPreviewChip extends StatelessWidget {
  final StarterTemplateButtonPreview button;

  const _ButtonPreviewChip({required this.button});

  @override
  Widget build(BuildContext context) {
    final bg = parseHexColor(button.backgroundColor) ??
        Theme.of(context).colorScheme.surfaceContainerHighest;
    final fg = bestForegroundColor(bg);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (button.iconName != null && button.iconName!.isNotEmpty) ...[
            Icon(
              buttonIconData(button.iconName!),
              size: 14,
              color: fg,
            ),
            const SizedBox(width: 6),
          ],
          Text(
            button.label,
            style: TextStyle(
              fontSize: 12,
              color: fg,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
