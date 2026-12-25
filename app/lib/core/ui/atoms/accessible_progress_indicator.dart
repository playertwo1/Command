import 'package:material_ui/material_ui.dart';

/// Shared circular progress indicator atom enforcing WCAG 2.2 SC 4.1.2 (Name,
/// Role, Value) and SC 1.1.1 (Non-text Content).
///
/// Use the default constructor when the spinner communicates loading state on
/// its own (requiring a non-empty localized [semanticsLabel]).
///
/// Use [AccessibleProgressIndicator.decorative] when adjacent visible text, an
/// [AccessibleStatusRegion], or a labeled parent button/tooltip already names
/// the loading state so assistive technologies skip the redundant progress
/// node.
class AccessibleProgressIndicator extends StatelessWidget {
  const AccessibleProgressIndicator({
    super.key,
    required String this.semanticsLabel,
    this.semanticsValue,
    this.value,
    this.strokeWidth = 4.0,
    this.color,
    this.backgroundColor,
    this.valueColor,
    this.strokeAlign = CircularProgressIndicator.strokeAlignCenter,
    this.strokeCap,
    this.size,
  }) : decorative = false,
       assert(
         semanticsLabel != '',
         'AccessibleProgressIndicator requires a non-empty semanticsLabel.',
       );

  const AccessibleProgressIndicator.decorative({
    super.key,
    this.value,
    this.strokeWidth = 4.0,
    this.color,
    this.backgroundColor,
    this.valueColor,
    this.strokeAlign = CircularProgressIndicator.strokeAlignCenter,
    this.strokeCap,
    this.size,
  }) : decorative = true,
       semanticsLabel = null,
       semanticsValue = null;

  final String? semanticsLabel;
  final String? semanticsValue;
  final bool decorative;
  final double? value;
  final double strokeWidth;
  final Color? color;
  final Color? backgroundColor;
  final Animation<Color?>? valueColor;
  final double strokeAlign;
  final StrokeCap? strokeCap;
  final double? size;

  @override
  Widget build(BuildContext context) {
    assert(
      decorative ||
          (semanticsLabel != null && semanticsLabel!.trim().isNotEmpty),
      'AccessibleProgressIndicator requires a non-empty semanticsLabel when decorative is false.',
    );

    Widget indicator = CircularProgressIndicator(
      value: value,
      strokeWidth: strokeWidth,
      color: color,
      backgroundColor: backgroundColor,
      valueColor: valueColor,
      strokeAlign: strokeAlign,
      strokeCap: strokeCap,
      semanticsLabel: decorative ? null : semanticsLabel,
      semanticsValue: decorative ? null : semanticsValue,
    );

    if (size != null) {
      indicator = SizedBox.square(dimension: size, child: indicator);
    }

    if (decorative) {
      return ExcludeSemantics(child: indicator);
    }

    return indicator;
  }
}
