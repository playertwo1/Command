import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:material_ui/material_ui.dart';

class DeckSkeletonGrid extends StatefulWidget {
  final DeckGridFit grid;

  const DeckSkeletonGrid({super.key, required this.grid});

  @override
  State<DeckSkeletonGrid> createState() => _DeckSkeletonGridState();
}

class _DeckSkeletonGridState extends State<DeckSkeletonGrid>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _pulse = CurvedAnimation(parent: _controller, curve: Curves.easeInOut);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      unawaited(_controller.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.grid;
    final deck = DeckTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final cellStep = g.cell + g.spacing;
    final totalWidth = g.columns * g.cell + (g.columns - 1) * g.spacing;
    final totalHeight = g.rows * g.cell + (g.rows - 1) * g.spacing;
    final radius = deck.tileStyle == DeckTileStyle.outline ? 10.0 : 8.0;

    return Semantics(
      label: tr('Carregando deck…'),
      liveRegion: true,
      child: ExcludeSemantics(
        child: Center(
          child: AnimatedBuilder(
            animation: _pulse,
            builder: (context, _) {
              final fillColor = Color.lerp(
                deck.emptyTileColor,
                scheme.surfaceContainerHighest,
                0.25 + (_pulse.value * 0.45),
              );
              final borderColor = deck.outline.withValues(
                alpha: 0.1 + (_pulse.value * 0.12),
              );
              return SizedBox(
                key: const ValueKey('deck_skeleton_grid'),
                width: totalWidth,
                height: totalHeight,
                child: Stack(
                  children: [
                    for (var row = 0; row < g.rows; row++)
                      for (var col = 0; col < g.columns; col++)
                        Positioned(
                          left: col * cellStep,
                          top: row * cellStep,
                          width: g.cell,
                          height: g.cell,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: fillColor,
                              borderRadius: BorderRadius.circular(radius),
                              border: Border.all(color: borderColor),
                            ),
                          ),
                        ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class ZeroProfilesCard extends StatelessWidget {
  final VoidCallback onChooseTemplate;
  final VoidCallback? onImport;
  final VoidCallback onCreateProfile;
  final VoidCallback onRefresh;
  final bool importing;

  const ZeroProfilesCard({
    super.key,
    required this.onChooseTemplate,
    required this.onImport,
    required this.onCreateProfile,
    required this.onRefresh,
    required this.importing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            key: const ValueKey('deck_zero_profiles_card'),
            color: colors.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.grid_off,
                    size: 44,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr('Nenhum perfil encontrado'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr(
                      'Escolha um modelo pronto, importe um backup ou crie seu primeiro perfil para começar.',
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _DeckOnboardingActionButtons(
                    alignment: WrapAlignment.center,
                    onChooseTemplate: onChooseTemplate,
                    onImport: onImport,
                    importing: importing,
                    trailingActions: [
                      OutlinedButton.icon(
                        onPressed: onCreateProfile,
                        icon: const Icon(Icons.add, size: 18),
                        label: Text(tr('Criar perfil')),
                      ),
                      TextButton.icon(
                        onPressed: onRefresh,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(tr('Atualizar')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DeckErrorBanner extends StatelessWidget {
  final bool offline;
  final VoidCallback onTroubleshoot;
  final VoidCallback onRefresh;

  const DeckErrorBanner({
    super.key,
    required this.offline,
    required this.onTroubleshoot,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final message = offline
        ? tr('PC desconectado. Mostrando o último deck salvo neste aparelho.')
        : tr(
            'O PC não respondeu e este aparelho ainda não tem um deck dele salvo. '
            'Confira se o Command está aberto nele e na mesma rede.',
          );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: AccessibleStatusRegion(
          announcement: message,
          assertiveness: Assertiveness.assertive,
          child: Card(
            key: const ValueKey('deck_error_banner'),
            color: colors.errorContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colors.error.withValues(alpha: 0.35)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.wifi_off,
                          color: colors.error,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          message,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onErrorContainer,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      TextButton(
                        onPressed: onTroubleshoot,
                        style: TextButton.styleFrom(
                          foregroundColor: colors.onErrorContainer,
                        ),
                        child: Text(tr('Diagnosticar')),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: onRefresh,
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.onErrorContainer.withValues(
                            alpha: 0.16,
                          ),
                          foregroundColor: colors.onErrorContainer,
                        ),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(tr('Atualizar')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class EmptyDeckHint extends StatelessWidget {
  final VoidCallback onEdit;
  final VoidCallback onChooseTemplate;
  final VoidCallback? onImport;
  final bool importing;
  final bool editing;

  const EmptyDeckHint({
    super.key,
    required this.onEdit,
    required this.onChooseTemplate,
    this.onImport,
    this.importing = false,
    required this.editing,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          color: colors.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Seu deck está vazio'),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  tr(
                    'Comece rápido com um modelo pronto, importe um perfil (.command, .droiddeck ou .streamDeckProfile) ou toque em + para criar um botão.',
                  ),
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
                if (!editing) ...[
                  const SizedBox(height: 12),
                  _DeckOnboardingActionButtons(
                    alignment: WrapAlignment.end,
                    onChooseTemplate: onChooseTemplate,
                    onImport: onImport,
                    importing: importing,
                    trailingActions: [
                      TextButton.icon(
                        onPressed: onEdit,
                        icon: const Icon(Icons.edit, size: 18),
                        label: Text(tr('Criar botão')),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeckOnboardingActionButtons extends StatelessWidget {
  final WrapAlignment alignment;
  final VoidCallback onChooseTemplate;
  final VoidCallback? onImport;
  final bool importing;
  final List<Widget> trailingActions;

  const _DeckOnboardingActionButtons({
    required this.alignment,
    required this.onChooseTemplate,
    required this.onImport,
    required this.importing,
    required this.trailingActions,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: alignment,
      children: [
        FilledButton.icon(
          onPressed: onChooseTemplate,
          icon: const Icon(Icons.auto_awesome, size: 18),
          label: Text(tr('Escolher modelo')),
        ),
        if (onImport != null)
          OutlinedButton.icon(
            onPressed: importing ? null : onImport,
            icon: importing
                ? const ExcludeSemantics(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : const Icon(Icons.upload_file, size: 18),
            label: Text(tr('Importar perfil')),
          ),
        ...trailingActions,
      ],
    );
  }
}

class DeckEditModeBanner extends StatelessWidget {
  final bool savingDrag;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final DeckButton? clipboardButton;
  final VoidCallback? onClearClipboard;

  const DeckEditModeBanner({
    super.key,
    required this.savingDrag,
    this.canUndo = false,
    this.canRedo = false,
    this.onUndo,
    this.onRedo,
    this.clipboardButton,
    this.onClearClipboard,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final primaryFg = CommandColors.onTintedPrimary(scheme);
    final statusLabel = savingDrag
        ? tr('Salvando…')
        : tr('Modo de edição: toque num botão para editar');
    final clipLabel = (clipboardButton?.label ?? '').trim().isNotEmpty
        ? clipboardButton!.label!.trim()
        : tr('Botão');

    return AccessibleStatusRegion(
      announcement: statusLabel,
      assertiveness: Assertiveness.polite,
      announceOnMount: false,
      child: Material(
        key: const ValueKey('deck_edit_mode_banner'),
        color: scheme.surfaceContainerHigh,
        elevation: 2,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('deck_edit_undo_button'),
                tooltip: tr('Desfazer'),
                icon: const Icon(Icons.undo, size: 20),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: (!savingDrag && canUndo) ? onUndo : null,
              ),
              IconButton(
                key: const ValueKey('deck_edit_redo_button'),
                tooltip: tr('Refazer'),
                icon: const Icon(Icons.redo, size: 20),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: (!savingDrag && canRedo) ? onRedo : null,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: clipboardButton != null
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          key: const ValueKey('deck_edit_clipboard_chip'),
                          padding: const EdgeInsets.only(left: 10, right: 2),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: scheme.primary.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.content_paste_outlined,
                                size: 15,
                                color: primaryFg,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  tr('Copiado: {label}', {'label': clipLabel}),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: primaryFg,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                key: const ValueKey(
                                  'deck_edit_clipboard_clear',
                                ),
                                tooltip: tr('Limpar área de transferência'),
                                icon: Icon(
                                  Icons.close,
                                  size: 16,
                                  color: primaryFg,
                                ),
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                padding: EdgeInsets.zero,
                                onPressed: onClearClipboard,
                              ),
                            ],
                          ),
                        ),
                      )
                    : Text(
                        statusLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
