import 'package:command/core/core.dart' show Dio, HttpClientAdapter, RequestOptions, ResponseBody;
import 'package:command/src/config/config_page.dart';
import 'package:command/src/config/control_pairing_credential.dart';
import 'package:command/src/config/pairing_flow.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:typed_data';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'unified QR scan saves API key, certificate pin and control credential in one step',
    (tester) async {
      final pin = List.filled(64, 'e').join();
      final unifiedQr =
          'command://control-pair?ip=192.168.10.20&httpPort=4787&port=4788&ticket=OneTimeTicket_1234567890123&pin=$pin';
      String? appliedUrl;
      String? appliedCredential;
      String? appliedPin;

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
              scanQr: (_, {hintOverride}) async => unifiedQr,
              pairingFlow: PairingFlow(
                exchangeTicket: (qr) async {
                  expect(qr.ip, '192.168.10.20');
                  expect(qr.httpPort, 4787);
                  expect(qr.port, 4788);
                  expect(qr.pin, pin);
                  return const ControlPairingCredential(
                    deviceId: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                    credential: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
                    apiKey: 'pc-api-key-unified',
                  );
                },
                fetchName: (_) async {},
                applyConnection: (url, credential, {certificatePin}) async {
                  appliedUrl = url;
                  appliedCredential = credential;
                  appliedPin = certificatePin;
                },
              ),
            ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Parear (QR)'));
      await tester.pumpAndSettle();

      expect(find.text('home-route'), findsOneWidget);
      expect(appliedUrl, 'https://192.168.10.20:4788');
      expect(appliedCredential, 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB');
      expect(appliedPin, pin);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(Constants.ipAddrKey), '192.168.10.20');
      expect(prefs.getString(Constants.portKey), '4787');
      expect(prefs.getString(Constants.apiKeyKey), 'pc-api-key-unified');

      final pcs = await PcStore.load();
      expect(pcs, hasLength(1));
      expect(pcs.single.ip, '192.168.10.20');
      expect(pcs.single.port, '4787');
      expect(pcs.single.apiKey, 'pc-api-key-unified');
      expect(pcs.single.controlDeviceId, 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee');
      expect(pcs.single.controlCertificatePin, pin);
      expect(
        pcs.single.controlCredential,
        'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
      );
    },
  );

  testWidgets(
    'legacy command://pair and droiddeck:// QR codes still pair without regression',
    (tester) async {
      for (final legacyQr in [
        'command://pair?ip=192.168.1.77&port=4787&key=legacy-key-1',
        'droiddeck://pair?ip=192.168.1.78&port=4787&key=legacy-key-2',
      ]) {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        String? appliedKey;

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(legacyQr),
            routes: {
              '/': (_) => ConfigPage(
                scanQr: (_, {hintOverride}) async => legacyQr,
                pairingFlow: PairingFlow(
                  exchangeTicket: (_) async =>
                      throw StateError('Should not call HTTPS exchange'),
                  fetchName: (_) async {},
                  applyConnection: (_, key, {certificatePin}) async =>
                      appliedKey = key,
                ),
              ),
              '/home': (_) => const Scaffold(body: Text('home-route')),
            },
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Parear (QR)'));
        await tester.pumpAndSettle();

        expect(find.text('home-route'), findsOneWidget);
        expect(appliedKey, isNotNull);
        final pcs = await PcStore.load();
        expect(pcs, hasLength(1));
        expect(pcs.single.apiKey, appliedKey);
      }
    },
  );

  testWidgets(
    'expired or rejected ticket shows error snackbar and stays on ConfigPage',
    (tester) async {
      final pin = List.filled(64, 'f').join();
      final unifiedQr =
          'command://control-pair?ip=192.168.10.21&httpPort=4787&port=4788&ticket=ExpiredTicket_1234567890123&pin=$pin';

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
              scanQr: (_, {hintOverride}) async => unifiedQr,
              pairingFlow: PairingFlow(
                exchangeTicket: (_) async => throw Exception('401 Unauthorized'),
                fetchName: (_) async {},
                applyConnection: (_, __, {certificatePin}) async {},
              ),
            ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Parear (QR)'));
      await tester.pumpAndSettle();

      expect(find.text('home-route'), findsNothing);
      expect(find.byType(ConfigPage), findsOneWidget);
      expect(await PcStore.load(), isEmpty);
      expect(
        find.textContaining('Não foi possível autorizar o controle remoto'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'discovered unpaired PC card opens QR scanner with PC guidance instead of filling bare IP',
    (tester) async {
      final pin = List.filled(64, 'd').join();
      final unifiedQr =
          'command://control-pair?ip=192.168.1.90&httpPort=4787&port=4788&ticket=MdnsTicket_1234567890123456&pin=$pin';
      String? capturedHint;

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
              discoverDevices: () async => [
                const DiscoveredCommandDevice(
                  name: 'WORKSTATION-01',
                  ip: '192.168.1.90',
                  port: 4787,
                ),
              ],
              scanQr: (_, {hintOverride}) async {
                capturedHint = hintOverride;
                return unifiedQr;
              },
              pairingFlow: PairingFlow(
                exchangeTicket: (_) async => const ControlPairingCredential(
                  deviceId: '12345678-1234-1234-1234-1234567890ab',
                  credential: 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC',
                  apiKey: 'mdns-paired-api-key',
                ),
                fetchName: (_) async {},
                applyConnection: (_, __, {certificatePin}) async {},
              ),
            ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pesquisar Servidor'));
      await tester.pumpAndSettle();

      // Bare manual IP field and Save button should NOT be rendered on mobile.
      expect(find.byType(TextField), findsNothing);
      expect(find.text('IP do Servidor'), findsNothing);
      expect(find.text('Salvar'), findsNothing);

      expect(find.text('WORKSTATION-01'), findsOneWidget);
      expect(
        find.textContaining('Escaneie o QR no PC para parear'),
        findsOneWidget,
      );

      // Tapping the discovered unpaired PC card launches QR scan with PC-specific hint.
      await tester.tap(find.text('WORKSTATION-01'));
      await tester.pumpAndSettle();

      expect(capturedHint, contains('WORKSTATION-01'));
      expect(find.text('home-route'), findsOneWidget);
      final pcs = await PcStore.load();
      expect(pcs.single.apiKey, 'mdns-paired-api-key');
    },
  );

  testWidgets(
    'unified QR scan with tsIp saves both lanIp and tailscaleIp',
    (tester) async {
      final pin = List.filled(64, 'a').join();
      final unifiedQr =
          'command://control-pair?ip=192.168.10.25&httpPort=4787&port=4788&ticket=OneTimeTicket_1234567890123&pin=$pin&tsIp=100.88.44.22';

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/': (_) => ConfigPage(
              scanQr: (_, {hintOverride}) async => unifiedQr,
              pairingFlow: PairingFlow(
                exchangeTicket: (qr) async {
                  expect(qr.ip, '192.168.10.25');
                  expect(qr.tailscaleIp, '100.88.44.22');
                  return const ControlPairingCredential(
                    deviceId: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                    credential: 'CREDENTIAL_TOKEN_TS',
                    apiKey: 'pc-api-key-ts',
                  );
                },
                fetchName: (_) async {},
                applyConnection: (_, __, {certificatePin}) async {},
              ),
            ),
            '/home': (_) => const Scaffold(body: Text('home-route')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Parear (QR)'));
      await tester.pumpAndSettle();

      final pcs = await PcStore.load();
      expect(pcs, hasLength(1));
      expect(pcs.single.ip, '192.168.10.25');
      expect(pcs.single.lanIp, '192.168.10.25');
      expect(pcs.single.tailscaleIp, '100.88.44.22');
    },
  );

  test(
    'fetchPcName refreshes tailscaleIp and lanIp from /api/system/info without overwriting custom name',
    () async {
      final pin = List.filled(64, 'b').join();
      final pc = await PcStore.upsert(
        name: 'Meu Desktop',
        ip: '192.168.1.30',
        port: '4787',
        controlPort: '4788',
      );
      await PcStore.setControlCredential(
        pcId: pc.id,
        deviceId: 'dev-1',
        certificatePin: pin,
        credential: 'cred-token',
        controlPort: '4788',
      );
      final loaded = (await PcStore.load()).single;

      final dio = Dio();
      dio.httpClientAdapter = _FakeSystemInfoAdapter({
        'name': 'WINDOWS-HOST',
        'version': '1.0.0',
        'lanIp': '192.168.1.30',
        'tailscaleIp': '100.91.22.33',
      });

      await fetchPcName(loaded, dioClient: dio);

      final refreshed = (await PcStore.load()).single;
      expect(refreshed.name, 'Meu Desktop');
      expect(refreshed.ip, '192.168.1.30');
      expect(refreshed.lanIp, '192.168.1.30');
      expect(refreshed.tailscaleIp, '100.91.22.33');
    },
  );

  testWidgets(
    'mobile ConfigPage hides manual IP field and Salvar button, promotes Parear (QR) to FilledButton, and shows QR-only helper caption',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: ConfigPage()),
      );
      await tester.pumpAndSettle();

      expect(find.text('IP do Servidor'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Salvar'), findsNothing);

      final pairBtnFinder = find.byKey(const ValueKey('config_pair_qr_button'));
      expect(pairBtnFinder, findsOneWidget);
      expect(tester.widget(pairBtnFinder), isA<FilledButton>());
      expect(find.text('Pesquisar Servidor'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('config_troubleshooter_button')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'mobile _saveAndGoBack blocks unpinned IP before PcStore.upsert and does not trigger legacy_repair_banner',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: ConfigPage()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<ConfigPageState>(find.byType(ConfigPage));
      await state.saveManualIpForTest('192.168.1.99');
      await tester.pumpAndSettle();

      expect(await PcStore.load(), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(Constants.ipAddrKey), isNull);
      expect(prefs.getString(Constants.portKey), isNull);
      expect(find.byKey(const Key('legacy_repair_banner')), findsNothing);
      expect(
        find.textContaining('Pareie pelo QR no PC para ativar HTTPS seguro'),
        findsOneWidget,
      );
    },
  );
}

class _FakeSystemInfoAdapter implements HttpClientAdapter {
  _FakeSystemInfoAdapter(this.payload);

  final Map<String, dynamic> payload;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
