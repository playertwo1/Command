import 'package:command/core/command_client/pinned_tls_client.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingProbeHttpClient extends http.BaseClient {
  final Map<String, int> statusByAuthority;
  final List<http.BaseRequest> requests = [];

  _RecordingProbeHttpClient(this.statusByAuthority);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final key = '${request.url.host}:${request.url.port}';
    final code = statusByAuthority[key] ?? 504;
    return http.StreamedResponse(const Stream<List<int>>.empty(), code);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    NotificationMirroringService.targetSyncOverride = null;
  });

  tearDown(() {
    NotificationMirroringService.targetSyncOverride = null;
  });

  test('isLoopbackIp recognizes loopback hosts and rejects LAN/Tailscale', () {
    expect(ReconnectionFallbackService.isLoopbackIp('127.0.0.1'), isTrue);
    expect(ReconnectionFallbackService.isLoopbackIp('127.0.1.1'), isTrue);
    expect(ReconnectionFallbackService.isLoopbackIp('::1'), isTrue);
    expect(ReconnectionFallbackService.isLoopbackIp('localhost'), isTrue);
    expect(ReconnectionFallbackService.isLoopbackIp('192.168.1.20'), isFalse);
    expect(ReconnectionFallbackService.isLoopbackIp('100.80.10.20'), isFalse);
    expect(ReconnectionFallbackService.isLoopbackIp(''), isFalse);
  });

  test(
    'pinned profile resolves https://127.0.0.1:4789 over USB with PinnedTlsConfig and Bearer token when Wi-Fi and Tailscale fail',
    () async {
      final pin = List.filled(64, 'a').join();
      final pc = await PcStore.upsert(
        name: 'OfficePC',
        ip: '192.168.1.20',
        lanIp: '192.168.1.20',
        tailscaleIp: '100.80.10.20',
        port: '4787',
      );
      await PcStore.setControlCredential(
        pcId: pc.id,
        deviceId: 'dev-usb-1',
        certificatePin: pin,
        credential: 'usb-bearer-secret',
        controlPort: '4788',
      );
      final pinnedPc = (await PcStore.load()).single;

      final pinnedConfigs = <PinnedTlsConfig>[];
      final mockClient = _RecordingProbeHttpClient({
        '192.168.1.20:4788': 504,
        '100.80.10.20:4788': 504,
        '127.0.0.1:4789': 200,
      });

      final service = ReconnectionFallbackService(
        pinnedClientFactory: (config) {
          pinnedConfigs.add(config);
          return mockClient;
        },
      );

      final resolved = await service.resolveWorkingAddress(
        pinnedPc,
        discoveredDevices: const [],
      );

      expect(resolved, equals(Constants.usbLoopbackHost));
      expect(
        pinnedConfigs.any(
          (c) =>
              c.host == '127.0.0.1' &&
              c.port == 4789 &&
              c.certificatePin == pin,
        ),
        isTrue,
      );

      final usbRequest = mockClient.requests.firstWhere(
        (r) => r.url.host == '127.0.0.1',
      );
      expect(
        usbRequest.url.toString(),
        equals('https://127.0.0.1:4789/api/ping'),
      );
      expect(
        usbRequest.headers['Authorization'],
        equals('Bearer usb-bearer-secret'),
      );
      expect(usbRequest.headers['X-API-KEY'], isNull);

      // SavedPc in PcStore must preserve lanIp and tailscaleIp intact!
      final stored = (await PcStore.load()).single;
      expect(stored.ip, equals('127.0.0.1'));
      expect(stored.lanIp, equals('192.168.1.20'));
      expect(stored.tailscaleIp, equals('100.80.10.20'));
      expect(stored.baseUrl, equals('https://127.0.0.1:4789'));

      // Unplugging USB restores wireless fallback using preserved LAN/Tailscale slots.
      final wirelessClient = _RecordingProbeHttpClient({
        '127.0.0.1:4789': 504,
        '192.168.1.20:4788': 200,
        '100.80.10.20:4788': 504,
      });
      final wirelessService = ReconnectionFallbackService(
        pinnedClientFactory: (_) => wirelessClient,
      );
      final wirelessResolved = await wirelessService.resolveWorkingAddress(
        stored,
        discoveredDevices: const [],
      );
      expect(wirelessResolved, equals('192.168.1.20'));
      final afterWireless = (await PcStore.load()).single;
      expect(afterWireless.ip, equals('192.168.1.20'));
      expect(afterWireless.lanIp, equals('192.168.1.20'));
      expect(afterWireless.tailscaleIp, equals('100.80.10.20'));
      expect(afterWireless.baseUrl, equals('https://192.168.1.20:4788'));
    },
  );

  test(
    'legacy unpinned HTTP profile (!hasPinnedControl) never probes 127.0.0.1:4789',
    () async {
      const legacyPc = SavedPc(
        id: 'pc-legacy',
        name: 'LegacyPC',
        ip: '192.168.1.30',
        lanIp: '192.168.1.30',
        port: '4787',
        apiKey: 'legacy-key',
      );
      expect(legacyPc.hasPinnedControl, isFalse);

      final mockClient = _RecordingProbeHttpClient({
        '192.168.1.30:4787': 504,
        '127.0.0.1:4789': 200,
        '127.0.0.1:4787': 200,
      });
      final service = ReconnectionFallbackService(httpClient: mockClient);

      final resolved = await service.resolveWorkingAddress(
        legacyPc,
        discoveredDevices: const [],
      );

      expect(resolved, isNull);
      expect(
        mockClient.requests.any((r) => r.url.host == '127.0.0.1'),
        isFalse,
      );
    },
  );

  test(
    'SavedPc.fromJson and PcStore.updateIpIfIdentityMatches never overwrite lanIp or tailscaleIp with loopback',
    () async {
      final parsed = SavedPc.fromJson({
        'id': 'pc-loopback-json',
        'name': 'LoopbackTest',
        'ip': '127.0.0.1',
        'lanIp': '127.0.0.1',
        'tailscaleIp': '127.0.0.1',
        'port': '4787',
        'controlPort': '4788',
      });
      expect(parsed.ip, equals('127.0.0.1'));
      expect(parsed.lanIp, isNull);
      expect(parsed.tailscaleIp, isNull);
      expect(parsed.isUsbLoopback, isTrue);
      expect(parsed.effectiveControlPort, equals('4789'));

      final pin = List.filled(64, 'b').join();
      final pc = await PcStore.upsert(
        name: 'LanOnlyPC',
        ip: '192.168.0.50',
        port: '4787',
      );
      await PcStore.setControlCredential(
        pcId: pc.id,
        deviceId: 'dev-2',
        certificatePin: pin,
        credential: 'cred-2',
      );

      final updated = await PcStore.updateIpIfIdentityMatches(
        pcId: pc.id,
        newIp: '127.0.0.1',
        certPin: pin,
      );
      expect(updated, isTrue);

      final loaded = (await PcStore.load()).single;
      expect(loaded.ip, equals('127.0.0.1'));
      expect(loaded.lanIp, equals('192.168.0.50'));
      expect(loaded.tailscaleIp, isNull);
      expect(loaded.baseUrl, equals('https://127.0.0.1:4789'));
    },
  );
}
