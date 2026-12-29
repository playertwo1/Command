import 'dart:io';

import 'package:command/core/i18n/en/en.dart';
import 'package:command/core/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';

/// Static accessibility guardrails modeled on `i18n_coverage_test.dart`.
/// Fast, deterministic, and independent of network or device state.
void main() {
  List<File> libDartFiles() =>
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  /// Extracts every constructor invocation of [widgetName] (optionally with a
  /// named constructor) from [source], skipping static helpers like `styleFrom`.
  Iterable<({int line, int start, int end, String snippet})> findWidgetCalls(
    String source,
    String widgetName, {
    Set<String> ignoredConstructors = const {},
  }) sync* {
    final pattern = RegExp('\\b$widgetName(?:<[^>]+>)?(?:\\.(\\w+))?\\s*\\(');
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
      yield (
        line: line,
        start: start,
        end: end,
        snippet: source.substring(start, end),
      );
    }
  }

  final hasNonEmptyTooltip = RegExp(r'\btooltip\s*:\s*(?!null\b|""|\x27\x27)');
  final hasNonEmptyLabelText = RegExp(
    r'\blabelText\s*:\s*(?!null\b|""|\x27\x27)',
  );
  final minTargetDimPattern = RegExp(
    r'\b(minWidth|minHeight)\s*:\s*([0-9]+(?:\.[0-9]+)?)',
  );
  final emptyBoxConstraintsPattern = RegExp(r'^BoxConstraints\s*\(\s*\)$');
  final shrinkWrapPattern = RegExp(r'\bMaterialTapTargetSize\.shrinkWrap\b');
  final minimumSizeZeroPattern = RegExp(
    r'\bminimumSize\s*:\s*(?:const\s+)?Size\.zero\b',
  );
  final minimumSizeLiteralPattern = RegExp(
    r'\bminimumSize\s*:\s*(?:const\s+)?Size\s*\(\s*([0-9]+(?:\.[0-9]+)?)\s*,\s*([0-9]+(?:\.[0-9]+)?)\s*,?\s*\)',
  );
  final minimumSizeSquarePattern = RegExp(
    r'\bminimumSize\s*:\s*(?:const\s+)?Size\.square\s*\(\s*([0-9]+(?:\.[0-9]+)?)\s*,?\s*\)',
  );
  final hasNonEmptySemanticsLabel = RegExp(
    r'\bsemanticsLabel\s*:\s*(?!null\b|""|\x27\x27)',
  );
  final hasExcludingFalse = RegExp(r'\bexcluding\s*:\s*false\b');
  final bareFullBodyLoaderPattern = RegExp(
    r'\bbody\s*:\s*[^,;]*?\bCenter\s*\(\s*child\s*:\s*(?:const\s+)?CircularProgressIndicator\s*\(\s*\)\s*\)',
    dotAll: true,
  );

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

  List<({int start, int end})> findActiveExcludeSemanticsRanges(String source) {
    return [
      for (final call in findWidgetCalls(source, 'ExcludeSemantics'))
        if (!hasExcludingFalse.hasMatch(topLevelArgs(call.snippet)))
          (start: call.start, end: call.end),
    ];
  }

  bool isWithinAnyRange(
    int start,
    int end,
    List<({int start, int end})> ranges,
  ) {
    for (final range in ranges) {
      if (range.start < start && end <= range.end) return true;
    }
    return false;
  }

  List<String> findUnlabeledRawDropdownFormFields(
    String source,
    String filePath,
  ) {
    final normalizedPath = filePath.replaceAll(r'\', '/');
    if (normalizedPath.endsWith('labeled_dropdown_form_field.dart')) {
      return const [];
    }
    final violations = <String>[];
    for (final call in findWidgetCalls(source, 'DropdownButtonFormField')) {
      if (!hasNonEmptyLabelText.hasMatch(call.snippet)) {
        violations.add(
          '$filePath:${call.line} raw DropdownButtonFormField missing labelText',
        );
      }
    }
    return violations;
  }

  List<String> findRawInkWells(String source, String filePath) {
    final normalizedPath = filePath.replaceAll(r'\', '/');
    if (normalizedPath.endsWith('lib/core/ui/accessible_surface.dart')) {
      return const [];
    }
    final violations = <String>[];
    for (final call in findWidgetCalls(source, 'InkWell')) {
      violations.add(
        '$filePath:${call.line} raw InkWell (use AccessibleSurface)',
      );
    }
    return violations;
  }

  /// Flags any raw [CircularProgressIndicator] call outside
  /// `lib/core/ui/atoms/accessible_progress_indicator.dart`, as well as any
  /// non-decorative [AccessibleProgressIndicator] call that omits a non-empty
  /// [semanticsLabel].
  List<String> findBareCircularProgressIndicators(
    String source,
    String filePath, {
    Set<String> decorativeAllowlistSuffixes = const {
      'lib/core/ui/atoms/accessible_progress_indicator.dart',
    },
  }) {
    final normalizedPath = filePath.replaceAll(r'\', '/');
    if (decorativeAllowlistSuffixes.any(normalizedPath.endsWith)) {
      return const [];
    }
    final violations = <String>[];
    for (final call in findWidgetCalls(source, 'CircularProgressIndicator')) {
      violations.add(
        '$filePath:${call.line} raw CircularProgressIndicator (use AccessibleProgressIndicator or AccessibleProgressIndicator.decorative)',
      );
    }
    for (final call in findWidgetCalls(
      source,
      'AccessibleProgressIndicator',
      ignoredConstructors: const {'decorative'},
    )) {
      if (!hasNonEmptySemanticsLabel.hasMatch(call.snippet)) {
        violations.add(
          '$filePath:${call.line} AccessibleProgressIndicator missing non-empty semanticsLabel',
        );
      }
    }
    return violations;
  }

  /// Flags [LinearProgressIndicator] calls that omit [semanticsLabel] and are
  /// not explicitly wrapped in [ExcludeSemantics].
  List<String> findUnlabeledLinearProgressIndicators(
    String source,
    String filePath,
  ) {
    final excludedRanges = findActiveExcludeSemanticsRanges(source);
    final violations = <String>[];
    for (final call in findWidgetCalls(source, 'LinearProgressIndicator')) {
      if (hasNonEmptySemanticsLabel.hasMatch(call.snippet)) continue;
      if (isWithinAnyRange(call.start, call.end, excludedRanges)) continue;
      violations.add(
        '$filePath:${call.line} LinearProgressIndicator missing semanticsLabel',
      );
    }
    return violations;
  }

  /// Flags standalone [LinearProgressIndicator] calls outside shared UI
  /// primitives that omit [semanticsLabel].
  List<String> findBareLinearProgressIndicators(
    String source,
    String filePath, {
    Set<String> decorativeAllowlistSuffixes = const {
      'lib/core/ui/molecules/section_state_view.dart',
      'lib/core/ui/atoms/accessible_status_region.dart',
    },
  }) {
    final normalizedPath = filePath.replaceAll(r'\', '/');
    if (decorativeAllowlistSuffixes.any(normalizedPath.endsWith)) {
      return const [];
    }
    final violations = <String>[];
    for (final call in findWidgetCalls(source, 'LinearProgressIndicator')) {
      if (hasNonEmptySemanticsLabel.hasMatch(call.snippet)) continue;
      violations.add(
        '$filePath:${call.line} bare LinearProgressIndicator missing semanticsLabel',
      );
    }
    return violations;
  }

  List<String> findUnlabeledRawTextFields(String source, String filePath) {
    final normalizedPath = filePath.replaceAll(r'\', '/');
    if (normalizedPath.endsWith('labeled_text_field.dart')) {
      return const [];
    }
    final violations = <String>[];
    for (final call in findWidgetCalls(source, 'TextField')) {
      if (!hasNonEmptyLabelText.hasMatch(call.snippet)) {
        violations.add(
          '$filePath:${call.line} raw TextField missing labelText',
        );
      }
    }
    return violations;
  }

  List<String> findUndersizedTargets(String source, String filePath) {
    final violations = <String>[];
    for (final widgetName in const ['AccessibleSurface', 'BoxConstraints']) {
      for (final call in findWidgetCalls(source, widgetName)) {
        for (final match in minTargetDimPattern.allMatches(call.snippet)) {
          final dimName = match.group(1)!;
          final rawValue = match.group(2)!;
          final value = double.tryParse(rawValue);
          if (value != null && value < 24) {
            violations.add(
              '$filePath:${call.line} $widgetName $dimName $rawValue < 24',
            );
          }
        }
      }
    }

    for (final widgetName in const ['AccessibleIconButton', 'IconButton']) {
      final ignored = widgetName == 'IconButton'
          ? const {'styleFrom'}
          : const <String>{};
      for (final call in findWidgetCalls(
        source,
        widgetName,
        ignoredConstructors: ignored,
      )) {
        for (final bcCall in findWidgetCalls(call.snippet, 'BoxConstraints')) {
          if (emptyBoxConstraintsPattern.hasMatch(bcCall.snippet)) {
            violations.add(
              '$filePath:${call.line} $widgetName uses empty BoxConstraints()',
            );
          }
          for (final match in minTargetDimPattern.allMatches(bcCall.snippet)) {
            final dimName = match.group(1)!;
            final rawValue = match.group(2)!;
            final value = double.tryParse(rawValue);
            if (value != null && value < 48) {
              violations.add(
                '$filePath:${call.line} $widgetName BoxConstraints $dimName $rawValue < 48',
              );
            }
          }
        }
      }
    }

    for (final call in findWidgetCalls(source, 'styleFrom')) {
      if (!shrinkWrapPattern.hasMatch(call.snippet)) continue;
      if (minimumSizeZeroPattern.hasMatch(call.snippet)) {
        violations.add(
          '$filePath:${call.line} styleFrom pairs shrinkWrap with minimumSize: Size.zero',
        );
      }
      for (final match in minimumSizeLiteralPattern.allMatches(call.snippet)) {
        final rawW = match.group(1)!;
        final rawH = match.group(2)!;
        final w = double.tryParse(rawW);
        final h = double.tryParse(rawH);
        if (w != null && h != null && (h < 24 || (w > 0 && w < 24))) {
          violations.add(
            '$filePath:${call.line} styleFrom pairs shrinkWrap with undersized minimumSize: Size($rawW, $rawH)',
          );
        }
      }
      for (final match in minimumSizeSquarePattern.allMatches(call.snippet)) {
        final rawSide = match.group(1)!;
        final side = double.tryParse(rawSide);
        if (side != null && side < 24) {
          violations.add(
            '$filePath:${call.line} styleFrom pairs shrinkWrap with undersized minimumSize: Size.square($rawSide)',
          );
        }
      }
    }

    return violations;
  }

  List<String> findBareFullBodyLoaders(String source, String filePath) {
    final violations = <String>[];
    for (final match in bareFullBodyLoaderPattern.allMatches(source)) {
      final line = '\n'.allMatches(source.substring(0, match.start)).length + 1;
      violations.add(
        '$filePath:$line bare Center(child: CircularProgressIndicator()) body loader',
      );
    }
    return violations;
  }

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

  test(
    'no fontSize literal in lib/ drops below the 12px operational floor',
    () {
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
    },
  );

  test('every AccentChoice in kAccentChoices has an English translation', () {
    final missing = <String>[];
    for (final choice in kAccentChoices) {
      final translated = enStrings[choice.ptName];
      if (translated == null || translated.trim().isEmpty) {
        missing.add(choice.ptName);
      }
    }
    expect(
      missing,
      isEmpty,
      reason: 'Missing translations: ${missing.join(', ')}',
    );
  });

  final hasExcludeSemanticsTrue = RegExp(r'\bexcludeSemantics\s*:\s*true\b');
  final hasNonNullOnTap = RegExp(r'\bonTap\s*:\s*(?!null\b)');
  final hasButtonTrue = RegExp(r'\bbutton\s*:\s*true\b');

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
      final hasAccessibleSurface = findWidgetCalls(
        call.snippet,
        'AccessibleSurface',
      ).isNotEmpty;

      if (hasButtonTrue.hasMatch(args) &&
          findWidgetCalls(call.snippet, 'Listener').isNotEmpty &&
          !hasAccessibleSurface) {
        violations.add(
          '$fileLabel:${call.line} Semantics(button: true) wraps raw Listener without AccessibleSurface (use AccessibleSurface)',
        );
      }

      if (findWidgetCalls(call.snippet, 'InkWell').isNotEmpty &&
          !hasExcludeSemanticsTrue.hasMatch(args) &&
          !hasAccessibleSurface) {
        violations.add(
          '$fileLabel:${call.line} Semantics wraps InkWell without excludeSemantics: true or AccessibleSurface (use AccessibleSurface)',
        );
      }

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

  test(
    'excluded-interactive detector flags violating fixtures and allows valid patterns',
    () {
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

      const semanticsButtonListenerFixture = '''
Widget build() {
  return Semantics(
    button: true,
    enabled: true,
    label: 'Pointer',
    child: Listener(
      onPointerDown: (_) {},
      child: const Text('Pointer'),
    ),
  );
}
''';
      expect(
        findExcludedInteractiveViolations(
          semanticsButtonListenerFixture,
          'fixture.dart',
        ),
        isNotEmpty,
      );

      const semanticsUnexcludedInkWellFixture = '''
Widget build() {
  return Semantics(
    button: true,
    enabled: true,
    label: 'Next slide',
    child: Material(
      child: InkWell(
        onTap: () {},
        child: const Text('Next'),
      ),
    ),
  );
}
''';
      expect(
        findExcludedInteractiveViolations(
          semanticsUnexcludedInkWellFixture,
          'fixture.dart',
        ),
        isNotEmpty,
      );

      const semanticsNonButtonListenerFixture = '''
Widget build() {
  return Semantics(
    container: true,
    label: 'Trackpad surface',
    child: Listener(
      onPointerDown: (_) {},
      child: const SizedBox.expand(),
    ),
  );
}
''';
      expect(
        findExcludedInteractiveViolations(
          semanticsNonButtonListenerFixture,
          'fixture.dart',
        ),
        isEmpty,
      );
    },
  );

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

  test(
    'every raw TextField in lib/ outside labeled_text_field.dart specifies a non-empty labelText',
    () {
      final violations = <String>[];
      for (final file in libDartFiles()) {
        final source = file.readAsStringSync();
        violations.addAll(findUnlabeledRawTextFields(source, file.path));
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );

  test(
    'no AccessibleSurface or BoxConstraints target in lib/ drops below 24dp',
    () {
      final violations = <String>[];
      for (final file in libDartFiles()) {
        final source = file.readAsStringSync();
        violations.addAll(findUndersizedTargets(source, file.path));
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );

  test(
    'no Scaffold body in lib/ uses a bare Center(child: CircularProgressIndicator()) loader',
    () {
      final violations = <String>[];
      for (final file in libDartFiles()) {
        final source = file.readAsStringSync();
        violations.addAll(findBareFullBodyLoaders(source, file.path));
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );

  test(
    'every raw DropdownButtonFormField in lib/ outside labeled_dropdown_form_field.dart specifies a non-empty labelText',
    () {
      final violations = <String>[];
      for (final file in libDartFiles()) {
        final source = file.readAsStringSync();
        violations.addAll(
          findUnlabeledRawDropdownFormFields(source, file.path),
        );
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );

  test('no file in lib/ outside accessible_surface.dart uses raw InkWell', () {
    final violations = <String>[];
    for (final file in libDartFiles()) {
      final source = file.readAsStringSync();
      violations.addAll(findRawInkWells(source, file.path));
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test(
    'no file in lib/ outside accessible_progress_indicator.dart uses raw CircularProgressIndicator or unlabeled AccessibleProgressIndicator',
    () {
      final violations = <String>[];
      for (final file in libDartFiles()) {
        final source = file.readAsStringSync();
        violations.addAll(
          findBareCircularProgressIndicators(source, file.path),
        );
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );

  test(
    'every LinearProgressIndicator in lib/ specifies a non-empty semanticsLabel or is wrapped in ExcludeSemantics',
    () {
      final violations = <String>[];
      for (final file in libDartFiles()) {
        final source = file.readAsStringSync();
        violations.addAll(
          findUnlabeledLinearProgressIndicators(source, file.path),
        );
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );

  test(
    'contract detectors reject synthetic unlabeled TextField, undersized target, and bare body loader',
    () {
      const syntheticUnlabeledField = '''
Widget build(BuildContext context) {
  return const TextField(
    decoration: InputDecoration(hintText: 'XXXX-XXXX'),
  );
}
''';
      const syntheticLabeledField = '''
Widget build(BuildContext context) {
  return const TextField(
    decoration: InputDecoration(labelText: 'Code', hintText: 'XXXX-XXXX'),
  );
}
''';
      expect(
        findUnlabeledRawTextFields(syntheticUnlabeledField, 'synthetic.dart'),
        isNotEmpty,
      );
      expect(
        findUnlabeledRawTextFields(syntheticLabeledField, 'synthetic.dart'),
        isEmpty,
      );

      const syntheticUndersizedSurface = '''
Widget build(BuildContext context) {
  return AccessibleSurface(
    minWidth: 20,
    minHeight: 20,
    onTap: () {},
    child: const Icon(Icons.add),
  );
}
''';
      const syntheticUndersizedConstraints = '''
Widget build(BuildContext context) {
  return const ConstrainedBox(
    constraints: BoxConstraints(minWidth: 24, minHeight: 18),
    child: SizedBox(),
  );
}
''';
      const syntheticValidTarget = '''
Widget build(BuildContext context) {
  return AccessibleSurface(
    minWidth: 24,
    minHeight: 24,
    onTap: () {},
    child: const Icon(Icons.add),
  );
}
''';
      expect(
        findUndersizedTargets(syntheticUndersizedSurface, 'synthetic.dart'),
        hasLength(2),
      );
      expect(
        findUndersizedTargets(syntheticUndersizedConstraints, 'synthetic.dart'),
        hasLength(1),
      );
      expect(
        findUndersizedTargets(syntheticValidTarget, 'synthetic.dart'),
        isEmpty,
      );

      const syntheticEmptyIconButtonConstraints = '''
Widget build(BuildContext context) {
  return AccessibleIconButton(
    tooltip: 'Close',
    icon: const Icon(Icons.close, size: 18),
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(),
    onPressed: () {},
  );
}
''';
      const syntheticEmptyRawIconButtonConstraints = '''
Widget build(BuildContext context) {
  return IconButton(
    tooltip: 'Close',
    icon: const Icon(Icons.close, size: 18),
    constraints: BoxConstraints(),
    onPressed: () {},
  );
}
''';
      const syntheticShrinkWrapSizeZero = '''
Widget build(BuildContext context) {
  return TextButton.icon(
    style: TextButton.styleFrom(
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: () {},
    icon: const Icon(Icons.refresh, size: 16),
    label: const Text('Retry'),
  );
}
''';
      const syntheticShrinkWrapUndersizedHeight = '''
Widget build(BuildContext context) {
  return TextButton(
    style: TextButton.styleFrom(
      minimumSize: const Size(24, 18),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: () {},
    child: const Text('Retry'),
  );
}
''';
      const syntheticShrinkWrapUndersizedWidth = '''
Widget build(BuildContext context) {
  return TextButton(
    style: TextButton.styleFrom(
      minimumSize: const Size(20, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: () {},
    child: const Text('Retry'),
  );
}
''';
      const syntheticValidShrinkWrapAndMaxWidth = '''
Widget build(BuildContext context) {
  return ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 180),
    child: TextButton.icon(
      style: TextButton.styleFrom(
        minimumSize: const Size(24, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () {},
      icon: const Icon(Icons.refresh, size: 16),
      label: const Text('Retry'),
    ),
  );
}
''';
      expect(
        findUndersizedTargets(
          syntheticEmptyIconButtonConstraints,
          'synthetic.dart',
        ),
        hasLength(1),
      );
      expect(
        findUndersizedTargets(
          syntheticEmptyRawIconButtonConstraints,
          'synthetic.dart',
        ),
        hasLength(1),
      );
      expect(
        findUndersizedTargets(syntheticShrinkWrapSizeZero, 'synthetic.dart'),
        hasLength(1),
      );
      expect(
        findUndersizedTargets(
          syntheticShrinkWrapUndersizedHeight,
          'synthetic.dart',
        ),
        hasLength(1),
      );
      expect(
        findUndersizedTargets(
          syntheticShrinkWrapUndersizedWidth,
          'synthetic.dart',
        ),
        hasLength(1),
      );
      expect(
        findUndersizedTargets(
          syntheticValidShrinkWrapAndMaxWidth,
          'synthetic.dart',
        ),
        isEmpty,
      );

      const syntheticBareLoader = '''
Widget build(BuildContext context) {
  return Scaffold(
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : const SizedBox.shrink(),
  );
}
''';
      const syntheticAccessibleLoader = '''
Widget build(BuildContext context) {
  return Scaffold(
    body: _loading
        ? SectionStateView(kind: SectionStateKind.loading, title: 'Loading')
        : const SizedBox.shrink(),
  );
}
''';
      expect(
        findBareFullBodyLoaders(syntheticBareLoader, 'synthetic.dart'),
        hasLength(1),
      );
      expect(
        findBareFullBodyLoaders(syntheticAccessibleLoader, 'synthetic.dart'),
        isEmpty,
      );

      const syntheticUnlabeledDropdown = '''
Widget build(BuildContext context) {
  return DropdownButtonFormField<String>(
    value: 'a',
    decoration: const InputDecoration(isDense: true),
    items: const [],
    onChanged: (_) {},
  );
}
''';
      const syntheticLabeledDropdown = '''
Widget build(BuildContext context) {
  return DropdownButtonFormField<String>(
    value: 'a',
    decoration: const InputDecoration(labelText: 'Target device'),
    items: const [],
    onChanged: (_) {},
  );
}
''';
      expect(
        findUnlabeledRawDropdownFormFields(
          syntheticUnlabeledDropdown,
          'synthetic.dart',
        ),
        hasLength(1),
      );
      expect(
        findUnlabeledRawDropdownFormFields(
          syntheticLabeledDropdown,
          'synthetic.dart',
        ),
        isEmpty,
      );

      const syntheticRawInkWell = '''
Widget build(BuildContext context) {
  return InkWell(
    onTap: () {},
    child: const Text('Open'),
  );
}
''';
      expect(
        findRawInkWells(syntheticRawInkWell, 'lib/src/sample.dart'),
        hasLength(1),
      );
      expect(
        findRawInkWells(
          syntheticRawInkWell,
          'lib/core/ui/accessible_surface.dart',
        ),
        isEmpty,
      );

      const syntheticNestedBareLoader = '''
Widget build(BuildContext context) {
  return const Expanded(
    child: Center(child: CircularProgressIndicator()),
  );
}
''';
      const syntheticRawLabeledLoader = '''
Widget build(BuildContext context) {
  return const Center(
    child: CircularProgressIndicator(semanticsLabel: 'Loading'),
  );
}
''';
      const syntheticInlineButtonSpinner = '''
Widget build(BuildContext context) {
  return const SizedBox(
    width: 16,
    height: 16,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}
''';
      const syntheticAccessibleLabeledLoader = '''
Widget build(BuildContext context) {
  return const Center(
    child: AccessibleProgressIndicator(semanticsLabel: 'Loading'),
  );
}
''';
      const syntheticAccessibleDecorativeSpinner = '''
Widget build(BuildContext context) {
  return const SizedBox(
    width: 16,
    height: 16,
    child: AccessibleProgressIndicator.decorative(strokeWidth: 2),
  );
}
''';
      const syntheticAccessibleUnlabeledSpinner = '''
Widget build(BuildContext context) {
  return const AccessibleProgressIndicator(strokeWidth: 2);
}
''';
      const syntheticUnlabeledLinearProgress = '''
Widget build(BuildContext context) {
  return const LinearProgressIndicator(value: 0.5);
}
''';
      const syntheticLabeledLinearProgress = '''
Widget build(BuildContext context) {
  return const LinearProgressIndicator(
    value: 0.5,
    semanticsLabel: 'Upload progress',
  );
}
''';
      const syntheticExcludedLinearProgress = '''
Widget build(BuildContext context) {
  return const ExcludeSemantics(
    child: LinearProgressIndicator(value: 0.5),
  );
}
''';
      expect(
        findBareCircularProgressIndicators(
          syntheticNestedBareLoader,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticRawLabeledLoader,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticRawLabeledLoader,
          'lib/core/ui/atoms/accessible_progress_indicator.dart',
        ),
        isEmpty,
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticInlineButtonSpinner,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticInlineButtonSpinner,
          'lib/core/ui/molecules/section_state_view.dart',
        ),
        hasLength(1),
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticInlineButtonSpinner,
          'lib/core/ui/molecules/blocking_progress_dialog.dart',
        ),
        hasLength(1),
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticAccessibleLabeledLoader,
          'lib/src/sample.dart',
        ),
        isEmpty,
      );
      expect(
        findUnlabeledLinearProgressIndicators(
          syntheticUnlabeledLinearProgress,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );
      expect(
        findUnlabeledLinearProgressIndicators(
          syntheticLabeledLinearProgress,
          'lib/src/sample.dart',
        ),
        isEmpty,
      );
      expect(
        findUnlabeledLinearProgressIndicators(
          syntheticExcludedLinearProgress,
          'lib/src/sample.dart',
        ),
        isEmpty,
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticAccessibleDecorativeSpinner,
          'lib/src/sample.dart',
        ),
        isEmpty,
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticAccessibleUnlabeledSpinner,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );

      const syntheticCenteredStrokeSpinner = '''
Widget build(BuildContext context) {
  return const Center(child: CircularProgressIndicator(strokeWidth: 2));
}
''';
      expect(
        findBareCircularProgressIndicators(
          syntheticCenteredStrokeSpinner,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );

      const syntheticBareLinear = '''
Widget build(BuildContext context) {
  return const LinearProgressIndicator(minHeight: 4);
}
''';
      const syntheticLabeledLinear = '''
Widget build(BuildContext context) {
  return const LinearProgressIndicator(minHeight: 4, semanticsLabel: 'Loading');
}
''';
      expect(
        findBareLinearProgressIndicators(
          syntheticBareLinear,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );
      expect(
        findBareLinearProgressIndicators(
          syntheticLabeledLinear,
          'lib/src/sample.dart',
        ),
        isEmpty,
      );
    },
  );

  List<String> findMissingAccessibleSurfaceInteractivityCallbacks(
    String source,
  ) {
    final getterMatch = RegExp(
      r'bool\s+get\s+_isInteractive\s*=>([\s\S]*?);',
    ).firstMatch(source);
    if (getterMatch == null) {
      return const ['AccessibleSurface is missing bool get _isInteractive'];
    }
    final body = getterMatch.group(1)!;
    const requiredCallbacks = [
      'onTap',
      'onTapDown',
      'onTapUp',
      'onTapCancel',
      'onLongPress',
      'onDoubleTap',
      'onHoldStart',
      'onHoldEnd',
    ];
    final violations = <String>[];
    for (final callback in requiredCallbacks) {
      final pattern = RegExp('\\bwidget\\.$callback\\s*!=\\s*null\\b');
      if (!pattern.hasMatch(body)) {
        violations.add(
          '_AccessibleSurfaceState._isInteractive is missing widget.$callback != null',
        );
      }
    }
    return violations;
  }

  test(
    'AccessibleSurface._isInteractive includes tap, tap-down/up/cancel, long-press, double-tap, and hold callbacks',
    () {
      final source = File(
        'lib/core/ui/accessible_surface.dart',
      ).readAsStringSync();
      final violations = findMissingAccessibleSurfaceInteractivityCallbacks(
        source,
      );
      expect(violations, isEmpty, reason: violations.join('\n'));

      const regressedFixture = '''
class _AccessibleSurfaceState {
  bool get _isInteractive =>
      widget.onTap != null ||
      widget.onLongPress != null ||
      widget.onDoubleTap != null;
}
''';
      final regressedViolations =
          findMissingAccessibleSurfaceInteractivityCallbacks(regressedFixture);
      expect(regressedViolations, hasLength(5));
    },
  );

  test(
    'findBareCircularProgressIndicators catches strokeWidth spinners nested in Center > SizedBox.square / Padding',
    () {
      const syntheticNested = '''
Widget build() {
  return const Center(
    child: SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  );
}
''';
      const syntheticLabeled = '''
Widget build() {
  return Center(
    child: SizedBox.square(
      dimension: 18,
      child: AccessibleProgressIndicator(
        strokeWidth: 2,
        semanticsLabel: tr('Carregando…'),
      ),
    ),
  );
}
''';
      expect(
        findBareCircularProgressIndicators(
          syntheticNested,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );
      expect(
        findBareCircularProgressIndicators(
          syntheticLabeled,
          'lib/src/sample.dart',
        ),
        isEmpty,
      );
    },
  );

  test(
    'audited modal bottom sheets declare AccessibleSectionHeader.sheet or Semantics(header: true)',
    () {
      const sheetFiles = <String>[
        'lib/src/desktop_stream/desktop_window_switcher_sheet.dart',
        'lib/src/remote_input/clipboard_history_sheet.dart',
        'lib/src/config/pc_switcher.dart',
      ];
      final hasHeader = RegExp(
        r'AccessibleSectionHeader\.sheet\s*\(|Semantics\s*\([^)]*header\s*:\s*true',
        dotAll: true,
      );
      for (final path in sheetFiles) {
        final source = File(path).readAsStringSync();
        expect(
          hasHeader.hasMatch(source),
          isTrue,
          reason:
              '$path is missing AccessibleSectionHeader.sheet or Semantics(header: true)',
        );
      }
    },
  );

  List<String> findRawStatusColorContainers(String source, String filePath) {
    final normalizedPath = filePath.replaceAll(r'\', '/');
    if (normalizedPath.contains('lib/core/ui/') ||
        normalizedPath.contains('lib/core/theme/')) {
      return const [];
    }
    final wrappedRanges = <({int start, int end})>[
      for (final call in findWidgetCalls(source, 'AccessibleStatusRegion'))
        (start: call.start, end: call.end),
      for (final call in findWidgetCalls(source, 'StatusBanner'))
        (start: call.start, end: call.end),
    ];
    bool isWrapped(int start, int end) =>
        wrappedRanges.any((r) => start >= r.start && end <= r.end);

    final statusColorPattern = RegExp(
      r'\b(?:dangerContainer|successContainer)\b',
    );
    final violations = <String>[];
    for (final call in findWidgetCalls(source, 'Container')) {
      if (!statusColorPattern.hasMatch(call.snippet)) continue;
      if (isWrapped(call.start, call.end)) continue;
      violations.add(
        '$filePath:${call.line} raw Container using dangerContainer/successContainer without StatusBanner or AccessibleStatusRegion',
      );
    }
    return violations;
  }

  test(
    'No raw Container banners using dangerContainer or successContainer omit StatusBanner or AccessibleStatusRegion',
    () {
      final violations = <String>[];
      for (final file in libDartFiles()) {
        final source = file.readAsStringSync();
        violations.addAll(findRawStatusColorContainers(source, file.path));
      }
      expect(violations, isEmpty, reason: violations.join('\n'));

      const syntheticRawDanger = '''
Widget build(BuildContext context) {
  return Container(
    decoration: BoxDecoration(color: colors.dangerContainer),
    child: const Text('Falha'),
  );
}
''';
      const syntheticRawSuccess = '''
Widget build(BuildContext context) {
  return Container(
    decoration: BoxDecoration(color: colors.successContainer),
    child: const Text('Concluído'),
  );
}
''';
      const syntheticWrapped = '''
Widget build(BuildContext context) {
  return AccessibleStatusRegion(
    announcement: 'Falha',
    child: Container(
      decoration: BoxDecoration(color: colors.dangerContainer),
      child: const Text('Falha'),
    ),
  );
}
''';
      expect(
        findRawStatusColorContainers(syntheticRawDanger, 'lib/src/sample.dart'),
        hasLength(1),
      );
      expect(
        findRawStatusColorContainers(
          syntheticRawSuccess,
          'lib/src/sample.dart',
        ),
        hasLength(1),
      );
      expect(
        findRawStatusColorContainers(syntheticWrapped, 'lib/src/sample.dart'),
        isEmpty,
      );
    },
  );

  List<String> findModalSheetMissingHeadingOrLiveError(
    String source,
    String filePath,
  ) {
    final violations = <String>[];
    if (source.contains('showModalBottomSheet') &&
        !source.contains('AccessibleSectionHeader.sheet') &&
        !RegExp(r'\bheader\s*:\s*true\b').hasMatch(source)) {
      violations.add(
        '$filePath modal bottom sheet missing AccessibleSectionHeader.sheet or Semantics(header: true)',
      );
    }
    final liveRanges = <({int start, int end})>[
      for (final call in findWidgetCalls(source, 'StatusBanner'))
        (start: call.start, end: call.end),
      for (final call in findWidgetCalls(source, 'AccessibleStatusRegion'))
        (start: call.start, end: call.end),
      for (final call in findWidgetCalls(source, 'SectionStateView'))
        (start: call.start, end: call.end),
    ];
    bool inLive(int start, int end) =>
        liveRanges.any((r) => start >= r.start && end <= r.end);
    for (final call in findWidgetCalls(source, 'Text')) {
      if (RegExp(
            r'Text\s*\(\s*_(?:validation)?[Ee]rror!?\b',
          ).hasMatch(call.snippet) &&
          !inLive(call.start, call.end)) {
        violations.add(
          '$filePath:${call.line} bare error Text outside StatusBanner/AccessibleStatusRegion/SectionStateView',
        );
      }
    }
    return violations;
  }

  test(
    'VariableManagerSheet enforces modal sheet heading semantics and live-region error wrappers',
    () {
      final source = File(
        'lib/src/stream_deck/widgets/variable_manager_sheet.dart',
      ).readAsStringSync();
      final violations = findModalSheetMissingHeadingOrLiveError(
        source,
        'lib/src/stream_deck/widgets/variable_manager_sheet.dart',
      );
      expect(violations, isEmpty, reason: violations.join('\n'));

      const syntheticViolatingSheet = '''
class BadSheet {
  static Future<void> show(BuildContext c) => showModalBottomSheet(context: c, builder: (_) => const SizedBox());
  Widget build(BuildContext context) {
    return Column(children: [Text('Title'), Text(_validationError!)]);
  }
}
''';
      const syntheticValidSheet = '''
class GoodSheet {
  static Future<void> show(BuildContext c) => showModalBottomSheet(context: c, builder: (_) => const SizedBox());
  Widget build(BuildContext context) {
    return Column(children: [
      AccessibleSectionHeader.sheet(title: 'Title'),
      StatusBanner(liveRegion: true, child: Text(_validationError!)),
    ]);
  }
}
''';
      expect(
        findModalSheetMissingHeadingOrLiveError(
          syntheticViolatingSheet,
          'lib/src/bad_sheet.dart',
        ),
        hasLength(2),
      );
      expect(
        findModalSheetMissingHeadingOrLiveError(
          syntheticValidSheet,
          'lib/src/good_sheet.dart',
        ),
        isEmpty,
      );
    },
  );

  List<String> findBareDynamicStatusText(String source, String filePath) {
    final violations = <String>[];
    final liveRanges = <({int start, int end})>[
      for (final call in findWidgetCalls(source, 'StatusBanner'))
        if (RegExp(r'\bliveRegion\s*:\s*true\b').hasMatch(call.snippet))
          (start: call.start, end: call.end),
      for (final call in findWidgetCalls(source, 'AccessibleStatusRegion'))
        (start: call.start, end: call.end),
      for (final call in findWidgetCalls(source, 'SectionStateView'))
        (start: call.start, end: call.end),
      for (final call in findWidgetCalls(source, 'SnackBar'))
        (start: call.start, end: call.end),
    ];
    bool inLive(int start, int end) =>
        liveRanges.any((r) => start >= r.start && end <= r.end);

    final dynamicStatusPattern = RegExp(
      r'Text\s*\(\s*(?:_(?:validation)?[Ee]rror|_[Ss]tatusMessage|storeError|sessionStateMessage|sessionMessage)!?\b',
    );
    for (final call in findWidgetCalls(source, 'Text')) {
      if (dynamicStatusPattern.hasMatch(call.snippet) &&
          !inLive(call.start, call.end)) {
        violations.add(
          '$filePath:${call.line} bare dynamic status/error Text outside AccessibleStatusRegion/StatusBanner(liveRegion: true)/SectionStateView/SnackBar',
        );
      }
    }
    return violations;
  }

  test(
    'Repo-wide live-region contract: dynamic status/error Text under lib/src/ must use live-region primitives',
    () {
      // Narrow, documented allowlist for non-live error text inside static dialogs/legacy widgets if any.
      const allowlistedFiles = <String>{};

      final srcDir = Directory('lib/src');
      final violations = <String>[];
      for (final entity in srcDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normalized = entity.path.replaceAll('\\', '/');
        if (allowlistedFiles.contains(normalized)) continue;
        final source = entity.readAsStringSync();
        violations.addAll(findBareDynamicStatusText(source, normalized));
      }
      expect(violations, isEmpty, reason: violations.join('\n'));

      const syntheticViolating = '''
class BadStatusView {
  String? _error;
  String? _statusMessage;
  Widget build(BuildContext context) {
    return Column(children: [
      Text(_error!),
      Text(_statusMessage!),
      Text(storeError),
      Text(sessionMessage),
    ]);
  }
}
''';
      const syntheticValid = '''
class GoodStatusView {
  String? _error;
  String? _statusMessage;
  Widget build(BuildContext context) {
    return Column(children: [
      StatusBanner(liveRegion: true, child: Text(_error!)),
      AccessibleStatusRegion(announcement: _statusMessage!, child: Text(_statusMessage!)),
      SnackBar(content: Text(storeError)),
    ]);
  }
}
''';
      expect(
        findBareDynamicStatusText(syntheticViolating, 'lib/src/bad.dart'),
        hasLength(4),
      );
      expect(
        findBareDynamicStatusText(syntheticValid, 'lib/src/good.dart'),
        isEmpty,
      );
    },
  );
}
