import 'package:command/core/command_client/models/display_models.dart';
import 'package:command/core/i18n/i18n.dart';
import 'package:command/core/theme/command_colors.dart';
import 'package:material_ui/material_ui.dart';

/// Visual presentation variants supported by [DisplaySelectorMenu].
enum DisplaySelectorVariant {
  /// Compact pill displaying a monitor icon and short numeric index.
  compactPill,

  /// Bounded pill displaying a monitor icon and truncated display name.
  labeledPill,

  /// 48x48dp circular overlay button displaying the short numeric index.
  circularFullscreen,
}

/// Shared accessible multi-monitor selector menu used across mobile surfaces.
///
/// Enforces a minimum 48x48dp touch target on all variants, bounds long display
/// names with single-line ellipsis, builds consistent [PopupMenuItem] rows, and
/// exposes a dynamic screen-reader label announcing the action, active monitor
/// name, and resolution.
class DisplaySelectorMenu extends StatelessWidget {
  final List<DisplayInfo> displays;
  final String? selectedDisplayId;
  final ValueChanged<DisplayInfo> onSelectDisplay;
  final DisplaySelectorVariant variant;
  final bool useCommandColors;
  final double maxLabelWidth;

  const DisplaySelectorMenu({
    super.key,
    required this.displays,
    this.selectedDisplayId,
    required this.onSelectDisplay,
    this.variant = DisplaySelectorVariant.compactPill,
    this.useCommandColors = false,
    this.maxLabelWidth = 132.0,
  });

  /// Resolves the active [DisplayInfo] from [displays], preferring
  /// [selectedDisplayId], then the primary display, and finally the first item.
  static DisplayInfo? resolveActiveDisplay(
    List<DisplayInfo> displays, {
    String? selectedDisplayId,
  }) {
    if (displays.isEmpty) return null;
    if (selectedDisplayId != null && selectedDisplayId.isNotEmpty) {
      for (final display in displays) {
        if (display.id == selectedDisplayId) return display;
      }
    }
    for (final display in displays) {
      if (display.isPrimary) return display;
    }
    return displays.first;
  }

  /// Formats a single display row/announcement label with localized primary
  /// status and resolution.
  static String formatDisplayLabel(DisplayInfo display) {
    if (display.isPrimary) {
      return '${display.name} (${tr("Principal")}) · ${display.resolutionLabel}';
    }
    return '${display.name} · ${display.resolutionLabel}';
  }

  @override
  Widget build(BuildContext context) {
    if (displays.length < 2) {
      return const SizedBox.shrink();
    }
    final activeDisplay = resolveActiveDisplay(
      displays,
      selectedDisplayId: selectedDisplayId,
    );
    if (activeDisplay == null) {
      return const SizedBox.shrink();
    }

    final colors = CommandColors.of(context);
    final semanticLabel =
        '${tr("Selecionar monitor")}: ${formatDisplayLabel(activeDisplay)}';

    return MergeSemantics(
      child: Semantics(
        button: true,
        label: semanticLabel,
        child: PopupMenuButton<DisplayInfo>(
          tooltip: '',
          color: useCommandColors ? colors.surface : null,
          shape: useCommandColors
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colors.border),
                )
              : null,
          onSelected: onSelectDisplay,
          itemBuilder: (context) => [
            for (final display in displays)
              _buildMenuItem(
                context,
                display: display,
                isSelected: display.id == activeDisplay.id,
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
                  child: _buildTriggerVisual(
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

  PopupMenuItem<DisplayInfo> _buildMenuItem(
    BuildContext context, {
    required DisplayInfo display,
    required bool isSelected,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);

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
              formatDisplayLabel(display),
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
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.monitor, size: 14, color: scheme.primary),
              const SizedBox(width: 4),
              Text(
                activeDisplay.shortLabel,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Icon(Icons.arrow_drop_down, size: 14),
            ],
          ),
        );

      case DisplaySelectorVariant.labeledPill:
        return ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxLabelWidth),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.monitor, size: 14, color: scheme.primary),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    activeDisplay.name,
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
          ),
        );
    }
  }
}
