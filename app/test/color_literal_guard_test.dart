import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guard rail preventing hardcoded `Color(0x...)` or `Colors.*` literals
/// outside `lib/core/theme/` and explicitly allowlisted swatch/color-picker files.
void main() {
  const allowlistedFiles = <String>{
    'lib/src/config/appearance_settings_page.dart',
    'lib/src/stream_deck/widgets/editor/look_pickers.dart',
  };

  final hexColorPattern = RegExp(r'\bColor\s*\(\s*0x[0-9a-fA-F]+');
  final materialColorPattern = RegExp(
    r'\bColors\.(?!transparent\b)[a-zA-Z0-9_]+',
  );

  test('no hardcoded UI color literals outside theme layer and color pickers', () {
    final libDir = Directory('lib');
    expect(
      libDir.existsSync(),
      isTrue,
      reason: 'Expected test to run from app/',
    );

    final violations = <String>[];
    final files =
        libDir
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    for (final file in files) {
      final normalized = file.path.replaceAll('\\', '/');
      if (normalized.startsWith('lib/core/theme/')) continue;
      if (allowlistedFiles.contains(normalized)) continue;

      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final rawLine = lines[i];
        // Strip single-line comments so doc comments can reference hex tokens.
        final codeOnly = rawLine.split('//').first;
        if (hexColorPattern.hasMatch(codeOnly) ||
            materialColorPattern.hasMatch(codeOnly)) {
          violations.add('$normalized:${i + 1}: ${rawLine.trim()}');
        }
      }
    }

    expect(
      violations,
      isEmpty,
      reason:
          'Found hardcoded color literals outside lib/core/theme/.\n'
          'Use CommandColors.of(context) or Theme.of(context).colorScheme instead:\n'
          '${violations.join('\n')}',
    );
  });
}
