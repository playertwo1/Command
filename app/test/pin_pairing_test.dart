import 'package:command/core/command_client/control_certificate_pin.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/config/control_pairing_credential.dart';
import 'package:command/src/config/control_pairing_transport_io.dart';
import 'package:command/src/config/pairing_flow.dart';
import 'package:command/src/config/pin_pairing_sheet.dart';
import 'package:command/src/config/qr_scan_page.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:command/src/welcome/welcome_page.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'formatControlCertificateCheckCode and normalizeControlCertificateCheckCode',
    () {
      final pin = 'a1b2c3d4${List.filled(56, '0').join()}';
      expect(formatControlCertificateCheckCode(pin), 'A1B2-C3D4');
      expect(normalizeControlCertificateCheckCode(' a1b2 - c3d4 '), 'A1B2C3D4');
      expect(
        buildControlPairingPinExchangePayload(
          '123 456',
          hostname: 'Pixel-9',
          operatingSystem: 'android',
        ),
        {'pin': '123456', 'deviceName': 'Pixel-9', 'platform': 'Android'},
      );
    },
  );

  testWidgets(
    'QrScanPage renders actionable camera errorBuilder and switches to PIN fallback in one tap',
    (tester) async {
      String? popResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  popResult = await Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => QrScanPage(
                        scannerBuilder: (ctx, onDetect, errorBuilder) =>
                            errorBuilder(
                              ctx,
                              const MobileScannerException(
                                errorCode:
                                    MobileScannerErrorCode.permissionDenied,
                              ),
                            ),
                      ),
                    ),
                  );
                },
                child: const Text('open-qr'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-qr'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('qr_camera_error_card')),
        findsOneWidget,
      );
      expect(find.textContaining('Permissão da câmera negada'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('qr_error_pair_pin_button')));
      await tester.pumpAndSettle();

      expect(popResult, QrScanPage.pinFallbackResult);
    },
  );

  testWidgets(
    'QrScanPage bottom Pair with PIN button returns pinFallbackResult',
    (tester) async {
      String? popResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  popResult = await Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => QrScanPage(
                        scannerBuilder: (_, __, ___) => const SizedBox.expand(),
                      ),
                    ),
                  );
                },
                child: const Text('open-qr'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-qr'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('qr_bottom_pair_pin_button')));
      await tester.pumpAndSettle();

      expect(popResult, QrScanPage.pinFallbackResult);
    },
  );

  testWidgets(
    'WelcomePage Pair with PIN submits 6-digit PIN over HTTPS, stores pinned credential, and navigates to /home',
    (tester) async {
      final certPin = 'a1b2c3d4${List.filled(56, 'f').join()}';
      ControlPairingPinRequest? capturedRequest;
      String? appliedPin;

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => WelcomePage(
              pairingFlow: PairingFlow(
                exchangePin: (req) async {
                  capturedRequest = req;
                  return ControlPairingCredential(
                    deviceId: '11111111-2222-3333-4444-555555555555',
                    credential: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
                    apiKey: 'pin-paired-api-key',
                    certificatePin: certPin,
                  );
                },
                fetchName: (_) async {},
                applyConnection: (_, __, {certificatePin}) async {
                  appliedPin = certificatePin;
                },
                isDeckEmpty: () async => false,
              ),
            ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('welcome_pair_pin_button')),
      );
      await tester.tap(find.byKey(const ValueKey('welcome_pair_pin_button')));
      await tester.pumpAndSettle();

      expect(find.byType(PinPairingSheet), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('pin_sheet_host_field')),
        '100.88.12.34',
      );
      await tester.enterText(
        find.byKey(const ValueKey('pin_sheet_pin_field')),
        '482913',
      );
      await tester.enterText(
        find.byKey(const ValueKey('pin_sheet_check_code_field')),
        'A1B2-C3D4',
      );

      await tester.tap(find.byKey(const ValueKey('pin_sheet_submit_button')));
      await tester.pumpAndSettle();

      expect(capturedRequest, isNotNull);
      expect(capturedRequest!.host, '100.88.12.34');
      expect(capturedRequest!.port, 4788);
      expect(capturedRequest!.pin, '482913');
      expect(capturedRequest!.expectedCheckCode, 'A1B2-C3D4');

      expect(find.text('home-route'), findsOneWidget);
      expect(appliedPin, certPin);

      final pcs = await PcStore.load();
      expect(pcs, hasLength(1));
      expect(pcs.single.ip, '100.88.12.34');
      expect(pcs.single.tailscaleIp, '100.88.12.34');
      expect(pcs.single.controlCertificatePin, certPin);
      expect(pcs.single.apiKey, 'pin-paired-api-key');
    },
  );

  testWidgets(
    'WelcomePage opens PinPairingSheet when QrScanPage returns pinFallbackResult',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) =>
                WelcomePage(scanQr: (_) async => QrScanPage.pinFallbackResult),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );

      await tester.ensureVisible(find.text('Já instalei no PC: parear'));
      await tester.tap(find.text('Já instalei no PC: parear'));
      await tester.pumpAndSettle();

      expect(find.byType(PinPairingSheet), findsOneWidget);
    },
  );

  testWidgets(
    'ConfigPage PinPairingSheet accepts pasted command://control-pair URI using pinned-TLS exchange path',
    (tester) async {
      final certPin = List.filled(64, 'b').join();
      final uri =
          'command://control-pair?ip=192.168.1.44&httpPort=4787&port=4788&ticket=CopiedTicket_12345678901234&pin=$certPin';
      var ticketExchangeCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
              pairingFlow: PairingFlow(
                exchangeTicket: (qr) async {
                  ticketExchangeCalled = true;
                  expect(qr.ip, '192.168.1.44');
                  expect(qr.pin, certPin);
                  return const ControlPairingCredential(
                    deviceId: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                    credential: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
                    apiKey: 'pasted-uri-api-key',
                  );
                },
                fetchName: (_) async {},
                applyConnection: (_, __, {certificatePin}) async {},
                isDeckEmpty: () async => false,
              ),
            ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('config_pair_pin_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Colar código'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('pin_sheet_uri_field')),
        uri,
      );
      await tester.tap(
        find.byKey(const ValueKey('pin_sheet_submit_uri_button')),
      );
      await tester.pumpAndSettle();

      expect(ticketExchangeCalled, isTrue);
      expect(find.text('home-route'), findsOneWidget);
      final pcs = await PcStore.load();
      expect(pcs, hasLength(1));
      expect(pcs.single.controlCertificatePin, certPin);
      expect(pcs.single.apiKey, 'pasted-uri-api-key');
    },
  );

  testWidgets(
    'ConfigPage unpaired mDNS host PIN button prefills host IP and completes pairing',
    (tester) async {
      final certPin = 'deadbeef${List.filled(56, '1').join()}';
      ControlPairingPinRequest? capturedRequest;

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
              discoverDevices: () async => const [
                DiscoveredCommandDevice(
                  name: 'OFFICE-PC',
                  ip: '192.168.1.95',
                  port: 4787,
                ),
              ],
              pairingFlow: PairingFlow(
                exchangePin: (req) async {
                  capturedRequest = req;
                  return ControlPairingCredential(
                    deviceId: '22222222-3333-4444-5555-666666666666',
                    credential: 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC',
                    apiKey: 'mdns-pin-api-key',
                    certificatePin: certPin,
                  );
                },
                fetchName: (_) async {},
                applyConnection: (_, __, {certificatePin}) async {},
                isDeckEmpty: () async => false,
              ),
            ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pesquisar Servidor'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('mdns_pair_pin_192.168.1.95')),
      );
      await tester.pumpAndSettle();

      final hostField = tester.widget<TextField>(
        find.byKey(const ValueKey('pin_sheet_host_field')),
      );
      expect(hostField.controller?.text, '192.168.1.95');

      await tester.enterText(
        find.byKey(const ValueKey('pin_sheet_pin_field')),
        '654321',
      );
      await tester.tap(find.byKey(const ValueKey('pin_sheet_submit_button')));
      await tester.pumpAndSettle();

      expect(capturedRequest, isNotNull);
      expect(capturedRequest!.host, '192.168.1.95');
      expect(capturedRequest!.port, 4788);
      expect(capturedRequest!.httpPort, 4787);
      expect(capturedRequest!.pin, '654321');
      expect(find.text('home-route'), findsOneWidget);

      final pcs = await PcStore.load();
      expect(pcs, hasLength(1));
      expect(pcs.single.ip, '192.168.1.95');
      expect(pcs.single.controlCertificatePin, certPin);
    },
  );

  testWidgets(
    'PinPairingSheet shows inline StatusBanner error, auto-discovers LAN PCs, awaits onUpdated, and exposes heading semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        var onUpdatedCalled = false;
        var failPin = true;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            routes: {
              '/': (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showPinPairingSheet(
                        ctx,
                        discoverDevices: () async => const [
                          DiscoveredCommandDevice(
                            name: 'STUDIO-PC',
                            ip: '192.168.1.77',
                            port: 4787,
                          ),
                        ],
                        pairingFlow: PairingFlow(
                          exchangePin: (_) async {
                            if (failPin) {
                              throw Exception('PIN inválido');
                            }
                            return ControlPairingCredential(
                              deviceId: '33333333-4444-5555-6666-777777777777',
                              credential:
                                  'DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD',
                              apiKey: 'studio-api-key',
                              certificatePin: List.filled(64, 'c').join(),
                            );
                          },
                          fetchName: (_) async {},
                          applyConnection: (_, __, {certificatePin}) async {},
                          isDeckEmpty: () async => false,
                        ),
                        onUpdated: () async {
                          onUpdatedCalled = true;
                        },
                      );
                    },
                    child: const Text('Open PIN'),
                  ),
                ),
              ),
              '/home': (_) => const Scaffold(body: Text('home-route')),
            },
          ),
        );

        await tester.tap(find.text('Open PIN'));
        await tester.pumpAndSettle();

        // Auto LAN discovery populates chip and tapping fills host IP
        expect(find.text('STUDIO-PC (192.168.1.77)'), findsOneWidget);
        await tester.tap(find.text('STUDIO-PC (192.168.1.77)'));
        await tester.pumpAndSettle();

        final hostField = tester.widget<TextField>(
          find.byKey(const ValueKey('pin_sheet_host_field')),
        );
        expect(hostField.controller?.text, '192.168.1.77');

        // Failed PIN shows inline StatusBanner inside the sheet
        await tester.enterText(
          find.byKey(const ValueKey('pin_sheet_pin_field')),
          '111222',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('pin_sheet_submit_button')),
        );
        await tester.tap(find.byKey(const ValueKey('pin_sheet_submit_button')));
        await tester.pumpAndSettle();

        final errorBanner = find.byKey(
          const ValueKey('pin_sheet_error_banner'),
        );
        expect(errorBanner, findsOneWidget);
        expect(
          tester.getSemantics(errorBanner).flagsCollection.isLiveRegion,
          isTrue,
        );
        expect(onUpdatedCalled, isFalse);

        // Retry with valid PIN awaits onUpdated before navigating
        failPin = false;
        await tester.ensureVisible(
          find.byKey(const ValueKey('pin_sheet_submit_button')),
        );
        await tester.tap(find.byKey(const ValueKey('pin_sheet_submit_button')));
        await tester.pumpAndSettle();

        expect(onUpdatedCalled, isTrue);
        expect(find.text('home-route'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    },
  );
}
