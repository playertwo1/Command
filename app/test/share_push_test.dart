import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/share_push_dialog.dart';
import 'package:command/src/transfers/batch_transfer_sheet.dart';
import 'package:command/src/transfers/share_push_handler.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingNotificationAdapter implements NotificationPlatformAdapter {
  final List<Map<String, dynamic>> shown = [];
  void Function(String? payload)? onTap;
  void Function(String actionId, String? payload)? onAction;

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload)
    onNotificationAction,
  }) async {
    onTap = onNotificationTap;
    onAction = onNotificationAction;
  }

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
    shown.add({
      'id': id,
      'channelId': channelId,
      'title': title,
      'body': body,
      'payload': payload,
      'actions': actions.map((a) => a.id).toList(),
    });
  }

  @override
  Future<void> cancel(int id) async {}
}

class _FakeShareCommandClient extends CommandClient {
  _FakeShareCommandClient({
    this.downloadResult,
    this.downloadResultsByToken,
    this.pairedDevices = const [],
    this.destinations = const [],
    this.browseResponses = const {},
    this.failGetPairedDevices = false,
  }) : super(baseUrl: 'http://127.0.0.1:4787');

  FileDownloadData? downloadResult;
  Map<String, FileDownloadData>? downloadResultsByToken;
  List<PairedDeviceModel> pairedDevices;
  List<DestinationFolder> destinations;
  Map<String, List<DirectoryBrowseItem>> browseResponses;
  bool failGetPairedDevices;
  String? lastDownloadedToken;
  final List<String> downloadedTokens = [];
  Map<String, dynamic>? lastPushRequest;
  final List<Map<String, dynamic>> pushRequests = [];

  @override
  Future<List<PairedDeviceModel>> getPairedDevices() async {
    if (failGetPairedDevices) {
      throw Exception('network timeout');
    }
    return pairedDevices;
  }

  @override
  Future<List<DestinationFolder>> listDestinations() async => destinations;

  @override
  Future<DirectoryBrowseResult> browseDirectory(
    String rootId, {
    String? subPath,
    String? deviceId,
  }) async {
    final key = subPath == null || subPath.isEmpty
        ? rootId
        : '$rootId/$subPath';
    return DirectoryBrowseResult(
      rootId: rootId,
      currentPath: subPath ?? '',
      items: browseResponses[key] ?? const [],
    );
  }

  final List<String> acknowledgedPushIds = <String>[];
  Set<String> failingTokens = <String>{};

  @override
  Future<FileDownloadData> downloadPushedFile(
    String token, {
    String? fileName,
    String? deviceId,
    CancelToken? cancelToken,
  }) async {
    lastDownloadedToken = token;
    downloadedTokens.add(token);
    if (failingTokens.contains(token)) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/transfers/push/$token'),
        message: 'Simulated network drop',
      );
    }
    if (downloadResultsByToken != null &&
        downloadResultsByToken!.containsKey(token)) {
      return downloadResultsByToken![token]!;
    }
    return downloadResult!;
  }

  @override
  Future<void> acknowledgeSharePush(
    String pushId, {
    String? deviceId,
    CancelToken? cancelToken,
  }) async {
    acknowledgedPushIds.add(pushId);
  }

  @override
  Future<SharePushPayload> pushShareToPhone({
    required String kind,
    String? filePath,
    String? rootId,
    String? relativePath,
    String? url,
    String? deviceId,
  }) async {
    final req = {
      'kind': kind,
      'filePath': filePath,
      'rootId': rootId,
      'relativePath': relativePath,
      'url': url,
      'deviceId': deviceId,
    };
    lastPushRequest = req;
    pushRequests.add(req);
    final resolvedName = relativePath != null && relativePath.isNotEmpty
        ? relativePath.split('/').last
        : (filePath != null && filePath.isNotEmpty
              ? filePath.split(RegExp(r'[/\\]')).last
              : 'doc.pdf');
    return SharePushPayload(
      pushId: 'push-ui-${pushRequests.length}',
      kind: kind,
      fileName: kind == 'file' ? resolvedName : null,
      url: url,
      senderHost: 'TEST-PC',
    );
  }
}

void main() {
  group('SignalRService ReceiveSharePush + MobileNotificationService', () {
    test(
      'dispatches sanitized file notification with Download action and deduplicates pushId',
      () async {
        final adapter = _RecordingNotificationAdapter();
        final notifications = MobileNotificationService(adapter: adapter);
        final signalR = SignalRService()
          ..sharePushNotificationService = notifications;

        final payload = {
          'pushId': 'push-file-1',
          'kind': 'file',
          'fileName': r'C:\Users\alice\report.pdf',
          'sizeBytes': 2048,
          'sha256': 'abc123',
          'token': 'tok.sig',
          'senderHost': 'PC-192.168.1.25',
        };

        signalR.handleReceiveSharePush([payload]);
        // Duplicate pushId must be ignored
        signalR.handleReceiveSharePush([payload]);
        await Future<void>.delayed(Duration.zero);

        expect(notifications.dispatchedNotifications.length, 1);
        final notif = notifications.dispatchedNotifications.first;
        expect(notif['title'], contains('192.168.*.***'));
        expect(notif['message'], contains(r'C:\Users\***'));
        expect(notif['message'], isNot(contains('alice')));
        expect(notif['payload'], 'command://share-push/file/push-file-1');

        expect(adapter.shown.length, 1);
        expect(adapter.shown.first['actions'], [
          MobileNotificationService.sharePushActionDownload,
        ]);
      },
    );

    test(
      'dispatches URL notification with Open and Copy actions and rejects non-HTTP schemes',
      () async {
        final adapter = _RecordingNotificationAdapter();
        final notifications = MobileNotificationService(adapter: adapter);
        final signalR = SignalRService()
          ..sharePushNotificationService = notifications;

        signalR.handleReceiveSharePush([
          {
            'pushId': 'push-bad-url',
            'kind': 'url',
            'url': 'javascript:alert(1)',
            'senderHost': 'WORK-PC',
          },
        ]);
        expect(notifications.dispatchedNotifications, isEmpty);

        signalR.handleReceiveSharePush([
          {
            'pushId': 'push-good-url',
            'kind': 'url',
            'url': 'https://example.com/article',
            'senderHost': 'WORK-PC',
          },
        ]);
        await Future<void>.delayed(Duration.zero);

        expect(notifications.dispatchedNotifications.length, 1);
        expect(adapter.shown.length, 1);
        expect(adapter.shown.first['actions'], [
          MobileNotificationService.sharePushActionOpenUrl,
          MobileNotificationService.sharePushActionCopyUrl,
        ]);
      },
    );
  });

  group('SharePushHandler', () {
    test(
      'opens valid http/https URL via url_launcher and rejects non-HTTP schemes',
      () async {
        final launched = <Uri>[];
        final copied = <String>[];
        final notifications = MobileNotificationService(
          adapter: _RecordingNotificationAdapter(),
        );
        final client = _FakeShareCommandClient();

        final handler = SharePushHandler(
          clientProvider: () => client,
          notificationService: notifications,
          launchUrlFn: (uri) async {
            launched.add(uri);
            return true;
          },
          copyTextFn: (text) async => copied.add(text),
        );

        const goodPush = SharePushPayload(
          pushId: 'u1',
          kind: 'url',
          url: 'https://example.com/page',
          senderHost: 'PC',
        );
        notifications.registerSharePush(goodPush);

        final openRes = await handler.handlePayloadUri(
          payloadUri: MobileNotificationService.sharePushPayloadUri(goodPush),
        );
        expect(openRes.success, isTrue);
        expect(launched, [Uri.parse('https://example.com/page')]);

        final copyRes = await handler.handlePayloadUri(
          payloadUri: MobileNotificationService.sharePushPayloadUri(goodPush),
          actionId: MobileNotificationService.sharePushActionCopyUrl,
        );
        expect(copyRes.success, isTrue);
        expect(copied, ['https://example.com/page']);

        const badPush = SharePushPayload(
          pushId: 'u2',
          kind: 'url',
          url: 'file:///etc/passwd',
          senderHost: 'PC',
        );
        final badRes = await handler.handleSharePush(badPush);
        expect(badRes.success, isFalse);
        expect(launched.length, 1);
      },
    );

    test(
      'downloads file, verifies SHA-256, and invokes share_plus on match',
      () async {
        final bytes = Uint8List.fromList(utf8.encode('hello from Windows PC'));
        final digest = sha256.convert(bytes).toString().toLowerCase();
        final sharedFiles = <String>[];

        final notifications = MobileNotificationService(
          adapter: _RecordingNotificationAdapter(),
        );
        final client = _FakeShareCommandClient(
          downloadResult: FileDownloadData(
            fileName: 'hello.txt',
            bytes: bytes,
            checksumSha256: digest,
          ),
        );

        final handler = SharePushHandler(
          clientProvider: () => client,
          notificationService: notifications,
          shareFileFn: (data, fileName, subject) async {
            expect(data, bytes);
            sharedFiles.add(fileName);
          },
        );

        final filePush = SharePushPayload(
          pushId: 'f1',
          kind: 'file',
          fileName: 'hello.txt',
          sizeBytes: bytes.length,
          sha256: digest,
          token: 'signed.token',
          senderHost: 'PC',
        );
        notifications.registerSharePush(filePush);

        final res = await handler.handlePayloadUri(
          payloadUri: MobileNotificationService.sharePushPayloadUri(filePush),
          actionId: MobileNotificationService.sharePushActionDownload,
        );

        expect(res.success, isTrue);
        expect(client.lastDownloadedToken, 'signed.token');
        expect(sharedFiles, ['hello.txt']);
      },
    );

    test(
      'rejects downloaded file on SHA-256 mismatch and never invokes share_plus',
      () async {
        final bytes = Uint8List.fromList(utf8.encode('corrupted payload'));
        var sharedCalled = false;

        final notifications = MobileNotificationService(
          adapter: _RecordingNotificationAdapter(),
        );
        final client = _FakeShareCommandClient(
          downloadResult: FileDownloadData(
            fileName: 'photo.png',
            bytes: bytes,
            checksumSha256:
                '0000000000000000000000000000000000000000000000000000000000000000',
          ),
        );

        final handler = SharePushHandler(
          clientProvider: () => client,
          notificationService: notifications,
          shareFileFn: (_, _, _) async => sharedCalled = true,
        );

        const filePush = SharePushPayload(
          pushId: 'f2',
          kind: 'file',
          fileName: 'photo.png',
          sha256:
              '1111111111111111111111111111111111111111111111111111111111111111',
          token: 'signed.token',
          senderHost: 'PC',
        );

        final res = await handler.handleSharePush(filePush);
        expect(res.success, isFalse);
        expect(sharedCalled, isFalse);
      },
    );
  });

  group('SharePushDialog (Web Configurator)', () {
    testWidgets('submits URL push and validates invalid scheme', (
      tester,
    ) async {
      final client = _FakeShareCommandClient();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => SharePushDialog.show(context, client: client),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Rejects invalid scheme
      await tester.enterText(
        find.byKey(const ValueKey('share-push-url-input')),
        'ftp://bad.host',
      );
      await tester.tap(find.byKey(const ValueKey('share-push-submit-button')));
      await tester.pumpAndSettle();
      expect(client.lastPushRequest, isNull);

      // Submits valid https URL
      await tester.enterText(
        find.byKey(const ValueKey('share-push-url-input')),
        'https://command.example/doc',
      );
      await tester.tap(find.byKey(const ValueKey('share-push-submit-button')));
      await tester.pumpAndSettle();

      expect(client.lastPushRequest, isNotNull);
      expect(client.lastPushRequest!['kind'], 'url');
      expect(client.lastPushRequest!['url'], 'https://command.example/doc');

      // URL input must be cleared after successful push
      final urlField = tester.widget<TextField>(
        find.byKey(const ValueKey('share-push-url-input')),
      );
      expect(urlField.controller!.text, isEmpty);

      // No paired devices guidance is displayed
      expect(
        find.byKey(const ValueKey('share-push-no-devices-hint')),
        findsOneWidget,
      );
    });

    testWidgets(
      'loads paired devices, browses folders, sends file by rootId/relativePath, and clears selection while keeping phone',
      (tester) async {
        final now = DateTime.utc(2026, 12, 20);
        final client = _FakeShareCommandClient(
          pairedDevices: const [
            PairedDeviceModel(
              deviceId: 'pixel-8-pro',
              deviceName: 'Pixel 8 Pro',
              platform: 'android',
              role: 'FullControl',
              createdAtUtc: '2026-12-01T00:00:00Z',
              isConnected: true,
            ),
            PairedDeviceModel(
              deviceId: 'galaxy-tab',
              deviceName: 'Galaxy Tab',
              platform: 'android',
              role: 'FullControl',
              createdAtUtc: '2026-12-02T00:00:00Z',
              isConnected: false,
            ),
          ],
          destinations: const [
            DestinationFolder(
              id: 'dest-exports',
              name: 'Exports',
              icon: 'folder',
            ),
          ],
          browseResponses: {
            'outbound': [
              DirectoryBrowseItem(
                name: 'Documents',
                relativePath: 'Documents',
                sizeBytes: 0,
                modifiedAtUtc: now,
                extension: '',
                isDirectory: true,
              ),
            ],
            'outbound/Documents': [
              DirectoryBrowseItem(
                name: 'Quarterly_Report.pdf',
                relativePath: 'Documents/Quarterly_Report.pdf',
                sizeBytes: 2516582,
                modifiedAtUtc: now,
                extension: '.pdf',
                isDirectory: false,
              ),
            ],
          },
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () =>
                      SharePushDialog.show(context, client: client),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // Default device selection is All connected phones and no-devices hint is hidden
        expect(find.text('Todos os celulares conectados'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('share-push-no-devices-hint')),
          findsNothing,
        );

        // Pick Pixel 8 Pro from dropdown
        await tester.tap(
          find.byKey(const ValueKey('share-push-device-dropdown')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pixel 8 Pro'), findsWidgets);
        expect(find.text('Conectado'), findsWidgets);
        await tester.tap(find.text('Pixel 8 Pro').last);
        await tester.pumpAndSettle();

        // Switch to Local file tab
        await tester.tap(find.byKey(const ValueKey('share-push-tab-file')));
        await tester.pumpAndSettle();

        // Manual path input is collapsed by default
        expect(
          find.byKey(const ValueKey('share-push-file-input')),
          findsNothing,
        );

        // Navigate into Documents subfolder
        await tester.tap(
          find.byKey(const ValueKey('share-push-item-Documents')),
        );
        await tester.pumpAndSettle();

        // Select Quarterly_Report.pdf
        await tester.tap(
          find.byKey(
            const ValueKey('share-push-item-Documents/Quarterly_Report.pdf'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('share-push-selected-file-chip')),
          findsOneWidget,
        );

        // Zero technical jargon anywhere in the dialog
        expect(find.textContaining('SHA-256'), findsNothing);
        expect(find.textContaining('token temporário'), findsNothing);
        expect(find.textContaining('loopback'), findsNothing);

        // Submit file push
        await tester.tap(
          find.byKey(const ValueKey('share-push-submit-button')),
        );
        await tester.pumpAndSettle();

        expect(client.lastPushRequest, isNotNull);
        expect(client.lastPushRequest!['kind'], 'file');
        expect(client.lastPushRequest!['rootId'], 'outbound');
        expect(
          client.lastPushRequest!['relativePath'],
          'Documents/Quarterly_Report.pdf',
        );
        expect(client.lastPushRequest!['filePath'], isNull);
        expect(client.lastPushRequest!['deviceId'], 'pixel-8-pro');

        // Selection chip cleared after send, chosen phone preserved
        expect(
          find.byKey(const ValueKey('share-push-selected-file-chip')),
          findsNothing,
        );
        expect(find.text('Pixel 8 Pro'), findsOneWidget);

        // Expand manual path disclosure and send a manual file path
        await tester.tap(
          find.byKey(const ValueKey('share-push-manual-path-toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('share-push-file-input')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('share-push-file-input')),
          r'C:\Users\alice\manual.pdf',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('share-push-submit-button')),
        );
        await tester.tap(
          find.byKey(const ValueKey('share-push-submit-button')),
        );
        await tester.pumpAndSettle();

        expect(
          client.lastPushRequest!['filePath'],
          r'C:\Users\alice\manual.pdf',
        );
        expect(client.lastPushRequest!['rootId'], isNull);
        expect(client.lastPushRequest!['deviceId'], 'pixel-8-pro');
      },
    );
  });

  group('PairedDeviceModel.isConnected', () {
    test(
      'parses isConnected and defaults to false when omitted in older payloads',
      () {
        final connected = PairedDeviceModel.fromJson({
          'deviceId': 'd1',
          'deviceName': 'Pixel 8 Pro',
          'role': 'FullControl',
          'createdAtUtc': '2026-12-01T00:00:00Z',
          'isConnected': true,
        });
        expect(connected.isConnected, isTrue);

        final pascalConnected = PairedDeviceModel.fromJson({
          'DeviceId': 'd2',
          'Role': 'FullControl',
          'CreatedAtUtc': '2026-12-01T00:00:00Z',
          'IsConnected': true,
        });
        expect(pascalConnected.isConnected, isTrue);

        final legacy = PairedDeviceModel.fromJson({
          'deviceId': 'd3',
          'role': 'FullControl',
          'createdAtUtc': '2026-12-01T00:00:00Z',
        });
        expect(legacy.isConnected, isFalse);
      },
    );
  });

  group('ConfigPage mobile auto-open shared URLs switch', () {
    testWidgets('persists share_push_auto_open_urls when toggled', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: const ConfigPage()),
      );
      await tester.pumpAndSettle();

      final switchFinder = find.byKey(
        const Key('config_auto_open_shared_urls_switch'),
      );
      await tester.scrollUntilVisible(
        switchFinder,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(switchFinder, findsOneWidget);
      expect(await SharePushHandler.isAutoOpenUrlsEnabled(), isFalse);

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(await SharePushHandler.isAutoOpenUrlsEnabled(), isTrue);

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(await SharePushHandler.isAutoOpenUrlsEnabled(), isFalse);
    });
  });

  group(
    'SharePushDialog paired-device error recovery and accessibility targets',
    () {
      testWidgets(
        'shows retryable StatusBanner on paired-device load failure and recovers on retry',
        (tester) async {
          final client = _FakeShareCommandClient(
            failGetPairedDevices: true,
            pairedDevices: [
              const PairedDeviceModel(
                deviceId: 'pixel-8-pro',
                deviceName: 'Pixel 8 Pro',
                platform: 'android',
                role: 'FullControl',
                createdAtUtc: '2026-12-01T00:00:00Z',
                isConnected: true,
              ),
            ],
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(body: SharePushDialog(client: client)),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('share-push-devices-error')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('share-push-retry-devices')),
            findsOneWidget,
          );

          // Mode toggle touch targets meet >= 24dp floor
          for (final key in const [
            ValueKey('share-push-tab-url'),
            ValueKey('share-push-tab-file'),
          ]) {
            final size = tester.getSize(find.byKey(key));
            expect(size.width, greaterThanOrEqualTo(24.0));
            expect(size.height, greaterThanOrEqualTo(24.0));
          }

          // Retry after backend recovers
          client.failGetPairedDevices = false;
          await tester.tap(
            find.byKey(const ValueKey('share-push-retry-devices')),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('share-push-devices-error')),
            findsNothing,
          );
          await tester.tap(
            find.byKey(const ValueKey('share-push-device-dropdown')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Pixel 8 Pro'), findsOneWidget);
        },
      );
    },
  );

  group('file_batch grouped notification and multi-file SharePushHandler', () {
    test(
      'dispatches one grouped notification for file_batch and rejects incomplete batches',
      () async {
        final adapter = _RecordingNotificationAdapter();
        final notifications = MobileNotificationService(adapter: adapter);
        final signalR = SignalRService()
          ..sharePushNotificationService = notifications;

        // Incomplete batch (empty files) must be rejected
        signalR.handleReceiveSharePush([
          {
            'pushId': 'batch-empty',
            'kind': 'file_batch',
            'files': <Map<String, dynamic>>[],
            'senderHost': 'WORK-PC',
          },
        ]);
        expect(notifications.dispatchedNotifications, isEmpty);

        // Valid 3-file batch
        final batchPayload = {
          'pushId': 'batch-1',
          'kind': 'file_batch',
          'sizeBytes': 3072,
          'senderHost': 'WORK-PC',
          'files': [
            {
              'fileName': 'photo1.jpg',
              'sizeBytes': 1024,
              'sha256': 'aaa',
              'token': 'tok-1',
            },
            {
              'fileName': 'photo2.jpg',
              'sizeBytes': 1024,
              'sha256': 'bbb',
              'token': 'tok-2',
            },
            {
              'fileName': 'photo3.jpg',
              'sizeBytes': 1024,
              'sha256': 'ccc',
              'token': 'tok-3',
            },
          ],
        };

        signalR.handleReceiveSharePush([batchPayload]);
        // Duplicate pushId must be deduplicated
        signalR.handleReceiveSharePush([batchPayload]);
        await Future<void>.delayed(Duration.zero);

        expect(notifications.dispatchedNotifications.length, 1);
        final notif = notifications.dispatchedNotifications.first;
        expect(notif['kind'], 'file_batch');
        expect(notif['payload'], 'command://share-push/file_batch/batch-1');
        expect(notif['title'], contains('3'));
        expect(notif['message'], contains('3.0 KB'));
        expect(adapter.shown.length, 1);
        expect(adapter.shown.first['actions'], [
          MobileNotificationService.sharePushActionDownload,
        ]);
      },
    );

    test(
      'downloads every token in file_batch, verifies all SHA-256 digests, and shares once',
      () async {
        final bytes1 = Uint8List.fromList(utf8.encode('first-photo-bytes'));
        final bytes2 = Uint8List.fromList(utf8.encode('second-photo-bytes'));
        final bytes3 = Uint8List.fromList(utf8.encode('third-photo-bytes'));
        final sha1 = sha256.convert(bytes1).toString();
        final sha2 = sha256.convert(bytes2).toString();
        final sha3 = sha256.convert(bytes3).toString();

        final client = _FakeShareCommandClient(
          downloadResultsByToken: {
            'tok-1': FileDownloadData(
              bytes: bytes1,
              fileName: 'p1.jpg',
              checksumSha256: sha1,
            ),
            'tok-2': FileDownloadData(
              bytes: bytes2,
              fileName: 'p2.jpg',
              checksumSha256: sha2,
            ),
            'tok-3': FileDownloadData(
              bytes: bytes3,
              fileName: 'p3.jpg',
              checksumSha256: sha3,
            ),
          },
        );

        final notifications = MobileNotificationService(
          adapter: _RecordingNotificationAdapter(),
        );
        final sharedBatches = <List<String>>[];

        final handler = SharePushHandler(
          clientProvider: () => client,
          notificationService: notifications,
          shareFilesFn: (files, subject) async {
            sharedBatches.add(files.map((f) => f.fileName).toList());
          },
        );

        final batchPush = SharePushPayload(
          pushId: 'batch-ok',
          kind: 'file_batch',
          sizeBytes: bytes1.length + bytes2.length + bytes3.length,
          senderHost: 'WORK-PC',
          files: [
            SharePushFileItem(
              fileName: 'p1.jpg',
              sizeBytes: bytes1.length,
              sha256: sha1,
              token: 'tok-1',
            ),
            SharePushFileItem(
              fileName: 'p2.jpg',
              sizeBytes: bytes2.length,
              sha256: sha2,
              token: 'tok-2',
            ),
            SharePushFileItem(
              fileName: 'p3.jpg',
              sizeBytes: bytes3.length,
              sha256: sha3,
              token: 'tok-3',
            ),
          ],
        );
        notifications.registerSharePush(batchPush);

        final res = await handler.handlePayloadUri(
          payloadUri: MobileNotificationService.sharePushPayloadUri(batchPush),
          actionId: MobileNotificationService.sharePushActionDownload,
        );

        expect(res.success, isTrue);
        expect(client.downloadedTokens, ['tok-1', 'tok-2', 'tok-3']);
        expect(sharedBatches.length, 1);
        expect(sharedBatches.first, ['p1.jpg', 'p2.jpg', 'p3.jpg']);
      },
    );

    test(
      'aborts file_batch and never opens share sheet if any file fails SHA-256 verification',
      () async {
        final bytes1 = Uint8List.fromList(utf8.encode('good-file'));
        final bytes2 = Uint8List.fromList(utf8.encode('corrupted-file'));
        final sha1 = sha256.convert(bytes1).toString();

        final client = _FakeShareCommandClient(
          downloadResultsByToken: {
            'tok-1': FileDownloadData(
              bytes: bytes1,
              fileName: 'ok.txt',
              checksumSha256: sha1,
            ),
            'tok-2': FileDownloadData(
              bytes: bytes2,
              fileName: 'bad.txt',
              checksumSha256: 'deadbeef',
            ),
          },
        );

        var shareCalled = false;
        final handler = SharePushHandler(
          clientProvider: () => client,
          notificationService: MobileNotificationService(
            adapter: _RecordingNotificationAdapter(),
          ),
          shareFilesFn: (files, subject) async {
            shareCalled = true;
          },
        );

        final batchPush = SharePushPayload(
          pushId: 'batch-bad-sha',
          kind: 'file_batch',
          files: [
            SharePushFileItem(
              fileName: 'ok.txt',
              sizeBytes: bytes1.length,
              sha256: sha1,
              token: 'tok-1',
            ),
            SharePushFileItem(
              fileName: 'bad.txt',
              sizeBytes: bytes2.length,
              sha256: 'deadbeef',
              token: 'tok-2',
            ),
          ],
        );

        final res = await handler.handleSharePush(batchPush);
        expect(res.success, isFalse);
        expect(shareCalled, isFalse);
      },
    );

    test(
      'BatchTransferSession preserves verified files on disk, retries only failed items, acknowledges on share, and cleans up temp dir',
      () async {
        final stagingRoot = await Directory.systemTemp.createTemp(
          'cmd_batch_test_',
        );
        addTearDown(() async {
          if (await stagingRoot.exists()) {
            await stagingRoot.delete(recursive: true);
          }
        });

        final files = List.generate(5, (i) {
          final bytes = Uint8List.fromList(utf8.encode('file-content-$i'));
          final hash = sha256.convert(bytes).toString();
          return (
            name: 'photo_${i + 1}.jpg',
            token: 'tok-${i + 1}',
            bytes: bytes,
            sha: hash,
          );
        });

        final client = _FakeShareCommandClient()
          ..downloadResultsByToken = {
            for (final f in files)
              f.token: FileDownloadData(
                fileName: f.name,
                bytes: f.bytes,
                checksumSha256: f.sha,
              ),
          }
          ..failingTokens = {'tok-4', 'tok-5'};

        List<({Uint8List bytes, String fileName})>? sharedFiles;
        final handler = SharePushHandler(
          clientProvider: () => client,
          notificationService: MobileNotificationService(
            adapter: _RecordingNotificationAdapter(),
          ),
          shareFilesFn: (list, subject) async {
            sharedFiles = list;
          },
          stagingRootProvider: () => stagingRoot,
          maxBatchWorkers: 3,
        );

        final batchPush = SharePushPayload(
          pushId: 'batch-resume-1',
          kind: 'file_batch',
          files: [
            for (final f in files)
              SharePushFileItem(
                fileName: f.name,
                sizeBytes: f.bytes.length,
                sha256: f.sha,
                token: f.token,
              ),
          ],
        );

        final session = handler.createBatchSession(batchPush);
        addTearDown(session.dispose);

        // First attempt: files 1-3 succeed, 4-5 fail
        await session.startOrRetryFailed();
        expect(session.verifiedCount, 3);
        expect(session.failedCount, 2);
        expect(session.stagingDir, isNotNull);
        expect(await session.stagingDir!.exists(), isTrue);
        final stagingDirPath = session.stagingDir!.path;

        // Retry after Wi-Fi returns: only tok-4 and tok-5 are downloaded
        client.downloadedTokens.clear();
        client.failingTokens = <String>{};
        await session.startOrRetryFailed();

        expect(client.downloadedTokens.toSet(), {'tok-4', 'tok-5'});
        expect(session.allVerified, isTrue);

        // Share preserves original input order, calls ACK, and cleans up staging dir
        final result = await session.shareVerified();
        expect(result.success, isTrue);
        expect(sharedFiles, isNotNull);
        expect(
          sharedFiles!.map((e) => e.fileName).toList(),
          files.map((e) => e.name).toList(),
        );
        expect(client.acknowledgedPushIds, ['batch-resume-1']);
        expect(await Directory(stagingDirPath).exists(), isFalse);
      },
    );

    testWidgets(
      'BatchTransferSheet surfaces retry and partial-share actions when a file fails',
      (tester) async {
        final stagingRoot = Directory.systemTemp.createTempSync(
          'cmd_batch_sheet_test_',
        );
        addTearDown(() {
          if (stagingRoot.existsSync()) {
            stagingRoot.deleteSync(recursive: true);
          }
        });

        final bytes1 = Uint8List.fromList(utf8.encode('ok-1'));
        final sha1 = sha256.convert(bytes1).toString();
        final client = _FakeShareCommandClient()
          ..downloadResultsByToken = {
            'tok-1': FileDownloadData(
              fileName: 'ok.jpg',
              bytes: bytes1,
              checksumSha256: sha1,
            ),
          }
          ..failingTokens = {'tok-2'};

        final handler = SharePushHandler(
          clientProvider: () => client,
          notificationService: MobileNotificationService(
            adapter: _RecordingNotificationAdapter(),
          ),
          shareFilesFn: (_, _) async {},
          stagingRootProvider: () => stagingRoot,
        );

        final push = SharePushPayload(
          pushId: 'batch-sheet-1',
          kind: 'file_batch',
          files: [
            SharePushFileItem(
              fileName: 'ok.jpg',
              sizeBytes: bytes1.length,
              sha256: sha1,
              token: 'tok-1',
            ),
            const SharePushFileItem(
              fileName: 'dropped.jpg',
              sizeBytes: 10,
              sha256: 'abc',
              token: 'tok-2',
            ),
          ],
        );

        final session = handler.createBatchSession(push);
        addTearDown(session.dispose);

        await tester.runAsync(() => session.startOrRetryFailed());

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(body: BatchTransferSheet(session: session)),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('batch_transfer_retry_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('batch_transfer_share_partial_button')),
          findsOneWidget,
        );
        expect(find.text('ok.jpg'), findsOneWidget);
        expect(find.text('dropped.jpg'), findsOneWidget);
      },
    );
  });
}
