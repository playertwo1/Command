/// Shared variable-name pattern matching `CommandPC/Services/VariableService.cs`
/// (`ValidNamePattern`): starts with ASCII letter or `_`, followed by up to 63
/// letters, digits, `_`, `-`, or `.`.
const String kVariableNamePatternSource = r'[A-Za-z_][A-Za-z0-9_\-\.]{0,63}';

/// Full-string validator regex matching `VariableService.ValidNamePattern`.
final RegExp kVariableNameRegex = RegExp('^$kVariableNamePatternSource\$');

/// Returns true if [name] satisfies the PC variable naming rule and is not the
/// reserved `_receivedAt` metadata key (case-insensitive).
bool isValidVariableName(String name) =>
    kVariableNameRegex.hasMatch(name) && name.toLowerCase() != '_receivedat';

/// Resolves `{{ vars.name }}` and `{{ vars.name | default:value }}` placeholders
/// in Stream Deck button labels against the live variable map broadcasted by
/// `ReceiveVariablesUpdate`.
final RegExp _varTemplateRegex = RegExp(
  r'\{\{\s*vars\.(' +
      kVariableNamePatternSource +
      r')(?:\s*\|\s*default\s*:\s*([^}]*?))?\s*\}\}',
);

/// Returns true if [text] contains at least one `{{ vars.* }}` placeholder.
bool hasVariableTemplate(String? text) =>
    text != null && text.contains('{{') && _varTemplateRegex.hasMatch(text);

/// Alias for [hasVariableTemplate].
bool hasLabelTemplate(String? text) => hasVariableTemplate(text);

/// Substitutes all `{{ vars.name }}` and `{{ vars.name | default:value }}`
/// placeholders in [template] using [vars].
/// Missing variables resolve to the default value (if provided) or an empty
/// string; integer-valued doubles are formatted without a trailing `.0`;
/// malformed templates are left untouched without throwing.
String resolveLabelTemplate(String template, Map<String, dynamic> vars) {
  if (!template.contains('{{')) return template;
  final effectiveVars = vars['vars'] is Map
      ? Map<String, dynamic>.from(vars['vars'] as Map)
      : vars;
  return template.replaceAllMapped(_varTemplateRegex, (match) {
    final key = match.group(1);
    final fallback = match.group(2)?.trim() ?? '';
    if (key == null || key.toLowerCase() == '_receivedat') return fallback;
    Object? value;
    bool found = false;
    if (effectiveVars.containsKey(key)) {
      value = effectiveVars[key];
      found = true;
    } else {
      final lower = key.toLowerCase();
      for (final entry in effectiveVars.entries) {
        if (entry.key.toLowerCase() == lower) {
          value = entry.value;
          found = true;
          break;
        }
      }
    }
    if (!found || value == null) return fallback;
    if (value is double && value == value.truncateToDouble()) {
      return value.toInt().toString();
    }
    final formatted = value.toString();
    if (formatted.isEmpty && fallback.isNotEmpty) return fallback;
    return formatted;
  });
}

/// Alias for [resolveLabelTemplate].
String interpolateLabelTemplate(
  String template,
  Map<String, dynamic> variables,
) => resolveLabelTemplate(template, variables);
