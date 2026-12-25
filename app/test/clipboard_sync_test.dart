import 'dart:async';
import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/actions_clipboard_card.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/remote_input/clipboard_history_sheet.dart';
import 'package:command/src/remote_input/trackpad_keyboard_panel.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/clipboard_media_channel.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/transfers/share_text_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _FakeHttpClientAdapter implements HttpClientAdapter {
  _FakeHttpClientAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(int statusCode, Map<String, dynamic> body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('extractValidWebUrl', () {
    test('accepts http and https URLs', () {
      expect(
        extractValidWebUrl('https://example.com/path?a=1'),
        'https://example.com/path?a=1',
      );
      expect(
        extractValidWebUrl('  http://localhost:8080/status  '),
        'http://localhost:8080/status',
      );
    });

    test('rejects disallowed schemes and plain text', () {
      expect(extractValidWebUrl('file:///C:/Windows/System32/cmd.exe'), isNull);
      expect(extractValidWebUrl('ms-msdt:/id PCWDiagnostic'), isNull);
      expect(extractValidWebUrl('javascript:alert(1)'), isNull);
      expect(extractValidWebUrl('ftp://example.com/file.txt'), isNull);
      expect(extractValidWebUrl('https://example.com && calc.exe'), isNull);
      expect(extractValidWebUrl('just some plain text'), isNull);
      expect(extractValidWebUrl(''), isNull);
    });
  });

  group('CommandClient clipboard endpoints', () {
    test('getClipboardText parses text and empty states', () async {
      final dio = Dio();
      final adapter = _FakeHttpClientAdapter((options) {
        expect(options.method, 'GET');
        expect(options.path, '/api/v1/clipboard');
        return _jsonResponse(200, {
          'hasText': true,
          'text': 'Olá PC 🚀',
          'byteLength': utf8.encode('Olá PC 🚀').length,
        });
      });
      dio.httpClientAdapter = adapter;

      final client = CommandClient(baseUrl: 'https://pc.local', dio: dio);
      final payload = await client.getClipboardText();
      expect(payload.hasText, isTrue);
      expect(payload.text, 'Olá PC 🚀');
      expect(payload.byteLength, utf8.encode('Olá PC 🚀').length);
    });

    test('getClipboardText handles non-error empty clipboard', () async {
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpClientAdapter(
        (_) => _jsonResponse(200, {
          'hasText': false,
          'text': null,
          'byteLength': 0,
        }),
      );

      final client = CommandClient(baseUrl: 'https://pc.local', dio: dio);
      final payload = await client.getClipboardText();
      expect(payload.hasText, isFalse);
      expect(payload.text, isNull);
      expect(payload.byteLength, 0);
    });

    test('setClipboardText posts text and openUrl flag', () async {
      final dio = Dio();
      final adapter = _FakeHttpClientAdapter((options) {
        expect(options.method, 'POST');
        expect(options.path, '/api/v1/clipboard');
        expect(options.data, {'text': 'https://example.com', 'openUrl': true});
        return _jsonResponse(200, {
          'success': true,
          'byteLength': 19,
          'openedUrl': true,
        });
      });
      dio.httpClientAdapter = adapter;

      final client = CommandClient(baseUrl: 'https://pc.local', dio: dio);
      final res = await client.setClipboardText(
        'https://example.com',
        openUrl: true,
      );
      expect(res.success, isTrue);
      expect(res.openedUrl, isTrue);
      expect(res.byteLength, 19);
    });

    test('maps 413, 400, and 401/403 to typed ClipboardException', () async {
      for (final entry in <(int, Type)>[
        (413, ClipboardTooLargeException),
        (400, ClipboardInvalidUrlException),
        (401, ClipboardUnauthorizedException),
        (403, ClipboardUnauthorizedException),
      ]) {
        final dio = Dio();
        dio.httpClientAdapter = _FakeHttpClientAdapter(
          (_) => _jsonResponse(entry.$1, {'error': 'ERR_${entry.$1}'}),
        );
        final client = CommandClient(baseUrl: 'https://pc.local', dio: dio);
        await expectLater(
          client.setClipboardText('test'),
          throwsA(predicate((e) => e.runtimeType == entry.$2)),
        );
      }
    });
  });

  group('ShareTextSheet', () {
    late _MockCommandClient client;
    const pc = SavedPc(
      id: 'pc-1',
      name: 'Desktop Alpha',
      ip: '192.168.1.10',
      port: '4787',
    );

    setUp(() {
      client = _MockCommandClient();
    });

    testWidgets(
      'plain text > 500 chars shows Copy to PC clipboard without Open on PC',
      (tester) async {
        final longText = 'A' * 1200;
        when(
          () => client.setClipboardText(longText, openUrl: false),
        ).thenAnswer(
          (_) async =>
              ClipboardWriteResult(success: true, byteLength: longText.length),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ShareTextSheet(
                text: longText,
                client: client,
                targetPc: pc,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Destino: Desktop Alpha'), findsOneWidget);
        expect(find.byKey(const Key('share-text-open-on-pc')), findsNothing);
        expect(find.byKey(const Key('share-text-copy-to-pc')), findsOneWidget);

        await tester.tap(find.byKey(const Key('share-text-copy-to-pc')));
        await tester.pumpAndSettle();

        verify(
          () => client.setClipboardText(longText, openUrl: false),
        ).called(1);
        expect(
          find.text('Texto copiado para a área de transferência do PC!'),
          findsOneWidget,
        );
      },
    );

    testWidgets('valid https URL shows Open on PC and Copy to PC clipboard', (
      tester,
    ) async {
      const url = 'https://github.com/playertwo1/Command';
      when(() => client.setClipboardText(url, openUrl: true)).thenAnswer(
        (_) async => const ClipboardWriteResult(
          success: true,
          byteLength: 37,
          openedUrl: true,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShareTextSheet(
              text: url,
              subject: 'Command Repo',
              client: client,
              targetPc: pc,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Command Repo'), findsOneWidget);
      expect(find.byKey(const Key('share-text-open-on-pc')), findsOneWidget);
      expect(find.byKey(const Key('share-text-copy-to-pc')), findsOneWidget);

      await tester.tap(find.byKey(const Key('share-text-open-on-pc')));
      await tester.pumpAndSettle();

      verify(() => client.setClipboardText(url, openUrl: true)).called(1);
      expect(
        find.text(
          'Link aberto no navegador do PC e copiado para a área de transferência!',
        ),
        findsOneWidget,
      );
    });

    testWidgets('disables buttons when text exceeds 64 KiB UTF-8', (
      tester,
    ) async {
      final hugeText = 'x' * (kMaxClipboardUtf8Bytes + 10);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShareTextSheet(text: hugeText, client: client, targetPc: pc),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('O texto excede o limite de 64 KiB.'), findsOneWidget);
      final copyBtn = tester.widget<ElevatedButton>(
        find.byKey(const Key('share-text-copy-to-pc')),
      );
      expect(copyBtn.onPressed, isNull);
    });
  });

  group('ActionsPage & TrackpadPage explicit clipboard actions', () {
    late _MockCommandClient client;
    String? mockDeviceClipboard;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      client = _MockCommandClient();
      mockDeviceClipboard = null;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') {
              return mockDeviceClipboard == null
                  ? null
                  : <String, dynamic>{'text': mockDeviceClipboard};
            }
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>;
              mockDeviceClipboard = args['text'] as String?;
              return null;
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('ActionsPage sends and pulls clipboard text > 500 chars', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';

      final longSnippet = 'Snippet ' * 100; // 800 chars > 500
      mockDeviceClipboard = longSnippet;

      when(
        () => client.setClipboardText(longSnippet, openUrl: false),
      ).thenAnswer(
        (_) async =>
            ClipboardWriteResult(success: true, byteLength: longSnippet.length),
      );
      when(() => client.getClipboardText()).thenAnswer(
        (_) async => const ClipboardPayload(
          hasText: true,
          text: 'https://example.com/from-pc',
          byteLength: 27,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ActionsPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
            client: client,
          ),
        ),
      );
      await tester.pump();

      await tester.scrollUntilVisible(
        find.byKey(const Key('home-send-clipboard-button')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('home-send-clipboard-button')));
      await tester.pumpAndSettle();

      verify(
        () => client.setClipboardText(longSnippet, openUrl: false),
      ).called(1);
      expect(
        find.text(
          'Área de transferência enviada para o PC (${longSnippet.length} caracteres).',
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('home-pull-clipboard-button')));
      await tester.pumpAndSettle();

      verify(() => client.getClipboardText()).called(1);
      expect(mockDeviceClipboard, 'https://example.com/from-pc');
    });

    testWidgets(
      'ActionsPage reports non-error empty state when PC clipboard has no text',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';

        when(() => client.getClipboardText()).thenAnswer(
          (_) async =>
              const ClipboardPayload(hasText: false, text: null, byteLength: 0),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ActionsPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
              client: client,
            ),
          ),
        );
        await tester.pump();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home-pull-clipboard-button')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('home-pull-clipboard-button')));
        await tester.pumpAndSettle();

        expect(
          find.text('A área de transferência do PC não contém texto.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('ActionsPage shows clear message when no PC is paired', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Disconnected';

      await tester.pumpWidget(
        MaterialApp(
          home: ActionsPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pump();

      await tester.scrollUntilVisible(
        find.byKey(const Key('home-send-clipboard-button')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('home-send-clipboard-button')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.',
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'TrackpadPage sends >500 char clipboard and pulls PC clipboard',
      (tester) async {
        final longSnippet = 'Trackpad clipboard ' * 40; // 760 chars > 500
        mockDeviceClipboard = longSnippet;

        when(
          () =>
              client.startRemoteInputSession(deviceId: any(named: 'deviceId')),
        ).thenAnswer(
          (_) async => const RemoteControlSessionInfo(
            sessionId: 'sess-1',
            deviceId: 'dev-1',
            timeoutSeconds: 60,
            isActive: true,
          ),
        );
        when(
          () => client.endRemoteInputSession(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) async {});
        when(
          () => client.setClipboardText(longSnippet, openUrl: false),
        ).thenAnswer(
          (_) async => ClipboardWriteResult(
            success: true,
            byteLength: longSnippet.length,
          ),
        );
        when(() => client.getClipboardText()).thenAnswer(
          (_) async => const ClipboardPayload(
            hasText: true,
            text: 'Copied on Windows',
            byteLength: 17,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(home: TrackpadPage(client: client)),
        );
        await tester.pumpAndSettle();

        // Open keyboard panel
        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        // Send clipboard (> 500 chars)
        await tester.tap(
          find.byKey(const Key('trackpad-send-clipboard-button')),
        );
        await tester.pumpAndSettle();

        verify(
          () => client.setClipboardText(longSnippet, openUrl: false),
        ).called(1);

        // Pull PC clipboard
        await tester.tap(
          find.byKey(const Key('trackpad-pull-clipboard-button')),
        );
        await tester.pumpAndSettle();

        verify(() => client.getClipboardText()).called(1);
        expect(mockDeviceClipboard, 'Copied on Windows');
      },
    );

    testWidgets(
      'ActionsPage auto clipboard sync switch persists across restarts and gates ReceiveClipboardUpdate',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final invokedHubCalls = <(String, List<Object>)>[];
        final signalR = SignalRService(
          isConnectedOverride: () => true,
          invokeOverride: (method, args) async {
            invokedHubCalls.add((method, args));
            return null;
          },
        );
        signalR.connectionStatus.value = 'Connected';

        when(() => client.getClipboardText()).thenAnswer(
          (_) async => const ClipboardPayload(
            hasText: true,
            text: 'manual-pull-still-works',
            byteLength: 23,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ActionsPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchFinder = find.byKey(
          const Key('home-auto-clipboard-sync-switch'),
        );
        await tester.scrollUntilVisible(
          switchFinder,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        // Disabled by default
        expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

        // Incoming event while disabled does nothing
        final ignored = await signalR.handleReceiveClipboardUpdate([
          {
            'text': 'should-not-write',
            'byteLength': 16,
            'contentHash': 'hash-ignored',
            'timestampUtc': '2026-12-22T08:00:00Z',
          },
        ]);
        expect(ignored, isFalse);
        expect(mockDeviceClipboard, isNull);

        // Enable switch -> persists and notifies hub
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);
        expect(signalR.autoClipboardSyncEnabled.value, isTrue);
        expect(
          invokedHubCalls.any(
            (call) =>
                call.$1 == 'SetClipboardAutoSync' &&
                call.$2.length == 1 &&
                call.$2.first == true,
          ),
          isTrue,
        );

        // Incoming event while enabled writes to phone clipboard
        final applied = await signalR.handleReceiveClipboardUpdate([
          {
            'text': 'https://command.dev/copied-on-pc',
            'byteLength': 32,
            'contentHash': 'hash-1',
            'timestampUtc': '2026-12-22T08:00:01Z',
          },
        ]);
        expect(applied, isTrue);
        expect(mockDeviceClipboard, 'https://command.dev/copied-on-pc');

        // Simulate app restart with a fresh SignalRService instance
        final restartedSignalR = SignalRService();
        restartedSignalR.connectionStatus.value = 'Connected';
        await tester.pumpWidget(
          MaterialApp(
            home: ActionsPage(
              key: const ValueKey('restarted-actions-page'),
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: restartedSignalR,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          switchFinder,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        // Persisted as enabled across restart
        expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);
        expect(restartedSignalR.autoClipboardSyncEnabled.value, isTrue);

        // Disable switch -> stops auto clipboard writes, manual pull still works
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

        final afterDisable = await restartedSignalR
            .handleReceiveClipboardUpdate([
              {
                'text': 'should-be-blocked-after-disable',
                'byteLength': 31,
                'contentHash': 'hash-2',
                'timestampUtc': '2026-12-22T08:00:02Z',
              },
            ]);
        expect(afterDisable, isFalse);
        expect(mockDeviceClipboard, 'https://command.dev/copied-on-pc');

        await tester.tap(find.byKey(const Key('home-pull-clipboard-button')));
        await tester.pumpAndSettle();
        expect(mockDeviceClipboard, 'manual-pull-still-works');
      },
    );
  });

  group('SignalRService ReceiveClipboardUpdate', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'deduplicates consecutive identical hashes and rejects oversized payloads',
      () async {
        final written = <String>[];
        final signalR = SignalRService()
          ..clipboardWriter = (text) async => written.add(text);

        await signalR.setAutoClipboardSyncEnabled(true);

        final first = await signalR.handleReceiveClipboardUpdate([
          {
            'text': 'hello from PC',
            'byteLength': 13,
            'contentHash': 'abc123',
            'timestampUtc': '2026-12-22T08:00:00Z',
          },
        ]);
        expect(first, isTrue);
        expect(written, ['hello from PC']);

        // Consecutive duplicate hash is skipped
        final duplicate = await signalR.handleReceiveClipboardUpdate([
          {
            'text': 'hello from PC',
            'byteLength': 13,
            'contentHash': 'ABC123',
            'timestampUtc': '2026-12-22T08:00:01Z',
          },
        ]);
        expect(duplicate, isFalse);
        expect(written, ['hello from PC']);

        // Oversized payload (> 64 KiB) is silently skipped
        final oversized = await signalR.handleReceiveClipboardUpdate([
          {
            'text': 'x' * (kMaxClipboardUtf8Bytes + 1),
            'byteLength': kMaxClipboardUtf8Bytes + 1,
            'contentHash': 'oversized-hash',
            'timestampUtc': '2026-12-22T08:00:02Z',
          },
        ]);
        expect(oversized, isFalse);
        expect(written, ['hello from PC']);

        // Different payload is applied
        final second = await signalR.handleReceiveClipboardUpdate([
          {
            'text': 'second copy',
            'byteLength': 11,
            'contentHash': 'def456',
            'timestampUtc': '2026-12-22T08:00:03Z',
          },
        ]);
        expect(second, isTrue);
        expect(written, ['hello from PC', 'second copy']);
      },
    );

    test(
      'two-phase image update downloads PNG over REST, deduplicates, and rejects invalid metadata',
      () async {
        final pngBytes = Uint8List.fromList([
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
        ]);
        final downloadedIds = <String?>[];
        final writtenImages = <(Uint8List, String)>[];

        final signalR = SignalRService()
          ..clipboardImageDownloader = (payload) async {
            downloadedIds.add(payload.entryId);
            return pngBytes;
          }
          ..clipboardImageWriter = (bytes, mimeType) async {
            writtenImages.add((bytes, mimeType));
            return true;
          };

        await signalR.setAutoClipboardSyncEnabled(true);

        final applied = await signalR.handleReceiveClipboardUpdate([
          {
            'kind': 'image',
            'entryId': 'entry-42',
            'mimeType': 'image/png',
            'byteLength': pngBytes.length,
            'width': 1,
            'height': 1,
            'contentHash': 'img-hash-1',
            'timestampUtc': '2026-12-24T08:00:00Z',
          },
        ]);
        expect(applied, isTrue);
        expect(downloadedIds, ['entry-42']);
        expect(writtenImages.length, 1);
        expect(writtenImages.first.$2, 'image/png');

        // Duplicate image hash is skipped without downloading again
        final duplicate = await signalR.handleReceiveClipboardUpdate([
          {
            'kind': 'image',
            'entryId': 'entry-42',
            'mimeType': 'image/png',
            'byteLength': pngBytes.length,
            'contentHash': 'IMG-HASH-1',
            'timestampUtc': '2026-12-24T08:00:01Z',
          },
        ]);
        expect(duplicate, isFalse);
        expect(downloadedIds.length, 1);

        // Oversized image (> 10 MiB) is skipped without downloading
        final oversized = await signalR.handleReceiveClipboardUpdate([
          {
            'kind': 'image',
            'entryId': 'entry-huge',
            'mimeType': 'image/png',
            'byteLength': kMaxClipboardImageBytes + 1,
            'contentHash': 'img-hash-huge',
            'timestampUtc': '2026-12-24T08:00:02Z',
          },
        ]);
        expect(oversized, isFalse);
        expect(downloadedIds.length, 1);

        // Unsupported MIME is skipped without downloading
        final unsupported = await signalR.handleReceiveClipboardUpdate([
          {
            'kind': 'image',
            'entryId': 'entry-svg',
            'mimeType': 'image/svg+xml',
            'byteLength': 128,
            'contentHash': 'img-hash-svg',
            'timestampUtc': '2026-12-24T08:00:03Z',
          },
        ]);
        expect(unsupported, isFalse);
        expect(downloadedIds.length, 1);
      },
    );
  });

  group('CommandClient image and history clipboard endpoints', () {
    final samplePng = Uint8List.fromList([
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
      0x02,
      0x00,
      0x00,
      0x00,
      0x90,
      0x77,
      0x53,
      0xDE,
    ]);

    test(
      'getClipboardImage parses PNG bytes and dimension headers, and handles 204',
      () async {
        var callCount = 0;
        final dio = Dio();
        dio.httpClientAdapter = _FakeHttpClientAdapter((options) {
          callCount++;
          expect(options.method, 'GET');
          expect(options.path, '/api/v1/clipboard/image');
          if (callCount == 1) {
            return ResponseBody.fromBytes(
              samplePng,
              200,
              headers: {
                Headers.contentTypeHeader: ['image/png'],
                'x-clipboard-width': ['320'],
                'x-clipboard-height': ['240'],
                'x-clipboard-hash': ['abc123'],
              },
            );
          }
          return ResponseBody.fromBytes(const [], 204);
        });

        final client = CommandClient(baseUrl: 'https://pc.local', dio: dio);
        final img = await client.getClipboardImage();
        expect(img, isNotNull);
        expect(img!.bytes, samplePng);
        expect(img.mimeType, 'image/png');
        expect(img.width, 320);
        expect(img.height, 240);
        expect(img.contentHash, 'abc123');

        final empty = await client.getClipboardImage();
        expect(empty, isNull);
      },
    );

    test(
      'setClipboardImage posts binary payload and maps 413 and 415',
      () async {
        final dio = Dio();
        dio.httpClientAdapter = _FakeHttpClientAdapter((options) {
          expect(options.method, 'POST');
          expect(options.path, '/api/v1/clipboard/image');
          expect(options.contentType, 'image/png');
          return _jsonResponse(200, {
            'success': true,
            'byteLength': samplePng.length,
            'mimeType': 'image/png',
            'width': 1,
            'height': 1,
            'entryId': 'entry-1',
          });
        });

        final client = CommandClient(baseUrl: 'https://pc.local', dio: dio);
        final result = await client.setClipboardImage(
          samplePng,
          mimeType: 'image/png',
        );
        expect(result.success, isTrue);
        expect(result.entryId, 'entry-1');
        expect(result.byteLength, samplePng.length);

        // 413 Too Large
        final dio413 = Dio();
        dio413.httpClientAdapter = _FakeHttpClientAdapter(
          (_) => _jsonResponse(413, {
            'error': 'CLIPBOARD_IMAGE_TOO_LARGE',
            'maxBytes': kMaxClipboardImageBytes,
          }),
        );
        await expectLater(
          CommandClient(
            baseUrl: 'https://pc.local',
            dio: dio413,
          ).setClipboardImage(samplePng, mimeType: 'image/png'),
          throwsA(isA<ClipboardTooLargeException>()),
        );

        // 415 Unsupported Media Type
        final dio415 = Dio();
        dio415.httpClientAdapter = _FakeHttpClientAdapter(
          (_) => _jsonResponse(415, {'error': 'UNSUPPORTED_IMAGE_MIME_TYPE'}),
        );
        await expectLater(
          CommandClient(
            baseUrl: 'https://pc.local',
            dio: dio415,
          ).setClipboardImage(samplePng, mimeType: 'image/png'),
          throwsA(isA<ClipboardUnsupportedMediaTypeException>()),
        );

        // Client-side guard rejects unsupported MIME before network call
        await expectLater(
          client.setClipboardImage(samplePng, mimeType: 'image/gif'),
          throwsA(isA<ClipboardUnsupportedMediaTypeException>()),
        );
      },
    );

    test(
      'history list, image fetch, restore, and clear endpoints work',
      () async {
        final dio = Dio();
        final adapter = _FakeHttpClientAdapter((options) {
          if (options.method == 'GET' &&
              options.path == '/api/v1/clipboard/history') {
            return _jsonResponse(200, {
              'entries': [
                {
                  'id': 'img-1',
                  'kind': 'image',
                  'byteLength': samplePng.length,
                  'contentHash': 'hash-img-1',
                  'capturedAtUtc': '2026-12-24T10:00:00Z',
                  'mimeType': 'image/png',
                  'width': 1,
                  'height': 1,
                },
                {
                  'id': 'txt-1',
                  'kind': 'text',
                  'byteLength': 5,
                  'contentHash': 'hash-txt-1',
                  'capturedAtUtc': '2026-12-24T09:59:00Z',
                  'textPreview': 'Hello',
                  'text': 'Hello',
                },
              ],
              'maxEntries': 20,
              'totalImageBytes': samplePng.length,
              'maxImageBytes': 50 * 1024 * 1024,
            });
          }
          if (options.method == 'GET' &&
              options.path == '/api/v1/clipboard/history/img-1/image') {
            return ResponseBody.fromBytes(
              samplePng,
              200,
              headers: {
                Headers.contentTypeHeader: ['image/png'],
              },
            );
          }
          if (options.method == 'POST' &&
              options.path == '/api/v1/clipboard/history/txt-1/restore') {
            return _jsonResponse(200, {
              'success': true,
              'id': 'txt-1',
              'kind': 'text',
            });
          }
          if (options.method == 'DELETE' &&
              options.path == '/api/v1/clipboard/history') {
            return ResponseBody.fromBytes(const [], 204);
          }
          return _jsonResponse(404, {'error': 'NOT_FOUND'});
        });
        dio.httpClientAdapter = adapter;

        final client = CommandClient(baseUrl: 'https://pc.local', dio: dio);
        final history = await client.getClipboardHistory();
        expect(history.entries.length, 2);
        expect(history.entries.first.isImage, isTrue);
        expect(history.entries.last.isImage, isFalse);

        final fullImage = await client.getClipboardHistoryImage('img-1');
        expect(fullImage, isNotNull);
        expect(fullImage, samplePng);
        expect(
          adapter.requests.last.queryParameters.containsKey('maxDimension'),
          isFalse,
        );

        final thumb = await client.getClipboardHistoryImage(
          'img-1',
          maxDimension: 168,
        );
        expect(thumb, isNotNull);
        expect(thumb, samplePng);
        expect(adapter.requests.last.queryParameters['maxDimension'], 168);

        final restored = await client.restoreClipboardHistoryEntry('txt-1');
        expect(restored.success, isTrue);
        expect(restored.id, 'txt-1');

        await client.clearClipboardHistory();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'DELETE' && r.path == '/api/v1/clipboard/history',
          ),
          isTrue,
        );
      },
    );
  });

  group('BackgroundActionExecutor image clipboard send', () {
    const pc = SavedPc(
      id: 'pc-1',
      name: 'Desktop',
      ip: '192.168.1.50',
      port: '4787',
    );

    test('uploads clipboard image bytes and enforces 10 MiB limit', () async {
      final client = _MockCommandClient();
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      when(
        () => client.setClipboardImage(bytes, mimeType: 'image/png'),
      ).thenAnswer(
        (_) async => const ClipboardImageWriteResult(
          success: true,
          entryId: 'entry-bg-1',
          mimeType: 'image/png',
          width: 1,
          height: 1,
          byteLength: 4,
          contentHash: 'hash-bg-1',
        ),
      );
      when(() => client.close()).thenReturn(null);

      final executor = BackgroundActionExecutor(
        loadCurrentPc: () async => pc,
        clientFactory: (_) => client,
      );

      final okRes = await executor.execute(
        'send_clipboard',
        clipboardImageBytes: bytes,
        clipboardImageMimeType: 'image/png',
      );
      expect(okRes.ok, isTrue);
      verify(
        () => client.setClipboardImage(bytes, mimeType: 'image/png'),
      ).called(1);

      final oversized = Uint8List(kMaxClipboardImageBytes + 1);
      final tooLargeRes = await executor.execute(
        'send_clipboard',
        clipboardImageBytes: oversized,
        clipboardImageMimeType: 'image/png',
      );
      expect(tooLargeRes.ok, isFalse);
      expect(tooLargeRes.errorCode, 'clipboard_too_large');
    });
  });

  group('TrackpadPage clipboard image sync and history sheet', () {
    late _MockCommandClient client;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      client = _MockCommandClient();
      ClipboardMediaChannel.instance.readOverride = null;
      ClipboardMediaChannel.instance.writeOverride = null;

      when(
        () => client.startRemoteInputSession(deviceId: any(named: 'deviceId')),
      ).thenAnswer(
        (_) async => const RemoteControlSessionInfo(
          sessionId: 'sess-1',
          deviceId: 'dev-1',
          timeoutSeconds: 60,
          isActive: true,
        ),
      );
      when(
        () => client.endRemoteInputSession(deviceId: any(named: 'deviceId')),
      ).thenAnswer((_) async {});
    });

    tearDown(() {
      ClipboardMediaChannel.instance.readOverride = null;
      ClipboardMediaChannel.instance.writeOverride = null;
    });

    testWidgets('sends clipboard image and shows 10 MiB message on 413', (
      tester,
    ) async {
      final imgBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      ClipboardMediaChannel.instance.readOverride = () async =>
          ClipboardMediaData(bytes: imgBytes, mimeType: 'image/png');

      when(
        () => client.setClipboardImage(imgBytes, mimeType: 'image/png'),
      ).thenThrow(
        const ClipboardTooLargeException(
          'too large',
          maxBytes: kMaxClipboardImageBytes,
        ),
      );

      await tester.pumpWidget(MaterialApp(home: TrackpadPage(client: client)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('trackpad-send-clipboard-button')));
      await tester.pumpAndSettle();

      verify(
        () => client.setClipboardImage(imgBytes, mimeType: 'image/png'),
      ).called(1);
      expect(find.text('A imagem excede o limite de 10 MiB.'), findsOneWidget);
    });

    testWidgets(
      'opens ClipboardHistorySheet, renders entries, and restores on PC',
      (tester) async {
        // Valid 1x1 transparent PNG
        final valid1x1Png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
        );

        when(() => client.getClipboardHistory()).thenAnswer(
          (_) async => ClipboardHistorySnapshot(
            entries: [
              ClipboardHistoryEntry(
                id: 'h-img-1',
                kind: 'image',
                byteLength: valid1x1Png.length,
                contentHash: 'hash-img',
                timestampUtc: DateTime.utc(2026, 12, 24, 12, 0, 0),
                mimeType: 'image/png',
                width: 1,
                height: 1,
              ),
              ClipboardHistoryEntry(
                id: 'h-txt-1',
                kind: 'text',
                byteLength: 12,
                contentHash: 'hash-txt',
                timestampUtc: DateTime.utc(2026, 12, 24, 11, 59, 0),
                textPreview: 'History item text',
                text: 'History item text',
              ),
            ],
            maxEntries: 20,
            totalImageBytes: valid1x1Png.length,
            maxImageBytes: 50 * 1024 * 1024,
          ),
        );
        when(
          () => client.getClipboardHistoryImage(
            'h-img-1',
            maxDimension: any(named: 'maxDimension'),
          ),
        ).thenAnswer((_) async => valid1x1Png);
        when(() => client.restoreClipboardHistoryEntry('h-txt-1')).thenAnswer(
          (_) async => const ClipboardHistoryRestoreResult(
            success: true,
            id: 'h-txt-1',
            kind: 'text',
            byteLength: 12,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(home: TrackpadPage(client: client)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toggle-keyboard-button')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('trackpad-clipboard-history-button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('clipboard-history-sheet')),
          findsOneWidget,
        );
        expect(find.text('History item text'), findsOneWidget);
        expect(find.text('Imagem na área de transferência'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('clipboard-history-restore-h-txt-1')),
        );
        await tester.pumpAndSettle();

        verify(() => client.restoreClipboardHistoryEntry('h-txt-1')).called(1);
      },
    );

    testWidgets(
      'ClipboardHistorySheet lazily loads bounded thumbnails with decode sizing and copies full-resolution bytes',
      (tester) async {
        tester.view.physicalSize = const Size(1800, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // Valid 1x1 PNG for thumbnails and distinct full-res payload for copy
        final thumbPng = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
        );
        final fullResBytes = Uint8List.fromList([
          ...thumbPng,
          ...List<int>.filled(1024, 0xAB),
        ]);

        final entries = List.generate(
          20,
          (i) => ClipboardHistoryEntry(
            id: 'img-$i',
            kind: 'image',
            byteLength: fullResBytes.length,
            contentHash: 'hash-$i',
            timestampUtc: DateTime.utc(2026, 12, 24, 12, 0, i),
            mimeType: 'image/png',
            width: 1920,
            height: 1080,
          ),
        );

        when(() => client.getClipboardHistory()).thenAnswer(
          (_) async => ClipboardHistorySnapshot(
            entries: entries,
            maxEntries: 20,
            totalImageBytes: entries.length * fullResBytes.length,
            maxImageBytes: 50 * 1024 * 1024,
          ),
        );

        final requestedThumbIds = <String>[];
        final requestedMaxDims = <int?>[];
        final pendingCompleters = <String, Completer<Uint8List?>>{};
        var currentInFlight = 0;
        var peakInFlight = 0;
        final fullResRequests = <String>[];

        when(
          () => client.getClipboardHistoryImage(
            any(),
            maxDimension: any(named: 'maxDimension'),
          ),
        ).thenAnswer((invocation) {
          final id = invocation.positionalArguments.first as String;
          final maxDim = invocation.namedArguments[#maxDimension] as int?;
          if (maxDim == null) {
            fullResRequests.add(id);
            return Future<Uint8List?>.value(fullResBytes);
          }

          requestedThumbIds.add(id);
          requestedMaxDims.add(maxDim);
          currentInFlight++;
          if (currentInFlight > peakInFlight) {
            peakInFlight = currentInFlight;
          }
          final completer = Completer<Uint8List?>();
          pendingCompleters[id] = completer;
          return completer.future.whenComplete(() {
            currentInFlight--;
          });
        });

        Uint8List? copiedImageBytes;
        String? copiedMimeType;
        ClipboardMediaChannel.instance.writeOverride = (bytes, mimeType) async {
          copiedImageBytes = bytes;
          copiedMimeType = mimeType;
          return true;
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: ClipboardHistorySheet(client: client)),
          ),
        );
        // Pump to complete getClipboardHistory and build initial viewport
        await tester.pump();
        await tester.pump();

        // Peak concurrent thumbnail downloads must be capped at <= 3
        expect(peakInFlight, greaterThan(0));
        expect(peakInFlight, lessThanOrEqualTo(3));

        // Drain all queued initial viewport requests one wave at a time
        while (pendingCompleters.isNotEmpty) {
          final batch = pendingCompleters.entries.toList();
          pendingCompleters.clear();
          for (final entry in batch) {
            entry.value.complete(thumbPng);
          }
          await tester.pump();
          await tester.pump();
        }

        // Viewport-lazy: fewer than all 20 entries should be downloaded on open
        expect(requestedThumbIds.length, lessThan(20));
        expect(requestedThumbIds.length, greaterThan(0));
        expect(peakInFlight, lessThanOrEqualTo(3));
        // 56 * 3.0 dpr = 168
        expect(requestedMaxDims, everyElement(168));

        // Verify AccessibleImage.memory receives matching cacheWidth & cacheHeight
        final accessibleImages = tester
            .widgetList<AccessibleImage>(find.byType(AccessibleImage))
            .toList();
        expect(accessibleImages, isNotEmpty);
        for (final img in accessibleImages) {
          expect(img.cacheWidth, 168);
          expect(img.cacheHeight, 168);
        }

        // Verify underlying Image widget forwards ResizeImage dimensions
        final images = tester.widgetList<Image>(find.byType(Image)).toList();
        expect(images, isNotEmpty);
        for (final img in images) {
          final provider = img.image;
          expect(provider, isA<ResizeImage>());
          final resized = provider as ResizeImage;
          expect(resized.width, 168);
          expect(resized.height, 168);
        }

        // Tapping Copy fetches full-resolution bytes without maxDimension
        await tester.tap(find.byKey(const Key('clipboard-history-copy-img-0')));
        await tester.pumpAndSettle();

        expect(fullResRequests, ['img-0']);
        expect(copiedImageBytes, fullResBytes);
        expect(copiedMimeType, 'image/png');
      },
    );
  });

  group('ClipboardHistorySheet wiring and hardening', () {
    late _MockCommandClient client;

    // Minimal valid 1x1 transparent PNG.
    final samplePng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );

    final sampleEntries = <ClipboardHistoryEntry>[
      ClipboardHistoryEntry(
        id: 'entry-1',
        kind: 'text',
        textPreview: 'Comando importante',
        byteLength: 18,
        contentHash: 'hash-1',
        timestampUtc: DateTime.utc(2026, 12, 22, 10, 0),
      ),
      ClipboardHistoryEntry(
        id: 'entry-2',
        kind: 'image',
        width: 1920,
        height: 1080,
        byteLength: 204800,
        contentHash: 'hash-2',
        timestampUtc: DateTime.utc(2026, 12, 22, 9, 55),
      ),
    ];

    final sampleSnapshot = ClipboardHistorySnapshot(
      entries: sampleEntries,
      maxEntries: 20,
      totalImageBytes: 204800,
      maxImageBytes: 50 * 1024 * 1024,
    );

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      client = _MockCommandClient();
      when(
        () => client.getClipboardHistoryImage(
          any(),
          maxDimension: any(named: 'maxDimension'),
        ),
      ).thenAnswer((_) async => samplePng);
    });

    testWidgets(
      'opens ClipboardHistorySheet from ActionsClipboardCard and TrackpadKeyboardPanel',
      (tester) async {
        when(
          () => client.getClipboardHistory(),
        ).thenAnswer((_) async => sampleSnapshot);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              const ThemeSettings(presetId: 'ametista'),
              Brightness.dark,
            ),
            home: Scaffold(
              body: ActionsClipboardCard(client: client, signalR: null),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('home-clipboard-history-button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ClipboardHistorySheet), findsOneWidget);
        expect(find.text('Comando importante'), findsOneWidget);

        Navigator.of(tester.element(find.byType(ClipboardHistorySheet))).pop();
        await tester.pumpAndSettle();

        final kbController = TrackpadKeyboardController(
          isInputBlocked: () => false,
          onSendKey: (_) {},
          onEnqueueText: (_) {},
          onSendComposeText: (_) => true,
          onResetQueue: () {},
        );
        addTearDown(kbController.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              const ThemeSettings(presetId: 'ametista'),
              Brightness.dark,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TrackpadKeyboardPanel(
                  controller: kbController,
                  onSendClipboard: () {},
                  onPullClipboard: () {},
                  onOpenClipboardHistory: () =>
                      ClipboardHistorySheet.show(context, client: client),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('trackpad-clipboard-history-button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ClipboardHistorySheet), findsOneWidget);
      },
    );

    testWidgets(
      'requires confirmation to clear history and surfaces clear errors inline',
      (tester) async {
        when(
          () => client.getClipboardHistory(),
        ).thenAnswer((_) async => sampleSnapshot);
        when(
          () => client.clearClipboardHistory(),
        ).thenThrow(Exception('network down'));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              const ThemeSettings(presetId: 'ametista'),
              Brightness.dark,
            ),
            home: Scaffold(body: ClipboardHistorySheet(client: client)),
          ),
        );
        await tester.pumpAndSettle();

        // Tap clear -> cancel leaves entries intact
        await tester.tap(
          find.byKey(const Key('clipboard-history-clear-button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Limpar histórico da área de transferência?'),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('clipboard-history-cancel-clear-button')),
        );
        await tester.pumpAndSettle();
        verifyNever(() => client.clearClipboardHistory());
        expect(find.text('Comando importante'), findsOneWidget);

        // Tap clear -> confirm -> error is shown inline
        await tester.tap(
          find.byKey(const Key('clipboard-history-clear-button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('clipboard-history-confirm-clear-button')),
        );
        await tester.pumpAndSettle();

        verify(() => client.clearClipboardHistory()).called(1);
        expect(
          find.byKey(const Key('clipboard-history-status-banner')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Não foi possível limpar o histórico da área de transferência.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'shows inline retry on load error and guards concurrent actions',
      (tester) async {
        var loadCalls = 0;
        when(() => client.getClipboardHistory()).thenAnswer((_) async {
          loadCalls++;
          if (loadCalls == 1) {
            throw Exception('timeout');
          }
          return sampleSnapshot;
        });

        final restoreCompleter = Completer<ClipboardHistoryRestoreResult>();
        when(
          () => client.restoreClipboardHistoryEntry('entry-1'),
        ).thenAnswer((_) => restoreCompleter.future);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              const ThemeSettings(presetId: 'ametista'),
              Brightness.dark,
            ),
            home: Scaffold(body: ClipboardHistorySheet(client: client)),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('clipboard-history-error-banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('clipboard-history-retry-button')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('clipboard-history-retry-button')),
        );
        await tester.pumpAndSettle();
        expect(loadCalls, 2);
        expect(find.text('Comando importante'), findsOneWidget);

        // Rapid repeated taps on restore only trigger one API call
        final restoreBtn = find.byKey(
          const Key('clipboard-history-restore-entry-1'),
        );
        await tester.tap(restoreBtn);
        await tester.pump();
        await tester.tap(restoreBtn, warnIfMissed: false);
        await tester.pump();

        verify(() => client.restoreClipboardHistoryEntry('entry-1')).called(1);

        restoreCompleter.complete(
          const ClipboardHistoryRestoreResult(
            success: true,
            id: 'entry-1',
            kind: 'text',
            byteLength: 18,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('clipboard-history-status-banner')),
          findsOneWidget,
        );
        expect(
          find.text('Item restaurado na área de transferência do PC.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'renders without vertical overflow on 390x844 portrait and 800x360 landscape',
      (tester) async {
        when(
          () => client.getClipboardHistory(),
        ).thenAnswer((_) async => sampleSnapshot);
        when(() => client.getClipboardImage()).thenAnswer(
          (_) async =>
              ClipboardImagePayload(bytes: samplePng, mimeType: 'image/png'),
        );

        for (final size in const [Size(390, 844), Size(800, 360)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(
                const ThemeSettings(presetId: 'ametista'),
                Brightness.dark,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () =>
                        ClipboardHistorySheet.show(context, client: client),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('clipboard-history-pull-image-button')),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('clipboard-history-status-banner')),
            findsOneWidget,
          );

          Navigator.of(
            tester.element(find.byType(ClipboardHistorySheet)),
          ).pop();
          await tester.pumpAndSettle();
        }
      },
    );
  });
}
