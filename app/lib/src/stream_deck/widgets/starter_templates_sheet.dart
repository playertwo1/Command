import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/buttons/button_icons.dart';
import 'package:command/src/stream_deck/buttons/colors.dart';
import 'package:material_ui/material_ui.dart';

/// Diálogo para visualizar e aplicar um modelo inicial (starter template) pronto.
class StarterTemplatesDialog extends StatefulWidget {
  final ValueChanged<DeckProfile>? onApplied;

  const StarterTemplatesDialog({super.key, this.onApplied});

  static Future<DeckProfile?> show(
    BuildContext context, {
    ValueChanged<DeckProfile>? onApplied,
  }) =>
      showDialog<DeckProfile>(
        context: context,
        builder: (_) => StarterTemplatesDialog(onApplied: onApplied),
      );

  @override
  State<StarterTemplatesDialog> createState() => _StarterTemplatesDialogState();
}

class _StarterTemplatesDialogState extends State<StarterTemplatesDialog> {
  List<StarterTemplateSummary> _templates = const [];
  String? _selectedId;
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
        _selectedId = list.isNotEmpty ? list.first.id : null;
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

  Future<void> _apply(StarterTemplateSummary template) async {
    setState(() => _applying = true);
    try {
      final created =
          await Injector.get<CommandClient>().applyStarterTemplate(template.id);
      widget.onApplied?.call(created);
      if (!mounted) return;
      Navigator.pop(context, created);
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

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selected = _templates
        .where((t) => t.id == _selectedId)
        .firstOrNull;

    return AlertDialog(
      title: Text(tr('Modelos prontos')),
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
                          tr('Escolha um modelo para criar um perfil pronto com botões já configurados.'),
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                        const SizedBox(height: 12),
                        for (final template in _templates)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _TemplateTile(
                              template: template,
                              selected: template.id == _selectedId,
                              onTap: () =>
                                  setState(() => _selectedId = template.id),
                            ),
                          ),
                        if (selected != null &&
                            selected.previewButtons.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            tr('Prévia dos botões ({n})', {
                              'n': selected.buttonCount,
                            }),
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final btn in selected.previewButtons)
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
          child: Text(tr('Cancelar')),
        ),
        FilledButton.icon(
          onPressed: (_applying || selected == null)
              ? null
              : () => _apply(selected),
          icon: _applying
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome, size: 18),
          label: Text(tr('Aplicar modelo')),
        ),
      ],
    );
  }
}

class _TemplateTile extends StatelessWidget {
  final StarterTemplateSummary template;
  final bool selected;
  final VoidCallback onTap;

  const _TemplateTile({
    required this.template,
    required this.selected,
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
