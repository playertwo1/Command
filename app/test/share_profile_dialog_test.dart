import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/qr_scan_page.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/share_profile_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeShareCommandClient extends CommandClient {
  Future<SharedProfileCode> Function(String profileId)? onEncode;
  Future<SharedProfilePreview> Function(String code)? onPreview;
  Future<DeckProfile> Function(String code, {String? name})? onImport;

  _FakeShareCommandClient({this.onEncode, this.onPreview, this.onImport})
    : super(baseUrl: 'http://127.0.0.1:4787');

  @override
  Future<SharedProfileCode> encodeSharedProfile(String profileId) async {
    if (onEncode != null) return onEncode!(profileId);
    return const SharedProfileCode(
      code: 'CMD1:abc123',
      name: 'OBS Streaming Deck',
      buttonCount: 12,
      strippedSecrets: false,
      qrPngBase64: null,
    );
  }

  @override
  Future<SharedProfilePreview> previewSharedProfile(String code) async {
    if (onPreview != null) return onPreview!(code);
    return const SharedProfilePreview(
      name: 'OBS Streaming Deck',
      buttonCount: 12,
      rows: 3,
      columns: 4,
      actionTypes: ['obs', 'program'],
      containsPrivilegedActions: true,
    );
  }

  @override
  Future<DeckProfile> importSharedProfile(String code, {String? name}) async {
    if (onImport != null) return onImport!(code, name: name);
    return DeckProfile(
      id: 'imported-1',
      name: name?.isNotEmpty == true ? name! : 'OBS Streaming Deck',
      rows: 3,
      columns: 4,
      buttons: const [],
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLanguage.choice.value = 'en';
  });

  tearDown(() {
    AppLanguage.choice.value = 'auto';
  });

  testWidgets(
    'ImportSharedProfileDialog on mobile scans QR, auto-previews, shows busy spinner, and imports',
    (tester) async {
      final previewCompleter = Completer<SharedProfilePreview>();
      String? previewedCode;
      String? importedCode;
      String? importedName;

      final client = _FakeShareCommandClient(
        onPreview: (code) {
          previewedCode = code;
          return previewCompleter.future;
        },
        onImport: (code, {String? name}) async {
          importedCode = code;
          importedName = name;
          return DeckProfile(
            id: 'p-imported',
            name: name ?? 'OBS Streaming Deck',
            rows: 3,
            columns: 4,
            buttons: const [],
          );
        },
      );
      final controller = StreamDeckController(client: client);
      addTearDown(controller.dispose);
      DeckProfile? result;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showDialog<DeckProfile?>(
                    context: context,
                    builder: (_) => ImportSharedProfileDialog(
                      controller: controller,
                      canScanQr: true,
                      onScanQr: () async => 'CMD1:eJw1j0sTestCode',
                    ),
                  );
                },
                child: const Text('open-import'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-import'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('import_scan_qr_button')),
        findsOneWidget,
      );
      expect(find.text('Scan QR code'), findsOneWidget);
      expect(find.text('or paste code'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('import_scan_qr_button')));
      await tester.pump();

      expect(previewedCode, 'CMD1:eJw1j0sTestCode');
      expect(
        find.byKey(const ValueKey('import_busy_indicator')),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      previewCompleter.complete(
        const SharedProfilePreview(
          name: 'OBS Streaming Deck',
          buttonCount: 12,
          rows: 3,
          columns: 4,
          actionTypes: ['obs', 'program'],
          containsPrivilegedActions: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('import_busy_indicator')), findsNothing);
      expect(find.text('OBS Streaming Deck'), findsOneWidget);
      expect(find.text('12 button(s) · 3×4'), findsOneWidget);
      expect(
        find.text(
          'This profile contains privileged actions that require PC approval.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();

      expect(importedCode, 'CMD1:eJw1j0sTestCode');
      expect(importedName, 'OBS Streaming Deck');
      expect(result?.id, 'p-imported');
    },
  );

  testWidgets(
    'ImportSharedProfileDialog shows error and retries preview on failure',
    (tester) async {
      final previewCompleter = Completer<SharedProfilePreview>();
      var previewCalls = 0;

      final client = _FakeShareCommandClient(
        onPreview: (code) {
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
        },
      );
      final controller = StreamDeckController(client: client);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ImportSharedProfileDialog(
              controller: controller,
              onScanQr: () async => 'CMD1:VALID',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('import_scan_qr_button')));
      await tester.pump();

      expect(
        find.byKey(const ValueKey('import_busy_indicator')),
        findsOneWidget,
      );

      previewCompleter.completeError(Exception('temporary failure'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('import_profile_retry_button')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('import_profile_retry_button')),
      );
      await tester.pumpAndSettle();

      expect(previewCalls, 2);
      expect(find.text('Stream Deck Pro'), findsOneWidget);
      expect(find.text('Import'), findsOneWidget);
    },
  );

  testWidgets(
    'ImportSharedProfileDialog on desktop hides Scan QR code button',
    (tester) async {
      final controller = StreamDeckController(
        client: _FakeShareCommandClient(),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ImportSharedProfileDialog(
              controller: controller,
              canScanQr: false,
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('import_scan_qr_button')), findsNothing);
      expect(find.text('Share code'), findsOneWidget);
    },
  );

  testWidgets(
    'QrScanPage without PIN fallback directs user to paste share code on camera error',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: QrScanPage(
            acceptPrefixes: const ['CMD1:'],
            showPinFallback: false,
            title: 'Escanear QR do perfil',
            hint: 'Aponte a câmera para o QR code do perfil compartilhado',
            scannerBuilder: (ctx, onDetect, errorBuilder) => errorBuilder(
              ctx,
              const MobileScannerException(
                errorCode: MobileScannerErrorCode.permissionDenied,
              ),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('qr_camera_error_card')),
        findsOneWidget,
      );
      expect(find.textContaining('paste the share code'), findsOneWidget);
      expect(find.textContaining('6-digit PIN'), findsNothing);
      expect(
        find.byKey(const ValueKey('qr_error_pair_pin_button')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('qr_bottom_pair_pin_button')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'ShareProfileDialog shows Retry on error, recovers, and explains omitted QR for large profiles',
    (tester) async {
      var attempts = 0;
      final client = _FakeShareCommandClient(
        onEncode: (_) async {
          attempts++;
          if (attempts == 1) {
            throw Exception('PC temporarily disconnected');
          }
          return const SharedProfileCode(
            code: 'CMD1:largeProfilePayload',
            name: 'Big Deck',
            buttonCount: 30,
            strippedSecrets: true,
            qrPngBase64: null,
          );
        },
      );
      final controller = StreamDeckController(client: client);
      addTearDown(controller.dispose);
      final profile = DeckProfile(
        id: 'p1',
        name: 'Big Deck',
        rows: 5,
        columns: 6,
        buttons: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ShareProfileDialog(controller: controller, profile: profile),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('share_retry_button')), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('share_retry_button')));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.byKey(const ValueKey('share_retry_button')), findsNothing);
      expect(
        find.byKey(const ValueKey('share_qr_size_notice')),
        findsOneWidget,
      );
      expect(
        find.textContaining('too large to generate a QR code'),
        findsOneWidget,
      );
      expect(find.text('CMD1:largeProfilePayload'), findsOneWidget);
    },
  );

  testWidgets(
    'ShareProfileDialog handles malformed base64 QR payload without throwing',
    (tester) async {
      final client = _FakeShareCommandClient(
        onEncode: (_) async => const SharedProfileCode(
          code: 'CMD1:validCode',
          name: 'Corrupt QR Deck',
          buttonCount: 4,
          strippedSecrets: false,
          qrPngBase64: '%%%not-valid-base64%%%',
        ),
      );
      final controller = StreamDeckController(client: client);
      addTearDown(controller.dispose);
      final profile = DeckProfile(
        id: 'p2',
        name: 'Corrupt QR Deck',
        rows: 2,
        columns: 2,
        buttons: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ShareProfileDialog(controller: controller, profile: profile),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('CMD1:validCode'), findsOneWidget);
    },
  );

  testWidgets(
    'ImportSharedProfileDialog renders privileged-action warning via StatusBanner with polite liveRegion',
    (tester) async {
      final client = _FakeShareCommandClient(
        onPreview: (code) async {
          expect(code, 'CMD1:PRIV');
          return const SharedProfilePreview(
            name: 'Admin Deck',
            buttonCount: 4,
            rows: 2,
            columns: 2,
            actionTypes: ['script'],
            containsPrivilegedActions: true,
          );
        },
      );
      final controller = StreamDeckController(client: client);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ImportSharedProfileDialog(
              controller: controller,
              canScanQr: true,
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
        tr(
          'Este perfil contém ações privilegiadas que exigem aprovação no PC.',
        ),
      );
    },
  );
}
