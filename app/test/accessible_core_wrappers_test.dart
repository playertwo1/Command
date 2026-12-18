import 'dart:io';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    AppLanguage.choice.value = 'auto';
  });

  group('AccessibleIconButton', () {
    testWidgets('exposes required tooltip as semantic label', (tester) async {
      final handle = tester.ensureSemantics();
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AccessibleIconButton(
              icon: const Icon(Icons.search),
              tooltip: 'Search sounds',
              onPressed: () => tapped = true,
            ),
          ),
        ),
      );

      final semantics = tester.getSemantics(find.byType(AccessibleIconButton));
      expect(semantics.label, contains('Search sounds'));

      await tester.tap(find.byType(AccessibleIconButton));
      expect(tapped, isTrue);
      handle.dispose();
    });

    testWidgets('filled variant renders and exposes toggled semantics',
        (tester) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AccessibleIconButton.filled(
              icon: const Icon(Icons.volume_off),
              tooltip: 'Unmute audio',
              toggled: true,
              onPressed: () {},
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.byType(AccessibleIconButton)),
        matchesSemantics(
          label: 'Unmute audio',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasFocusAction: true,
          hasTapAction: true,
          hasToggledState: true,
          isToggled: true,
        ),
      );
      handle.dispose();
    });

    test('asserts non-empty tooltip', () {
      expect(
        () => AccessibleIconButton(
          icon: const Icon(Icons.add),
          tooltip: '',
          onPressed: () {},
        ),
        throwsAssertionError,
      );
    });
  });

  group('FullscreenFab', () {
    testWidgets('announces Enter/Exit fullscreen in English and toggles',
        (tester) async {
      final handle = tester.ensureSemantics();
      AppLanguage.choice.value = 'en';
      var isFullscreen = false;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              floatingActionButton: FullscreenFab(
                isFullscreen: isFullscreen,
                onToggle: () => setState(() => isFullscreen = !isFullscreen),
              ),
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.byType(FullscreenFab)),
        matchesSemantics(
          label: 'Enter fullscreen',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasFocusAction: true,
          hasTapAction: true,
          hasToggledState: true,
          isToggled: false,
        ),
      );

      await tester.tap(find.byType(FullscreenFab));
      await tester.pump();

      expect(
        tester.getSemantics(find.byType(FullscreenFab)),
        matchesSemantics(
          label: 'Exit fullscreen',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasFocusAction: true,
          hasTapAction: true,
          hasToggledState: true,
          isToggled: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('announces localized fullscreen labels in Portuguese',
        (tester) async {
      final handle = tester.ensureSemantics();
      AppLanguage.choice.value = 'pt';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            floatingActionButton: FullscreenFab(
              isFullscreen: false,
              onToggle: () {},
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.byType(FullscreenFab)).label,
        contains('Entrar em tela cheia'),
      );
      handle.dispose();
    });
  });

  group('LabeledSlider', () {
    testWidgets('exposes semantic label and formatted percentage value',
        (tester) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LabeledSlider(
              label: 'Master volume',
              value: 65,
              min: 0,
              max: 100,
              divisions: 100,
              semanticFormatterCallback: (v) => '${v.round()}%',
              onChanged: (_) {},
            ),
          ),
        ),
      );

      final data =
          tester.getSemantics(find.byType(LabeledSlider)).getSemanticsData();
      expect(data.label, contains('Master volume'));
      expect(data.value, '65%');
      expect(data.increasedValue, '66%');
      expect(data.decreasedValue, '64%');
      handle.dispose();
    });

    test('asserts non-empty label', () {
      expect(
        () => LabeledSlider(
          label: '',
          value: 0.5,
          semanticFormatterCallback: (v) => '${(v * 100).round()}%',
          onChanged: (_) {},
        ),
        throwsAssertionError,
      );
    });
  });

  group('MediaControlWidget semantics', () {
    testWidgets(
        'announces localized previous, play/pause, and next labels and updates dynamically',
        (tester) async {
      final handle = tester.ensureSemantics();
      AppLanguage.choice.value = 'en';
      final commands = <String>[];

      final session = MediaSession(
        id: 'spotify',
        title: 'Test Track',
        artist: 'Test Artist',
        playbackStatus: 'Paused',
        canPlayPause: true,
        canGoNext: true,
        canGoPrevious: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaControlWidget(
              session: session,
              onCommand: commands.add,
            ),
          ),
        ),
      );

      expect(find.byTooltip('Previous track'), findsOneWidget);
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.byTooltip('Next track'), findsOneWidget);

      final playButton = find.ancestor(
        of: find.byIcon(Icons.play_arrow),
        matching: find.byType(AccessibleIconButton),
      );
      expect(
        tester.getSemantics(playButton),
        matchesSemantics(
          label: 'Play',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasFocusAction: true,
          hasTapAction: true,
          hasToggledState: true,
          isToggled: false,
        ),
      );

      await tester.tap(playButton);
      await tester.pump();
      expect(commands, ['playpause']);

      final pauseButton = find.ancestor(
        of: find.byIcon(Icons.pause),
        matching: find.byType(AccessibleIconButton),
      );
      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(
        tester.getSemantics(pauseButton),
        matchesSemantics(
          label: 'Pause',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasFocusAction: true,
          hasTapAction: true,
          hasToggledState: true,
          isToggled: true,
        ),
      );

      // Pump past the 4-second optimistic fallback timer so no pending timers remain.
      await tester.pump(const Duration(seconds: 5));
      handle.dispose();
    });
  });

  group('VolumeControl semantics', () {
    testWidgets(
        'announces localized mute label, toggled state, and percentage slider value',
        (tester) async {
      final handle = tester.ensureSemantics();
      AppLanguage.choice.value = 'en';
      var muteToggled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VolumeControl(
              label: 'Spotify',
              volume: 75,
              isMuted: false,
              onVolumeChanged: (_) {},
              onMuteToggle: () => muteToggled = true,
            ),
          ),
        ),
      );

      final muteButton = find.byType(AccessibleIconButton);
      expect(
        tester.getSemantics(muteButton),
        matchesSemantics(
          label: 'Mute Spotify',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasFocusAction: true,
          hasTapAction: true,
          hasToggledState: true,
          isToggled: false,
        ),
      );

      final sliderData =
          tester.getSemantics(find.byType(LabeledSlider)).getSemanticsData();
      expect(sliderData.label, contains('Volume for Spotify'));
      expect(sliderData.value, '75%');

      await tester.tap(muteButton);
      await tester.pump();
      expect(muteToggled, isTrue);

      expect(
        tester.getSemantics(muteButton),
        matchesSemantics(
          label: 'Unmute Spotify',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasFocusAction: true,
          hasTapAction: true,
          hasToggledState: true,
          isToggled: true,
        ),
      );

      // Pump past the 300ms mute-change debounce timer.
      await tester.pump(const Duration(milliseconds: 400));
      handle.dispose();
    });
  });

  group('Static accessibility audit across lib/', () {
    List<String> extractWidgetCalls(String source, RegExp pattern) {
      final calls = <String>[];
      for (final match in pattern.allMatches(source)) {
        var i = match.end - 1;
        var depth = 0;
        String? quote;
        var escaped = false;
        while (i < source.length) {
          final ch = source[i];
          if (quote != null) {
            if (escaped) {
              escaped = false;
            } else if (ch == r'\') {
              escaped = true;
            } else if (ch == quote) {
              quote = null;
            }
          } else {
            if (ch == "'" || ch == '"') {
              quote = ch;
            } else if (ch == '(') {
              depth++;
            } else if (ch == ')') {
              depth--;
              if (depth == 0) {
                calls.add(source.substring(match.start, i + 1));
                break;
              }
            }
          }
          i++;
        }
      }
      return calls;
    }

    test('zero unlabeled IconButton, FAB, or unformatted Slider widgets remain',
        () {
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();

      final iconButtonPattern = RegExp(r'\bIconButton(?:\.filled)?\s*\(');
      final fabPattern = RegExp(r'\bFloatingActionButton(?:\.\w+)?\s*\(');
      final sliderPattern = RegExp(r'\bSlider(?:\.\w+)?\s*\(');

      final violations = <String>[];

      for (final file in files) {
        final content = file.readAsStringSync();
        for (final call in extractWidgetCalls(content, iconButtonPattern)) {
          if (!RegExp(r'\btooltip\s*:').hasMatch(call)) {
            violations.add('${file.path}: IconButton missing tooltip');
          }
        }
        for (final call in extractWidgetCalls(content, fabPattern)) {
          if (!RegExp(r'\btooltip\s*:').hasMatch(call)) {
            violations.add('${file.path}: FloatingActionButton missing tooltip');
          }
          if (!file.path.endsWith('fullscreen_fab.dart')) {
            violations.add(
              '${file.path}: raw FloatingActionButton outside FullscreenFab',
            );
          }
        }
        for (final call in extractWidgetCalls(content, sliderPattern)) {
          if (!RegExp(r'\bsemanticFormatterCallback\s*:').hasMatch(call)) {
            violations.add(
              '${file.path}: Slider missing semanticFormatterCallback',
            );
          }
          if (!file.path.endsWith('labeled_slider.dart')) {
            violations.add('${file.path}: raw Slider outside LabeledSlider');
          }
        }
      }

      expect(violations, isEmpty, reason: violations.join('\n'));
    });
  });
}
