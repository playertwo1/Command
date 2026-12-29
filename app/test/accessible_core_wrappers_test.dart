import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/config/appearance_settings_page.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/pc_switcher_modal.dart';
import 'package:command/src/home/status_health_alerts_banner.dart';
import 'package:command/src/home/status_history_sparkline_card.dart';
import 'package:command/src/home/status_temp_history_card.dart';
import 'package:command/src/routines/pc_routines_card.dart';
import 'package:command/src/routines/routine_execution_sheet.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/buttons/button_icons.dart';
import 'package:command/src/stream_deck/widgets/editor/icon_library_picker.dart';
import 'package:command/src/stream_deck/widgets/editor/look_pickers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _transparentPngBytes = Uint8List.fromList(const <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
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

    testWidgets('filled variant renders and exposes toggled semantics', (
      tester,
    ) async {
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

    testWidgets(
      'enforces 48x48dp minimum target when given empty BoxConstraints and zero padding',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: AccessibleIconButton(
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: 'Close banner',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );

        final iconButton = tester.widget<IconButton>(find.byType(IconButton));
        expect(iconButton.constraints?.minWidth, kMinInteractiveDimension);
        expect(iconButton.constraints?.minHeight, kMinInteractiveDimension);

        final size = tester.getSize(find.byType(AccessibleIconButton));
        expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
        expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
      },
    );

    testWidgets(
      'filled variant enforces 48x48dp minimum target when given empty BoxConstraints and zero padding',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: AccessibleIconButton.filled(
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: 'Close banner',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );

        final iconButton = tester.widget<IconButton>(find.byType(IconButton));
        expect(iconButton.constraints?.minWidth, kMinInteractiveDimension);
        expect(iconButton.constraints?.minHeight, kMinInteractiveDimension);

        final size = tester.getSize(find.byType(AccessibleIconButton));
        expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
        expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
      },
    );

    testWidgets(
      'clamps tight undersized constraints to 48x48dp without layout assertion errors',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: AccessibleIconButton(
                  icon: const Icon(Icons.close, size: 16),
                  tooltip: 'Close compact',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 16,
                    height: 16,
                  ),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        final iconButton = tester.widget<IconButton>(find.byType(IconButton));
        expect(
          iconButton.constraints,
          const BoxConstraints.tightFor(
            width: kMinInteractiveDimension,
            height: kMinInteractiveDimension,
          ),
        );

        final size = tester.getSize(find.byType(AccessibleIconButton));
        expect(size.width, kMinInteractiveDimension);
        expect(size.height, kMinInteractiveDimension);
      },
    );

    testWidgets(
      'preserves Material default 48x48dp target size when constraints is null',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: AccessibleIconButton(
                  icon: const Icon(Icons.search),
                  tooltip: 'Search',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );

        final iconButton = tester.widget<IconButton>(find.byType(IconButton));
        expect(iconButton.constraints, isNull);

        final size = tester.getSize(find.byType(AccessibleIconButton));
        expect(size.width, greaterThanOrEqualTo(48.0));
        expect(size.height, greaterThanOrEqualTo(48.0));
      },
    );
  });

  group('AccessibleImage', () {
    testWidgets(
      'exposes semanticLabel and forwards parameters for memory image',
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
          matchesSemantics(label: 'PC screenshot', isImage: true),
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
      },
    );

    testWidgets('exposes semanticLabel for informative asset image', (
      tester,
    ) async {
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
        matchesSemantics(label: 'Command logo', isImage: true),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.height, 88);
      expect(image.excludeFromSemantics, isFalse);
      expect(image.semanticLabel, 'Command logo');
      handle.dispose();
    });

    testWidgets('excludes decorative images from the semantics tree', (
      tester,
    ) async {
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
        () =>
            AccessibleImage.asset('assets/images/logo.png', semanticLabel: ''),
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

    testWidgets('asserts on whitespace-only semanticLabel when built', (
      tester,
    ) async {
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
    testWidgets('announces Enter/Exit fullscreen in English and toggles', (
      tester,
    ) async {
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

    testWidgets('announces localized fullscreen labels in Portuguese', (
      tester,
    ) async {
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
    testWidgets('exposes semantic label and formatted percentage value', (
      tester,
    ) async {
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

      final data = tester
          .getSemantics(find.byType(LabeledSlider))
          .getSemanticsData();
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
      },
    );

    testWidgets(
      'duration toggle supports Tab focus, visible focus ring, Enter/Space activation, 24x24 target size, and toggled semantics',
      (tester) async {
        final handle = tester.ensureSemantics();
        AppLanguage.choice.value = 'en';
        final theme = buildAppTheme(const ThemeSettings(), Brightness.dark);

        final session = MediaSession(
          id: 'spotify',
          title: 'Test Track',
          artist: 'Test Artist',
          playbackStatus: 'Paused',
          canPlayPause: true,
          canGoNext: true,
          canGoPrevious: true,
          canSeek: true,
          position: 60,
          duration: 300,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: MediaControlWidget(
                session: session,
                onCommand: (_) {},
                onSeek: (_) {},
              ),
            ),
          ),
        );

        final durationText = find.byKey(const Key('media-duration-time'));
        final durationSurface = find.ancestor(
          of: durationText,
          matching: find.byType(AccessibleSurface),
        );
        expect(durationSurface, findsOneWidget);
        expect(find.text('05:00'), findsOneWidget);

        // WCAG 2.2 SC 2.5.8: minimum 24x24dp hit target.
        final size = tester.getSize(durationSurface);
        expect(size.width, greaterThanOrEqualTo(24.0));
        expect(size.height, greaterThanOrEqualTo(24.0));

        // WCAG 2.2 SC 4.1.2: button role, localized label merged with child duration text, and live toggled state.
        final initialData = tester
            .getSemantics(durationSurface)
            .getSemanticsData();
        expect(initialData.label, 'Toggle remaining time\n05:00');
        expect(initialData.flagsCollection.isButton, isTrue);
        expect(initialData.flagsCollection.isEnabled, Tristate.isTrue);
        expect(initialData.flagsCollection.isToggled, Tristate.isFalse);

        // WCAG 2.2 SC 2.1.1 & SC 2.4.7: reach duration toggle via Tab and verify visible focus ring.
        final surfaceWidget = tester.widget<AccessibleSurface>(durationSurface);
        expect(surfaceWidget.alignment, AlignmentDirectional.centerEnd);
        final expectedCardBg =
            theme.cardTheme.color ?? theme.colorScheme.surfaceContainerLow;
        expect(surfaceWidget.focusBackgroundColor, expectedCardBg);

        bool isDurationFocused() {
          final primaryFocus = FocusManager.instance.primaryFocus;
          if (primaryFocus == null || primaryFocus.context == null) {
            return false;
          }
          return find
              .descendant(
                of: durationSurface,
                matching: find.byWidget(primaryFocus.context!.widget),
              )
              .evaluate()
              .isNotEmpty;
        }

        for (var i = 0; i < 6 && !isDurationFocused(); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(isDurationFocused(), isTrue);

        final focusBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: durationSurface,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.position == DecorationPosition.foreground,
            ),
          ),
        );
        final focusDecoration = focusBox.decoration as BoxDecoration;
        expect(focusDecoration.border, isNotNull);
        final focusColor = (focusDecoration.border! as Border).top.color;
        expect(
          AccessibleSurface.contrastRatio(focusColor, expectedCardBg),
          greaterThanOrEqualTo(3.0),
        );

        // Enter activates toggle -> remaining time (-04:00) and toggled=true.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(find.text('-04:00'), findsOneWidget);
        final toggledData = tester
            .getSemantics(durationSurface)
            .getSemanticsData();
        expect(toggledData.label, 'Toggle remaining time\n-04:00');
        expect(toggledData.flagsCollection.isToggled, Tristate.isTrue);

        // Space toggles back -> total duration (05:00) and toggled=false.
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(find.text('05:00'), findsOneWidget);
        final untoggledData = tester
            .getSemantics(durationSurface)
            .getSemanticsData();
        expect(untoggledData.label, 'Toggle remaining time\n05:00');
        expect(untoggledData.flagsCollection.isToggled, Tristate.isFalse);

        handle.dispose();
      },
    );

    testWidgets(
      'duration toggle falls back to plain non-interactive text when duration is 0',
      (tester) async {
        final handle = tester.ensureSemantics();
        AppLanguage.choice.value = 'en';

        final liveSession = MediaSession(
          id: 'live-stream',
          title: 'Live Radio',
          artist: 'Station',
          playbackStatus: 'Paused',
          canPlayPause: true,
          canSeek: false,
          position: 0,
          duration: 0,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaControlWidget(
                session: liveSession,
                onCommand: (_) {},
                onSeek: (_) {},
              ),
            ),
          ),
        );

        final durationText = find.byKey(const Key('media-duration-time'));
        final durationSurface = find.ancestor(
          of: durationText,
          matching: find.byType(AccessibleSurface),
        );
        expect(durationSurface, findsOneWidget);
        expect(
          find.descendant(
            of: durationSurface,
            matching: find.byType(FocusableActionDetector),
          ),
          findsNothing,
        );

        final data = tester.getSemantics(durationText).getSemanticsData();
        expect(data.flagsCollection.isButton, isFalse);
        expect(data.flagsCollection.isFocused, Tristate.none);
        expect(data.flagsCollection.isToggled, Tristate.none);

        handle.dispose();
      },
    );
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

        final sliderData = tester
            .getSemantics(find.byType(LabeledSlider))
            .getSemanticsData();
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
      },
    );
  });

  group('AccessibleStatusRegion', () {
    List<Map<String, dynamic>> captureAnnouncements(WidgetTester tester) {
      final announcements = <Map<String, dynamic>>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<
        dynamic
      >(SystemChannels.accessibility, (dynamic message) async {
        if (message is Map && message['type'] == 'announce') {
          announcements.add(Map<String, dynamic>.from(message['data'] as Map));
        }
        return null;
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              null,
            );
      });
      return announcements;
    }

    testWidgets('exposes liveRegion semantics flag without stealing focus', (
      tester,
    ) async {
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

      final semantics = tester.getSemantics(
        find.byType(AccessibleStatusRegion),
      );
      expect(
        semantics,
        matchesSemantics(label: 'Connected', isLiveRegion: true),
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
      },
    );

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
              body: StatusHealthAlertsBanner(alerts: alerts, onDismiss: (_) {}),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(AccessibleStatusRegion), findsNWidgets(2));
        expect(
          tester.getSemantics(
            find.byKey(const ValueKey('health_alert_cpu_hot')),
          ),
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
        expect(
          announcements[0]['message'],
          'CPU overheating. CPU reached 95 C',
        );
        expect(
          announcements[0]['assertiveness'],
          Assertiveness.assertive.index,
        );
        expect(announcements[1]['message'], 'Low battery. Battery at 15%');
        expect(announcements[1]['assertiveness'], isNull);

        handle.dispose();
      },
    );
  });

  group('DeckTile error semantics', () {
    testWidgets(
      'announces localized failure once on false->true transition, updates label, and avoids liveRegion on button',
      (tester) async {
        final handle = tester.ensureSemantics();
        AppLanguage.choice.value = 'en';

        final announcements = <Map<String, dynamic>>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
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
        expect(initialNode.flagsCollection.isLiveRegion, isFalse);

        // Transition failed: false -> true announces once and updates label.
        updateState(() => failed = true);
        await tester.pump();

        expect(announcements, hasLength(1));
        expect(
          announcements.single['message'],
          'Record OBS: failed to run action.',
        );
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
      },
    );

    testWidgets('uses Portuguese error semantics when AppLanguage is pt', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      AppLanguage.choice.value = 'pt';

      final announcements = <Map<String, dynamic>>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<
        dynamic
      >(SystemChannels.accessibility, (dynamic message) async {
        if (message is Map && message['type'] == 'announce') {
          announcements.add(Map<String, dynamic>.from(message['data'] as Map));
        }
        return null;
      });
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

    test(
      'zero unlabeled IconButton, FAB, or unformatted Slider widgets remain',
      () {
        final files = Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList();

        final iconButtonPattern = RegExp(r'\bIconButton(?:\.filled)?\s*\(');
        final fabPattern = RegExp(r'\bFloatingActionButton(?:\.\w+)?\s*\(');
        final sliderPattern = RegExp(r'\bSlider(?:\.\w+)?\s*\(');
        final switchPattern = RegExp(r'\bSwitch(?:\.adaptive)?\s*\(');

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
              violations.add(
                '${file.path}: FloatingActionButton missing tooltip',
              );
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
          for (final _ in extractWidgetCalls(content, switchPattern)) {
            if (!file.path.endsWith('labeled_switch_row.dart')) {
              violations.add(
                '${file.path}: raw Switch outside LabeledSwitchRow',
              );
            }
          }
        }

        expect(violations, isEmpty, reason: violations.join('\n'));
      },
    );

    test('zero raw Image widgets remain outside AccessibleImage', () {
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();

      final imagePattern = RegExp(
        r'\bImage\.(?:asset|memory|network|file)\s*\(',
      );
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

  group('AccessibleSurface extensions', () {
    testWidgets(
      'supports optional tooltip and ink splash without double focus',
      (tester) async {
        final handle = tester.ensureSemantics();
        var tapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AccessibleSurface(
                tooltip: 'Play action',
                semanticLabel: 'Play action',
                selected: true,
                excludeSemantics: true,
                enableInkSplash: true,
                borderRadius: BorderRadius.circular(8),
                onTap: () => tapped = true,
                child: const SizedBox(
                  width: 40,
                  height: 40,
                  child: Icon(Icons.play_arrow),
                ),
              ),
            ),
          ),
        );

        expect(
          find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == 'Play action',
          ),
          findsOneWidget,
        );
        final inkWell = tester.widget<InkWell>(find.byType(InkWell));
        expect(inkWell.canRequestFocus, isFalse);
        expect(inkWell.excludeFromSemantics, isTrue);

        final semantics = tester.getSemantics(find.byType(AccessibleSurface));
        expect(semantics.label, 'Play action');
        expect(semantics.flagsCollection.isButton, isTrue);
        expect(semantics.flagsCollection.isSelected, Tristate.isTrue);

        await tester.tap(find.byType(AccessibleSurface));
        expect(tapped, isTrue);
        handle.dispose();
      },
    );

    test('asserts non-empty semanticLabel when excludeSemantics is true', () {
      expect(
        () => AccessibleSurface(
          excludeSemantics: true,
          onTap: () {},
          child: const Icon(Icons.play_arrow),
        ),
        throwsAssertionError,
      );
      expect(
        () => AccessibleSurface(
          excludeSemantics: true,
          semanticLabel: '',
          onTap: () {},
          child: const Icon(Icons.play_arrow),
        ),
        throwsAssertionError,
      );
    });
  });

  group('LabeledSwitchRow', () {
    testWidgets(
      'exposes one merged semantic toggle node with visible label, subtitle, and toggled state',
      (tester) async {
        final handle = tester.ensureSemantics();
        var value = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => LabeledSwitchRow(
                  switchKey: const Key('test_switch'),
                  label: 'Require PIN',
                  subtitle: const Text('Protects critical commands'),
                  value: value,
                  onChanged: (next) => setState(() => value = next),
                ),
              ),
            ),
          ),
        );

        final size = tester.getSize(find.byType(LabeledSwitchRow));
        expect(size.height, greaterThanOrEqualTo(48.0));

        final before = tester.getSemantics(find.byType(LabeledSwitchRow));
        expect(before.label, contains('Require PIN'));
        expect(before.label, contains('Protects critical commands'));
        expect(before.flagsCollection.isToggled, Tristate.isFalse);

        await tester.tap(find.byKey(const Key('test_switch')));
        await tester.pumpAndSettle();

        final after = tester.getSemantics(find.byType(LabeledSwitchRow));
        expect(after.flagsCollection.isToggled, Tristate.isTrue);
        handle.dispose();
      },
    );

    test('asserts non-empty label', () {
      expect(
        () => LabeledSwitchRow(label: '', value: false, onChanged: (_) {}),
        throwsAssertionError,
      );
    });
  });

  group('LabeledTextField', () {
    testWidgets('exposes non-empty labelText and hintText in semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LabeledTextField(
              fieldKey: Key('test_labeled_field'),
              labelText: 'PC Name',
              hintText: 'e.g. Living Room Laptop',
            ),
          ),
        ),
      );

      final field = tester.widget<TextField>(
        find.byKey(const Key('test_labeled_field')),
      );
      expect(field.decoration?.labelText, 'PC Name');
      expect(field.decoration?.hintText, 'e.g. Living Room Laptop');

      final editable = find.descendant(
        of: find.byKey(const Key('test_labeled_field')),
        matching: find.byType(EditableText),
      );
      expect(
        tester.getSemantics(editable),
        matchesSemantics(
          label: 'PC Name',
          isTextField: true,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasFocusAction: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });

    testWidgets(
      'forwards autocorrect, enableSuggestions, and enableIMEPersonalizedLearning',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  LabeledTextField(
                    fieldKey: Key('default_ime_field'),
                    labelText: 'Default IME',
                  ),
                  LabeledTextField(
                    fieldKey: Key('disabled_ime_field'),
                    labelText: 'Live Input',
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                  ),
                ],
              ),
            ),
          ),
        );

        final defaultField = tester.widget<TextField>(
          find.byKey(const Key('default_ime_field')),
        );
        expect(defaultField.autocorrect, isTrue);
        expect(defaultField.enableSuggestions, isTrue);
        expect(defaultField.enableIMEPersonalizedLearning, isTrue);

        final disabledField = tester.widget<TextField>(
          find.byKey(const Key('disabled_ime_field')),
        );
        expect(disabledField.autocorrect, isFalse);
        expect(disabledField.enableSuggestions, isFalse);
        expect(disabledField.enableIMEPersonalizedLearning, isFalse);
      },
    );

    test('asserts non-empty labelText or semanticLabel', () {
      expect(() => LabeledTextField(), throwsAssertionError);
      expect(() => LabeledTextField(labelText: ''), throwsAssertionError);
    });
  });

  group('LabeledDropdownFormField', () {
    testWidgets(
      'exposes labelText, semanticLabel, and updates selected value',
      (tester) async {
        final handle = tester.ensureSemantics();
        String selected = 'FullControl';

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) =>
                    LabeledDropdownFormField<String>(
                      fieldKey: const Key('test_labeled_dropdown'),
                      initialValue: selected,
                      labelText: 'Device permission',
                      semanticLabel: 'Device permission for Pixel 9',
                      items: const [
                        DropdownMenuItem(
                          value: 'FullControl',
                          child: Text('FullControl'),
                        ),
                        DropdownMenuItem(
                          value: 'ViewerOnly',
                          child: Text('ViewerOnly'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => selected = value);
                        }
                      },
                    ),
              ),
            ),
          ),
        );

        final dropdown = tester.widget<DropdownButtonFormField<String>>(
          find.byKey(const Key('test_labeled_dropdown')),
        );
        expect(dropdown.decoration.labelText, 'Device permission');

        final semantics = tester.getSemantics(
          find.byType(LabeledDropdownFormField<String>),
        );
        expect(semantics.label, contains('Device permission for Pixel 9'));

        await tester.tap(find.byKey(const Key('test_labeled_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('ViewerOnly').last);
        await tester.pumpAndSettle();

        expect(selected, 'ViewerOnly');
        handle.dispose();
      },
    );

    test('asserts non-empty labelText or semanticLabel', () {
      expect(
        () => LabeledDropdownFormField<String>(
          items: const [],
          onChanged: (_) {},
        ),
        throwsAssertionError,
      );
      expect(
        () => LabeledDropdownFormField<String>(
          labelText: '',
          semanticLabel: '',
          items: const [],
          onChanged: (_) {},
        ),
        throwsAssertionError,
      );
    });

    testWidgets('asserts on whitespace-only labels when built', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LabeledDropdownFormField<String>(
              labelText: '   ',
              items: const [],
              onChanged: (_) {},
            ),
          ),
        ),
      );

      expect(tester.takeException(), isA<AssertionError>());
    });
  });

  group('Migrated icon, swatch, selectable, and input controls', () {
    testWidgets(
      'IconLibraryPicker and ColorRow expose localized names, tooltips, button roles, and selected states',
      (tester) async {
        final handle = tester.ensureSemantics();
        AppLanguage.choice.value = 'en';
        String? selectedIcon = 'play';
        Color selectedColor = ColorRow.palette[2]; // blue

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: StatefulBuilder(
                  builder: (context, setState) => Column(
                    children: [
                      IconLibraryPicker(
                        selectedBuiltIn: selectedIcon,
                        onSelectBuiltIn: (icon) =>
                            setState(() => selectedIcon = icon),
                        onSelectBase64: (_) {},
                      ),
                      ColorRow(
                        selected: selectedColor,
                        onSelect: (color) =>
                            setState(() => selectedColor = color),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        expect(buttonIconLabel('play'), 'Play');
        expect(
          find.byWidgetPredicate((w) => w is Tooltip && w.message == 'No icon'),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == 'Play icon',
          ),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == 'Blue color',
          ),
          findsOneWidget,
        );

        final playSemantics = tester.getSemantics(
          find.bySemanticsLabel('Play icon'),
        );
        expect(playSemantics.flagsCollection.isButton, isTrue);
        expect(playSemantics.flagsCollection.isSelected, Tristate.isTrue);

        final pauseSemantics = tester.getSemantics(
          find.bySemanticsLabel('Pause icon'),
        );
        expect(pauseSemantics.flagsCollection.isButton, isTrue);
        expect(pauseSemantics.flagsCollection.isSelected, Tristate.isFalse);

        await tester.tap(find.bySemanticsLabel('Pause icon'));
        await tester.pump();
        expect(
          tester
              .getSemantics(find.bySemanticsLabel('Pause icon'))
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );

        final blueSemantics = tester.getSemantics(
          find.bySemanticsLabel('Blue color'),
        );
        expect(blueSemantics.flagsCollection.isButton, isTrue);
        expect(blueSemantics.flagsCollection.isSelected, Tristate.isTrue);

        final redSemantics = tester.getSemantics(
          find.bySemanticsLabel('Red color'),
        );
        expect(redSemantics.flagsCollection.isButton, isTrue);
        expect(redSemantics.flagsCollection.isSelected, Tristate.isFalse);

        await tester.tap(find.bySemanticsLabel('Red color'));
        await tester.pump();
        expect(
          tester
              .getSemantics(find.bySemanticsLabel('Red color'))
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
        handle.dispose();
      },
    );

    testWidgets(
      'PcDashboardCard exposes isSelected on PC target cards while preserving child status semantics',
      (tester) async {
        final handle = tester.ensureSemantics();
        AppLanguage.choice.value = 'en';

        final primaryConn = SignalRService()
          ..connectionStatus.value = 'Connected';
        final secondaryConn = SignalRService()
          ..connectionStatus.value = 'Disconnected';
        const pcOne = SavedPc(
          id: 'pc-1',
          name: 'Desktop',
          ip: '192.168.0.10',
          port: '4787',
        );
        const pcTwo = SavedPc(
          id: 'pc-2',
          name: 'Notebook',
          ip: '192.168.0.11',
          port: '4787',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PcDashboardCard(
                primaryPc: pcOne,
                secondaryPc: pcTwo,
                primaryConnection: primaryConn,
                secondaryConnection: secondaryConn,
                targetPcId: pcOne.id,
                onTargetSelected: (_) {},
              ),
            ),
          ),
        );

        final pc1 = tester.getSemantics(
          find.byKey(const ValueKey('pc-target-pc-1')),
        );
        final pc2 = tester.getSemantics(
          find.byKey(const ValueKey('pc-target-pc-2')),
        );

        expect(pc1.flagsCollection.isSelected, Tristate.isTrue);
        expect(pc2.flagsCollection.isSelected, Tristate.isFalse);
        handle.dispose();
      },
    );

    testWidgets(
      'BiometricGuardService PIN dialog exposes localized labelText and hintText',
      (tester) async {
        final handle = tester.ensureSemantics();
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        AppLanguage.choice.value = 'en';

        final guard = BiometricGuardService(
          secureStorage: const FlutterSecureStorage(),
          prefsProvider: SharedPreferences.getInstance,
        );
        await guard.setPin('7391');
        await guard.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    guard.confirmCriticalAction(
                      context,
                      actionTitle: 'Shutdown PC',
                    );
                  },
                  child: const Text('Trigger'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pumpAndSettle();

        final pinField = tester.widget<TextField>(
          find.byKey(const Key('field_pin_verify')),
        );
        expect(pinField.decoration?.labelText, '4-digit PIN');
        expect(pinField.decoration?.hintText, 'Enter 4 digits');

        final pinEditable = find.descendant(
          of: find.byKey(const Key('field_pin_verify')),
          matching: find.byType(EditableText),
        );
        final pinSemantics = tester.getSemantics(pinEditable);
        expect(pinSemantics.label, contains('4-digit PIN'));
        expect(pinSemantics.flagsCollection.isTextField, isTrue);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        handle.dispose();
      },
    );
  });

  group('AccessibleSectionHeader', () {
    testWidgets(
      'exposes isHeader semantics with default heading levels per variant',
      (tester) async {
        final handle = tester.ensureSemantics();

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AccessibleSectionHeader.section(title: 'Layout'),
                  AccessibleSectionHeader.sheet(
                    title: 'Connection Diagnostics',
                  ),
                  AccessibleSectionHeader.card(title: 'Temperature History'),
                  AccessibleSectionHeader.card(
                    title: 'Subgroup',
                    headingLevel: 4,
                  ),
                ],
              ),
            ),
          ),
        );

        final sectionNode = tester.getSemantics(find.text('Layout'));
        expect(sectionNode, matchesSemantics(label: 'Layout', isHeader: true));
        expect(sectionNode.getSemanticsData().headingLevel, 2);

        final sheetNode = tester.getSemantics(
          find.text('Connection Diagnostics'),
        );
        expect(
          sheetNode,
          matchesSemantics(label: 'Connection Diagnostics', isHeader: true),
        );
        expect(sheetNode.getSemanticsData().headingLevel, 2);

        final cardNode = tester.getSemantics(find.text('Temperature History'));
        expect(
          cardNode,
          matchesSemantics(label: 'Temperature History', isHeader: true),
        );
        expect(cardNode.getSemanticsData().headingLevel, 3);

        final customNode = tester.getSemantics(find.text('Subgroup'));
        expect(customNode, matchesSemantics(label: 'Subgroup', isHeader: true));
        expect(customNode.getSemanticsData().headingLevel, 4);

        handle.dispose();
      },
    );

    testWidgets(
      'excludes decorative leading icon, keeps eyebrow/subtitle non-header, and keeps trailing button separate',
      (tester) async {
        final handle = tester.ensureSemantics();
        var trailingTapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AccessibleSectionHeader.sheet(
                leading: const Icon(
                  Icons.troubleshoot,
                  semanticLabel: 'Decorative icon',
                ),
                eyebrow: 'Confirm execution',
                title: 'Morning Routine',
                subtitle: 'Runs 3 steps',
                trailing: AccessibleIconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Close sheet',
                  onPressed: () => trailingTapped = true,
                ),
              ),
            ),
          ),
        );

        // Leading decorative icon is excluded from semantics.
        expect(find.bySemanticsLabel('Decorative icon'), findsNothing);

        // Only the title exposes isHeader: true.
        final titleNode = tester.getSemantics(find.text('Morning Routine'));
        expect(
          titleNode,
          matchesSemantics(label: 'Morning Routine', isHeader: true),
        );
        expect(titleNode.getSemanticsData().headingLevel, 2);

        final eyebrowNode = tester.getSemantics(find.text('Confirm execution'));
        expect(
          eyebrowNode.getSemanticsData().flagsCollection.isHeader,
          isFalse,
        );

        final subtitleNode = tester.getSemantics(find.text('Runs 3 steps'));
        expect(
          subtitleNode.getSemanticsData().flagsCollection.isHeader,
          isFalse,
        );

        // Trailing button remains an independent focusable button outside header.
        final closeFinder = find.byType(AccessibleIconButton);
        final closeNode = tester.getSemantics(closeFinder);
        expect(
          closeNode,
          matchesSemantics(
            label: 'Close sheet',
            isButton: true,
            isEnabled: true,
            hasEnabledState: true,
            isFocusable: true,
            hasFocusAction: true,
            hasTapAction: true,
          ),
        );
        expect(closeNode.getSemanticsData().flagsCollection.isHeader, isFalse);

        await tester.tap(closeFinder);
        expect(trailingTapped, isTrue);

        handle.dispose();
      },
    );

    test('asserts valid headingLevel range 1..6', () {
      expect(
        () => AccessibleSectionHeader.section(title: 'Bad', headingLevel: 0),
        throwsAssertionError,
      );
      expect(
        () => AccessibleSectionHeader.card(title: 'Bad', headingLevel: 7),
        throwsAssertionError,
      );
    });

    testWidgets(
      'migrated AppearanceSettingsPage exposes heading semantics on section headers',
      (tester) async {
        final handle = tester.ensureSemantics();
        AppLanguage.choice.value = 'pt';

        await tester.pumpWidget(
          const MaterialApp(home: AppearanceSettingsPage()),
        );

        for (final label in ['IDIOMA', 'LAYOUT']) {
          final node = tester.getSemantics(find.text(label));
          expect(node, matchesSemantics(label: label, isHeader: true));
          expect(node.getSemanticsData().headingLevel, 2);
        }

        handle.dispose();
      },
    );

    testWidgets(
      'migrated cards and sheets expose heading semantics with separate trailing buttons',
      (tester) async {
        final handle = tester.ensureSemantics();
        AppLanguage.choice.value = 'pt';

        final stats = SystemStats(
          cpuUsage: 40,
          ramUsage: 60,
          ramTotal: 16384,
          ramAvailable: 6553,
          cpuTempC: 62,
          gpuTempC: 55,
          history: [
            MetricSample(
              timestampUtc: DateTime.utc(2026, 5, 1, 10, 0),
              cpu: 35,
              ram: 58,
              cpuTempC: 60,
              gpuTempC: 53,
            ),
            MetricSample(
              timestampUtc: DateTime.utc(2026, 5, 1, 10, 1),
              cpu: 40,
              ram: 60,
              cpuTempC: 62,
              gpuTempC: 55,
            ),
          ],
        );

        const routine = RoutineDefinitionData(
          id: 'r1',
          name: 'Modo Stream',
          description: 'Abre OBS e ajusta luzes',
          steps: [],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    StatusTempHistoryCard(stats: stats),
                    StatusHistorySparklineCard(stats: stats),
                    const PcRoutinesCard(client: null),
                    PcSwitcherModal(
                      savedPcs: const [],
                      currentPc: null,
                      onClose: () {},
                      onSelectPc: (_) async {},
                      onManagePcs: () {},
                    ),
                    const RoutineConfirmationSheet(
                      routine: routine,
                      pinGuardEnabled: false,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Card titles expose level-3 heading semantics.
        final tempNode = tester.getSemantics(
          find.text('Histórico de Temperatura (60s)'),
        );
        expect(
          tempNode,
          matchesSemantics(
            label: 'Histórico de Temperatura (60s)',
            isHeader: true,
          ),
        );
        expect(tempNode.getSemanticsData().headingLevel, 3);

        final loadNode = tester.getSemantics(
          find.text('Histórico de Carga (60s)'),
        );
        expect(
          loadNode,
          matchesSemantics(label: 'Histórico de Carga (60s)', isHeader: true),
        );
        expect(loadNode.getSemanticsData().headingLevel, 3);

        final routinesNode = tester.getSemantics(find.text('Rotinas do PC'));
        expect(
          routinesNode,
          matchesSemantics(label: 'Rotinas do PC', isHeader: true),
        );
        expect(routinesNode.getSemanticsData().headingLevel, 3);

        final newRoutineBtn = tester.getSemantics(
          find.byKey(const Key('btn_new_routine')),
        );
        expect(
          newRoutineBtn.getSemanticsData().flagsCollection.isButton,
          isTrue,
        );
        expect(
          newRoutineBtn.getSemanticsData().flagsCollection.isHeader,
          isFalse,
        );

        // Sheet titles expose level-2 heading semantics and keep trailing buttons separate.
        final switcherNode = tester.getSemantics(
          find.text('Computadores Pareados'),
        );
        expect(
          switcherNode,
          matchesSemantics(label: 'Computadores Pareados', isHeader: true),
        );
        expect(switcherNode.getSemanticsData().headingLevel, 2);

        final closeBtn = tester.getSemantics(
          find.descendant(
            of: find.byType(PcSwitcherModal),
            matching: find.byType(AccessibleIconButton),
          ),
        );
        expect(closeBtn.getSemanticsData().flagsCollection.isButton, isTrue);
        expect(closeBtn.getSemanticsData().flagsCollection.isHeader, isFalse);

        // RoutineConfirmationSheet keeps eyebrow non-header and routine.name as level-2 heading.
        await tester.ensureVisible(find.text('Modo Stream'));
        await tester.pump();
        final eyebrowNode = tester.getSemantics(
          find.text('Confirmar execução'),
        );
        expect(
          eyebrowNode.getSemanticsData().flagsCollection.isHeader,
          isFalse,
        );

        final routineTitleNode = tester.getSemantics(find.text('Modo Stream'));
        expect(
          routineTitleNode,
          matchesSemantics(label: 'Modo Stream', isHeader: true),
        );
        expect(routineTitleNode.getSemanticsData().headingLevel, 2);

        handle.dispose();
      },
    );
  });
}
