import 'package:material_ui/material_ui.dart';

import '../../command_client/models/display_models.dart';
import '../../i18n/i18n.dart';
import '../../theme/command_colors.dart';
import '../../theme/command_theme.dart';

/// Visual presentation variants supported by [DisplaySelectorMenu].
enum DisplaySelectorVariant {
  /// Compact pill displaying a monitor icon and short numeric index.
  compactPill,

  /// Bounded pill displaying a monitor icon and truncated display name.
  labeledPill,

  /// 48x48dp circular overlay button displaying the short numeric index.
  circularFullscreen,
}

/// Shared accessible multi-monitor selector menu molecule used across mobile
/// surfaces.
///
/// Owns active-display resolution via [DisplayInfo.resolveActive], enforces a
/// minimum 48x48dp touch target on all variants, bounds long display names with
/// single-line ellipsis, builds consistent [PopupMenuItem] rows via
/// [DisplayInfo.menuLabel], and exposes a dynamic screen-reader label
/// announcing the action, active monitor name, and resolution.
class DisplaySelectorMenu extends StatelessWidget {
  const DisplaySelectorMenu({
    super.key,
    this.buttonKey,
    required this.displays,
    this.selectedDisplayId,
    this.onSelectDisplay,
    this.onSelected,
    this.variant = DisplaySelectorVariant.compactPill,
    this.useCommandColors = false,
    this.maxLabelWidth = 132.0,
    this.triggerBuilder,
    this.menuColor,
    this.menuShape,
    this.showLeadingMonitorIcon = false,
  }) : assert(
         onSelectDisplay != null || onSelected != null,
         'Either onSelectDisplay or onSelected must be provided.',
       );

  final Key? buttonKey;
  final List<DisplayInfo> displays;
  final String? selectedDisplayId;
  final ValueChanged<DisplayInfo>? onSelectDisplay;
  final ValueChanged<DisplayInfo>? onSelected;
  final DisplaySelectorVariant variant;
  final bool useCommandColors;
  final double maxLabelWidth;
  final Widget Function(BuildContext context, DisplayInfo activeDisplay)?
      triggerBuilder;
  final Color? menuColor;
  final ShapeBorder? menuShape;
  final bool showLeadingMonitorIcon;

  /// Resolves the active [DisplayInfo] from [displays], preferring
  /// [selectedDisplayId], then the primary display, and finally the first item.
  static DisplayInfo? resolveActiveDisplay(
    List<DisplayInfo> displays, {
    String? selectedDisplayId,
  }) =>
      DisplayInfo.resolveActive(displays, selectedDisplayId);

  /// Formats a single display row/announcement label with localized primary
  /// status and resolution.
  static String formatDisplayLabel(DisplayInfo display) =>
      display.menuLabel(primaryLabel: tr('Principal'));

  @override
  Widget build(BuildContext context) {
    final activeDisplay = DisplayInfo.resolveActive(displays, selectedDisplayId);
    if (displays.length <= 1 || activeDisplay == null) {
      return const SizedBox.shrink();
    }

    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final cmd = showLeadingMonitorIcon ? CommandTheme.of(context) : null;
    final callback = onSelectDisplay ?? onSelected!;
    final semanticLabel =
        '${tr("Selecionar monitor")}: ${formatDisplayLabel(activeDisplay)}';

    final resolvedMenuColor =
        menuColor ?? (useCommandColors ? colors.surface : null);
    final resolvedMenuShape = menuShape ??
        (useCommandColors
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colors.border),
              )
            : null);

    return MergeSemantics(
      child: Semantics(
        button: true,
        label: semanticLabel,
        child: PopupMenuButton<DisplayInfo>(
          key: buttonKey,
          tooltip: '',
          color: resolvedMenuColor,
          shape: resolvedMenuShape,
          onSelected: callback,
          itemBuilder: (context) => [
            for (final display in displays)
              _buildMenuItem(
                display: display,
                isSelected: display.id == activeDisplay.id,
                label: formatDisplayLabel(display),
                scheme: scheme,
                colors: colors,
                cmd: cmd,
              ),
          ],
          child: Tooltip(
            message: semanticLabel,
            excludeFromSemantics: true,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: kMinInteractiveDimension,
                minHeight: kMinInteractiveDimension,
              ),
              child: Center(
                widthFactor: 1.0,
                heightFactor: 1.0,
                child: ExcludeSemantics(
                  child: triggerBuilder != null
                      ? triggerBuilder!(context, activeDisplay)
                      : _buildTriggerVisual(
                          context,
                          activeDisplay: activeDisplay,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<DisplayInfo> _buildMenuItem({
    required DisplayInfo display,
    required bool isSelected,
    required String label,
    required ColorScheme scheme,
    required CommandColors colors,
    required CommandTheme? cmd,
  }) {
    if (showLeadingMonitorIcon) {
      final resolvedCmd = cmd!;
      return PopupMenuItem<DisplayInfo>(
        value: display,
        child: Row(
          children: [
            Icon(
              Icons.monitor,
              size: 16,
              color: isSelected ? scheme.primary : resolvedCmd.muted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(
                  color: isSelected ? scheme.primary : scheme.onSurface,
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
              style: useCommandColors
                  ? TextStyle(
                      color: isSelected ? scheme.primary : colors.foreground,
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 13,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTriggerVisual(
    BuildContext context, {
    required DisplayInfo activeDisplay,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = CommandColors.of(context);

    switch (variant) {
      case DisplaySelectorVariant.circularFullscreen:
        return Container(
          width: kMinInteractiveDimension,
          height: kMinInteractiveDimension,
          decoration: BoxDecoration(
            color: colors.scrim,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            activeDisplay.shortLabel,
            style: TextStyle(
              color: colors.onScrim,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        );

      case DisplaySelectorVariant.compactPill:
        if (useCommandColors) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.monitor, size: 14, color: scheme.primary),
                const SizedBox(width: 3),
                Text(
                  activeDisplay.shortLabel,
                  style: TextStyle(
                    color: colors.foreground,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Icon(Icons.arrow_drop_down, size: 14, color: colors.muted),
              ],
            ),
          );
        }
        return DisplaySelectorChip(label: activeDisplay.shortLabel);

      case DisplaySelectorVariant.labeledPill:
        return DisplaySelectorChip(
          label: activeDisplay.name,
          maxWidth: maxLabelWidth,
        );
    }
  }
}

/// Reusable compact chip trigger for [DisplaySelectorMenu] inside cards.
class DisplaySelectorChip extends StatelessWidget {
  const DisplaySelectorChip({
    super.key,
    required this.label,
    this.maxWidth,
  });

  final String label;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chip = Container(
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
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const Icon(Icons.arrow_drop_down, size: 14),
        ],
      ),
    );

    if (maxWidth != null) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth!),
        child: chip,
      );
    }
    return chip;
  }
}
