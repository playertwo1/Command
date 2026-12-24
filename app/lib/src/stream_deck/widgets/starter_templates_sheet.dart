import 'package:command/core/core.dart';
import 'package:command/src/config/integrations_page.dart';
import 'package:command/src/home/friendly_pc_error.dart';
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
  final Set<String> _appliedIds = {};
  Map<String, bool> _connectedIntegrations = const {};
  String? _previewId;
  bool _loading = true;
  bool _applying = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static bool _hasRequiredIntegration(StarterTemplateSummary template) {
    final key = template.requiredIntegration;
    return key != null && key.trim().isNotEmpty;
  }

  bool _isIntegrationConnected(String? key) {
    if (key == null || key.trim().isEmpty) return false;
    return _connectedIntegrations[key.toLowerCase()] == true;
  }

  Future<Map<String, bool>> _fetchIntegrations(CommandClient client) async {
    try {
      final list = await client.integrations.getIntegrations();
      return {
        for (final item in list) item.name.toLowerCase(): item.connected,
      };
    } catch (_) {
      // PC antigo ou indisponível: trata integrações como pendentes de configuração.
      return const {};
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = Injector.get<CommandClient>();
      final templatesFuture = client.getStarterTemplates();
      final integrationsFuture = _fetchIntegrations(client);
      final list = await templatesFuture;
      final connected = await integrationsFuture;
      if (!mounted) return;

      final ready = list.where((t) => !_hasRequiredIntegration(t)).toList();
      final firstVisible = ready.isNotEmpty
          ? ready.first
          : (list.isNotEmpty ? list.first : null);

      setState(() {
        _templates = list;
        _connectedIntegrations = connected;
        _selectedIds.clear();
        _appliedIds.clear();
        if (firstVisible != null) {
          _previewId = firstVisible.id;
          if (!widget.onboardingMode) {
            _selectedIds.add(firstVisible.id);
          }
        } else {
          _previewId = null;
        }
        _loading = false;
      });
    } catch (_) {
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
      if (_appliedIds.contains(template.id)) return;
      if (_selectedIds.contains(template.id)) {
        _selectedIds.remove(template.id);
      } else {
        _selectedIds.add(template.id);
      }
    });
  }

  Future<void> _openIntegrationSetup(String integrationKey) async {
    final page = IntegrationsPage.pageFor(integrationKey.toLowerCase()) ??
        const IntegrationsPage();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
    if (!mounted) return;
    final connected = await _fetchIntegrations(Injector.get<CommandClient>());
    if (!mounted) return;
    setState(() => _connectedIntegrations = connected);
  }

  Future<void> _applySelected() async {
    final chosen = _templates
        .where(
          (t) => _selectedIds.contains(t.id) && !_appliedIds.contains(t.id),
        )
        .toList();
    if (chosen.isEmpty) return;

    setState(() => _applying = true);
    try {
      final client = Injector.get<CommandClient>();
      final created = <DeckProfile>[];
      for (final template in chosen) {
        final profile = await client.applyStarterTemplate(template.id);
        created.add(profile);
        widget.onApplied?.call(profile);
        if (mounted) {
          setState(() {
            _appliedIds.add(template.id);
            _selectedIds.remove(template.id);
          });
        } else {
          _appliedIds.add(template.id);
          _selectedIds.remove(template.id);
        }
      }
      widget.onAppliedMultiple?.call(created);
      if (!mounted) return;
      Navigator.pop(context, created.last);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyPcError(e))),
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
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;
    final readyTemplates =
        _templates.where((t) => !_hasRequiredIntegration(t)).toList();
    final integrationTemplates =
        _templates.where(_hasRequiredIntegration).toList();
    final preview = _templates.where((t) => t.id == _previewId).firstOrNull;
    final previewNeedsSetup = preview != null &&
        _hasRequiredIntegration(preview) &&
        !_isIntegrationConnected(preview.requiredIntegration);
    final showDockedPreview = !_loading &&
        _error == null &&
        preview != null &&
        (preview.previewButtons.isNotEmpty || previewNeedsSetup);
    final selectedCount = _selectedIds.length;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      clipBehavior: Clip.antiAlias,
      backgroundColor: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.onboardingMode
                        ? tr('Comece com modelos prontos')
                        : tr('Modelos prontos'),
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (!_loading && _error == null && _templates.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      widget.onboardingMode
                          ? tr('Escolha um ou mais modelos para criar perfis prontos no seu PC. Perfis de apps ativam automaticamente quando o app está em foco.')
                          : tr('Escolha um ou mais modelos para criar perfis prontos com botões já configurados.'),
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (_loading)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: SizedBox(
                  height: 180,
                  child: SectionStateView(
                    kind: SectionStateKind.loading,
                    title: tr('Carregando modelos...'),
                  ),
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: SectionStateView(
                  kind: SectionStateKind.error,
                  title: tr('Não foi possível carregar os modelos'),
                  message: _error,
                  actionLabel: tr('Tentar novamente'),
                  onAction: _load,
                ),
              )
            else if (_templates.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: SectionStateView(
                  kind: SectionStateKind.empty,
                  icon: Icons.auto_awesome_outlined,
                  title: tr('Nenhum modelo disponível'),
                  message: tr(
                    'O PC não retornou modelos prontos no momento.',
                  ),
                  actionLabel: tr('Tentar novamente'),
                  onAction: _load,
                ),
              )
            else
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (readyTemplates.isNotEmpty) ...[
                        _GroupHeader(title: tr('Prontos para usar')),
                        const SizedBox(height: 8),
                        for (final template in readyTemplates)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _TemplateTile(
                              template: template,
                              selected: _selectedIds.contains(template.id),
                              applied: _appliedIds.contains(template.id),
                              focused: _previewId == template.id,
                              integrationLabel: null,
                              integrationConnected: false,
                              onTap: () => _toggleTemplate(template),
                            ),
                          ),
                      ],
                      if (integrationTemplates.isNotEmpty) ...[
                        if (readyTemplates.isNotEmpty)
                          const SizedBox(height: 8),
                        _GroupHeader(title: tr('Requer integração')),
                        const SizedBox(height: 8),
                        for (final template in integrationTemplates)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _TemplateTile(
                              template: template,
                              selected: _selectedIds.contains(template.id),
                              applied: _appliedIds.contains(template.id),
                              focused: _previewId == template.id,
                              integrationLabel: _integrationDisplayName(
                                template.requiredIntegration!,
                              ),
                              integrationConnected: _isIntegrationConnected(
                                template.requiredIntegration,
                              ),
                              onTap: () => _toggleTemplate(template),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            if (showDockedPreview)
              _DockedPreviewPanel(
                preview: preview,
                integrationName: previewNeedsSetup
                    ? _integrationDisplayName(preview.requiredIntegration!)
                    : null,
                onConfigureIntegration: previewNeedsSetup && !_applying
                    ? () =>
                        _openIntegrationSetup(preview.requiredIntegration!)
                    : null,
              ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                border: Border(
                  top: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _applying ? null : () => Navigator.pop(context),
                    child: Text(
                      widget.onboardingMode ? tr('Pular') : tr('Cancelar'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: FilledButton.icon(
                      onPressed: (_applying || selectedCount == 0)
                          ? null
                          : _applySelected,
                      icon: _applying
                          ? const ExcludeSemantics(
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : const Icon(Icons.auto_awesome, size: 18),
                      label: Text(
                        selectedCount > 1
                            ? tr('Aplicar {n} modelos', {'n': selectedCount})
                            : tr('Aplicar modelo'),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  final String title;

  const _GroupHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AccessibleSectionHeader.section(
      title: title,
      titleStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
    );
  }
}

class _DockedPreviewPanel extends StatelessWidget {
  final StarterTemplateSummary preview;
  final String? integrationName;
  final VoidCallback? onConfigureIntegration;

  const _DockedPreviewPanel({
    required this.preview,
    required this.integrationName,
    required this.onConfigureIntegration,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const Key('starter-templates-docked-preview'),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(
          top: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AccessibleSectionHeader.section(
            headingLevel: 3,
            title: tr('Prévia: {name} ({n} botões)', {
              'name': preview.name,
              'n': preview.buttonCount,
            }),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            titleStyle: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          if (preview.previewButtons.isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 104),
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final btn in preview.previewButtons)
                      _ButtonPreviewChip(button: btn),
                  ],
                ),
              ),
            ),
          ],
          if (integrationName != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colors.outlineVariant.withValues(alpha: 0.45),
                ),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 16,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          tr('Requer {integration}.', {
                            'integration': integrationName!,
                          }),
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      side: BorderSide(color: colors.primary),
                      foregroundColor: colors.primary,
                    ),
                    onPressed: onConfigureIntegration,
                    child: Text(
                      tr('Configurar {integration}', {
                        'integration': integrationName!,
                      }),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TemplateTile extends StatelessWidget {
  final StarterTemplateSummary template;
  final bool selected;
  final bool applied;
  final bool focused;
  final String? integrationLabel;
  final bool integrationConnected;
  final VoidCallback onTap;

  const _TemplateTile({
    required this.template,
    required this.selected,
    required this.applied,
    required this.focused,
    required this.integrationLabel,
    required this.integrationConnected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final successColor = CommandColors.of(context).success;
    final tileBg = applied
        ? successColor.withValues(alpha: 0.12)
        : selected
            ? colors.primaryContainer.withValues(alpha: 0.25)
            : colors.surfaceContainer;
    final borderColor = applied
        ? successColor.withValues(alpha: 0.65)
        : selected
            ? colors.primary
            : focused
                ? colors.primary.withValues(alpha: 0.45)
                : colors.outlineVariant.withValues(alpha: 0.55);

    return Material(
      color: tileBg,
      borderRadius: BorderRadius.circular(14),
      child: AccessibleSurface(
        selected: selected || applied,
        borderRadius: BorderRadius.circular(14),
        enableInkSplash: true,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: borderColor,
              width: (selected || applied) ? 1.5 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: (selected || applied)
                    ? colors.primaryContainer.withValues(alpha: 0.35)
                    : colors.surfaceContainerHigh,
                foregroundColor:
                    (selected || applied) ? colors.primary : colors.onSurfaceVariant,
                child: Icon(buttonIconData(template.icon), size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            template.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            tr('{n} botões', {'n': template.buttonCount}),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      template.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (applied ||
                        template.autoSwitchApps.isNotEmpty ||
                        integrationLabel != null) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (applied)
                            _MetaBadge(
                              icon: Icons.check_circle,
                              label: tr('Aplicado'),
                              backgroundColor:
                                  successColor.withValues(alpha: 0.18),
                              foregroundColor: successColor,
                            ),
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
                          if (integrationLabel != null && !integrationConnected)
                            _MetaBadge(
                              icon: Icons.tune,
                              label: tr('Configurar: {integration}', {
                                'integration': integrationLabel!,
                              }),
                              backgroundColor: colors.tertiaryContainer
                                  .withValues(alpha: 0.55),
                              foregroundColor: colors.onTertiaryContainer,
                            ),
                          if (integrationLabel != null && integrationConnected)
                            _MetaBadge(
                              icon: Icons.check_circle_outline,
                              label: tr('Conectado'),
                              backgroundColor:
                                  successColor.withValues(alpha: 0.18),
                              foregroundColor: successColor,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  applied
                      ? Icons.check_circle
                      : selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                  color: applied
                      ? successColor
                      : selected
                          ? colors.primary
                          : colors.outlineVariant,
                  size: 22,
                ),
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
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: foregroundColor,
              ),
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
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
            const SizedBox(width: 5),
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
