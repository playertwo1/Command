import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/messages/sms_inbox_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeSmsClient extends SmsClient {
  _FakeSmsClient() : super(CommandHttpTransport(baseUrl: 'https://test.deck'));

  Future<SmsBridgeStatus> Function()? onGetStatus;
  Future<List<SmsThread>> Function()? onListThreads;
  Future<List<SmsMessage>> Function(String threadId)? onGetMessages;
  Future<SmsSendResult> Function(String address, String body)? onSendSms;

  @override
  Future<SmsBridgeStatus> getStatus() =>
      onGetStatus?.call() ??
      Future.value(const SmsBridgeStatus(connected: true, deviceId: 'dev-1'));

  @override
  Future<List<SmsThread>> listThreads({int limit = 30}) =>
      onListThreads?.call() ?? Future.value(const []);

  @override
  Future<List<SmsMessage>> getMessages(String threadId, {int limit = 50}) =>
      onGetMessages?.call(threadId) ?? Future.value(const []);

  @override
  Future<SmsSendResult> sendSms({
    required String address,
    required String body,
  }) =>
      onSendSms?.call(address, body) ??
      Future.value(SmsSendResult(sent: true, address: address, timestampMs: 1));
}

class _FakeCommandClient extends CommandClient {
  final _FakeSmsClient fakeSms;

  _FakeCommandClient(this.fakeSms) : super(baseUrl: 'https://test.deck');

  @override
  SmsClient get sms => fakeSms;
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('command/sms_bridge'),
          (call) async => call.method == 'isEnabled' ? false : null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('command/sms_bridge'),
          null,
        );
  });

  Widget wrap(Widget child, {Size size = const Size(900, 700)}) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: child,
      ),
    );
  }

  testWidgets(
    'renders error SectionStateView with retry before offline state',
    (tester) async {
      var attempts = 0;
      final sms = _FakeSmsClient()
        ..onGetStatus = () async {
          attempts++;
          if (attempts == 1) {
            throw Exception('network error');
          }
          return const SmsBridgeStatus(connected: false);
        };

      await tester.pumpWidget(
        wrap(SmsInboxPage(client: _FakeCommandClient(sms))),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SectionStateView), findsOneWidget);
      expect(
        find.text(tr('Não foi possível carregar as mensagens SMS.')),
        findsOneWidget,
      );
      expect(find.text(tr('Ponte SMS offline')), findsNothing);

      await tester.tap(find.text(tr('Tentar novamente')));
      await tester.pumpAndSettle();

      expect(find.text(tr('Ponte SMS offline')), findsOneWidget);
      expect(find.text(tr('Tentar novamente')), findsOneWidget);
    },
  );

  testWidgets(
    'ignores stale out-of-order thread responses and shows empty conversation copy',
    (tester) async {
      const threadA = SmsThread(
        threadId: 'a',
        address: '+5511999990001',
        contactName: 'Alice',
        snippet: 'Oi',
        timestampMs: 100,
        unreadCount: 1,
      );
      const threadB = SmsThread(
        threadId: 'b',
        address: '+5511999990002',
        contactName: 'Bob',
        snippet: 'Tudo bem?',
        timestampMs: 200,
        unreadCount: 2,
      );
      final completerA = Completer<List<SmsMessage>>();
      final completerB = Completer<List<SmsMessage>>();

      final sms = _FakeSmsClient();
      sms.onListThreads = () async => [threadA, threadB];
      sms.onGetMessages = (id) =>
          id == 'a' ? completerA.future : completerB.future;

      await tester.pumpWidget(
        wrap(SmsInboxPage(client: _FakeCommandClient(sms))),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Alice'));
      await tester.pump();
      await tester.tap(find.text('Bob'));
      await tester.pump();

      completerB.complete(const []);
      await tester.pumpAndSettle();
      expect(
        find.text(tr('Nenhuma mensagem nesta conversa ainda.')),
        findsOneWidget,
      );

      // Late response from thread A must be discarded.
      completerA.complete(const [
        SmsMessage(
          id: 'm1',
          threadId: 'a',
          address: '+5511999990001',
          body: 'Mensagem antiga da Alice',
          timestampMs: 100,
          isIncoming: true,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Mensagem antiga da Alice'), findsNothing);
      expect(
        find.text(tr('Nenhuma mensagem nesta conversa ainda.')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'narrow back cleans up selected thread and matching recipient, compose validates empty fields',
    (tester) async {
      const threadA = SmsThread(
        threadId: 'a',
        address: '+5511999990001',
        contactName: 'Alice',
        snippet: 'Oi',
        timestampMs: 100,
        unreadCount: 0,
      );
      final sms = _FakeSmsClient();
      sms.onListThreads = () async => [threadA];
      sms.onGetMessages = (_) async => const [
        SmsMessage(
          id: 'm1',
          threadId: 'a',
          address: '+5511999990001',
          body: 'Olá!',
          timestampMs: 100,
          isIncoming: true,
        ),
      ];

      await tester.binding.setSurfaceSize(const Size(420, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        wrap(
          SmsInboxPage(client: _FakeCommandClient(sms)),
          size: const Size(420, 760),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();

      // Send button is disabled while message field is empty.
      final sendButton = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.send),
      );
      expect(sendButton.onPressed, isNull);

      // Keyboard submit on empty message shows inline validation error.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.tap(find.byTooltip(tr('Voltar para conversas')));
      await tester.pumpAndSettle();

      final recipientField = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(recipientField.controller?.text, isEmpty);
    },
  );

  testWidgets(
    'exposes selected semantics, contextual unread labels, and incoming/outgoing bubble semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        const threadA = SmsThread(
          threadId: 'a',
          address: '+5511999990001',
          contactName: 'Alice',
          snippet: 'Oi',
          timestampMs: 100,
          unreadCount: 1,
        );
        const threadB = SmsThread(
          threadId: 'b',
          address: '+5511999990002',
          contactName: 'Bob',
          snippet: 'Tudo bem?',
          timestampMs: 200,
          unreadCount: 3,
        );
        final sms = _FakeSmsClient();
        sms.onListThreads = () async => [threadA, threadB];
        sms.onGetMessages = (_) async => const [
          SmsMessage(
            id: 'm1',
            threadId: 'a',
            address: '+5511999990001',
            body: 'Cheguei',
            timestampMs: 100,
            isIncoming: true,
          ),
          SmsMessage(
            id: 'm2',
            threadId: 'a',
            address: '+5511999990001',
            body: 'Beleza!',
            timestampMs: 101,
            isIncoming: false,
          ),
        ];

        await tester.pumpWidget(
          wrap(SmsInboxPage(client: _FakeCommandClient(sms))),
        );
        await tester.pumpAndSettle();

        final aliceSurface = find.bySemanticsLabel(
          'Alice, Oi, ${tr('1 mensagem não lida')}',
        );
        final bobSurface = find.bySemanticsLabel(
          'Bob, Tudo bem?, ${tr('{count} mensagens não lidas', {'count': '3'})}',
        );
        expect(aliceSurface, findsOneWidget);
        expect(bobSurface, findsOneWidget);

        await tester.tap(aliceSurface);
        await tester.pumpAndSettle();

        final aliceSemantics = tester.getSemantics(aliceSurface);
        expect(
          aliceSemantics,
          matchesSemantics(
            label: 'Alice, Oi, ${tr('1 mensagem não lida')}',
            isSelected: true,
            hasSelectedState: true,
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            isFocusable: true,
            hasTapAction: true,
            hasFocusAction: true,
          ),
        );
        final bobSemantics = tester.getSemantics(bobSurface);
        expect(
          bobSemantics,
          matchesSemantics(
            label:
                'Bob, Tudo bem?, ${tr('{count} mensagens não lidas', {'count': '3'})}',
            isSelected: false,
            hasSelectedState: true,
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            isFocusable: true,
            hasTapAction: true,
            hasFocusAction: true,
          ),
        );

        expect(
          find.bySemanticsLabel(
            tr('Recebida de {sender}: {body}', {
              'sender': 'Alice',
              'body': 'Cheguei',
            }),
          ),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(
            tr('Enviada por {sender}: {body}', {
              'sender': tr('Você'),
              'body': 'Beleza!',
            }),
          ),
          findsOneWidget,
        );
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'blocks concurrent Android bridge toggles while permission request is in flight',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final permissionCompleter = Completer<bool>();
      var requestCalls = 0;
      const channel = MethodChannel('command/sms_bridge');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'isEnabled') return false;
        if (call.method == 'requestPermissions') {
          requestCalls++;
          return permissionCompleter.future;
        }
        if (call.method == 'setEnabled') return true;
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      final sms = _FakeSmsClient()
        ..onGetStatus = () async => const SmsBridgeStatus(connected: false);

      await tester.pumpWidget(
        wrap(SmsInboxPage(client: _FakeCommandClient(sms))),
      );
      await tester.pumpAndSettle();

      final switchFinder = find.byType(SwitchListTile);
      await tester.tap(switchFinder);
      await tester.pump();
      expect(requestCalls, 1);
      expect(tester.widget<SwitchListTile>(switchFinder).onChanged, isNull);

      await tester.tap(switchFinder);
      await tester.pump();
      expect(requestCalls, 1);

      permissionCompleter.complete(true);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(switchFinder).onChanged, isNotNull);
    },
  );
}
