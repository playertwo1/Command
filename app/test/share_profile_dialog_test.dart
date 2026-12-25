import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/share_profile_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  late _MockCommandClient client;
  late StreamDeckController controller;

  setUp(() {
    client = _MockCommandClient();
    controller = StreamDeckController(client: client);
  });

  tearDown(() {
    controller.dispose();
  });

  testWidgets(
    'ShareProfileDialog shows QR size limit notice when QR is omitted and retries on error',
    (tester) async {
      var encodeAttempts = 0;
      when(() => client.encodeSharedProfile('p1')).thenAnswer((_) async {
        encodeAttempts++;
        if (encodeAttempts == 1) {
          throw Exception('network down');
        }
        return const SharedProfileCode(
          code: 'CMD1:HUGE_PROFILE_CODE',
          name: 'Big Deck',
          buttonCount: 30,
          strippedSecrets: true,
          qrPngBase64: null,
        );
      });

      final profile = DeckProfile(
        id: 'p1',
        name: 'Big Deck',
        rows: 5,
        columns: 6,
        buttons: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShareProfileDialog(controller: controller, profile: profile),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // First attempt fails -> retry button shown
      expect(
        find.byKey(const ValueKey('share_profile_retry_button')),
        findsOneWidget,
      );

      // Tap retry -> succeeds with QR omitted -> shows QR size limit notice
      await tester.tap(
        find.byKey(const ValueKey('share_profile_retry_button')),
      );
      await tester.pumpAndSettle();

      expect(encodeAttempts, 2);
      expect(
        find.byKey(const ValueKey('share_qr_limit_notice')),
        findsOneWidget,
      );
      expect(find.text('CMD1:HUGE_PROFILE_CODE'), findsOneWidget);
    },
  );

  testWidgets(
    'ImportSharedProfileDialog scans QR, auto-fetches preview, shows loading & retry on error',
    (tester) async {
      final previewCompleter = Completer<SharedProfilePreview>();
      var previewCalls = 0;
      when(() => client.previewSharedProfile('CMD1:VALID')).thenAnswer((_) {
        previewCalls++;
        if (previewCalls == 1) {
          return previewCompleter.future;
        }
        return Future.value(
          const SharedProfilePreview(
            name: 'Stream Deck Pro',
            buttonCount: 8,
            rows: 2,
            columns: 4,
            actionTypes: ['hotkey'],
            containsPrivilegedActions: false,
          ),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ImportSharedProfileDialog(
              controller: controller,
              onScanQr: () async => 'CMD1:VALID',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap QR scan button -> populates code and immediately triggers preview (loading shown)
      await tester.tap(find.byKey(const ValueKey('import_scan_qr_button')));
      await tester.pump();

      expect(
        find.byKey(const ValueKey('import_profile_loading')),
        findsOneWidget,
      );

      // Fail first preview -> shows error + retry button
      previewCompleter.completeError(Exception('temporary failure'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('import_profile_retry_button')),
        findsOneWidget,
      );

      // Tap retry -> succeeds and populates profile preview
      await tester.tap(
        find.byKey(const ValueKey('import_profile_retry_button')),
      );
      await tester.pumpAndSettle();

      expect(previewCalls, 2);
      expect(find.text('Stream Deck Pro'), findsOneWidget);
      expect(find.text('Importar'), findsOneWidget);
    },
  );

  testWidgets(
    'ImportSharedProfileDialog renders privileged-action warning via StatusBanner with polite liveRegion',
    (tester) async {
      when(() => client.previewSharedProfile('CMD1:PRIV')).thenAnswer(
        (_) async => const SharedProfilePreview(
          name: 'Admin Deck',
          buttonCount: 4,
          rows: 2,
          columns: 2,
          actionTypes: ['script'],
          containsPrivilegedActions: true,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ImportSharedProfileDialog(
              controller: controller,
              onScanQr: () async => 'CMD1:PRIV',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('import_scan_qr_button')));
      await tester.pumpAndSettle();

      final warningBanners = tester
          .widgetList<StatusBanner>(find.byType(StatusBanner))
          .where((b) => b.tone == StatusBannerTone.warning && b.liveRegion)
          .toList();
      expect(warningBanners, hasLength(1));
      expect(warningBanners.first.assertiveness, Assertiveness.polite);
      expect(
        warningBanners.first.announcement,
        contains('ações privilegiadas'),
      );
    },
  );
}
