import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/home/status_health_alerts_banner.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final Uint8List _transparentPngBytes = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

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

  group('AccessibleImage', () {
    testWidgets('exposes semanticLabel and forwards parameters for memory image',
        (tester) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AccessibleImage.memory(
              _transparentPngBytes,
              semanticLabel: 'PC screenshot',
              width: 120,
              height: 80,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => const Icon(Icons.broken_image),
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.byType(AccessibleImage)),
        matchesSemantics(
          label: 'PC screenshot',
          isImage: true,
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.width, 120);
      expect(image.height, 80);
      expect(image.fit, BoxFit.contain);
      expect(image.gaplessPlayback, isTrue);
      expect(image.errorBuilder, isNotNull);
      expect(image.excludeFromSemantics, isFalse);
      expect(image.semanticLabel, 'PC screenshot');
      handle.dispose();
    });

    testWidgets('exposes semanticLabel for informative asset image',
        (tester) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AccessibleImage.asset(
              'assets/images/logo.png',
              semanticLabel: 'Command logo',
              height: 88,
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.byType(AccessibleImage)),
        matchesSemantics(
          label: 'Command logo',
          isImage: true,
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.height, 88);
      expect(image.excludeFromSemantics, isFalse);
      expect(image.semanticLabel, 'Command logo');
      handle.dispose();
    });

    testWidgets('excludes decorative images from the semantics tree',
        (tester) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                AccessibleImage.memory(
                  _transparentPngBytes,
                  decorative: true,
                  width: 32,
                  height: 32,
                ),
                const AccessibleImage.asset(
                  'assets/images/logo.png',
                  decorative: true,
                  width: 24,
                  height: 24,
                ),
                const Text('Spotify'),
              ],
            ),
          ),
        ),
      );

      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images, hasLength(2));
      for (final image in images) {
        expect(image.excludeFromSemantics, isTrue);
        expect(image.semanticLabel, isNull);
      }

      var hasImageSemanticsNode = false;
      void visit(SemanticsNode node) {
        if (node.getSemanticsData().flagsCollection.isImage) {
          hasImageSemanticsNode = true;
        }
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(tester.getSemantics(find.byType(MaterialApp)));
      expect(hasImageSemanticsNode, isFalse);
      expect(find.bySemanticsLabel('Spotify'), findsOneWidget);
      handle.dispose();
    });

    test('asserts on missing, empty, or conflicting arguments', () {
      expect(
        () => AccessibleImage.asset('assets/images/logo.png'),
        throwsAssertionError,
      );
      expect(
        () => AccessibleImage.memory(_transparentPngBytes),
        throwsAssertionError,
      );
      expect(
        () => AccessibleImage.asset('assets/images/logo.png', semanticLabel: ''),
        throwsAssertionError,
      );
      expect(
        () => AccessibleImage.memory(_transparentPngBytes, semanticLabel: ''),
        throwsAssertionError,
      );
      expect(
        () => AccessibleImage.asset(
          'assets/images/logo.png',
          semanticLabel: 'Command logo',
          decorative: true,
        ),
        throwsAssertionError,
      );
      expect(
        () => AccessibleImage.memory(
          _transparentPngBytes,
          semanticLabel: 'Album cover',
          decorative: true,
        ),
        throwsAssertionError,
      );
    });

    testWidgets('asserts on whitespace-only semanticLabel when built',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AccessibleImage.memory(
              _transparentPngBytes,
              semanticLabel: '   ',
            ),
          ),
        ),
      );

      expect(tester.takeException(), isA<AssertionError>());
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

  group('AccessibleStatusRegion', () {
    List<Map<String, dynamic>> captureAnnouncements(WidgetTester tester) {
      final announcements = <Map<String, dynamic>>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        (dynamic message) async {
          if (message is Map && message['type'] == 'announce') {
            announcements.add(
              Map<String, dynamic>.from(message['data'] as Map),
            );
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          null,
        );
      });
      return announcements;
    }

    testWidgets('exposes liveRegion semantics flag without stealing focus',
        (tester) async {
      final handle = tester.ensureSemantics();
      final announcements = captureAnnouncements(tester);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      var statusText = 'Connected';
      late StateSetter updateState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateState = setState;
              return Scaffold(
                body: Column(
                  children: [
                    ElevatedButton(
                      focusNode: focusNode,
                      onPressed: () {},
                      child: const Text('Keep Focus'),
                    ),
                    AccessibleStatusRegion(
                      announcement: statusText,
                      child: Text(statusText),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );

      focusNode.requestFocus();
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);

      final semantics =
          tester.getSemantics(find.byType(AccessibleStatusRegion));
      expect(
        semantics,
        matchesSemantics(
          label: 'Connected',
          isLiveRegion: true,
        ),
      );
      expect(announcements, hasLength(1));
      expect(announcements.single['message'], 'Connected');
      expect(announcements.single['assertiveness'], isNull);

      updateState(() => statusText = 'Disconnected');
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);
      expect(announcements, hasLength(2));
      expect(announcements.last['message'], 'Disconnected');

      handle.dispose();
    });

    testWidgets(
        'deduplicates announcements on identical rebuilds and supports assertive mode',
        (tester) async {
      final announcements = captureAnnouncements(tester);
      String? message = 'PC offline';
      var assertiveness = Assertiveness.assertive;
      var rebuildCounter = 0;
      late StateSetter updateState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateState = setState;
              return Scaffold(
                body: AccessibleStatusRegion(
                  announcement: message,
                  assertiveness: assertiveness,
                  child: Text('${message ?? ''} ($rebuildCounter)'),
                ),
              );
            },
          ),
        ),
      );

      await tester.pump();
      expect(announcements, hasLength(1));
      expect(announcements.single['message'], 'PC offline');
      expect(
        announcements.single['assertiveness'],
        Assertiveness.assertive.index,
      );

      // Identical text rebuild must not repeat speech.
      updateState(() => rebuildCounter++);
      await tester.pump();
      expect(announcements, hasLength(1));

      // Whitespace-only variation of identical text must not repeat speech.
      updateState(() => message = '  PC offline  ');
      await tester.pump();
      expect(announcements, hasLength(1));

      // Changed text announces with updated assertiveness.
      updateState(() {
        message = 'Reconnecting...';
        assertiveness = Assertiveness.polite;
      });
      await tester.pump();
      expect(announcements, hasLength(2));
      expect(announcements.last['message'], 'Reconnecting...');
      expect(announcements.last['assertiveness'], isNull);

      // Clearing and later re-displaying the same text announces again.
      updateState(() => message = null);
      await tester.pump();
      expect(announcements, hasLength(2));

      updateState(() => message = 'Reconnecting...');
      await tester.pump();
      expect(announcements, hasLength(3));
      expect(announcements.last['message'], 'Reconnecting...');
    });

    testWidgets(
        'StatusHealthAlertsBanner wraps alert cards in live regions by severity',
        (tester) async {
      final handle = tester.ensureSemantics();
      AppLanguage.choice.value = 'en';
      final announcements = captureAnnouncements(tester);

      final alerts = [
        HealthAlert(
          id: 'cpu_hot',
          severity: AlertSeverity.critical,
          title: 'CPU overheating',
          message: 'CPU reached 95 C',
          timestamp: DateTime(2026),
        ),
        HealthAlert(
          id: 'low_battery',
          severity: AlertSeverity.warning,
          title: 'Low battery',
          message: 'Battery at 15%',
          timestamp: DateTime(2026),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatusHealthAlertsBanner(
              alerts: alerts,
              onDismiss: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(AccessibleStatusRegion), findsNWidgets(2));
      expect(
        tester.getSemantics(find.byKey(const ValueKey('health_alert_cpu_hot'))),
        matchesSemantics(
          isLiveRegion: true,
          label: 'CPU overheating\nCPU reached 95 C',
          children: [
            matchesSemantics(
              isButton: true,
              isEnabled: true,
              hasEnabledState: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              tooltip: 'Dismiss alert',
            ),
          ],
        ),
      );
      expect(announcements, hasLength(2));
      expect(announcements[0]['message'], 'CPU overheating. CPU reached 95 C');
      expect(
        announcements[0]['assertiveness'],
        Assertiveness.assertive.index,
      );
      expect(announcements[1]['message'], 'Low battery. Battery at 15%');
      expect(announcements[1]['assertiveness'], isNull);

      handle.dispose();
    });
  });

  group('DeckTile error semantics', () {
    testWidgets(
        'announces localized failure once on false->true transition, updates label, and avoids liveRegion on button',
        (tester) async {
      final handle = tester.ensureSemantics();
      AppLanguage.choice.value = 'en';

      final announcements = <Map<String, dynamic>>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        (dynamic message) async {
          if (message is Map && message['type'] == 'announce') {
            announcements.add(
              Map<String, dynamic>.from(message['data'] as Map),
            );
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          null,
        );
      });

      var failed = false;
      var rebuildTick = 0;
      late StateSetter updateState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateState = setState;
              return Scaffold(
                body: SizedBox(
                  width: 110,
                  height: 110,
                  child: DeckTile(
                    failed: failed,
                    semanticLabel: 'Record OBS',
                    haptic: 'off',
                    onTap: () {},
                    child: Text('OBS $rebuildTick'),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();

      expect(announcements, isEmpty);
      final initialNode = tester.getSemantics(find.byType(DeckTile));
      expect(initialNode.label, isNot(contains('Action failed')));
      expect(
        initialNode.flagsCollection.isLiveRegion,
        isFalse,
      );

      // Transition failed: false -> true announces once and updates label.
      updateState(() => failed = true);
      await tester.pump();

      expect(announcements, hasLength(1));
      expect(announcements.single['message'], 'Record OBS: failed to run action.');
      expect(
        announcements.single['assertiveness'],
        Assertiveness.assertive.index,
      );
      final failedNode = tester.getSemantics(find.byType(DeckTile));
      expect(failedNode.label, contains('Record OBS, Action failed'));
      expect(failedNode.flagsCollection.isLiveRegion, isFalse);

      // Rebuilding while failed remains true must not repeat announcement.
      updateState(() => rebuildTick++);
      await tester.pump();
      expect(announcements, hasLength(1));

      // Clearing failed removes error state from semantic label.
      updateState(() => failed = false);
      await tester.pump();
      expect(
        tester.getSemantics(find.byType(DeckTile)).label,
        isNot(contains('Action failed')),
      );
      expect(announcements, hasLength(1));

      handle.dispose();
    });

    testWidgets('uses Portuguese error semantics when AppLanguage is pt',
        (tester) async {
      final handle = tester.ensureSemantics();
      AppLanguage.choice.value = 'pt';

      final announcements = <Map<String, dynamic>>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        (dynamic message) async {
          if (message is Map && message['type'] == 'announce') {
            announcements.add(
              Map<String, dynamic>.from(message['data'] as Map),
            );
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          null,
        );
      });

      var failed = false;
      late StateSetter updateState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateState = setState;
              return Scaffold(
                body: SizedBox(
                  width: 110,
                  height: 110,
                  child: DeckTile(
                    failed: failed,
                    haptic: 'off',
                    onTap: () {},
                    child: const Text('Mutar'),
                  ),
                ),
              );
            },
          ),
        ),
      );

      updateState(() => failed = true);
      await tester.pump();

      expect(announcements, hasLength(1));
      expect(announcements.single['message'], 'Falha ao executar ação.');
      expect(
        tester.getSemantics(find.byType(DeckTile)).label,
        contains('Erro na execução'),
      );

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

    test('zero raw Image widgets remain outside AccessibleImage', () {
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();

      final imagePattern =
          RegExp(r'\bImage\.(?:asset|memory|network|file)\s*\(');
      final violations = <String>[];

      for (final file in files) {
        final content = file.readAsStringSync();
        for (final _ in extractWidgetCalls(content, imagePattern)) {
          if (!file.path.endsWith('accessible_image.dart')) {
            violations.add('${file.path}: raw Image outside AccessibleImage');
          }
        }
      }

      expect(violations, isEmpty, reason: violations.join('\n'));
    });
  });
}
