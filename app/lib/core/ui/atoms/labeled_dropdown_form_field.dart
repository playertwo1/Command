import 'package:material_ui/material_ui.dart';

/// DropdownButtonFormField wrapper that requires a non-empty [labelText] or
/// explicit [semanticLabel] in debug mode so assistive technologies always
/// announce an accessible name (WCAG 2.2 SC 1.3.1 / SC 3.3.2 / SC 4.1.2).
class LabeledDropdownFormField<T> extends StatelessWidget {
  final Key? fieldKey;
  final T? initialValue;
  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final String? labelText;
  final String? hintText;
  final String? semanticLabel;
  final InputDecoration? decoration;
  final Widget? hint;
  final Widget? disabledHint;
  final VoidCallback? onTap;
  final TextStyle? style;
  final Color? dropdownColor;
  final bool isDense;
  final bool isExpanded;
  final FocusNode? focusNode;
  final bool autofocus;
  final FormFieldValidator<T>? validator;
  final FormFieldSetter<T>? onSaved;
  final AutovalidateMode? autovalidateMode;

  const LabeledDropdownFormField({
    super.key,
    this.fieldKey,
    this.initialValue,
    required this.items,
    required this.onChanged,
    this.labelText,
    this.hintText,
    this.semanticLabel,
    this.decoration,
    this.hint,
    this.disabledHint,
    this.onTap,
    this.style,
    this.dropdownColor,
    this.isDense = true,
    this.isExpanded = false,
    this.focusNode,
    this.autofocus = false,
    this.validator,
    this.onSaved,
    this.autovalidateMode,
  }) : assert(
         (labelText != null && labelText != '') ||
             (semanticLabel != null && semanticLabel != ''),
         'LabeledDropdownFormField requires a non-empty labelText or semanticLabel.',
       );

  @override
  Widget build(BuildContext context) {
    final effectiveLabel = (labelText ?? decoration?.labelText)?.trim() ?? '';
    final effectiveSemantic = semanticLabel?.trim() ?? '';
    assert(
      effectiveLabel.isNotEmpty || effectiveSemantic.isNotEmpty,
      'LabeledDropdownFormField requires a non-empty labelText or semanticLabel.',
    );

    final effectiveDecoration = (decoration ?? const InputDecoration()).copyWith(
      labelText: labelText ?? decoration?.labelText,
      hintText: hintText ?? decoration?.hintText,
    );

    final field = DropdownButtonFormField<T>(
      key: fieldKey,
      initialValue: initialValue,
      items: items,
      onChanged: onChanged,
      decoration: effectiveDecoration,
      hint: hint,
      disabledHint: disabledHint,
      onTap: onTap,
      style: style,
      dropdownColor: dropdownColor,
      isDense: isDense,
      isExpanded: isExpanded,
      focusNode: focusNode,
      autofocus: autofocus,
      validator: validator,
      onSaved: onSaved,
      autovalidateMode: autovalidateMode,
    );

    if (effectiveSemantic.isNotEmpty) {
      return Semantics(
        label: effectiveSemantic,
        container: true,
        child: field,
      );
    }

    return field;
  }
}
