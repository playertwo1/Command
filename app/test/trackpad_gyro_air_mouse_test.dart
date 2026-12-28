import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:command/src/remote_input/trackpad_settings.dart';
import 'package:command/src/remote_input/trackpad_settings_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGyroTrackpadClient extends CommandClient {
  _FakeGyroTrackpadClient() : super(baseUrl: 'https://test.deck');

  final List<({double dx, double dy})> moves = [];

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    return RemoteControlSessionInfo(
      sessionId: 'sess-gyro',
      deviceId: deviceId ?? 'dev-gyro',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {}

  @override
  Future<void> sendMouseMove(double dx, double dy, {String? deviceId}) async {
    moves.add((dx: dx, dy: dy));
  }
}

void main() {
  const pc = SavedPc(
    id: 'pc-gyro',
    name: 'Desktop Gyro',
    ip: '192.168.1.10',
    port: '4787',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'TrackpadSettingsSheet hides air-mouse controls when gyro unavailable and shows slider when enabled',
    (tester) async {
      TrackpadSettings latest = TrackpadSettings.defaults;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrackpadSettingsSheet(
              initialSettings: latest,
              gyroAvailable: false,
              onChanged: (s) => latest = s,
              onReset: () async {},
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('trackpad-gyro-mouse-switch')), findsNothing);
      expect(
        find.byKey(const Key('trackpad-gyro-sensitivity-slider')),
        findsNothing,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrackpadSettingsSheet(
              initialSettings: latest,
              gyroAvailable: true,
              onChanged: (s) => latest = s,
              onReset: () async {},
            ),
          ),
        ),
      );
      expect(
        find.byKey(const Key('trackpad-gyro-mouse-switch')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('trackpad-gyro-sensitivity-slider')),
        findsNothing,
      );

      await tester.tap(find.byKey(const Key('trackpad-gyro-mouse-switch')));
      await tester.pumpAndSettle();
      expect(latest.gyroMouseEnabled, isTrue);
      expect(
        find.byKey(const Key('trackpad-gyro-sensitivity-slider')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TrackpadPage streams gyro deltas when enabled, pauses on touch, and stops on background',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        TrackpadSettingsStore.gyroMouseEnabledKey: true,
        TrackpadSettingsStore.gyroSensitivityKey: 1.5,
      });

      final client = _FakeGyroTrackpadClient();
      StreamController<GyroscopeEvent> gyroStream =
          StreamController<GyroscopeEvent>.broadcast();
      addTearDown(() => gyroStream.close());

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [trackpadRouteObserver],
          home: TrackpadPage(
            client: client,
            initialPc: pc,
            availablePcs: const [pc],
            initialGyroAvailability: true,
            checkHardwareGyroscope: () async => true,
            gyroStreamFactory: () => gyroStream.stream,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final t0 = DateTime(2026, 12, 28, 12, 0, 0);
      gyroStream.add(GyroscopeEvent(-0.5, -0.5, 0.0, t0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(client.moves, isNotEmpty);

      final countBeforeTouch = client.moves.length;
      final padCenter = tester.getCenter(find.byType(TrackpadPage));
      final gesture = await tester.startGesture(padCenter);
      await tester.pump();

      gyroStream.add(
        GyroscopeEvent(
          -0.6,
          -0.6,
          0.0,
          t0.add(const Duration(milliseconds: 20)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(client.moves.length, countBeforeTouch);

      await gesture.up();
      await tester.pump();

      gyroStream.add(
        GyroscopeEvent(
          -0.6,
          -0.6,
          0.0,
          t0.add(const Duration(milliseconds: 40)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(client.moves.length, greaterThan(countBeforeTouch));

      final countBeforePause = client.moves.length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      gyroStream.add(
        GyroscopeEvent(
          -0.6,
          -0.6,
          0.0,
          t0.add(const Duration(milliseconds: 60)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(client.moves.length, countBeforePause);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    },
  );
}
