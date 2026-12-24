import 'dart:io';

import 'package:command/core/i18n/en/en.dart';
import 'package:command/src/stream_deck/actions/editors/hotkey_action_editor.dart';
import 'package:flutter_test/flutter_test.dart';

/// Toda chave literal passada a `tr(...)` em `lib/` precisa de tradução em inglês;
/// sem ela, quem usa o app em inglês vê o texto em português.
void main() {
  const lit =
      r"'(?:\\.|[^'\\])*'"
      '|'
      r'"(?:\\.|[^"\\])*"';
  final call = RegExp(r'\btr\(\s*((?:(?:' + lit + r')\s*)+)[,)]');
  final part = RegExp(lit);

  String unescape(String s) => s.replaceAllMapped(
    RegExp(r'\\(.)'),
    (m) => switch (m[1]) {
      'n' => '\n',
      't' => '\t',
      _ => m[1]!,
    },
  );

  Map<String, String> parseAndroidStringsXml(File file) {
    final content = file.readAsStringSync();
    final tagPattern = RegExp(r'<string\s+name="([^"]+)">([\s\S]*?)</string>');
    final result = <String, String>{};
    for (final match in tagPattern.allMatches(content)) {
      final key = match.group(1)!;
      final value = match.group(2)!.trim();
      expect(
        result.containsKey(key),
        isFalse,
        reason: 'Duplicate Android string key "$key" in ${file.path}',
      );
      expect(
        value,
        isNotEmpty,
        reason: 'Empty Android string value for "$key" in ${file.path}',
      );
      result[key] = value;
    }
    return result;
  }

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

  test('todos os presets de atalhos permitidos têm tradução em inglês', () {
    final missing = <String>[
      for (final preset in hotkeyPresets)
        if (!enStrings.containsKey(preset.label)) preset.label,
    ];
    expect(
      missing,
      isEmpty,
      reason: 'Presets sem tradução: ${missing.join(', ')}',
    );
  });

  test(
    'Android values/strings.xml e values-pt/strings.xml têm paridade de chaves',
    () {
      final defaultFile = File('android/app/src/main/res/values/strings.xml');
      final ptFile = File('android/app/src/main/res/values-pt/strings.xml');

      expect(
        defaultFile.existsSync(),
        isTrue,
        reason: 'values/strings.xml ausente',
      );
      expect(
        ptFile.existsSync(),
        isTrue,
        reason: 'values-pt/strings.xml ausente',
      );

      final enMap = parseAndroidStringsXml(defaultFile);
      final ptMap = parseAndroidStringsXml(ptFile);

      expect(enMap.keys.toSet(), equals(ptMap.keys.toSet()));

      final formatSpec = RegExp(r'%\d+\$[sd]');
      for (final key in enMap.keys) {
        final enSpecs = formatSpec
            .allMatches(enMap[key]!)
            .map((m) => m[0])
            .toList();
        final ptSpecs = formatSpec
            .allMatches(ptMap[key]!)
            .map((m) => m[0])
            .toList();
        expect(
          enSpecs,
          equals(ptSpecs),
          reason: 'Format specifiers differ for Android string key "$key"',
        );
      }

      // Default locale strings must be English, Portuguese must stay in values-pt.
      expect(enMap['widget_btn_wol'], 'Wake PC');
      expect(ptMap['widget_btn_wol'], 'Ligar PC');
    },
  );

  test(
    'BackgroundFlutterBridge.kt usa R.string em vez de literais em português',
    () {
      final bridgeFile = File(
        'android/app/src/main/kotlin/br/com/guimaraesdona/companion/BackgroundFlutterBridge.kt',
      );
      expect(bridgeFile.existsSync(), isTrue);
      final source = bridgeFile.readAsStringSync();
      expect(source, contains('R.string.bg_engine_unavailable'));
      expect(source, contains('R.string.bg_action_timeout'));
      expect(source, contains('R.string.bg_action_completed'));
      expect(source, contains('R.string.bg_action_failed'));
      expect(source, contains('R.string.bg_action_error'));
      expect(source, contains('R.string.bg_action_unsupported'));
      expect(source, isNot(contains('Motor em segundo plano indisponível.')));
      expect(
        source,
        isNot(contains('Tempo limite excedido ao executar ação.')),
      );
      expect(source, isNot(contains('Ação não suportada.')));
    },
  );
}
