import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/share_push_dialog.dart';
import 'package:command/src/transfers/share_push_handler.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordingNotificationAdapter implements NotificationPlatformAdapter {
  final List<Map<String, dynamic>> shown = [];
  void Function(String? payload)? onTap;
  void Function(String actionId, String? payload)? onAction;

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload) onNotificationAction,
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
  }) : super(baseUrl: 'http://127.0.0.1:4787');

  FileDownloadData? downloadResult;
  String? lastDownloadedToken;
  Map<String, dynamic>? lastPushRequest;

  @override
  Future<FileDownloadData> downloadPushedFile(
    String token, {
    String? fileName,
    String? deviceId,
  }) async {
    lastDownloadedToken = token;
    return downloadResult!;
  }

  @override
  Future<SharePushPayload> pushShareToPhone({
    required String kind,
    String? filePath,
    String? url,
    String? deviceId,
  }) async {
    lastPushRequest = {
      'kind': kind,
      'filePath': filePath,
      'url': url,
      'deviceId': deviceId,
    };
    return SharePushPayload(
      pushId: 'push-ui-1',
      kind: kind,
      fileName: kind == 'file' ? 'doc.pdf' : null,
      url: url,
      senderHost: 'TEST-PC',
    );
  }
}

void main() {
  group('SignalRService ReceiveSharePush + MobileNotificationService', () {
    test('dispatches sanitized file notification with Download action and deduplicates pushId', () async {
      final adapter = _RecordingNotificationAdapter();
      final notifications = MobileNotificationService(adapter: adapter);
      final signalR = SignalRService()..sharePushNotificationService = notifications;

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
    });

    test('dispatches URL notification with Open and Copy actions and rejects non-HTTP schemes', () async {
      final adapter = _RecordingNotificationAdapter();
      final notifications = MobileNotificationService(adapter: adapter);
      final signalR = SignalRService()..sharePushNotificationService = notifications;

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
    });
  });

  group('SharePushHandler', () {
    test('opens valid http/https URL via url_launcher and rejects non-HTTP schemes', () async {
      final launched = <Uri>[];
      final copied = <String>[];
      final notifications = MobileNotificationService(adapter: _RecordingNotificationAdapter());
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
    });

    test('downloads file, verifies SHA-256, and invokes share_plus on match', () async {
      final bytes = Uint8List.fromList(utf8.encode('hello from Windows PC'));
      final digest = sha256.convert(bytes).toString().toLowerCase();
      final sharedFiles = <String>[];

      final notifications = MobileNotificationService(adapter: _RecordingNotificationAdapter());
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
    });

    test('rejects downloaded file on SHA-256 mismatch and never invokes share_plus', () async {
      final bytes = Uint8List.fromList(utf8.encode('corrupted payload'));
      var sharedCalled = false;

      final notifications = MobileNotificationService(adapter: _RecordingNotificationAdapter());
      final client = _FakeShareCommandClient(
        downloadResult: FileDownloadData(
          fileName: 'photo.png',
          bytes: bytes,
          checksumSha256: '0000000000000000000000000000000000000000000000000000000000000000',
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
        sha256: '1111111111111111111111111111111111111111111111111111111111111111',
        token: 'signed.token',
        senderHost: 'PC',
      );

      final res = await handler.handleSharePush(filePush);
      expect(res.success, isFalse);
      expect(sharedCalled, isFalse);
    });
  });

  group('SharePushDialog (Web Configurator)', () {
    testWidgets('submits URL push and validates invalid scheme', (tester) async {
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
      await tester.enterText(find.byKey(const ValueKey('share-push-url-input')), 'ftp://bad.host');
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
    });
  });
}
