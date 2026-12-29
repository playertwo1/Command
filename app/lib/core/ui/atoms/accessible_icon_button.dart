import 'package:material_ui/material_ui.dart';

/// IconButton wrapper that requires a non-empty [tooltip] for screen readers
/// and voice control, with optional [filled] styling and [toggled] semantics.
class AccessibleIconButton extends StatelessWidget {
  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool filled;
  final bool? toggled;
  final double? iconSize;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final double? splashRadius;
  final Color? color;
  final ButtonStyle? style;
  final VisualDensity? visualDensity;
  final AlignmentGeometry? alignment;
  final FocusNode? focusNode;
  final bool autofocus;

  const AccessibleIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.filled = false,
    this.toggled,
    this.iconSize,
    this.padding,
    this.constraints,
    this.splashRadius,
    this.color,
    this.style,
    this.visualDensity,
    this.alignment,
    this.focusNode,
    this.autofocus = false,
  }) : assert(
         tooltip != '',
         'AccessibleIconButton requires a non-empty tooltip.',
       );

  const AccessibleIconButton.filled({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.toggled,
    this.iconSize,
    this.padding,
    this.constraints,
    this.splashRadius,
    this.color,
    this.style,
    this.visualDensity,
    this.alignment,
    this.focusNode,
    this.autofocus = false,
  }) : filled = true,
       assert(
         tooltip != '',
         'AccessibleIconButton requires a non-empty tooltip.',
       );

  static const double minTargetSize = kMinInteractiveDimension;

  static BoxConstraints? _normalizeConstraints(BoxConstraints? raw) {
    if (raw == null) return null;
    final minWidth = raw.minWidth < minTargetSize
        ? minTargetSize
        : raw.minWidth;
    final minHeight = raw.minHeight < minTargetSize
        ? minTargetSize
        : raw.minHeight;
    final maxWidth = raw.maxWidth < minWidth ? minWidth : raw.maxWidth;
    final maxHeight = raw.maxHeight < minHeight ? minHeight : raw.maxHeight;
    return BoxConstraints(
      minWidth: minWidth,
      maxWidth: maxWidth,
      minHeight: minHeight,
      maxHeight: maxHeight,
    );
  }

  @override
  Widget build(BuildContext context) {
    assert(
      tooltip.trim().isNotEmpty,
      'AccessibleIconButton requires a non-empty tooltip.',
    );

    final effectiveConstraints = _normalizeConstraints(constraints);

    final Widget button = filled
        ? IconButton.filled(
            icon: icon,
            tooltip: tooltip,
            onPressed: onPressed,
            iconSize: iconSize,
            padding: padding,
            constraints: effectiveConstraints,
            color: color,
            style: style,
            visualDensity: visualDensity,
            alignment: alignment,
            focusNode: focusNode,
            autofocus: autofocus,
          )
        : IconButton(
            icon: icon,
            tooltip: tooltip,
            onPressed: onPressed,
            iconSize: iconSize,
            padding: padding,
            constraints: effectiveConstraints,
            splashRadius: splashRadius,
            color: color,
            style: style,
            visualDensity: visualDensity,
            alignment: alignment,
            focusNode: focusNode,
            autofocus: autofocus,
          );

    return MergeSemantics(
      child: Semantics(label: tooltip, toggled: toggled, child: button),
    );
  }
}
