import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// TextField wrapper that requires a non-empty [labelText] or explicit
/// [semanticLabel] in debug mode so assistive technologies always announce
/// an accessible name (WCAG 2.2 SC 1.3.1 / SC 3.3.2 / SC 4.1.2).
class LabeledTextField extends StatelessWidget {
  final Key? fieldKey;
  final TextEditingController? controller;
  final String? labelText;
  final String? hintText;
  final String? semanticLabel;
  final InputDecoration? decoration;
  final bool autofocus;
  final bool obscureText;
  final bool autocorrect;
  final bool enableSuggestions;
  final bool enableIMEPersonalizedLearning;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final int? maxLines;
  final int? minLines;
  final TextAlign textAlign;
  final TextCapitalization textCapitalization;
  final TextStyle? style;
  final bool? enabled;
  final bool readOnly;
  final FocusNode? focusNode;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onEditingComplete;

  const LabeledTextField({
    super.key,
    this.fieldKey,
    this.controller,
    this.labelText,
    this.hintText,
    this.semanticLabel,
    this.decoration,
    this.autofocus = false,
    this.obscureText = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.enableIMEPersonalizedLearning = true,
    this.keyboardType,
    this.inputFormatters,
    this.maxLength,
    this.maxLines = 1,
    this.minLines,
    this.textAlign = TextAlign.start,
    this.textCapitalization = TextCapitalization.none,
    this.style,
    this.enabled,
    this.readOnly = false,
    this.focusNode,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
  }) : assert(
         (labelText != null && labelText != '') ||
             (semanticLabel != null && semanticLabel != ''),
         'LabeledTextField requires a non-empty labelText or semanticLabel.',
       );

  @override
  Widget build(BuildContext context) {
    final effectiveLabel = (labelText ?? decoration?.labelText)?.trim() ?? '';
    final effectiveSemantic = semanticLabel?.trim() ?? '';
    assert(
      effectiveLabel.isNotEmpty || effectiveSemantic.isNotEmpty,
      'LabeledTextField requires a non-empty labelText or semanticLabel.',
    );

    final effectiveDecoration = (decoration ?? const InputDecoration()).copyWith(
      labelText: labelText ?? decoration?.labelText,
      hintText: hintText ?? decoration?.hintText,
    );

    final field = TextField(
      key: fieldKey,
      controller: controller,
      autofocus: autofocus,
      obscureText: obscureText,
      autocorrect: autocorrect,
      enableSuggestions: enableSuggestions,
      enableIMEPersonalizedLearning: enableIMEPersonalizedLearning,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      maxLength: maxLength,
      maxLines: maxLines,
      minLines: minLines,
      textAlign: textAlign,
      textCapitalization: textCapitalization,
      style: style,
      enabled: enabled,
      readOnly: readOnly,
      focusNode: focusNode,
      textInputAction: textInputAction,
      decoration: effectiveDecoration,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      onEditingComplete: onEditingComplete,
    );

    if (effectiveSemantic.isNotEmpty) {
      return Semantics(
        label: effectiveSemantic,
        textField: true,
        child: field,
      );
    }

    return field;
  }
}
