import 'dart:io';

import 'package:command/core/i18n/en/en.dart';
import 'package:command/core/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';

/// Static accessibility guardrails modeled on `i18n_coverage_test.dart`.
/// Fast, deterministic, and independent of network or device state.
void main() {
  List<File> libDartFiles() => Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  /// Extracts every constructor invocation of [widgetName] (optionally with a
  /// named constructor) from [source], skipping static helpers like `styleFrom`.
  Iterable<({int line, String snippet})> findWidgetCalls(
    String source,
    String widgetName, {
    Set<String> ignoredConstructors = const {},
  }) sync* {
    final pattern = RegExp('\\b$widgetName(?:\\.(\\w+))?\\s*\\(');
    for (final match in pattern.allMatches(source)) {
      final ctor = match.group(1);
      if (ctor != null && ignoredConstructors.contains(ctor)) continue;

      final start = match.start;
      var i = match.end - 1;
      var depth = 0;
      String? inString;
      while (i < source.length) {
        final ch = source[i];
        if (inString != null) {
          if (ch == r'\') {
            i += 2;
            continue;
          }
          if (ch == inString) inString = null;
        } else {
          if (ch == "'" || ch == '"') {
            inString = ch;
          } else if (ch == '(') {
            depth++;
          } else if (ch == ')') {
            depth--;
            if (depth == 0) break;
          }
        }
        i++;
      }

      final line = '\n'.allMatches(source.substring(0, start)).length + 1;
      final end = (i + 1).clamp(start, source.length);
      yield (line: line, snippet: source.substring(start, end));
    }
  }

  final hasNonEmptyTooltip = RegExp(r'\btooltip\s*:\s*(?!null\b|""|\x27\x27)');

  test('every IconButton in lib/ specifies a non-empty tooltip', () {
    final violations = <String>[];
    for (final file in libDartFiles()) {
      final source = file.readAsStringSync();
      for (final call in findWidgetCalls(
        source,
        'IconButton',
        ignoredConstructors: const {'styleFrom'},
      )) {
        if (!hasNonEmptyTooltip.hasMatch(call.snippet)) {
          violations.add('${file.path}:${call.line} missing tooltip');
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('every FloatingActionButton in lib/ specifies a non-empty tooltip', () {
    final violations = <String>[];
    for (final file in libDartFiles()) {
      final source = file.readAsStringSync();
      for (final call in findWidgetCalls(source, 'FloatingActionButton')) {
        if (!hasNonEmptyTooltip.hasMatch(call.snippet)) {
          violations.add('${file.path}:${call.line} missing tooltip');
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('no fontSize literal in lib/ drops below the 12px operational floor', () {
    final fontSizePattern = RegExp(r'\bfontSize\s*:\s*([0-9]+(?:\.[0-9]+)?)');
    final violations = <String>[];
    for (final file in libDartFiles()) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final match in fontSizePattern.allMatches(lines[i])) {
          final value = double.tryParse(match.group(1)!);
          if (value != null && value < 12) {
            violations.add(
              '${file.path}:${i + 1}: fontSize ${match.group(1)} < 12',
            );
          }
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('every AccentChoice in kAccentChoices has an English translation', () {
    final missing = <String>[];
    for (final choice in kAccentChoices) {
      final translated = enStrings[choice.ptName];
      if (translated == null || translated.trim().isEmpty) {
        missing.add(choice.ptName);
      }
    }
    expect(missing, isEmpty, reason: 'Missing translations: ${missing.join(', ')}');
  });

  /// Returns only the characters at parenthesis depth 1 of a constructor
  /// invocation snippet (e.g. `Semantics(...)`), excluding nested call
  /// arguments so inner `InkWell(onTap: ...)` does not match an outer
  /// `Semantics` check.
  String topLevelArgs(String snippet) {
    final openParen = snippet.indexOf('(');
    if (openParen == -1) return '';
    final buffer = StringBuffer();
    var depth = 0;
    String? inString;
    var i = openParen;
    while (i < snippet.length) {
      final ch = snippet[i];
      if (inString != null) {
        if (ch == r'\') {
          i += 2;
          continue;
        }
        if (ch == inString) inString = null;
      } else {
        if (ch == "'" || ch == '"') {
          inString = ch;
        } else if (ch == '(') {
          depth++;
          if (depth == 2) buffer.write('(');
        } else if (ch == ')') {
          if (depth == 2) buffer.write(')');
          depth--;
          if (depth == 0) break;
        } else if (depth == 1) {
          buffer.write(ch);
        }
      }
      i++;
    }
    return buffer.toString();
  }

  final hasExcludeSemanticsTrue = RegExp(r'\bexcludeSemantics\s*:\s*true\b');
  final hasExcludingFalse = RegExp(r'\bexcluding\s*:\s*false\b');
  final hasNonNullOnTap = RegExp(r'\bonTap\s*:\s*(?!null\b)');

  List<String> findExcludedInteractiveViolations(
    String source,
    String fileLabel,
  ) {
    final violations = <String>[];

    bool wrapsInteractiveControl(String snippet) =>
        findWidgetCalls(snippet, 'InkWell').isNotEmpty ||
        findWidgetCalls(snippet, 'GestureDetector').isNotEmpty;

    for (final call in findWidgetCalls(source, 'ExcludeSemantics')) {
      final args = topLevelArgs(call.snippet);
      if (hasExcludingFalse.hasMatch(args)) continue;
      if (wrapsInteractiveControl(call.snippet)) {
        violations.add(
          '$fileLabel:${call.line} ExcludeSemantics wraps InkWell/GestureDetector (use AccessibleSurface)',
        );
      }
    }

    for (final call in findWidgetCalls(source, 'Semantics')) {
      final args = topLevelArgs(call.snippet);
      if (!hasExcludeSemanticsTrue.hasMatch(args)) continue;
      if (!wrapsInteractiveControl(call.snippet)) continue;
      if (!hasNonNullOnTap.hasMatch(args)) {
        violations.add(
          '$fileLabel:${call.line} Semantics(excludeSemantics: true) wraps InkWell/GestureDetector without onTap (use AccessibleSurface)',
        );
      }
    }

    return violations;
  }

  test('excluded-interactive detector flags violating fixtures and allows valid patterns', () {
    const excludeSemanticsInkWellFixture = '''
Widget build() {
  return Semantics(
    label: 'Color',
    button: true,
    child: ExcludeSemantics(
      child: InkWell(
        onTap: () {},
        child: const SizedBox(width: 48, height: 48),
      ),
    ),
  );
}
''';
    expect(
      findExcludedInteractiveViolations(
        excludeSemanticsInkWellFixture,
        'fixture.dart',
      ),
      isNotEmpty,
    );

    const semanticsExcludeWithoutOnTapFixture = '''
Widget build() {
  return Semantics(
    button: true,
    label: 'Connected',
    excludeSemantics: true,
    child: Tooltip(
      message: 'Connected',
      child: InkWell(
        onTap: onTap,
        child: const Text('Online'),
      ),
    ),
  );
}
''';
    expect(
      findExcludedInteractiveViolations(
        semanticsExcludeWithoutOnTapFixture,
        'fixture.dart',
      ),
      isNotEmpty,
    );

    const excludeSemanticsGestureDetectorFixture = '''
Widget build() {
  return ExcludeSemantics(
    child: GestureDetector(
      onTap: () {},
      child: const Text('Tap'),
    ),
  );
}
''';
    expect(
      findExcludedInteractiveViolations(
        excludeSemanticsGestureDetectorFixture,
        'fixture.dart',
      ),
      isNotEmpty,
    );

    const validForwardingSemanticsFixture = '''
Widget build() {
  return Semantics(
    button: true,
    label: 'Connected',
    excludeSemantics: true,
    onTap: onTap,
    child: InkWell(
      onTap: onTap,
      child: const Text('Online'),
    ),
  );
}
''';
    expect(
      findExcludedInteractiveViolations(
        validForwardingSemanticsFixture,
        'fixture.dart',
      ),
      isEmpty,
    );

    const decorativeExcludeFixture = '''
Widget build() {
  return const ExcludeSemantics(
    child: Icon(Icons.check),
  );
}
''';
    expect(
      findExcludedInteractiveViolations(
        decorativeExcludeFixture,
        'fixture.dart',
      ),
      isEmpty,
    );
  });

  test(
    'no file in lib/ outside AccessibleSurface wraps InkWell or GestureDetector in ExcludeSemantics or Semantics(excludeSemantics: true) without onTap',
    () {
      final violations = <String>[];
      for (final file in libDartFiles()) {
        final normalizedPath = file.path.replaceAll(r'\', '/');
        if (normalizedPath.endsWith('lib/core/ui/accessible_surface.dart')) {
          continue;
        }
        violations.addAll(
          findExcludedInteractiveViolations(
            file.readAsStringSync(),
            normalizedPath,
          ),
        );
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );
}
