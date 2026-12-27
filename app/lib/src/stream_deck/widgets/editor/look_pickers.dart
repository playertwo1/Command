import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../buttons/button_icons.dart';
import '../../buttons/button_look.dart';
import '../../buttons/colors.dart';
import 'unified_icon_picker_dialog.dart';

export 'unified_icon_picker_dialog.dart';

/// PNG, JPG, GIF animado ou SVG. Acima de 512 KiB devolve null.
Future<String?> pickButtonImage() async {
  const group = XTypeGroup(
    label: 'Imagem',
    extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'svg'],
  );
  final file = await openFile(acceptedTypeGroups: [group]);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty || bytes.length > 512 * 1024) return null;
  final kind = buttonImageKind(bytes);
  if (kind == ButtonImageKind.raster && bytes.length > 256 * 1024) return null;
  return base64Encode(bytes);
}

/// Grade com os ícones embutidos; o primeiro quadrado é "sem ícone".
class IconGrid extends StatelessWidget {
  final String? selected;
  final ValueChanged<String?> onSelect;
  final ValueChanged<String>? onSelectBase64;
  final double spacing;

  const IconGrid({
    super.key,
    required this.selected,
    required this.onSelect,
    this.onSelectBase64,
    this.spacing = 12,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget option(String? name) {
      final isSelected = selected == name;
      final label = name == null
          ? tr('Sem ícone')
          : tr('Ícone {name}', {'name': buttonIconLabel(name)});
      return AccessibleSurface(
        onTap: () => onSelect(name),
        semanticLabel: label,
        tooltip: label,
        selected: isSelected,
        excludeSemantics: true,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected
                ? scheme.primary.withValues(alpha: 0.3)
                : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: isSelected ? scheme.primary : scheme.outlineVariant,
            ),
          ),
          child: name == null
              ? Icon(Icons.block, color: scheme.onSurfaceVariant)
              : Icon(buttonIconData(name), color: scheme.onSurface),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: spacing,
          runSpacing: spacing,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            option(null),
            OutlinedButton.icon(
              icon: const Icon(Icons.search, size: 16),
              label: Text(tr('Biblioteca de ícones')),
              onPressed: () async {
                final picked = await UnifiedIconPickerDialog.show(
                  context,
                  selectedIconName: selected,
                );
                if (picked == null) return;
                if (picked.iconBase64 != null && onSelectBase64 != null) {
                  onSelectBase64!(picked.iconBase64!);
                } else {
                  onSelect(picked.iconName);
                }
              },
            ),
          ],
        ),
        for (final entry in iconCategories.entries) ...[
          const SizedBox(height: 8),
          Text(
            tr(entry.key),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: entry.value.map(option).toList(),
          ),
        ],
      ],
    );
  }
}

/// Prévia de uma imagem escolhida para o botão, com o "remover".
class ImagePreview extends StatelessWidget {
  final String base64;
  final VoidCallback onRemove;
  final double size;

  const ImagePreview({
    super.key,
    required this.base64,
    required this.onRemove,
    this.size = 80,
  });

  @override
  Widget build(BuildContext context) {
    final bytes = Base64ImageCache.decode(base64);
    return Center(
      child: Column(
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).colorScheme.primary),
              borderRadius: BorderRadius.circular(8),
              color: Colors.black12,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: bytes == null
                  ? Icon(Icons.error, color: StatusTheme.of(context).error)
                  : buttonImageKind(bytes) == ButtonImageKind.svg
                  ? SvgPicture.memory(
                      bytes,
                      width: size,
                      height: size,
                      fit: BoxFit.contain,
                    )
                  : AccessibleImage.memory(
                      bytes,
                      decorative: true,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      errorBuilder: (ctx, __, ___) =>
                          Icon(Icons.error, color: StatusTheme.of(ctx).error),
                    ),
            ),
          ),
          TextButton(
            onPressed: onRemove,
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: Text(tr('Remover imagem')),
          ),
        ],
      ),
    );
  }
}

/// Campo livre de cor. A paleta continua ao lado; aqui entra qualquer HEX.
class HexColorField extends StatefulWidget {
  final Color color;
  final ValueChanged<Color> onChanged;

  const HexColorField({
    super.key,
    required this.color,
    required this.onChanged,
  });

  @override
  State<HexColorField> createState() => _HexColorFieldState();
}

class _HexColorFieldState extends State<HexColorField> {
  late final TextEditingController _hex = TextEditingController(
    text: colorToHex(widget.color),
  );

  @override
  void didUpdateWidget(HexColorField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shown = parseHexColor(_hex.text);
    if (shown?.toARGB32() != widget.color.toARGB32()) {
      _hex.text = colorToHex(widget.color);
    }
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _apply(String raw) {
    final parsed = parseHexColor(raw.trim());
    if (parsed != null) widget.onChanged(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final alpha = widget.color.a.clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _hex,
          decoration: InputDecoration(
            labelText: tr('Cor HEX'),
            hintText: '#A78BFA',
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: _apply,
          onChanged: _apply,
        ),
        Row(
          children: [
            Text(tr('Opacidade'), style: const TextStyle(fontSize: 12)),
            Expanded(
              child: LabeledSlider(
                label: tr('Opacidade'),
                value: alpha,
                semanticFormatterCallback: (val) => '${(val * 100).round()}%',
                onChanged: (value) =>
                    widget.onChanged(widget.color.withValues(alpha: value)),
              ),
            ),
            Text('${(alpha * 100).round()}%'),
          ],
        ),
      ],
    );
  }
}

/// Cores prontas para o fundo e para o estado ativo.
class ColorRow extends StatelessWidget {
  static final List<Color> palette = [
    Colors.grey[800]!,
    Colors.red[900]!,
    Colors.blue[900]!,
    Colors.green[900]!,
    Colors.orange[900]!,
    Colors.purple[900]!,
    Colors.black,
  ];

  static String colorName(Color color) {
    final argb = color.toARGB32();
    if (argb == Colors.grey[800]!.toARGB32()) return tr('Cinza escuro');
    if (argb == Colors.red[900]!.toARGB32()) return tr('Vermelho');
    if (argb == Colors.blue[900]!.toARGB32()) return tr('Azul');
    if (argb == Colors.green[900]!.toARGB32()) return tr('Verde');
    if (argb == Colors.orange[900]!.toARGB32()) return tr('Laranja');
    if (argb == Colors.purple[900]!.toARGB32()) return tr('Roxo');
    if (argb == Colors.black.toARGB32()) return tr('Preto');
    return tr('Cor personalizada');
  }

  final Color selected;
  final ValueChanged<Color> onSelect;

  const ColorRow({super.key, required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: palette.map((c) {
        final label = tr('Cor {name}', {'name': colorName(c)});
        return AccessibleSurface(
          onTap: () => onSelect(c),
          semanticLabel: label,
          tooltip: label,
          selected: selected == c,
          excludeSemantics: true,
          shape: BoxShape.circle,
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: selected == c
                  ? Border.all(color: Colors.white, width: 2)
                  : null,
              boxShadow: const [
                BoxShadow(blurRadius: 2, color: Colors.black26),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}

/// Como o botão fica desligado x ativo, com as cores escolhidas e o estilo do tema.
class ActivePreview extends StatelessWidget {
  final Color color;
  final Color activeColor;

  /// (ícone desligado, ícone ativo).
  final (IconData, IconData) icons;

  const ActivePreview({
    super.key,
    required this.color,
    required this.activeColor,
    required this.icons,
  });

  /// Ícones da prévia conforme a ação — espelha o deck.
  static (IconData, IconData) iconsFor(DeckAction? action) =>
      switch (action?.type) {
        'discord' =>
          action?.parameters['operation'] == 'toggleDeafen'
              ? (Icons.headset_mic, Icons.headset_off)
              : (Icons.mic, Icons.mic_off),
        'obs' => (
          Icons.fiber_manual_record_outlined,
          Icons.fiber_manual_record,
        ),
        'tuya' || 'homeassistant' => (Icons.lightbulb_outline, Icons.lightbulb),
        'timer' => (Icons.hourglass_bottom, Icons.alarm),
        'windows' => (Icons.headphones, Icons.headphones),
        _ => (Icons.volume_up, Icons.volume_off),
      };

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget chip(String label, bool active, IconData icon) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 56,
          height: 56,
          child: DeckTile(
            color: color,
            active: active,
            activeColor: activeColor,
            child: Icon(icon, size: 26),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 12, color: muted)),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: DeckTheme.of(context).background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          chip(tr('Desligado'), false, icons.$1),
          Icon(Icons.arrow_forward, color: muted, size: 20),
          chip(tr('Ativo'), true, icons.$2),
        ],
      ),
    );
  }
}
