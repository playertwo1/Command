import 'package:command/core/theme/command_colors.dart';
import 'package:material_ui/material_ui.dart';

import '../atoms/accessible_progress_indicator.dart';
import '../atoms/accessible_status_region.dart';

/// Semantic state categories rendered by [SectionStateView].
///
/// Each kind maps to a distinct icon, accent color, and visual treatment so
/// loading, offline, empty, and error states are never ambiguous.
enum SectionStateKind { loading, offline, empty, error }

/// Shared state-feedback widget for cards, dialogs, and page sections.
///
/// Always communicates state with both an icon and text in addition to color
/// (matching `DESIGN.md` state and accessibility rules), and exposes an
/// [AccessibleStatusRegion] so screen readers announce dynamic state changes
/// without moving focus (WCAG 2.2 SC 4.1.3).
class SectionStateView extends StatelessWidget {
  const SectionStateView({
    super.key,
    required this.kind,
    required this.title,
    this.message,
    this.icon,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.showSpinner,
    this.padding = const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
    this.announce = true,
    this.assertiveness,
  });

  final SectionStateKind kind;
  final String title;
  final String? message;
  final IconData? icon;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  /// Controls whether a [CircularProgressIndicator] is shown alongside the
  /// loading state icon. Defaults to `true` when [kind] is
  /// [SectionStateKind.loading] and `false` otherwise.
  final bool? showSpinner;
  final EdgeInsetsGeometry padding;

  /// Whether to send programmatic screen-reader announcements via
  /// [AccessibleStatusRegion]. Set to `false` on secondary cards in multi-card
  /// screens to avoid redundant simultaneous announcements.
  final bool announce;

  /// Optional override for the live-region politeness level. When `null`,
  /// [SectionStateKind.error] and [SectionStateKind.offline] use
  /// [Assertiveness.assertive], while [SectionStateKind.loading] and
  /// [SectionStateKind.empty] use [Assertiveness.polite].
  final Assertiveness? assertiveness;

  Assertiveness get _resolvedAssertiveness {
    if (assertiveness != null) return assertiveness!;
    return switch (kind) {
      SectionStateKind.error ||
      SectionStateKind.offline => Assertiveness.assertive,
      SectionStateKind.loading ||
      SectionStateKind.empty => Assertiveness.polite,
    };
  }

  String get _resolvedAnnouncement {
    final trimmedTitle = title.trim();
    final trimmedMessage = message?.trim();
    if (trimmedMessage == null || trimmedMessage.isEmpty) {
      return trimmedTitle;
    }
    if (trimmedTitle.isEmpty) {
      return trimmedMessage;
    }
    return '$trimmedTitle. $trimmedMessage';
  }

  IconData get _resolvedIcon {
    if (icon != null) return icon!;
    return switch (kind) {
      SectionStateKind.loading => Icons.hourglass_top_rounded,
      SectionStateKind.offline => Icons.cloud_off_rounded,
      SectionStateKind.empty => Icons.inbox_outlined,
      SectionStateKind.error => Icons.error_outline_rounded,
    };
  }

  Color _resolvedAccent(ColorScheme scheme, CommandColors commandColors) =>
      switch (kind) {
        SectionStateKind.loading => scheme.primary,
        SectionStateKind.offline => commandColors.danger,
        SectionStateKind.empty => scheme.onSurfaceVariant,
        SectionStateKind.error => commandColors.danger,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final commandColors = CommandColors.of(context);
    final accent = _resolvedAccent(colors, commandColors);
    final shouldShowSpinner = showSpinner ?? (kind == SectionStateKind.loading);

    return AccessibleStatusRegion(
      announcement: _resolvedAnnouncement,
      assertiveness: _resolvedAssertiveness,
      announce: announce,
      child: Padding(
        padding: padding,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: accent.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_resolvedIcon, size: 22, color: accent),
                    if (shouldShowSpinner) ...[
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: AccessibleProgressIndicator.decorative(
                          strokeWidth: 2,
                          color: accent,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: kind == SectionStateKind.empty
                      ? colors.onSurface
                      : accent,
                ),
              ),
              if (message != null && message!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (onAction != null &&
                  actionLabel != null &&
                  actionLabel!.isNotEmpty) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: onAction,
                  icon: Icon(actionIcon ?? Icons.refresh, size: 18),
                  label: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
