import 'package:material_ui/material_ui.dart';

/// Visual and semantic variants for [AccessibleSectionHeader].
enum AccessibleSectionHeaderVariant {
  /// Section title inside settings pages or grouped lists (default level 2).
  section,

  /// Card title inside dashboard or feature cards (default level 3).
  card,

  /// Modal bottom sheet or dialog header (default level 2).
  sheet,
}

/// Shared semantic heading atom for sections, cards, and modal sheets
/// (WCAG 2.2 SC 1.3.1 Info and Relationships, Level A).
///
/// Wraps only the [title] text in `Semantics(header: true, headingLevel: ...)`
/// so screen readers expose native heading navigation on Android, iOS, and ARIA
/// `role="heading"` / `aria-level` on Flutter Web without merging decorative
/// [leading] icons, [eyebrow]/[subtitle] text, or [trailing] interactive
/// controls into the heading node.
class AccessibleSectionHeader extends StatelessWidget {
  final String title;
  final AccessibleSectionHeaderVariant variant;
  final int? headingLevel;
  final Widget? leading;
  final double leadingSpacing;
  final String? eyebrow;
  final TextStyle? eyebrowStyle;
  final double eyebrowSpacing;
  final String? subtitle;
  final TextStyle? subtitleStyle;
  final double subtitleSpacing;
  final Widget? trailing;
  final double trailingSpacing;
  final TextStyle? titleStyle;
  final EdgeInsetsGeometry? padding;
  final TextOverflow? overflow;
  final int? maxLines;
  final bool uppercase;
  final CrossAxisAlignment crossAxisAlignment;

  const AccessibleSectionHeader({
    super.key,
    required this.title,
    this.variant = AccessibleSectionHeaderVariant.section,
    this.headingLevel = 2,
    this.leading,
    this.leadingSpacing = 8,
    this.eyebrow,
    this.eyebrowStyle,
    this.eyebrowSpacing = 2,
    this.subtitle,
    this.subtitleStyle,
    this.subtitleSpacing = 2,
    this.trailing,
    this.trailingSpacing = 0,
    this.titleStyle,
    this.padding,
    this.overflow,
    this.maxLines,
    this.uppercase = false,
    this.crossAxisAlignment = CrossAxisAlignment.center,
  }) : assert(
         headingLevel == null || (headingLevel >= 1 && headingLevel <= 6),
         'AccessibleSectionHeader headingLevel must be between 1 and 6.',
       );

  /// Section title variant (default [headingLevel] = 2).
  const AccessibleSectionHeader.section({
    Key? key,
    required String title,
    int? headingLevel = 2,
    Widget? leading,
    double leadingSpacing = 8,
    String? eyebrow,
    TextStyle? eyebrowStyle,
    double eyebrowSpacing = 2,
    String? subtitle,
    TextStyle? subtitleStyle,
    double subtitleSpacing = 2,
    Widget? trailing,
    double trailingSpacing = 0,
    TextStyle? titleStyle,
    EdgeInsetsGeometry? padding,
    TextOverflow? overflow,
    int? maxLines,
    bool uppercase = false,
    CrossAxisAlignment crossAxisAlignment = CrossAxisAlignment.center,
  }) : this(
         key: key,
         title: title,
         variant: AccessibleSectionHeaderVariant.section,
         headingLevel: headingLevel,
         leading: leading,
         leadingSpacing: leadingSpacing,
         eyebrow: eyebrow,
         eyebrowStyle: eyebrowStyle,
         eyebrowSpacing: eyebrowSpacing,
         subtitle: subtitle,
         subtitleStyle: subtitleStyle,
         subtitleSpacing: subtitleSpacing,
         trailing: trailing,
         trailingSpacing: trailingSpacing,
         titleStyle: titleStyle,
         padding: padding,
         overflow: overflow,
         maxLines: maxLines,
         uppercase: uppercase,
         crossAxisAlignment: crossAxisAlignment,
       );

  /// Card title variant (default [headingLevel] = 3).
  const AccessibleSectionHeader.card({
    Key? key,
    required String title,
    int? headingLevel = 3,
    Widget? leading,
    double leadingSpacing = 8,
    String? eyebrow,
    TextStyle? eyebrowStyle,
    double eyebrowSpacing = 2,
    String? subtitle,
    TextStyle? subtitleStyle,
    double subtitleSpacing = 2,
    Widget? trailing,
    double trailingSpacing = 0,
    TextStyle? titleStyle,
    EdgeInsetsGeometry? padding,
    TextOverflow? overflow,
    int? maxLines,
    bool uppercase = false,
    CrossAxisAlignment crossAxisAlignment = CrossAxisAlignment.center,
  }) : this(
         key: key,
         title: title,
         variant: AccessibleSectionHeaderVariant.card,
         headingLevel: headingLevel,
         leading: leading,
         leadingSpacing: leadingSpacing,
         eyebrow: eyebrow,
         eyebrowStyle: eyebrowStyle,
         eyebrowSpacing: eyebrowSpacing,
         subtitle: subtitle,
         subtitleStyle: subtitleStyle,
         subtitleSpacing: subtitleSpacing,
         trailing: trailing,
         trailingSpacing: trailingSpacing,
         titleStyle: titleStyle,
         padding: padding,
         overflow: overflow,
         maxLines: maxLines,
         uppercase: uppercase,
         crossAxisAlignment: crossAxisAlignment,
       );

  /// Modal bottom sheet title variant (default [headingLevel] = 2).
  const AccessibleSectionHeader.sheet({
    Key? key,
    required String title,
    int? headingLevel = 2,
    Widget? leading,
    double leadingSpacing = 8,
    String? eyebrow,
    TextStyle? eyebrowStyle,
    double eyebrowSpacing = 2,
    String? subtitle,
    TextStyle? subtitleStyle,
    double subtitleSpacing = 2,
    Widget? trailing,
    double trailingSpacing = 0,
    TextStyle? titleStyle,
    EdgeInsetsGeometry? padding,
    TextOverflow? overflow,
    int? maxLines,
    bool uppercase = false,
    CrossAxisAlignment crossAxisAlignment = CrossAxisAlignment.center,
  }) : this(
         key: key,
         title: title,
         variant: AccessibleSectionHeaderVariant.sheet,
         headingLevel: headingLevel,
         leading: leading,
         leadingSpacing: leadingSpacing,
         eyebrow: eyebrow,
         eyebrowStyle: eyebrowStyle,
         eyebrowSpacing: eyebrowSpacing,
         subtitle: subtitle,
         subtitleStyle: subtitleStyle,
         subtitleSpacing: subtitleSpacing,
         trailing: trailing,
         trailingSpacing: trailingSpacing,
         titleStyle: titleStyle,
         padding: padding,
         overflow: overflow,
         maxLines: maxLines,
         uppercase: uppercase,
         crossAxisAlignment: crossAxisAlignment,
       );

  TextStyle? _defaultTitleStyle(ThemeData theme) {
    switch (variant) {
      case AccessibleSectionHeaderVariant.section:
        return theme.textTheme.titleSmall;
      case AccessibleSectionHeaderVariant.card:
        return theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.bold,
        );
      case AccessibleSectionHeaderVariant.sheet:
        return theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.bold,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final resolvedTitleStyle = titleStyle ?? _defaultTitleStyle(theme);
    final displayTitle = uppercase ? title.toUpperCase() : title;

    final Widget headingNode = Semantics(
      container: true,
      header: true,
      headingLevel: headingLevel,
      child: Text(
        displayTitle,
        style: resolvedTitleStyle,
        overflow: overflow,
        maxLines: maxLines,
      ),
    );

    final Widget textBlock;
    if (eyebrow != null || subtitle != null) {
      final resolvedEyebrowStyle =
          eyebrowStyle ??
          theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          );
      final resolvedSubtitleStyle =
          subtitleStyle ??
          theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          );
      textBlock = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (eyebrow != null) ...[
            Text(eyebrow!, style: resolvedEyebrowStyle),
            SizedBox(height: eyebrowSpacing),
          ],
          headingNode,
          if (subtitle != null) ...[
            SizedBox(height: subtitleSpacing),
            Text(subtitle!, style: resolvedSubtitleStyle),
          ],
        ],
      );
    } else {
      textBlock = headingNode;
    }

    Widget content = textBlock;
    if (leading != null || trailing != null) {
      content = Row(
        crossAxisAlignment: crossAxisAlignment,
        children: [
          if (leading != null) ...[
            ExcludeSemantics(child: leading!),
            SizedBox(width: leadingSpacing),
          ],
          Expanded(child: textBlock),
          if (trailing != null) ...[
            if (trailingSpacing > 0) SizedBox(width: trailingSpacing),
            trailing!,
          ],
        ],
      );
    }

    if (padding != null) {
      return Padding(padding: padding!, child: content);
    }
    return content;
  }
}
