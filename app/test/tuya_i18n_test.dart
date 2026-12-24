import 'dart:io';

import 'package:command/core/i18n/en/en.dart';
import 'package:command/core/i18n/i18n.dart';
import 'package:flutter_test/flutter_test.dart';

/// Textos da integração Tuya/Smart Life: nenhum pode aparecer em português com o app em inglês.
void main() {
  tearDown(() => AppLanguage.choice.value = 'pt');

  const keys = [
    'Desvincular conta Tuya',
    'Remove a sessão salva neste PC. Seus aparelhos continuam pareados no Smart Life.',
    'Desvincular',
    'Desvincular conta',
    'Conta desvinculada.',
    'Falha ao desvincular conta',
    'Cômodo',
    'Todos os cômodos',
    'Sem cômodo',
    'Cor (HSV JSON)',
    'Formato Tuya: {"h":0,"s":1000,"v":1000}',
    'Função não permitida para este dispositivo.',
    'Este dispositivo não suporta controle de brilho.',
  ];

  test('textos novos da Tuya têm tradução em inglês', () {
    AppLanguage.choice.value = 'en';
    for (final key in keys) {
      expect(
        enStrings.containsKey(key),
        isTrue,
        reason: 'sem tradução: "$key"',
      );
      expect(tr(key), isNot(key), reason: 'inglês igual ao português: "$key"');
    }
  });

  test('todo tr() literal de uma linha nos arquivos Tuya está traduzido', () {
    const files = [
      'lib/src/config/tuya_settings_page.dart',
      'lib/src/stream_deck/actions/editors/tuya_action_editor.dart',
    ];
    final literal = RegExp(r"tr\('((?:[^'\\]|\\.)*)'[,)]");
    final missing = <String>[];
    for (final path in files) {
      final source = File(path).readAsStringSync();
      for (final m in literal.allMatches(source)) {
        final key = m.group(1)!.replaceAll(r"\'", "'");
        if (!enStrings.containsKey(key)) missing.add('$path: $key');
      }
    }
    expect(missing, isEmpty);
  });
}
