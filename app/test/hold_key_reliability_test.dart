import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HoldKeyFakeClient extends CommandClient {
  _HoldKeyFakeClient({this.profiles = const []})
    : super(baseUrl: 'http://example.invalid');

  final List<DeckProfile> profiles;
  bool failNextGetProfiles = false;
  final List<(String profileId, String buttonId, String state)> keyEvents = [];

  @override
  Future<List<DeckProfile>> getProfiles() async {
    if (failNextGetProfiles) {
      throw Exception('PC offline');
    }
    return profiles;
  }

  @override
  Future<List<ActionSchema>> getActionSchema() async => const [];

  @override
  Future<void> saveLayout(int rows, int columns) async {}

  @override
  Future<void> sendKeyEvent(
    String profileId,
    String buttonId,
    String state,
  ) async {
    keyEvents.add((profileId, buttonId, state));
  }
}

void main() {
  final holdButton = DeckButton(
    id: 'btn-hold',
    label: 'Push To Talk',
    row: 0,
    column: 0,
    holdToPress: true,
    holdRepeat: true,
    action: DeckAction(type: 'hotkey', parameters: {'keys': 'space'}),
  );

  final profile = DeckProfile(
    id: 'prof-1',
    name: 'Main',
    buttons: [holdButton],
  );

  tearDown(() async {
    await GetIt.I.reset();
  });

  test(
    'SignalRService holdKey, renewHoldKey, and releaseKey return actual hub boolean',
    () async {
      final invocations = <(String, List<Object>)>[];
      var hubReturn = false;
      var connected = true;

      final sr = SignalRService(
        isConnectedOverride: () => connected,
        invokeOverride: (method, args) async {
          invocations.add((method, args));
          return hubReturn;
        },
      );

      expect(await sr.holdKey('p1', 'b1'), isFalse);
      expect(await sr.renewHoldKey('p1', 'b1'), isFalse);
      expect(await sr.releaseKey('p1', 'b1'), isFalse);

      hubReturn = true;
      expect(await sr.holdKey('p1', 'b1'), isTrue);
      expect(await sr.renewHoldKey('p1', 'b1'), isTrue);
      expect(await sr.releaseKey('p1', 'b1'), isTrue);

      connected = false;
      expect(await sr.holdKey('p1', 'b1'), isFalse);
      expect(await sr.renewHoldKey('p1', 'b1'), isFalse);
      expect(await sr.releaseKey('p1', 'b1'), isFalse);

      expect(invocations.map((e) => e.$1).toList(), [
        'HoldKey',
        'RenewHoldKey',
        'ReleaseKey',
        'HoldKey',
        'RenewHoldKey',
        'ReleaseKey',
      ]);
    },
  );

  test(
    'StreamDeckController falls back to HTTP when SignalR returns false and renews lease periodically',
    () async {
      final client = _HoldKeyFakeClient(profiles: [profile]);
      final hubCalls = <String>[];
      var hubAccepts = false;

      final sr = SignalRService(
        isConnectedOverride: () => true,
        invokeOverride: (method, args) async {
          hubCalls.add(method);
          return hubAccepts;
        },
      );

      await GetIt.I.reset();
      GetIt.I.registerSingleton<SignalRService>(sr);

      final controller = StreamDeckController(
        client: client,
        holdRenewInterval: const Duration(milliseconds: 40),
      );
      controller.profiles.value = [profile];
      controller.currentProfile.value = profile;

      await controller.holdKey(holdButton);
      expect(controller.activeHoldTimerCount, 1);
      expect(client.keyEvents, contains(('prof-1', 'btn-hold', 'down')));

      // Wait for at least one renewal tick (HTTP fallback because hubAccepts == false)
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        client.keyEvents.where((e) => e.$3 == 'renew').length,
        greaterThanOrEqualTo(1),
      );

      // Now release: hub returns false, so HTTP 'up' fallback must fire and timer must stop
      await controller.releaseKey(holdButton);
      expect(controller.activeHoldTimerCount, 0);
      expect(client.keyEvents.last, ('prof-1', 'btn-hold', 'up'));

      final renewCountAfterRelease = client.keyEvents
          .where((e) => e.$3 == 'renew')
          .length;
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(
        client.keyEvents.where((e) => e.$3 == 'renew').length,
        renewCountAfterRelease,
      );

      // Hub returns true path: no HTTP fallback
      hubAccepts = true;
      client.keyEvents.clear();
      await controller.holdKey(holdButton);
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(hubCalls, contains('RenewHoldKey'));
      expect(client.keyEvents, isEmpty);

      controller.dispose();
      expect(controller.activeHoldTimerCount, 0);
    },
  );

  testWidgets(
    'StreamDeckPage dispatches releaseKey on hold end even after flipping offline',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final client = _HoldKeyFakeClient(profiles: [profile]);
      final sr = SignalRService(
        isConnectedOverride: () => false,
        invokeOverride: (_, _) async => false,
      );

      await GetIt.I.reset();
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(sr);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StreamDeckPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Press down on the hold-to-press button
      final buttonFinder = find.text('Push To Talk');
      expect(buttonFinder, findsOneWidget);

      final gesture = await tester.startGesture(tester.getCenter(buttonFinder));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(client.keyEvents, contains(('prof-1', 'btn-hold', 'down')));

      // Trigger offline transition while finger is still held
      client.failNextGetProfiles = true;
      sr.deckUpdated.value = 1;
      await tester.pumpAndSettle();

      // Lift finger -> releaseKey must still be dispatched even while offline
      await gesture.up();
      await tester.pumpAndSettle();

      expect(client.keyEvents, contains(('prof-1', 'btn-hold', 'up')));
    },
  );
}
