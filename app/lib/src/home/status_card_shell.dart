import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Feature-local card shell shared by Home status cards (screenshot, transfer,
/// top processes).
class StatusCardShell extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<Widget> actions;
  final double headerTrailingSpacing;
  final List<Widget> children;

  const StatusCardShell({
    super.key,
    required this.icon,
    required this.title,
    this.actions = const [],
    this.headerTrailingSpacing = 0,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(icon, size: 20, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          title,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (headerTrailingSpacing > 0)
                  SizedBox(width: headerTrailingSpacing),
                ...actions,
              ],
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// Feature-local danger notice banner shared by Home status cards.
class StatusCardErrorNotice extends StatelessWidget {
  final String message;
  final IconData icon;
  final double iconSize;
  final EdgeInsetsGeometry padding;
  final double spacing;
  final FontWeight? fontWeight;

  const StatusCardErrorNotice({
    super.key,
    required this.message,
    this.icon = Icons.error_outline,
    this.iconSize = 18,
    this.padding = const EdgeInsets.all(10),
    this.spacing = 8,
    this.fontWeight,
  });

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.danger.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, color: colors.danger, size: iconSize),
          SizedBox(width: spacing),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: colors.danger,
                fontSize: 12,
                fontWeight: fontWeight,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
