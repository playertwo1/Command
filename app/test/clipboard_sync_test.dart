import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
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
  });
}
