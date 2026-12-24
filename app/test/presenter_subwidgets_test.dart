import 'package:command/src/remote_input/presenter_options_sheet.dart';
import 'package:command/src/remote_input/presenter_pointer_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  group('PresenterOptionsSheet', () {
    testWidgets(
      'updates switches immediately, invokes callbacks, and hides volume switch off-Android',
      (tester) async {
        bool? lastMotion;
        bool? lastVolume;
        var closed = false;

        await tester.pumpWidget(
          _wrap(
            PresenterOptionsSheet(
              isAndroid: true,
              motionPointerEnabled: true,
              volumeKeysNavigateSlides: true,
              onMotionPointerChanged: (v) => lastMotion = v,
              onVolumeKeysChanged: (v) => lastVolume = v,
              onClose: () => closed = true,
            ),
          ),
        );

        final motionSwitch = find.byKey(
          const Key('presenter-option-motion-switch'),
        );
        final volumeSwitch = find.byKey(
          const Key('presenter-option-volume-switch'),
        );
        expect(motionSwitch, findsOneWidget);
        expect(volumeSwitch, findsOneWidget);
        expect(tester.widget<Switch>(motionSwitch).value, isTrue);
        expect(tester.widget<Switch>(volumeSwitch).value, isTrue);

        await tester.tap(motionSwitch);
        await tester.pump();
        expect(lastMotion, isFalse);
        expect(tester.widget<Switch>(motionSwitch).value, isFalse);

        await tester.tap(volumeSwitch);
        await tester.pump();
        expect(lastVolume, isFalse);
        expect(tester.widget<Switch>(volumeSwitch).value, isFalse);

        await tester.tap(find.byKey(const Key('presenter-options-close')));
        expect(closed, isTrue);

        // Non-Android hides volume-key toggle.
        await tester.pumpWidget(
          _wrap(
            PresenterOptionsSheet(
              isAndroid: false,
              motionPointerEnabled: false,
              volumeKeysNavigateSlides: false,
              onMotionPointerChanged: (_) {},
              onVolumeKeysChanged: (_) {},
              onClose: () {},
            ),
          ),
        );
        expect(volumeSwitch, findsNothing);
      },
    );
  });

  group('PresenterGyroPointerButton', () {
    testWidgets('short tap toggles pointing on and second tap stops it', (
      tester,
    ) async {
      var isPointing = false;
      var starts = 0;
      var stops = 0;

      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => PresenterGyroPointerButton(
              enabled: true,
              isPointing: isPointing,
              accent: Colors.blue,
              onStartPointing: () {
                starts++;
                setState(() => isPointing = true);
              },
              onStopPointing: () {
                stops++;
                setState(() => isPointing = false);
              },
            ),
          ),
        ),
      );

      final button = find.byType(PresenterGyroPointerButton);
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 50));
      expect(starts, 1);
      expect(stops, 0);
      expect(isPointing, isTrue);

      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 50));
      expect(starts, 1);
      expect(stops, 1);
      expect(isPointing, isFalse);
    });

    testWidgets(
      'holding past holdThreshold stops pointing automatically on release',
      (tester) async {
        var isPointing = false;
        var starts = 0;
        var stops = 0;

        await tester.pumpWidget(
          _wrap(
            StatefulBuilder(
              builder: (context, setState) => PresenterGyroPointerButton(
                enabled: true,
                isPointing: isPointing,
                accent: Colors.blue,
                onStartPointing: () {
                  starts++;
                  setState(() => isPointing = true);
                },
                onStopPointing: () {
                  stops++;
                  setState(() => isPointing = false);
                },
              ),
            ),
          ),
        );

        final center = tester.getCenter(
          find.byType(PresenterGyroPointerButton),
        );
        final gesture = await tester.startGesture(center);
        await tester.pump(
          PresenterGyroPointerButton.holdThreshold +
              const Duration(milliseconds: 50),
        );
        expect(starts, 1);
        expect(stops, 0);

        await gesture.up();
        await tester.pump();
        expect(stops, 1);
        expect(isPointing, isFalse);
      },
    );

    testWidgets('pointer cancel stops pointing started by that gesture', (
      tester,
    ) async {
      var isPointing = false;
      var stops = 0;

      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => PresenterGyroPointerButton(
              enabled: true,
              isPointing: isPointing,
              accent: Colors.blue,
              onStartPointing: () => setState(() => isPointing = true),
              onStopPointing: () {
                stops++;
                setState(() => isPointing = false);
              },
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byType(PresenterGyroPointerButton));
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 50));
      expect(isPointing, isTrue);

      await gesture.cancel();
      await tester.pump();
      expect(stops, 1);
      expect(isPointing, isFalse);
    });

    testWidgets('TalkBack semantic tap toggles pointing on and off', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        var isPointing = false;
        await tester.pumpWidget(
          _wrap(
            StatefulBuilder(
              builder: (context, setState) => PresenterGyroPointerButton(
                enabled: true,
                isPointing: isPointing,
                accent: Colors.blue,
                onStartPointing: () => setState(() => isPointing = true),
                onStopPointing: () => setState(() => isPointing = false),
              ),
            ),
          ),
        );

        final target = find.semantics.byLabel(RegExp('Ponteiro'));
        tester.semantics.tap(target);
        await tester.pump();
        expect(isPointing, isTrue);

        tester.semantics.tap(target);
        await tester.pump();
        expect(isPointing, isFalse);
      } finally {
        semantics.dispose();
      }
    });
  });
}
