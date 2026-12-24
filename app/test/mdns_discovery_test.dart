import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';

class MockProbeHttpClient extends http.BaseClient {
  final Map<String, int> responses;
  final List<Uri> requestedUris = [];

  MockProbeHttpClient(this.responses);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestedUris.add(request.url);
    final host = request.url.host;
    final statusCode = responses[host] ?? 404;
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"status":"ok"}')),
      statusCode,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PcStore.currentId = null;
  });

  group('MdnsDiscoveryService Tests', () {
    test('buildMdnsQuery creates valid DNS query packet with QU bit', () {
      final packet = MdnsDiscoveryService.buildMdnsQuery('_command._tcp.local');
      expect(packet.length, greaterThan(12));

      // Transaction ID = 0x0001
      expect(packet[0], equals(0x00));
      expect(packet[1], equals(0x01));

      // Flags = 0x0000
      expect(packet[2], equals(0x00));
      expect(packet[3], equals(0x00));

      // QDCOUNT = 1
      expect(packet[4], equals(0x00));
      expect(packet[5], equals(0x01));

      // QCLASS no final deve ter bit 0x8001
      final lastTwo =
          (packet[packet.length - 2] << 8) | packet[packet.length - 1];
      expect(lastTwo, equals(0x8001));
    });

    test('decodeTxtRecord parses key-value pairs accurately', () {
      final builder = BytesBuilder();
      void addEntry(String kv) {
        final b = utf8.encode(kv);
        builder.addByte(b.length);
        builder.add(b);
      }

      addEntry('txtvers=1');
      addEntry('name=Desktop-PC');
      addEntry('port=4787');
      addEntry('controlPort=4788');
      addEntry('certPin=1234567890abcdef');

      final dict = MdnsDiscoveryService.decodeTxtRecord(builder.toBytes());
      expect(dict['txtvers'], equals('1'));
      expect(dict['name'], equals('Desktop-PC'));
      expect(dict['port'], equals('4787'));
      expect(dict['controlPort'], equals('4788'));
      expect(dict['certPin'], equals('1234567890abcdef'));
    });

    test(
      'parseMdnsResponse extracts DiscoveredCommandDevice with complete records',
      () {
        final builder = BytesBuilder();

        // Header: ID=1, Flags=0x8400 (Response + Auth), QD=0, AN=2, NS=0, AR=1
        builder.add([0x00, 0x01]);
        builder.add([0x84, 0x00]);
        builder.add([0x00, 0x00]); // QD=0
        builder.add([0x00, 0x02]); // AN=2
        builder.add([0x00, 0x00]); // NS=0
        builder.add([0x00, 0x01]); // AR=1

        // AN1: PTR _command._tcp.local -> MyPC._command._tcp.local
        MdnsDiscoveryService.writeDnsName(builder, '_command._tcp.local');
        builder.add([0x00, 0x0C]); // Type PTR (12)
        builder.add([0x00, 0x01]); // Class IN
        builder.add([0x00, 0x00, 0x00, 0x78]); // TTL 120s
        final targetBytes = BytesBuilder();
        MdnsDiscoveryService.writeDnsName(
          targetBytes,
          'MyPC._command._tcp.local',
        );
        final targetData = targetBytes.toBytes();
        builder.add([0x00, targetData.length]);
        builder.add(targetData);

        // AN2: TXT record
        MdnsDiscoveryService.writeDnsName(builder, 'MyPC._command._tcp.local');
        builder.add([0x00, 0x10]); // Type TXT (16)
        builder.add([0x80, 0x01]); // Class IN + cache-flush
        builder.add([0x00, 0x00, 0x00, 0x78]); // TTL
        final txtBuilder = BytesBuilder();
        final txtEntries = [
          'txtvers=1',
          'name=MyPC',
          'id=PC-UUID-1',
          'port=4787',
          'controlPort=4788',
          'certPin=fedcba0987654321',
        ];
        for (final e in txtEntries) {
          final b = utf8.encode(e);
          txtBuilder.addByte(b.length);
          txtBuilder.add(b);
        }
        final txtData = txtBuilder.toBytes();
        builder.add([0x00, txtData.length]);
        builder.add(txtData);

        // AR1: A record (192.168.1.150)
        MdnsDiscoveryService.writeDnsName(builder, 'MyPC.local');
        builder.add([0x00, 0x01]); // Type A (1)
        builder.add([0x80, 0x01]); // Class IN
        builder.add([0x00, 0x00, 0x00, 0x78]);
        builder.add([0x00, 0x04]); // len 4
        builder.add([192, 168, 1, 150]);

        final device = MdnsDiscoveryService.parseMdnsResponse(
          builder.toBytes(),
          '10.0.0.1',
        );
        expect(device, isNotNull);
        expect(device!.name, equals('MyPC'));
        expect(device.ip, equals('192.168.1.150'));
        expect(device.port, equals(4787));
        expect(device.controlPort, equals(4788));
        expect(device.certPin, equals('fedcba0987654321'));
        expect(device.id, equals('PC-UUID-1'));
      },
    );

    test('parseDatagram parses legacy UDP broadcast JSON', () {
      final json = utf8.encode('{"ip":"192.168.0.55","name":"Legacy-PC"}');
      final datagram = Datagram(json, InternetAddress('192.168.0.55'), 7573);

      final device = MdnsDiscoveryService.parseDatagram(datagram);
      expect(device, isNotNull);
      expect(device!.name, equals('Legacy-PC'));
      expect(device.ip, equals('192.168.0.55'));
      expect(device.port, equals(4787));
    });

    test(
      'parseDatagram logs malformed legacy JSON and preserves null return',
      () {
        final logs = <String>[];
        final previousDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logs.add(message);
        };
        addTearDown(() => debugPrint = previousDebugPrint);

        final malformed = utf8.encode('{not-valid-json');
        final datagram = Datagram(
          malformed,
          InternetAddress('192.168.0.99'),
          7573,
        );

        final device = MdnsDiscoveryService.parseDatagram(datagram);
        expect(device, isNull);
        expect(
          logs.any((m) => m.contains('[mDNS]') && m.contains('192.168.0.99')),
          isTrue,
        );
      },
    );

    test(
      'discoverDevices logs send failures and preserves empty list fallback',
      () async {
        final logs = <String>[];
        final previousDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logs.add(message);
        };
        addTearDown(() => debugPrint = previousDebugPrint);

        final fakeSocket = _FailingSendDatagramSocket();
        final service = MdnsDiscoveryService();

        final devices = await service.discoverDevices(
          timeout: const Duration(milliseconds: 50),
          socketOverride: fakeSocket,
        );

        expect(devices, isEmpty);
        expect(
          logs.any((m) => m.contains('[mDNS]') && m.contains('broadcast')),
          isTrue,
        );
      },
    );
  });

  group('PcStore D0.2 Identity-Validated IP Update Tests', () {
    test(
      'updateIpIfIdentityMatches updates IP when certPin matches strictly',
      () async {
        final pc = await PcStore.upsert(
          name: 'Work-PC',
          ip: '192.168.1.10',
          port: '4787',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-1',
          certificatePin: 'pin-abc-123',
          credential: 'cred-token',
        );

        final updated = await PcStore.updateIpIfIdentityMatches(
          pcId: pc.id,
          newIp: '192.168.1.88',
          certPin: 'pin-abc-123',
        );

        expect(updated, isTrue);
        final currentList = await PcStore.load();
        expect(currentList.first.ip, equals('192.168.1.88'));
      },
    );

    test(
      'updateIpIfIdentityMatches rejects update when certPin diverges',
      () async {
        final pc = await PcStore.upsert(
          name: 'Work-PC',
          ip: '192.168.1.10',
          port: '4787',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-1',
          certificatePin: 'pin-abc-123',
          credential: 'cred-token',
        );

        final updated = await PcStore.updateIpIfIdentityMatches(
          pcId: pc.id,
          newIp: '192.168.1.99',
          certPin: 'pin-DIVERGENTE-FAKE',
        );

        expect(updated, isFalse);
        final currentList = await PcStore.load();
        expect(currentList.first.ip, equals('192.168.1.10')); // Preservado
      },
    );

    test(
      'updateIpIfIdentityMatches rejects update when target has no certPin',
      () async {
        final pc = await PcStore.upsert(
          name: 'Legacy-PC',
          ip: '192.168.1.10',
          port: '4787',
        );

        final updated = await PcStore.updateIpIfIdentityMatches(
          pcId: pc.id,
          newIp: '192.168.1.99',
          certPin: 'pin-qualquer',
        );

        expect(updated, isFalse);
      },
    );
  });

  group('ReconnectionFallbackService D0.3 Tests', () {
    test('isTailscaleIp identifies 100.64.0.0/10 CGNAT subnet accurately', () {
      expect(ReconnectionFallbackService.isTailscaleIp('100.64.0.1'), isTrue);
      expect(ReconnectionFallbackService.isTailscaleIp('100.100.5.20'), isTrue);
      expect(
        ReconnectionFallbackService.isTailscaleIp('100.127.255.254'),
        isTrue,
      );
      expect(ReconnectionFallbackService.isTailscaleIp('100.128.0.1'), isFalse);
      expect(
        ReconnectionFallbackService.isTailscaleIp('192.168.1.10'),
        isFalse,
      );
      expect(ReconnectionFallbackService.isTailscaleIp('10.0.0.5'), isFalse);
    });

    test(
      'getCandidates prioritizes mDNS LAN -> current LAN -> Tailscale without duplicates',
      () async {
        const pc = SavedPc(
          id: 'pc-target',
          name: 'TargetPC',
          ip: '192.168.1.20',
          port: '4787',
          controlCertificatePin: 'cert-123',
        );

        const discovered = [
          DiscoveredCommandDevice(
            name: 'TargetPC',
            ip: '192.168.1.55', // Novo IP via DHCP
            certPin: 'cert-123',
          ),
        ];

        final service = ReconnectionFallbackService();
        final candidates = await service.getCandidates(
          pc,
          discoveredDevices: discovered,
        );

        expect(candidates, equals(['192.168.1.55', '192.168.1.20']));
        expect(
          candidates.toSet().length,
          equals(candidates.length),
        ); // Sem duplicatas
      },
    );

    test(
      'getCandidates emits mDNS -> lanIp -> tailscaleIp -> ip in strict deduplicated order',
      () async {
        const pc = SavedPc(
          id: 'pc-dual',
          name: 'DualPC',
          ip: '100.80.10.20',
          lanIp: '192.168.1.20',
          tailscaleIp: '100.80.10.20',
          port: '4787',
          controlCertificatePin: 'cert-123',
        );

        const discovered = [
          DiscoveredCommandDevice(
            name: 'DualPC',
            ip: '192.168.1.55',
            certPin: 'cert-123',
          ),
        ];

        final service = ReconnectionFallbackService();
        final candidates = await service.getCandidates(
          pc,
          discoveredDevices: discovered,
        );

        expect(
          candidates,
          equals(['192.168.1.55', '192.168.1.20', '100.80.10.20']),
        );
      },
    );

    test(
      'falls back from Wi-Fi LAN to Tailscale and recovers back to LAN without erasing tailscaleIp',
      () async {
        final pc = await PcStore.upsert(
          name: 'HomePC',
          ip: '192.168.1.20',
          lanIp: '192.168.1.20',
          tailscaleIp: '100.80.10.20',
          port: '4787',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-1',
          certificatePin: 'cert-pin-home',
          credential: 'cred-1',
        );

        // 1) Mobile data: mDNS empty, LAN unreachable (504), Tailscale responds 200
        final mobileHttp = MockProbeHttpClient({
          '192.168.1.20': 504,
          '100.80.10.20': 200,
        });
        final mobileService = ReconnectionFallbackService(
          httpClient: mobileHttp,
        );
        final onMobilePc = (await PcStore.load()).single;
        final resolvedTailscale = await mobileService.resolveWorkingAddress(
          onMobilePc,
          discoveredDevices: const [],
        );

        expect(resolvedTailscale, equals('100.80.10.20'));
        var stored = (await PcStore.load()).single;
        expect(stored.ip, equals('100.80.10.20'));
        expect(stored.lanIp, equals('192.168.1.20'));
        expect(stored.tailscaleIp, equals('100.80.10.20'));

        // 2) Return to home Wi-Fi: LAN responds 200 and Tailscale is still preserved
        final wifiHttp = MockProbeHttpClient({
          '192.168.1.20': 200,
          '100.80.10.20': 200,
        });
        final wifiService = ReconnectionFallbackService(httpClient: wifiHttp);
        final resolvedLan = await wifiService.resolveWorkingAddress(
          stored,
          discoveredDevices: const [],
        );

        expect(resolvedLan, equals('192.168.1.20'));
        expect(wifiHttp.requestedUris.first.host, equals('192.168.1.20'));
        stored = (await PcStore.load()).single;
        expect(stored.ip, equals('192.168.1.20'));
        expect(stored.lanIp, equals('192.168.1.20'));
        expect(stored.tailscaleIp, equals('100.80.10.20'));
      },
    );

    test(
      'probeAddress targets /api/ping and accepts only 2xx responses',
      () async {
        final mockHttp = MockProbeHttpClient({
          '192.168.1.55': 200,
          '192.168.1.56': 204,
          '192.168.1.20': 404,
          '192.168.1.21': 401,
          '192.168.1.22': 500,
        });
        final service = ReconnectionFallbackService(httpClient: mockHttp);

        expect(await service.probeAddress('192.168.1.55', '4787'), isTrue);
        expect(await service.probeAddress('192.168.1.56', '4787'), isTrue);
        expect(await service.probeAddress('192.168.1.20', '4787'), isFalse);
        expect(await service.probeAddress('192.168.1.21', '4787'), isFalse);
        expect(await service.probeAddress('192.168.1.22', '4787'), isFalse);

        expect(mockHttp.requestedUris, hasLength(5));
        for (final uri in mockHttp.requestedUris) {
          expect(uri.path, equals('/api/ping'));
        }
      },
    );

    test(
      'resolveWorkingAddress rejects 404 stale IP, picks 200 /api/ping candidate, and persists in PcStore',
      () async {
        final pc = await PcStore.upsert(
          name: 'TargetPC',
          ip: '192.168.1.20',
          port: '4787',
        );
        await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: 'dev-1',
          certificatePin: 'cert-pin-target',
          credential: 'cred-1',
        );
        final targetPc = (await PcStore.load()).first;

        // Simula: IP antigo (192.168.1.20) responde 404, novo IP (192.168.1.55) responde 200
        final mockHttp = MockProbeHttpClient({
          '192.168.1.55': 200,
          '192.168.1.20': 404,
        });

        const discovered = [
          DiscoveredCommandDevice(
            name: 'TargetPC',
            ip: '192.168.1.55',
            certPin: 'cert-pin-target',
          ),
        ];

        final service = ReconnectionFallbackService(httpClient: mockHttp);
        final workingIp = await service.resolveWorkingAddress(
          targetPc,
          discoveredDevices: discovered,
        );

        expect(workingIp, equals('192.168.1.55'));
        expect(
          mockHttp.requestedUris.first.toString(),
          equals('https://192.168.1.55:4788/api/ping'),
        );
        final refreshedList = await PcStore.load();
        expect(refreshedList.first.ip, equals('192.168.1.55'));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(Constants.ipAddrKey), equals('192.168.1.55'));
      },
    );

    test(
      'resolveWorkingAddress keeps saved IP when controlCertificatePin is absent',
      () async {
        final pc = await PcStore.upsert(
          name: 'LegacyPC',
          ip: '192.168.1.20',
          port: '4787',
        );
        final mockHttp = MockProbeHttpClient({
          '192.168.1.55': 200,
          '192.168.1.20': 404,
        });
        const discovered = [
          DiscoveredCommandDevice(
            name: 'LegacyPC',
            ip: '192.168.1.55',
            certPin: 'some-pin',
          ),
        ];

        final service = ReconnectionFallbackService(httpClient: mockHttp);
        final workingIp = await service.resolveWorkingAddress(
          pc,
          discoveredDevices: discovered,
        );

        expect(workingIp, isNull);
        expect(
          mockHttp.requestedUris.map((u) => u.host),
          equals(['192.168.1.20']),
        );
        final refreshedList = await PcStore.load();
        expect(refreshedList.first.ip, equals('192.168.1.20'));
      },
    );

    test(
      'MdnsDiscoveryService.discoverDevices completes immediately when stopWhen matches',
      () async {
        final controller = StreamController<RawSocketEvent>();
        final datagram = Datagram(
          Uint8List.fromList(
            utf8.encode('{"name":"FastPC","ip":"192.168.1.77"}'),
          ),
          InternetAddress('192.168.1.77'),
          7573,
        );
        final fakeSocket = _MockReceiveDatagramSocket(controller.stream, [
          datagram,
        ]);
        final service = MdnsDiscoveryService();

        final sw = Stopwatch()..start();
        final future = service.discoverDevices(
          timeout: const Duration(seconds: 3),
          socketOverride: fakeSocket,
          stopWhen: (d) => d.ip == '192.168.1.77',
        );
        Timer(const Duration(milliseconds: 20), () {
          controller.add(RawSocketEvent.read);
        });

        final devices = await future;
        sw.stop();
        await controller.close();

        expect(devices, hasLength(1));
        expect(devices.single.ip, equals('192.168.1.77'));
        expect(sw.elapsedMilliseconds, lessThan(500));
      },
    );

    test(
      'resolveWorkingAddress resolves saved LAN immediately without waiting for 1500ms mDNS',
      () async {
        const pc = SavedPc(
          id: 'pc-fast-lan',
          name: 'FastLanPC',
          ip: '192.168.1.20',
          lanIp: '192.168.1.20',
          tailscaleIp: '100.80.10.20',
          port: '4787',
          controlCertificatePin: 'cert-fast',
        );

        final slowMdns = _SlowMdnsDiscoveryService(
          delay: const Duration(milliseconds: 1500),
        );
        final fastHttp = _DelayedProbeHttpClient({
          '192.168.1.20': (
            statusCode: 200,
            delay: const Duration(milliseconds: 15),
          ),
          '100.80.10.20': (
            statusCode: 200,
            delay: const Duration(milliseconds: 40),
          ),
        });
        final service = ReconnectionFallbackService(
          discoveryService: slowMdns,
          httpClient: fastHttp,
        );

        final sw = Stopwatch()..start();
        final resolved = await service.resolveWorkingAddress(pc);
        sw.stop();

        expect(resolved, equals('192.168.1.20'));
        expect(sw.elapsedMilliseconds, lessThan(400));
        expect(slowMdns.canceled, isTrue);
      },
    );

    test(
      'resolveWorkingAddress resolves Tailscale in under 350ms when LAN hangs and mDNS is empty',
      () async {
        const pc = SavedPc(
          id: 'pc-cell-ts',
          name: 'CellularPC',
          ip: '192.168.1.20',
          lanIp: '192.168.1.20',
          tailscaleIp: '100.80.10.20',
          port: '4787',
          controlCertificatePin: 'cert-ts',
        );

        final emptyMdns = _SlowMdnsDiscoveryService(
          delay: const Duration(milliseconds: 1500),
        );
        final cellularHttp = _DelayedProbeHttpClient({
          '192.168.1.20': (
            statusCode: 200,
            delay: const Duration(milliseconds: 1500),
          ),
          '100.80.10.20': (
            statusCode: 200,
            delay: const Duration(milliseconds: 20),
          ),
        });
        final service = ReconnectionFallbackService(
          discoveryService: emptyMdns,
          httpClient: cellularHttp,
        );

        final sw = Stopwatch()..start();
        final resolved = await service.resolveWorkingAddress(
          pc,
          probeTimeout: const Duration(milliseconds: 1200),
        );
        sw.stop();

        expect(resolved, equals('100.80.10.20'));
        expect(sw.elapsedMilliseconds, lessThan(350));
      },
    );

    test(
      'resolveWorkingAddress selects LAN over Tailscale when both respond 200 even if Tailscale answers first',
      () async {
        const pc = SavedPc(
          id: 'pc-wifi-pref',
          name: 'WifiPrefPC',
          ip: '100.80.10.20',
          lanIp: '192.168.1.20',
          tailscaleIp: '100.80.10.20',
          port: '4787',
          controlCertificatePin: 'cert-wifi',
        );

        final wifiHttp = _DelayedProbeHttpClient({
          '192.168.1.20': (
            statusCode: 200,
            delay: const Duration(milliseconds: 60),
          ),
          '100.80.10.20': (
            statusCode: 200,
            delay: const Duration(milliseconds: 10),
          ),
        });
        final service = ReconnectionFallbackService(httpClient: wifiHttp);

        final resolved = await service.resolveWorkingAddress(
          pc,
          discoveredDevices: const [],
        );

        expect(resolved, equals('192.168.1.20'));
      },
    );

    test(
      'resolveWorkingAddress bounds offline resolution to one timeout window instead of summing candidates',
      () async {
        const pc = SavedPc(
          id: 'pc-offline',
          name: 'OfflinePC',
          ip: '192.168.1.20',
          lanIp: '192.168.1.20',
          tailscaleIp: '100.80.10.20',
          port: '4787',
        );

        final hangingHttp = _DelayedProbeHttpClient({
          '192.168.1.20': (
            statusCode: 504,
            delay: const Duration(milliseconds: 800),
          ),
          '100.80.10.20': (
            statusCode: 504,
            delay: const Duration(milliseconds: 800),
          ),
        });
        final service = ReconnectionFallbackService(httpClient: hangingHttp);

        final sw = Stopwatch()..start();
        final resolved = await service.resolveWorkingAddress(
          pc,
          probeTimeout: const Duration(milliseconds: 250),
          discoveredDevices: const [],
        );
        sw.stop();

        expect(resolved, isNull);
        // Two candidates with 250ms timeout each would take >= 500ms sequentially;
        // concurrently it finishes in ~250ms.
        expect(sw.elapsedMilliseconds, lessThan(450));
      },
    );
  });
}

class _SlowMdnsDiscoveryService extends MdnsDiscoveryService {
  final Duration delay;
  bool canceled = false;

  _SlowMdnsDiscoveryService({required this.delay});

  @override
  Future<List<DiscoveredCommandDevice>> discoverDevices({
    Duration timeout = const Duration(seconds: 4),
    RawDatagramSocket? socketOverride,
    bool Function(DiscoveredCommandDevice device)? stopWhen,
    Future<void>? cancelSignal,
  }) async {
    final completer = Completer<List<DiscoveredCommandDevice>>();
    final timer = Timer(delay, () {
      if (!completer.isCompleted) completer.complete(const []);
    });
    if (cancelSignal != null) {
      unawaited(
        cancelSignal.then((_) {
          canceled = true;
          timer.cancel();
          if (!completer.isCompleted) completer.complete(const []);
        }),
      );
    }
    return completer.future;
  }
}

class _DelayedProbeHttpClient extends http.BaseClient {
  final Map<String, ({int statusCode, Duration delay})> responses;

  _DelayedProbeHttpClient(this.responses);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final cfg = responses[request.url.host];
    if (cfg != null) {
      await Future<void>.delayed(cfg.delay);
      return http.StreamedResponse(const Stream.empty(), cfg.statusCode);
    }
    return http.StreamedResponse(const Stream.empty(), 404);
  }
}

class _MockReceiveDatagramSocket extends Stream<RawSocketEvent>
    implements RawDatagramSocket {
  final Stream<RawSocketEvent> _events;
  final List<Datagram> _queue;

  _MockReceiveDatagramSocket(this._events, List<Datagram> datagrams)
    : _queue = List<Datagram>.from(datagrams);

  @override
  bool broadcastEnabled = false;

  @override
  int send(List<int> buffer, InternetAddress address, int port) =>
      buffer.length;

  @override
  Datagram? receive() => _queue.isEmpty ? null : _queue.removeAt(0);

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _events.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingSendDatagramSocket extends Stream<RawSocketEvent>
    implements RawDatagramSocket {
  @override
  bool broadcastEnabled = false;

  @override
  int send(List<int> buffer, InternetAddress address, int port) {
    throw const SocketException('Simulated broadcast send failure');
  }

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return const Stream<RawSocketEvent>.empty().listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
