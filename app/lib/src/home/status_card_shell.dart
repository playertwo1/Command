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
            AccessibleSectionHeader.card(
              title: title,
              headingLevel: 3,
              leading: Icon(icon, size: 20, color: theme.colorScheme.primary),
              titleStyle: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              trailing: actions.isEmpty
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (headerTrailingSpacing > 0)
                          SizedBox(width: headerTrailingSpacing),
                        ...actions,
                      ],
                    ),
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
    return StatusBanner(
      tone: StatusBannerTone.error,
      icon: icon,
      iconSize: iconSize,
      padding: padding,
      liveRegion: true,
      announcement: message,
      child: Text(
        message,
        style: TextStyle(fontSize: 12, fontWeight: fontWeight),
      ),
    );
  }
}
