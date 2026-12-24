/// Resolves `{{ vars.name }}` placeholders in Stream Deck button labels
/// against the live variable map broadcasted by `ReceiveVariablesUpdate`.
final RegExp _varTemplateRegex = RegExp(
  r'\{\{\s*vars\.([A-Za-z_][A-Za-z0-9_\-\.]*)\s*\}\}',
);

/// Returns true if [text] contains at least one `{{ vars.* }}` placeholder.
bool hasVariableTemplate(String? text) =>
    text != null && _varTemplateRegex.hasMatch(text);

/// Substitutes all `{{ vars.name }}` placeholders in [template] using [vars].
/// Missing variables resolve to an empty string; integer-valued doubles are
/// formatted without a trailing `.0`.
String resolveLabelTemplate(String template, Map<String, dynamic> vars) {
  if (!template.contains('{{')) return template;
  final effectiveVars = vars['vars'] is Map
      ? Map<String, dynamic>.from(vars['vars'] as Map)
      : vars;
  return template.replaceAllMapped(_varTemplateRegex, (match) {
    final key = match.group(1);
    if (key == null) return '';
    Object? value;
    if (effectiveVars.containsKey(key)) {
      value = effectiveVars[key];
    } else {
      final lower = key.toLowerCase();
      for (final entry in effectiveVars.entries) {
        if (entry.key.toLowerCase() == lower) {
          value = entry.value;
          break;
        }
      }
    }
    if (value == null) return '';
    if (value is double && value == value.truncateToDouble()) {
      return value.toInt().toString();
    }
    return value.toString();
  });
}
