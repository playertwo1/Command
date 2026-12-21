import 'package:material_ui/material_ui.dart';

import '../../command_client/models/display_models.dart';
import '../../i18n/i18n.dart';
import '../../theme/command_colors.dart';

/// Composable multi-monitor display selector menu molecule.
///
/// Owns active-display resolution via [DisplayInfo.resolveActive], the
/// localized tooltip, and menu item formatting via [DisplayInfo.menuLabel],
/// while delegating trigger chrome to [triggerBuilder].
class DisplaySelectorMenu extends StatelessWidget {
  const DisplaySelectorMenu({
    super.key,
    this.buttonKey,
    required this.displays,
    required this.selectedDisplayId,
    required this.onSelected,
    required this.triggerBuilder,
    this.menuColor,
    this.menuShape,
    this.showLeadingMonitorIcon = false,
  });

  final Key? buttonKey;
  final List<DisplayInfo> displays;
  final String? selectedDisplayId;
  final ValueChanged<DisplayInfo> onSelected;
  final Widget Function(BuildContext context, DisplayInfo activeDisplay)
      triggerBuilder;
  final Color? menuColor;
  final ShapeBorder? menuShape;
  final bool showLeadingMonitorIcon;

  @override
  Widget build(BuildContext context) {
    final activeDisplay = DisplayInfo.resolveActive(displays, selectedDisplayId);
    if (displays.length <= 1 || activeDisplay == null) {
      return const SizedBox.shrink();
    }

    final scheme = Theme.of(context).colorScheme;
    final colors = showLeadingMonitorIcon ? CommandColors.of(context) : null;
    final primaryLabel = tr('Principal');

    return PopupMenuButton<DisplayInfo>(
      key: buttonKey,
      tooltip: tr('Selecionar monitor'),
      color: menuColor,
      shape: menuShape,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final display in displays)
          _buildMenuItem(
            display: display,
            isSelected: display.id == activeDisplay.id,
            label: display.menuLabel(primaryLabel: primaryLabel),
            scheme: scheme,
            colors: colors,
          ),
      ],
      child: triggerBuilder(context, activeDisplay),
    );
  }

  PopupMenuItem<DisplayInfo> _buildMenuItem({
    required DisplayInfo display,
    required bool isSelected,
    required String label,
    required ColorScheme scheme,
    required CommandColors? colors,
  }) {
    if (showLeadingMonitorIcon) {
      final resolvedColors = colors!;
      return PopupMenuItem<DisplayInfo>(
        value: display,
        child: Row(
          children: [
            Icon(
              Icons.monitor,
              size: 16,
              color: isSelected ? scheme.primary : resolvedColors.muted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color:
                      isSelected ? scheme.primary : resolvedColors.foreground,
                  fontWeight:
                      isSelected ? FontWeight.bold : FontWeight.normal,
                  fontSize: 13,
                ),
              ),
            ),
            if (isSelected)
              Icon(Icons.check, size: 16, color: scheme.primary),
          ],
        ),
      );
    }

    return PopupMenuItem<DisplayInfo>(
      value: display,
      child: Row(
        children: [
          if (isSelected)
            Icon(Icons.check, size: 16, color: scheme.primary)
          else
            const SizedBox(width: 16),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Reusable compact chip trigger for [DisplaySelectorMenu] inside cards.
class DisplaySelectorChip extends StatelessWidget {
  const DisplaySelectorChip({
    super.key,
    required this.label,
  });

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color:
            theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.monitor,
            size: 14,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const Icon(Icons.arrow_drop_down, size: 14),
        ],
      ),
    );
  }
}
