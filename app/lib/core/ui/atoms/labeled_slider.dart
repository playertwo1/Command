import 'package:material_ui/material_ui.dart';

/// Slider wrapper that requires a non-empty semantic [label] and a
/// [semanticFormatterCallback] so assistive technologies announce both the
/// control name and formatted values.
class LabeledSlider extends StatelessWidget {
  final Key? sliderKey;
  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String? valueLabel;
  final Color? activeColor;
  final Color? inactiveColor;
  final SemanticFormatterCallback semanticFormatterCallback;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  const LabeledSlider({
    super.key,
    this.sliderKey,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.semanticFormatterCallback,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.valueLabel,
    this.activeColor,
    this.inactiveColor,
    this.onChangeStart,
    this.onChangeEnd,
  }) : assert(label != '', 'LabeledSlider requires a non-empty label.');

  @override
  Widget build(BuildContext context) {
    assert(
      label.trim().isNotEmpty,
      'LabeledSlider requires a non-empty label.',
    );

    return MergeSemantics(
      child: Semantics(
        label: label,
        child: Slider(
          key: sliderKey,
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          label: valueLabel,
          activeColor: activeColor,
          inactiveColor: inactiveColor,
          semanticFormatterCallback: semanticFormatterCallback,
          onChanged: onChanged,
          onChangeStart: onChangeStart,
          onChangeEnd: onChangeEnd,
        ),
      ),
    );
  }
}
