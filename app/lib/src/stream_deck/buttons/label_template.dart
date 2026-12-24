/// Interpolação client-side de templates de rótulo no formato
/// `{{ vars.name }}` e `{{ vars.name | default:valor }}`.
///
/// Sintaxes malformadas ou filtros desconhecidos são mantidos como texto literal
/// sem lançar exceções.
final RegExp _templateTokenPattern = RegExp(r'\{\{([^{}]*)\}\}');
final RegExp _validExpressionPattern = RegExp(
  r'^\s*vars\.([A-Za-z0-9_.]{1,64})(?:\s*\|\s*default\s*:(.*))?\s*$',
);

/// Retorna verdadeiro quando [template] contém um marcador de abertura `{{`.
bool hasLabelTemplate(String? template) =>
    template != null && template.contains('{{');

/// Resolve tokens `{{ vars.name }}` e `{{ vars.name | default:value }}` em [template]
/// usando o mapa [variables] vindo de `ReceiveVariables`.
String interpolateLabelTemplate(
  String template,
  Map<String, dynamic> variables,
) {
  if (!template.contains('{{')) return template;

  return template.replaceAllMapped(_templateTokenPattern, (match) {
    final fullToken = match.group(0)!;
    final inner = match.group(1) ?? '';
    final parsed = _validExpressionPattern.firstMatch(inner);
    if (parsed == null) {
      // Sintaxe desconhecida ou malformada: mantém como texto literal.
      return fullToken;
    }

    final varName = parsed.group(1)!;
    final defaultRaw = parsed.group(2);
    if (varName == '_receivedAt') {
      return defaultRaw != null ? defaultRaw.trim() : '';
    }

    if (variables.containsKey(varName)) {
      final raw = variables[varName];
      if (raw != null) {
        final str = raw.toString();
        if (str.isNotEmpty || defaultRaw == null) {
          return str;
        }
      }
    }

    return defaultRaw != null ? defaultRaw.trim() : '';
  });
}
