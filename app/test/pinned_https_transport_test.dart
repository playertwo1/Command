import 'dart:convert';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/config/config_page.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/pages/splash/splash_page.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _RecordingSignalR extends SignalRService {
  final List<({String baseUrl, String? apiKey, String? bearer, String? pin})>
  initCalls = [];

  @override
  Future<void> init(
    String baseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    initCalls.add((
      baseUrl: baseUrl,
      apiKey: apiKey,
      bearer: bearerToken,
      pin: certificatePin,
    ));
    currentUrl.value = baseUrl;
    connectionStatus.value = 'Connected';
  }

  @override
  Future<void> dispose() async {}
}

class _CapturingHttpClient extends http.BaseClient {
  final Map<String, int> statusByHost;
  final List<http.BaseRequest> requests = [];

  _CapturingHttpClient(this.statusByHost);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final code = statusByHost[request.url.host] ?? 404;
    return http.StreamedResponse(Stream.value(utf8.encode('{}')), code);
  }
}

/// Generates a real ephemeral self-signed X.509 certificate and private key via
/// openssl and returns the SecurityContext along with the exact SHA-256 hex pin
/// of the certificate DER bytes.
Future<({SecurityContext context, String sha256Pin, Directory tempDir})>
_createEphemeralTlsCert() async {
  final tempDir = await Directory.systemTemp.createTemp('cmd_pinned_tls_');
  final keyPath = '${tempDir.path}/server.key';
  final certPath = '${tempDir.path}/server.pem';
  final derPath = '${tempDir.path}/server.der';

  final genResult = await Process.run('openssl', [
    'req',
    '-x509',
    '-newkey',
    'rsa:2048',
    '-keyout',
    keyPath,
    '-out',
    certPath,
    '-days',
    '1',
    '-nodes',
    '-subj',
    '/CN=127.0.0.1',
  ]);
  if (genResult.exitCode != 0) {
    throw StateError('openssl req failed: ${genResult.stderr}');
  }

  final derResult = await Process.run('openssl', [
    'x509',
    '-in',
    certPath,
    '-outform',
    'DER',
    '-out',
    derPath,
  ]);
  if (derResult.exitCode != 0) {
    throw StateError('openssl x509 failed: ${derResult.stderr}');
  }

  final derBytes = await File(derPath).readAsBytes();
  final pin = sha256.convert(derBytes).toString().toLowerCase();

  final ctx = SecurityContext()
    ..useCertificateChain(certPath)
    ..usePrivateKey(keyPath);

  return (context: ctx, sha256Pin: pin, tempDir: tempDir);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PcStore.currentId = null;
  });

  group('Real TLS certificate pinning (fail-closed)', () {
    test(
      'CommandClient and ReconnectionFallbackService succeed on matching SHA-256 pin with Bearer auth and fail closed on mismatched pin',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final cert = await _createEphemeralTlsCert();
        final capturedAuthHeaders = <String?>[];
        final capturedApiKeys = <String?>[];

        final server = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          cert.context,
        );
        server.listen((request) async {
          capturedAuthHeaders.add(request.headers.value('authorization'));
          capturedApiKeys.add(request.headers.value('x-api-key'));
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'hostName': 'PINNED-HOST',
                'status': 'ok',
                'serverTimeUtc': DateTime.now().toUtc().toIso8601String(),
              }),
            );
          await request.response.close();
        });

        try {
          final baseUrl = 'https://127.0.0.1:${server.port}';
          const token = 'device-bearer-token-999';

          // 1) Matching pin succeeds and sends Authorization: Bearer without X-API-KEY.
          final matchingClient = CommandClient(baseUrl: baseUrl);
          matchingClient.configurePinnedHttps(
            baseUrl: baseUrl,
            bearerToken: token,
            certificatePin: cert.sha256Pin,
          );

          final ping = await matchingClient.ping();
          expect(ping.hostName, equals('PINNED-HOST'));
          expect(capturedAuthHeaders.last, equals('Bearer $token'));
          expect(capturedApiKeys.last, isNull);

          // 2) Mismatched pin fails closed before any HTTP request reaches the server.
          final countBeforeMismatch = capturedAuthHeaders.length;
          final mismatchedClient = CommandClient(baseUrl: baseUrl);
          mismatchedClient.configurePinnedHttps(
            baseUrl: baseUrl,
            bearerToken: token,
            certificatePin: List.filled(64, '0').join(),
          );

          await expectLater(mismatchedClient.ping(), throwsA(isA<Object>()));
          expect(capturedAuthHeaders.length, equals(countBeforeMismatch));

          // 3) ReconnectionFallbackService.probeAddress succeeds with matching pin
          //    and fails closed with mismatched pin.
          final fallback = ReconnectionFallbackService();
          final okMatch = await fallback.probeAddress(
            '127.0.0.1',
            '${server.port}',
            timeout: const Duration(seconds: 3),
            bearerToken: token,
            certificatePin: cert.sha256Pin,
          );
          expect(okMatch, isTrue);
          expect(capturedAuthHeaders.last, equals('Bearer $token'));
          expect(capturedApiKeys.last, isNull);

          final okMismatch = await fallback.probeAddress(
            '127.0.0.1',
            '${server.port}',
            timeout: const Duration(seconds: 3),
            bearerToken: token,
            certificatePin: List.filled(64, 'a').join(),
          );
          expect(okMismatch, isFalse);
        } finally {
          await server.close(force: true);
          await cert.tempDir.delete(recursive: true);
        }
      }, _RealHttpOverrides()),
    );
  });

  group('SavedPc, Tailscale fallback, and token redaction', () {
    test(
      'SavedPc persists controlPort, uses https:// when pinned, and keeps controlCredential out of SharedPreferences',
      () async {
        final pin = List.filled(64, 'b').join();
        final pc = await PcStore.upsert(
          name: 'StudioPC',
          ip: '192.168.1.42',
          port: '4787',
          controlPort: '5443',
          apiKey: 'legacy-key',
        );
        expect(pc.hasPinnedControl, isFalse);
        expect(pc.baseUrl, equals('http://192.168.1.42:4787'));

        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-uuid-1',
          certificatePin: pin,
          credential: 'super-secret-device-token',
          controlPort: '5443',
        );

        final loaded = (await PcStore.load()).single;
        expect(loaded.hasPinnedControl, isTrue);
        expect(loaded.controlPort, equals('5443'));
        expect(loaded.baseUrl, equals('https://192.168.1.42:5443'));
        expect(loaded.controlCredential, equals('super-secret-device-token'));

        // Ensure controlCredential is never written to SharedPreferences.
        final prefs = await SharedPreferences.getInstance();
        for (final key in prefs.getKeys()) {
          final value = prefs.get(key)?.toString() ?? '';
          expect(value, isNot(contains('super-secret-device-token')));
        }
        expect(prefs.getString(Constants.controlPortKey), equals('5443'));
      },
    );

    test(
      'ReconnectionFallbackService probes Tailscale IP over pinned HTTPS with Bearer token',
      () async {
        final pin = List.filled(64, 'c').join();
        final pc = await PcStore.upsert(
          name: 'TailscalePC',
          ip: '192.168.1.10',
          port: '4787',
          controlPort: '4788',
          apiKey: 'legacy-key',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-ts',
          certificatePin: pin,
          credential: 'ts-bearer-token',
          controlPort: '4788',
        );
        final pinnedPc = (await PcStore.load()).single;

        final mockHttp = _CapturingHttpClient({
          '192.168.1.10': 404,
          '100.64.10.20': 200,
        });

        final service = ReconnectionFallbackService(httpClient: mockHttp);
        final resolved = await service.resolveWorkingAddress(
          pinnedPc,
          discoveredDevices: [
            DiscoveredCommandDevice(
              name: 'TailscalePC',
              ip: '100.64.10.20',
              certPin: pin,
            ),
          ],
        );

        expect(resolved, equals('100.64.10.20'));
        final tsReq = mockHttp.requests.firstWhere(
          (r) => r.url.host == '100.64.10.20',
        );
        expect(
          tsReq.url.toString(),
          equals('https://100.64.10.20:4788/api/ping'),
        );
        expect(
          tsReq.headers['Authorization'],
          equals('Bearer ts-bearer-token'),
        );
        expect(tsReq.headers['X-API-KEY'], isNull);
      },
    );

    test(
      'CommandHttpTransport.sanitizeError redacts Bearer tokens and access_token',
      () {
        const raw =
            'DioException Authorization: Bearer secretToken_12345 url=https://192.168.1.10:4788/deckHub?access_token=topSecret99&x=1';
        final sanitized = CommandHttpTransport.sanitizeError(raw);
        expect(sanitized, isNot(contains('secretToken_12345')));
        expect(sanitized, isNot(contains('topSecret99')));
        expect(sanitized, contains('Bearer ***'));
        expect(sanitized, contains('access_token=***'));
      },
    );

    test(
      'PcConnections passes pinned HTTPS baseUrl, bearerToken, and certificatePin for secondary PCs',
      () async {
        final pinA = List.filled(64, 'a').join();
        final pinB = List.filled(64, 'b').join();
        final pcA = await PcStore.upsert(
          ip: '10.0.0.1',
          port: '4787',
          apiKey: 'ka',
        );
        await PcStore.setControlCredential(
          pcId: pcA.id,
          deviceId: 'dev-a',
          certificatePin: pinA,
          credential: 'cred-a',
        );
        final pcB = await PcStore.upsert(
          ip: '10.0.0.2',
          port: '4787',
          apiKey: 'kb',
        );
        await PcStore.setControlCredential(
          pcId: pcB.id,
          deviceId: 'dev-b',
          certificatePin: pinB,
          credential: 'cred-b',
          controlPort: '4788',
        );
        final all = await PcStore.load();
        await PcStore.select(all.first);

        final primary = _RecordingSignalR();
        final created = <_RecordingSignalR>[];
        final conns = PcConnections(
          primary,
          factory: () {
            final s = _RecordingSignalR();
            created.add(s);
            return s;
          },
        );

        await conns.connectSecondary(all[1]);
        expect(created, hasLength(1));
        expect(created.single.initCalls, hasLength(1));
        expect(
          created.single.initCalls.single.baseUrl,
          equals('https://10.0.0.2:4788'),
        );
        expect(created.single.initCalls.single.bearer, equals('cred-b'));
        expect(created.single.initCalls.single.pin, equals(pinB));
        expect(created.single.initCalls.single.apiKey, isNull);
      },
    );
  });

  group('Legacy unpinned profile guided re-pairing', () {
    tearDown(() async {
      await GetIt.I.reset();
    });

    testWidgets(
      'SplashPage redirects legacy unpinned profile to /config without connecting over HTTP',
      (tester) async {
        await PcStore.upsert(
          name: 'LegacyPC',
          ip: '192.168.1.99',
          port: '4787',
          apiKey: 'legacy-plaintext-key',
        );

        final signalR = _RecordingSignalR();
        final client = CommandClient(baseUrl: 'http://unset:4787');
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

        await tester.pumpWidget(
          MaterialApp(
            routes: {
              '/': (_) => const SplashPage(),
              '/config': (_) => const Scaffold(body: Text('config-route')),
              '/home': (_) => const Scaffold(body: Text('home-route')),
              '/welcome': (_) => const Scaffold(body: Text('welcome-route')),
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('config-route'), findsOneWidget);
        expect(find.text('home-route'), findsNothing);
        expect(signalR.initCalls, isEmpty);
        expect(client.baseUrl, equals('http://unset:4787'));
      },
    );

    testWidgets(
      'ConfigPage displays legacy re-pairing banner when a saved PC lacks pinned control credentials',
      (tester) async {
        final signalR = _RecordingSignalR();
        GetIt.I.registerSingleton<SignalRService>(signalR);
        GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

        await PcStore.upsert(
          name: 'LegacyPC',
          ip: '192.168.1.99',
          port: '4787',
          apiKey: 'legacy-plaintext-key',
        );

        await tester.pumpWidget(const MaterialApp(home: ConfigPage()));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('legacy_repair_banner')), findsOneWidget);
        expect(find.text('Re-pareamento seguro necessário'), findsOneWidget);
        expect(find.text('Re-parear com QR'), findsOneWidget);
        expect(
          find.textContaining('Requer re-pareamento (QR)'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'ConfigPage hides legacy re-pairing banner when all saved PCs have pinned control credentials',
      (tester) async {
        final signalR = _RecordingSignalR();
        GetIt.I.registerSingleton<SignalRService>(signalR);
        GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

        final pc = await PcStore.upsert(
          name: 'PinnedPC',
          ip: '192.168.1.50',
          port: '4787',
          apiKey: 'legacy-key',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-1',
          certificatePin: List.filled(64, 'e').join(),
          credential: 'cred-1',
        );

        await tester.pumpWidget(const MaterialApp(home: ConfigPage()));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('legacy_repair_banner')), findsNothing);
        expect(find.text('IP do Servidor'), findsNothing);
        expect(find.text('Salvar'), findsNothing);
        expect(
          find.text(
            'Para acrescentar outro PC, pareie com o QR exibido na bandeja do Windows.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('digite o IP'), findsNothing);
      },
    );

    testWidgets(
      'ConfigPage saveAndGoBack on mobile with unrecognized IP leaves PcStore and SharedPreferences unchanged',
      (tester) async {
        final signalR = _RecordingSignalR();
        final client = CommandClient(baseUrl: 'https://192.168.1.50:4788');
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

        final pin = List.filled(64, 'e').join();
        final pc = await PcStore.upsert(
          name: 'PinnedPC',
          ip: '192.168.1.50',
          port: '4787',
          controlPort: '4788',
          apiKey: 'legacy-key',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-1',
          certificatePin: pin,
          credential: 'cred-1',
          controlPort: '4788',
        );

        final prefs = await SharedPreferences.getInstance();
        final ipBefore = prefs.getString(Constants.ipAddrKey);
        final portBefore = prefs.getString(Constants.portKey);
        final currentIdBefore = PcStore.currentId;

        final configKey = GlobalKey<ConfigPageState>();
        await tester.pumpWidget(
          MaterialApp(
            routes: {
              '/': (_) => ConfigPage(key: configKey),
              '/home': (_) => const Scaffold(body: Text('home-route')),
            },
          ),
        );
        await tester.pumpAndSettle();

        await configKey.currentState!.saveAndGoBack(ipOverride: '192.168.1.99');
        await tester.pumpAndSettle();

        final pcsAfter = await PcStore.load();
        expect(pcsAfter, hasLength(1));
        expect(pcsAfter.single.id, equals(pc.id));
        expect(pcsAfter.single.ip, equals('192.168.1.50'));
        expect(PcStore.currentId, equals(currentIdBefore));
        expect(prefs.getString(Constants.ipAddrKey), equals(ipBefore));
        expect(prefs.getString(Constants.portKey), equals(portBefore));
        expect(find.byKey(const Key('legacy_repair_banner')), findsNothing);
        expect(find.text('home-route'), findsNothing);
        expect(
          find.textContaining('Pareie pelo QR no PC para ativar HTTPS seguro'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Atualizar IP updates pinned PC and reconnects when pinned HTTPS probe succeeds',
      (tester) async {
        final signalR = _RecordingSignalR();
        final client = CommandClient(baseUrl: 'https://192.168.1.50:4788');
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

        final pin = List.filled(64, 'a').join();
        final pc = await PcStore.upsert(
          name: 'WorkPC',
          ip: '192.168.1.50',
          port: '4787',
          controlPort: '4788',
          apiKey: 'legacy-key',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-1',
          certificatePin: pin,
          credential: 'pinned-bearer-token',
          controlPort: '4788',
        );

        final mockHttp = _CapturingHttpClient({'100.64.12.34': 200});
        final reconnection = ReconnectionFallbackService(httpClient: mockHttp);

        await tester.pumpWidget(
          MaterialApp(home: ConfigPage(reconnectionService: reconnection)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        expect(find.text('Atualizar IP'), findsOneWidget);

        await tester.tap(find.text('Atualizar IP'));
        await tester.pumpAndSettle();

        // Clear the active LAN slot and enter a new Tailscale address so the
        // Tailscale route is probed over pinned HTTPS and promoted to active.
        await tester.tap(find.byKey(const Key('btn_clear_lan_ip')));
        await tester.pump();
        await tester.enterText(
          find.byKey(const Key('update_pc_tailscale_ip_field')),
          '100.64.12.34',
        );
        await tester.tap(find.byKey(const Key('btn_confirm_update_pc_ip')));
        await tester.pumpAndSettle();

        expect(mockHttp.requests, hasLength(1));
        expect(
          mockHttp.requests.single.url.toString(),
          equals('https://100.64.12.34:4788/api/ping'),
        );
        expect(
          mockHttp.requests.single.headers['Authorization'],
          equals('Bearer pinned-bearer-token'),
        );
        expect(mockHttp.requests.single.headers['X-API-KEY'], isNull);

        final pcs = await PcStore.load();
        expect(pcs, hasLength(1));
        expect(pcs.single.ip, equals('100.64.12.34'));
        expect(pcs.single.lanIp, isNull);
        expect(pcs.single.tailscaleIp, equals('100.64.12.34'));
        expect(pcs.single.hasPinnedControl, isTrue);
        expect(client.currentBaseUrl, equals('https://100.64.12.34:4788'));
        expect(client.bearerToken, equals('pinned-bearer-token'));
        expect(client.certificatePin, equals(pin));
        expect(signalR.initCalls, hasLength(1));
        expect(
          signalR.initCalls.single.baseUrl,
          equals('https://100.64.12.34:4788'),
        );
        expect(signalR.initCalls.single.bearer, equals('pinned-bearer-token'));
        expect(signalR.initCalls.single.pin, equals(pin));
        expect(signalR.initCalls.single.apiKey, isNull);
        expect(
          find.text('IP atualizado para 100.64.12.34 com sucesso.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Atualizar IP keeps profile intact on failed probe and SplashPage still routes to /home',
      (tester) async {
        final signalR = _RecordingSignalR();
        final client = CommandClient(baseUrl: 'https://192.168.1.50:4788');
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        GetIt.I.registerSingleton<PcConnections>(PcConnections(signalR));

        final pin = List.filled(64, 'b').join();
        final pc = await PcStore.upsert(
          name: 'WorkPC',
          ip: '192.168.1.50',
          port: '4787',
          controlPort: '4788',
          apiKey: 'legacy-key',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-1',
          certificatePin: pin,
          credential: 'pinned-bearer-token',
          controlPort: '4788',
        );

        final prefs = await SharedPreferences.getInstance();
        final mockHttp = _CapturingHttpClient({'192.168.1.99': 500});
        final reconnection = ReconnectionFallbackService(httpClient: mockHttp);

        await tester.pumpWidget(
          MaterialApp(home: ConfigPage(reconnectionService: reconnection)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Atualizar IP'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('update_pc_lan_ip_field')),
          '192.168.1.99',
        );
        await tester.tap(find.byKey(const Key('btn_confirm_update_pc_ip')));
        await tester.pumpAndSettle();

        final pcs = await PcStore.load();
        expect(pcs, hasLength(1));
        expect(pcs.single.ip, equals('192.168.1.50'));
        expect(PcStore.currentId, equals(pc.id));
        expect(prefs.getString(Constants.ipAddrKey), equals('192.168.1.50'));
        expect(signalR.initCalls, isEmpty);
        expect(find.byKey(const Key('legacy_repair_banner')), findsNothing);
        expect(
          find.textContaining('Não foi possível verificar o certificado'),
          findsOneWidget,
        );

        // Next launch: SplashPage must still route to /home.
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('relaunch_splash_app'),
            routes: {
              '/': (_) => const SplashPage(),
              '/config': (_) => const Scaffold(body: Text('config-route')),
              '/home': (_) => const Scaffold(body: Text('home-route')),
              '/welcome': (_) => const Scaffold(body: Text('welcome-route')),
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('home-route'), findsOneWidget);
        expect(find.text('config-route'), findsNothing);
      },
    );
  });
}
