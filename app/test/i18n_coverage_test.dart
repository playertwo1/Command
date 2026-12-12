import 'dart:io';

import 'package:command/core/i18n/en/en.dart';
import 'package:flutter_test/flutter_test.dart';

/// Toda chave literal passada a `tr(...)` em `lib/` precisa de tradução em inglês;
/// sem ela, quem usa o app em inglês vê o texto em português.
void main() {
  const lit = r"'(?:\\.|[^'\\])*'" '|' r'"(?:\\.|[^"\\])*"';
  final call = RegExp(r'\btr\(\s*((?:(?:' + lit + r')\s*)+)[,)]');
  final part = RegExp(lit);

  String unescape(String s) => s.replaceAllMapped(
        RegExp(r'\\(.)'),
        (m) => switch (m[1]) { 'n' => '\n', 't' => '\t', _ => m[1]! },
      );

  test('toda chave de tr() em lib/ tem tradução em inglês', () {
    final missing = <String>{};
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.contains('i18n'));
    for (final file in files) {
      for (final m in call.allMatches(file.readAsStringSync())) {
        final key = part
            .allMatches(m[1]!)
            .map((p) => unescape(p[0]!.substring(1, p[0]!.length - 1)))
            .join();
        if (key.contains(r'$')) {
          missing.add('${file.path}: interpolação dentro da chave: $key');
        } else if (!enStrings.containsKey(key)) {
          missing.add('${file.path}: $key');
        }
      }
    }
    expect(missing, isEmpty, reason: missing.join('\n'));
  });
}
