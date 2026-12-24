import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/home_page.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/stream_deck/deck_shortcut_sync.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _RecordingNotificationAdapter implements NotificationPlatformAdapter {
  final List<({String title, String body, String? payload})> shown = [];

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload)
    onNotificationAction,
  }) async {}

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> show({
    required int id,
    required String channelId,
    required String channelName,
    required String channelDescription,
    required String title,
    required String body,
    bool highImportance = false,
    String? payload,
    bool ongoing = false,
    bool silent = false,
    List<NotificationActionItem> actions = const [],
  }) async {
    shown.add((title: title, body: body, payload: payload));
  }

  @override
  Future<void> cancel(int id) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testPc = SavedPc(
    id: 'pc-workstation',
    name: 'Workstation PC',
    ip: '192.168.1.50',
    port: '5001',
    apiKey: 'secret-key',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DeckShortcutSyncStore', () {
    test(
      'builds lightweight snapshot omitting base64 images and UI-only buttons',
      () {
        final profiles = [
          DeckProfile(
            id: 'work',
            name: 'Work Profile',
            isDefault: true,
            backgroundImageBase64: 'HUGE_PROFILE_BASE64_PAYLOAD',
            buttons: [
              DeckButton(
                id: 'mute_mic',
                row: 0,
                column: 0,
                label: 'Mute Mic',
                iconName: 'mic_off',
                iconBase64: 'HUGE_BUTTON_ICON_BASE64',
                activeIconBase64: 'HUGE_ACTIVE_ICON_BASE64',
                toggle: true,
                activeLabel: 'Muted',
                activeIconName: 'mic_off',
                action: DeckAction(
                  type: 'audio',
                  parameters: {'action': 'mute'},
                ),
              ),
              DeckButton(
                id: 'toggle_only',
                row: 0,
                column: 1,
                label: 'Focus Mode',
                toggle: true,
              ),
              DeckButton(
                id: 'folder_nav',
                row: 0,
                column: 2,
                label: 'Open Folder',
                action: DeckAction(
                  type: 'open_profile',
                  parameters: {'profileId': 'sub'},
                ),
              ),
              DeckButton(
                id: 'back_nav',
                row: 0,
                column: 3,
                label: 'Back',
                action: DeckAction(type: 'back', parameters: const {}),
              ),
              DeckButton(
                id: '',
                row: 1,
                column: 0,
                label: 'Empty',
                action: DeckAction(type: 'media', parameters: const {}),
              ),
            ],
          ),
        ];

        final snapshot = DeckShortcutSyncStore.buildCompactSnapshot(
          profiles,
          pcId: testPc.id,
          pcName: testPc.name,
        );

        expect(snapshot['pcId'], 'pc-workstation');
        expect(snapshot['pcName'], 'Workstation PC');
        final syncedProfiles =
            snapshot['profiles'] as List<Map<String, dynamic>>;
        expect(syncedProfiles, hasLength(1));

        final work = syncedProfiles.first;
        expect(work['id'], 'work');
        expect(work['name'], 'Work Profile');
        expect(work.containsKey('backgroundImageBase64'), isFalse);

        final syncedButtons = work['buttons'] as List<Map<String, dynamic>>;
        expect(syncedButtons.map((b) => b['id']), ['mute_mic', 'toggle_only']);

        final mute = syncedButtons.first;
        expect(mute['label'], 'Mute Mic');
        expect(mute['toggle'], isTrue);
        expect(mute['iconName'], 'mic_off');
        expect(mute['activeLabel'], 'Muted');
        expect(mute.containsKey('iconBase64'), isFalse);
        expect(mute.containsKey('activeIconBase64'), isFalse);
      },
    );

    test(
      'invokes syncDeckCatalog on command/android_shortcuts channel',
      () async {
        const channel = MethodChannel('command/android_shortcuts_test');
        MethodCall? recordedCall;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              recordedCall = call;
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        await DeckShortcutSyncStore.syncProfiles(
          [
            DeckProfile(
              id: 'p1',
              name: 'Main',
              buttons: [
                DeckButton(
                  id: 'b1',
                  row: 0,
                  column: 0,
                  label: 'Play / Pause',
                  iconName: 'play_arrow',
                  action: DeckAction(
                    type: 'media',
                    parameters: const {'command': 'play_pause'},
                  ),
                ),
              ],
            ),
          ],
          pcId: testPc.id,
          pcName: testPc.name,
          channel: channel,
          forcePlatform: true,
        );

        expect(recordedCall, isNotNull);
        expect(recordedCall!.method, 'syncDeckCatalog');
        final args = Map<String, dynamic>.from(recordedCall!.arguments as Map);
        expect(args['pcName'], 'Workstation PC');
        expect((args['profiles'] as List), hasLength(1));
      },
    );
  });

  group('BackgroundActionExecutor deck_button', () {
    test('executes non-sensitive deck button with confirmed: false', () async {
      final client = _MockCommandClient();
      when(
        () => client.pressButton('work', 'play_pause', confirmed: false),
      ).thenAnswer((_) async {});

      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => testPc,
        clientFactory: (_) => client,
        isPinGuardEnabled: () async => false,
      );

      final result = await executor.execute(
        'deck_button',
        profileId: 'work',
        buttonId: 'play_pause',
      );

      expect(result.ok, isTrue);
      expect(result.requiresForeground, isFalse);
      verify(
        () => client.pressButton('work', 'play_pause', confirmed: false),
      ).called(1);
    });

    test(
      'blocks execution before calling PC when PIN guard is enabled',
      () async {
        final client = _MockCommandClient();
        final adapter = _RecordingNotificationAdapter();
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: false);

        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => testPc,
          clientFactory: (_) => client,
          notificationService: notifications,
          isPinGuardEnabled: () async => true,
        );

        final result = await executor.execute(
          'deck_button',
          profileId: 'work',
          buttonId: 'mute_mic',
        );

        expect(result.ok, isFalse);
        expect(result.requiresForeground, isTrue);
        expect(result.errorCode, 'pin_guard_enabled');
        expect(
          result.launchUri,
          'command://shortcut/deck_button?profileId=work&buttonId=mute_mic',
        );
        verifyNever(
          () => client.pressButton(
            any(),
            any(),
            confirmed: any(named: 'confirmed'),
          ),
        );
        expect(adapter.shown, hasLength(1));
        expect(adapter.shown.single.payload, result.launchUri);
      },
    );

    test(
      'returns requiresForeground on HTTP 409 CONFIRMATION_REQUIRED',
      () async {
        final client = _MockCommandClient();
        final adapter = _RecordingNotificationAdapter();
        final notifications = MobileNotificationService(adapter: adapter);
        await notifications.initialize(requestPermission: false);

        when(
          () => client.pressButton('work', 'shutdown_pc', confirmed: false),
        ).thenThrow(
          DioException(
            requestOptions: RequestOptions(path: '/api/StreamDeck/press'),
            response: Response(
              requestOptions: RequestOptions(path: '/api/StreamDeck/press'),
              statusCode: 409,
              data: {
                'errorCode': 'CONFIRMATION_REQUIRED',
                'error': 'Confirmation required',
              },
            ),
            type: DioExceptionType.badResponse,
          ),
        );

        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => testPc,
          clientFactory: (_) => client,
          notificationService: notifications,
          isPinGuardEnabled: () async => false,
        );

        final result = await executor.execute(
          'deck_button',
          profileId: 'work',
          buttonId: 'shutdown_pc',
          suppressForegroundNotification: true,
        );

        expect(result.ok, isFalse);
        expect(result.requiresForeground, isTrue);
        expect(result.errorCode, 'confirmation_required');
        expect(
          result.launchUri,
          'command://shortcut/deck_button?profileId=work&buttonId=shutdown_pc',
        );
        expect(adapter.shown, isEmpty);
      },
    );

    test('returns requiresForeground on HTTP 409 APP_NOT_FOUND', () async {
      final client = _MockCommandClient();
      when(
        () => client.pressButton('work', 'open_app', confirmed: false),
      ).thenThrow(
        DioException(
          requestOptions: RequestOptions(path: '/api/StreamDeck/press'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/StreamDeck/press'),
            statusCode: 409,
            data: {'errorCode': 'APP_NOT_FOUND'},
          ),
          type: DioExceptionType.badResponse,
        ),
      );

      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => testPc,
        clientFactory: (_) => client,
        isPinGuardEnabled: () async => false,
      );

      final result = await executor.execute(
        'deck_button',
        profileId: 'work',
        buttonId: 'open_app',
        suppressForegroundNotification: true,
      );

      expect(result.ok, isFalse);
      expect(result.requiresForeground, isTrue);
      expect(result.errorCode, 'app_not_found');
      expect(
        result.launchUri,
        'command://shortcut/deck_button?profileId=work&buttonId=open_app',
      );
    });

    test('handles HTTP 404 stale button without crashing', () async {
      final client = _MockCommandClient();
      when(
        () => client.pressButton('work', 'deleted_btn', confirmed: false),
      ).thenThrow(
        DioException(
          requestOptions: RequestOptions(path: '/api/StreamDeck/press'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/StreamDeck/press'),
            statusCode: 404,
          ),
          type: DioExceptionType.badResponse,
        ),
      );

      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => testPc,
        clientFactory: (_) => client,
        isPinGuardEnabled: () async => false,
      );

      final result = await executor.execute(
        'deck_button',
        profileId: 'work',
        buttonId: 'deleted_btn',
      );

      expect(result.ok, isFalse);
      expect(result.requiresForeground, isFalse);
      expect(result.errorCode, 'deck_button_not_found');
    });

    test('rejects missing profileId or buttonId gracefully', () async {
      final client = _MockCommandClient();
      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => testPc,
        clientFactory: (_) => client,
        isPinGuardEnabled: () async => false,
      );

      final result = await executor.execute('deck_button', profileId: 'work');
      expect(result.ok, isFalse);
      expect(result.errorCode, 'invalid_deck_button');
    });
  });

  group('Deck button deep link routing', () {
    test(
      'builds and parses command://shortcut/deck_button URI and routes to Deck tab',
      () {
        final uri = MobileNotificationService.deckButtonPayload(
          profileId: 'work_profile',
          buttonId: 'btn_lock_pc',
        );
        expect(
          uri,
          'command://shortcut/deck_button?profileId=work_profile&buttonId=btn_lock_pc',
        );

        final parsed = parseShortcutUri(uri);
        expect(parsed, isNotNull);
        expect(parsed!.action, AndroidShortcutAction.deckButton);
        expect(parsed.profileId, 'work_profile');
        expect(parsed.buttonId, 'btn_lock_pc');
        expect(
          HomePage.tabIndexForShortcut(AndroidShortcutAction.deckButton),
          2,
        );
      },
    );
  });
}
