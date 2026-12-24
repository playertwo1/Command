import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Tema do app: preset, modo claro/escuro, cor de destaque e estilo dos botões.
/// Tudo vale na hora e fica salvo no aparelho.
class AppearanceSettingsPage extends StatelessWidget {
  const AppearanceSettingsPage({super.key});

  ThemeController get _ctrl => ThemeController.instance;

  void _set(ThemeSettings next) => _ctrl.update(next);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Aparência')),
        actions: [
          TextButton(
            onPressed: () => _set(const ThemeSettings()),
            child: Text(tr('Restaurar')),
          ),
        ],
      ),
      body: Watch((context) {
        final s = _ctrl.settings.value;
        final sectionStyle = TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.5,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: const _DeckPreview(),
              ),
            ),
            const SizedBox(height: 24),
            AccessibleSectionHeader.section(
              title: tr('Idioma'),
              uppercase: true,
              padding: const EdgeInsets.only(bottom: 10),
              titleStyle: sectionStyle,
            ),
            Watch((context) {
              return SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'auto', label: Text(tr('Automático'))),
                  const ButtonSegment(value: 'pt', label: Text('Português')),
                  const ButtonSegment(value: 'en', label: Text('English')),
                ],
                selected: {AppLanguage.choice.value},
                onSelectionChanged: (v) => AppLanguage.set(v.first),
              );
            }),
            const SizedBox(height: 8),
            Text(
              tr('Automático segue o idioma do aparelho.'),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            AccessibleSectionHeader.section(
              title: tr('Layout'),
              uppercase: true,
              padding: const EdgeInsets.only(bottom: 10),
              titleStyle: sectionStyle,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.grid_view),
              title: Text(tr('Só o deck')),
              subtitle: Text(
                tr(
                  'Esconde o controle de áudio e abre o deck em tela cheia. '
                  'Toque no botão de tela cheia para ver o menu.',
                ),
              ),
              value: _ctrl.deckOnly.value,
              onChanged: _ctrl.setDeckOnly,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.swap_horiz),
              title: Text(tr('Seguir o app em foco')),
              subtitle: Text(
                tr(
                  'Troca de perfil sozinho quando um app com perfil próprio ganha o '
                  'foco no PC (configure em Perfil → Abrir com o app em foco).',
                ),
              ),
              value: _ctrl.autoProfile.value,
              onChanged: _ctrl.setAutoProfile,
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.vibration),
              title: Text(tr('Vibrar ao tocar')),
              subtitle: Text(tr('Também vibra forte quando um timer termina.')),
            ),
            SegmentedButton<Haptics>(
              segments: [
                for (final h in Haptics.values)
                  ButtonSegment(value: h, label: Text(h.label)),
              ],
              selected: {_ctrl.haptics.value},
              onSelectionChanged: (v) => _ctrl.setHaptics(v.first),
            ),
            const SizedBox(height: 16),
            AccessibleSectionHeader.section(
              title: tr('Modo'),
              uppercase: true,
              padding: const EdgeInsets.only(bottom: 10),
              titleStyle: sectionStyle,
            ),
            SegmentedButton<ThemeMode>(
              segments: [
                ButtonSegment(
                  value: ThemeMode.system,
                  icon: const Icon(Icons.brightness_auto),
                  label: Text(tr('Sistema')),
                ),
                ButtonSegment(
                  value: ThemeMode.light,
                  icon: const Icon(Icons.light_mode),
                  label: Text(tr('Claro')),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  icon: const Icon(Icons.dark_mode),
                  label: Text(tr('Escuro')),
                ),
              ],
              selected: {s.mode},
              onSelectionChanged: (v) => _set(s.copyWith(mode: v.first)),
            ),
            const SizedBox(height: 24),
            AccessibleSectionHeader.section(
              title: tr('Tema'),
              uppercase: true,
              padding: const EdgeInsets.only(bottom: 10),
              titleStyle: sectionStyle,
            ),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final p in kThemePresets)
                  _PresetCard(
                    preset: p,
                    selected: p.id == s.presetId,
                    // Trocar de tema volta destaque e estilo para os dele.
                    onTap: () => _set(
                      s.copyWith(
                        presetId: p.id,
                        accent: () => null,
                        tileStyle: () => null,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            AccessibleSectionHeader.section(
              title: tr('Cor de destaque'),
              uppercase: true,
              padding: const EdgeInsets.only(bottom: 10),
              titleStyle: sectionStyle,
            ),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                _Swatch(
                  color: s.preset.accent,
                  selected: s.accent == null,
                  label: tr('Do tema'),
                  badge: Icons.auto_awesome,
                  onTap: () => _set(s.copyWith(accent: () => null)),
                ),
                for (final choice in kAccentChoices)
                  _Swatch(
                    color: choice.color,
                    selected: s.accent?.toARGB32() == choice.color.toARGB32(),
                    label: choice.name,
                    onTap: () => _set(s.copyWith(accent: () => choice.color)),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            AccessibleSectionHeader.section(
              title: tr('Estilo dos botões'),
              uppercase: true,
              padding: const EdgeInsets.only(bottom: 10),
              titleStyle: sectionStyle,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text(
                    tr('Do tema ({style})', {
                      'style': s.preset.tileStyle.label,
                    }),
                  ),
                  selected: s.tileStyle == null,
                  onSelected: (_) => _set(s.copyWith(tileStyle: () => null)),
                ),
                for (final st in DeckTileStyle.values)
                  ChoiceChip(
                    label: Text(st.label),
                    selected: s.tileStyle == st,
                    onSelected: (_) => _set(s.copyWith(tileStyle: () => st)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'No estilo Moldura e Contorno, a cor de cada botão vira a cor do '
                'ícone e do detalhe do canto.',
              ),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        );
      }),
    );
  }
}

/// Uma faixa do deck com botões de exemplo, desenhada com o tema atual.
class _DeckPreview extends StatelessWidget {
  const _DeckPreview();

  @override
  Widget build(BuildContext context) {
    final deck = DeckTheme.of(context);
    Widget tile(
      IconData icon,
      String label,
      Color? color, {
      bool active = false,
    }) {
      return DeckTile(
        color: color,
        active: active,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22),
              const SizedBox(height: 2),
              Text(
                label,
                style:
                    Theme.of(context).textTheme.labelSmall ??
                    const TextStyle(fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      );
    }

    final tiles = [
      tile(Icons.play_arrow, 'YouTube', const Color(0xFFE53935)),
      tile(Icons.discord, 'Discord', const Color(0xFF5865F2)),
      tile(Icons.mic_off, tr('Mudo'), null, active: true),
      tile(Icons.volume_up, 'Volume', const Color(0xFFFDD835)),
      const DeckEmptyTile(),
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: deck.background,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: AspectRatio(aspectRatio: 1, child: tiles[i])),
          ],
        ],
      ),
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final ThemePreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Mini-amostra sempre no visual escuro do preset, com o estilo de botão dele.
    final sample = buildAppTheme(
      ThemeSettings(presetId: preset.id),
      Brightness.dark,
    );
    return AccessibleSurface(
      onTap: onTap,
      selected: selected,
      semanticLabel: preset.name,
      excludeSemantics: true,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 104,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: preset.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 2.5 : 1,
          ),
        ),
        child: Column(
          children: [
            Theme(
              data: sample,
              child: Row(
                children: [
                  Expanded(
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: DeckTile(
                        color: preset.accent,
                        child: const Icon(Icons.bolt, size: 16),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: AspectRatio(aspectRatio: 1, child: DeckEmptyTile()),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              preset.name,
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.selected,
    required this.onTap,
    required this.label,
    this.badge,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final String label;
  final IconData? badge;

  @override
  Widget build(BuildContext context) {
    final on = color.computeLuminance() > 0.45 ? Colors.black : Colors.white;
    return AccessibleSurface(
      onTap: onTap,
      selected: selected,
      semanticLabel: label,
      minWidth: 48,
      minHeight: 48,
      shape: BoxShape.circle,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: ExcludeSemantics(
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected
                        ? Theme.of(context).colorScheme.onSurface
                        : Colors.transparent,
                    width: 3,
                  ),
                ),
                child: selected
                    ? Icon(Icons.check, color: on, size: 20)
                    : (badge != null ? Icon(badge, color: on, size: 18) : null),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
