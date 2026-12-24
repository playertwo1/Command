import 'dart:async';
import 'dart:typed_data';

import 'package:command/core/command_client/models/power_models.dart';
import 'package:command/src/connection/pc_connections.dart';
import 'package:command/src/connection/pc_reachability_controller.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSignalRService extends SignalRService {
  @override
  Future<void> init(
    String url, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    currentUrl.value = url;
  }

  @override
  Future<void> dispose() async {
    connectionStatus.value = 'Disconnected';
  }
}

class _FakeFallbackService extends ReconnectionFallbackService {
  _FakeFallbackService({required this.onProbe});

  final Future<bool> Function({
    required String ip,
    required String port,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    Duration timeout,
  })
  onProbe;

  final List<({String ip, String port, String? bearerToken, String? pin})>
  calls = [];

  @override
  Future<bool> probeAddress(
    String ip,
    String port, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    calls.add((
      ip: ip,
      port: port,
      bearerToken: bearerToken,
      pin: certificatePin,
    ));
    return onProbe(
      ip: ip,
      port: port,
      apiKey: apiKey,
      bearerToken: bearerToken,
      certificatePin: certificatePin,
      timeout: timeout,
    );
  }
}

SavedPc _pinnedPc({
  required String id,
  required String name,
  required String ip,
  WakeOnLanConfig? wolConfig,
}) => SavedPc(
  id: id,
  name: name,
  ip: ip,
  port: '4787',
  controlPort: '4788',
  controlCertificatePin: 'pin-$id',
  controlCredential: 'cred-$id',
  wolConfig: wolConfig,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeSignalRService primary;
  late _FakeSignalRService secondary;
  late PcConnections connections;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PcStore.currentId = 'pc-1';
    primary = _FakeSignalRService();
    secondary = _FakeSignalRService();
    connections = PcConnections(primary, factory: () => secondary);
  });

  test(
    'derives primary and secondary slots from PcConnections with zero HTTP probes',
    () async {
      final pc1 = _pinnedPc(id: 'pc-1', name: 'Desktop', ip: '192.168.1.10');
      final pc2 = _pinnedPc(id: 'pc-2', name: 'Notebook', ip: '192.168.1.11');
      await connections.connectSecondary(pc2);

      primary.connectionStatus.value = 'Connected';
      secondary.connectionStatus.value = 'Disconnected';

      final fallback = _FakeFallbackService(
        onProbe:
            ({
              required ip,
              required port,
              apiKey,
              bearerToken,
              certificatePin,
              timeout = const Duration(milliseconds: 1200),
            }) async => true,
      );

      final controller = PcReachabilityController(
        connections: connections,
        fallbackService: fallback,
        isWeb: false,
      );

      await controller.refresh([pc1, pc2]);

      expect(fallback.calls, isEmpty);
      expect(controller.statusFor(pc1), PcReachabilityStatus.online);
      expect(controller.statusFor(pc2), PcReachabilityStatus.offline);

      secondary.isRevoked.value = true;
      expect(controller.statusFor(pc2), PcReachabilityStatus.revoked);
    },
  );

  test(
    'probes 3rd+ pinned PCs in parallel, caches for 15s TTL, and skips legacy mobile profiles',
    () async {
      var now = DateTime.utc(2026, 12, 22, 10, 0, 0);
      final pc1 = _pinnedPc(id: 'pc-1', name: 'Desktop', ip: '192.168.1.10');
      final pc2 = _pinnedPc(id: 'pc-2', name: 'Notebook', ip: '192.168.1.11');
      final pc3 = _pinnedPc(id: 'pc-3', name: 'Media PC', ip: '192.168.1.12');
      final pc4 = _pinnedPc(id: 'pc-4', name: 'Server', ip: '192.168.1.13');
      const legacyPc = SavedPc(
        id: 'pc-legacy',
        name: 'Legacy',
        ip: '192.168.1.14',
        port: '4787',
        apiKey: 'old-key',
      );
      await connections.connectSecondary(pc2);
      primary.connectionStatus.value = 'Connected';
      secondary.connectionStatus.value = 'Connected';

      var activeProbes = 0;
      var maxConcurrentObserved = 0;
      final probeResults = <String, bool>{
        '192.168.1.12': true,
        '192.168.1.13': false,
      };

      final fallback = _FakeFallbackService(
        onProbe:
            ({
              required ip,
              required port,
              apiKey,
              bearerToken,
              certificatePin,
              timeout = const Duration(milliseconds: 1200),
            }) async {
              activeProbes++;
              if (activeProbes > maxConcurrentObserved) {
                maxConcurrentObserved = activeProbes;
              }
              await Future<void>.delayed(const Duration(milliseconds: 20));
              activeProbes--;
              return probeResults[ip] ?? false;
            },
      );

      final controller = PcReachabilityController(
        connections: connections,
        fallbackService: fallback,
        clock: () => now,
        cacheTtl: const Duration(seconds: 15),
        isWeb: false,
      );

      await controller.refresh([pc1, pc2, pc3, pc4, legacyPc]);

      // Only pc3 and pc4 were probed (pc1 & pc2 are active SignalR slots; legacyPc is unpinned on mobile).
      expect(fallback.calls.map((c) => c.ip).toSet(), {
        '192.168.1.12',
        '192.168.1.13',
      });
      expect(
        fallback.calls.every((c) => c.port == '4788' && c.pin != null),
        isTrue,
      );
      expect(maxConcurrentObserved, 2);
      expect(PcConnections.maxConnections, 2);

      expect(controller.statusFor(pc3), PcReachabilityStatus.online);
      expect(controller.statusFor(pc4), PcReachabilityStatus.offline);
      expect(controller.statusFor(legacyPc), PcReachabilityStatus.offline);

      // Within 15s TTL: refresh does NOT re-probe.
      now = now.add(const Duration(seconds: 10));
      await controller.refresh([pc1, pc2, pc3, pc4, legacyPc]);
      expect(fallback.calls, hasLength(2));

      // force: true bypasses TTL.
      probeResults['192.168.1.13'] = true;
      await controller.refresh([pc1, pc2, pc3, pc4, legacyPc], force: true);
      expect(fallback.calls, hasLength(4));
      expect(controller.statusFor(pc4), PcReachabilityStatus.online);

      // After TTL expires (> 15s): re-probes automatically.
      now = now.add(const Duration(seconds: 16));
      probeResults['192.168.1.12'] = false;
      await controller.refresh([pc1, pc2, pc3, pc4, legacyPc]);
      expect(fallback.calls, hasLength(6));
      expect(controller.statusFor(pc3), PcReachabilityStatus.offline);
    },
  );

  test(
    'wakePc sends magic packet, tracks waking state, probes target directly, and flips to online',
    () async {
      final pc3 = _pinnedPc(
        id: 'pc-3',
        name: 'Media PC',
        ip: '192.168.1.12',
        wolConfig: const WakeOnLanConfig(
          macAddress: 'AA:BB:CC:DD:EE:FF',
          broadcastIp: '192.168.1.255',
          wolPort: 9,
        ),
      );

      final sentPackets = <({Uint8List packet, String ip, int port})>[];
      final probeCompleter = Completer<bool>();
      final probedIps = <String>[];

      final fallback = _FakeFallbackService(
        onProbe:
            ({
              required ip,
              required port,
              apiKey,
              bearerToken,
              certificatePin,
              timeout = const Duration(milliseconds: 1200),
            }) {
              probedIps.add(ip);
              return probeCompleter.future;
            },
      );

      final controller = PcReachabilityController(
        connections: connections,
        fallbackService: fallback,
        isWeb: false,
        wolSender: (packet, targetIp, port) async {
          sentPackets.add((packet: packet, ip: targetIp, port: port));
          return packet.length;
        },
        localIpProvider: () async => '192.168.1.50',
        wolMaxAttempts: 2,
        wolPollInterval: Duration.zero,
      );

      expect(controller.statusFor(pc3), PcReachabilityStatus.offline);

      final wakeFuture = controller.wakePc(pc3);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(controller.statusFor(pc3), PcReachabilityStatus.waking);
      expect(controller.wakeStateFor(pc3.id)?.isActive, isTrue);
      expect(sentPackets, hasLength(1));
      expect(probedIps, contains('192.168.1.12'));

      probeCompleter.complete(true);
      final result = await wakeFuture;

      expect(result?.status, WakeVerificationStatus.confirmed);
      expect(controller.statusFor(pc3), PcReachabilityStatus.online);
      expect(
        controller.wakeStateFor(pc3.id)?.status,
        WakeVerificationStatus.confirmed,
      );
    },
  );

  test(
    'PcConnections.suspend cancels active probes and wake polling loops cleanly',
    () async {
      final pc3 = _pinnedPc(
        id: 'pc-3',
        name: 'Media PC',
        ip: '192.168.1.12',
        wolConfig: const WakeOnLanConfig(
          macAddress: 'AA:BB:CC:DD:EE:FF',
          broadcastIp: '192.168.1.255',
          wolPort: 9,
        ),
      );
      final pc4 = _pinnedPc(id: 'pc-4', name: 'Server', ip: '192.168.1.13');

      final probeCompleter = Completer<bool>();
      final fallback = _FakeFallbackService(
        onProbe:
            ({
              required ip,
              required port,
              apiKey,
              bearerToken,
              certificatePin,
              timeout = const Duration(milliseconds: 1200),
            }) => probeCompleter.future,
      );

      final controller = PcReachabilityController(
        connections: connections,
        fallbackService: fallback,
        isWeb: false,
        wolSender: (packet, targetIp, port) async => packet.length,
        localIpProvider: () async => '192.168.1.50',
        wolMaxAttempts: 5,
        wolPollInterval: const Duration(milliseconds: 50),
      );
      connections.addLifecycleListener(
        onSuspend: controller.suspend,
        onResume: controller.resume,
      );

      final refreshFuture = controller.refresh([pc4]);
      final wakeFuture = controller.wakePc(pc3);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(controller.statusFor(pc4), PcReachabilityStatus.checking);
      expect(controller.statusFor(pc3), PcReachabilityStatus.waking);

      await connections.suspend();

      expect(controller.isSuspended, isTrue);
      expect(controller.statusFor(pc4), PcReachabilityStatus.offline);
      expect(controller.statusFor(pc3), PcReachabilityStatus.offline);

      // Completing the stale probe after suspend must NOT pollute cache or throw.
      probeCompleter.complete(true);
      await refreshFuture;
      final wakeResult = await wakeFuture;

      expect(wakeResult, isNull);
      expect(controller.hasFreshCache(pc4.id), isFalse);
      expect(controller.statusFor(pc4), PcReachabilityStatus.offline);

      // Probing while suspended is a no-op.
      final callCountBefore = fallback.calls.length;
      await controller.refresh([pc4], force: true);
      expect(fallback.calls.length, callCountBefore);

      // Resume re-enables probing.
      await connections.resume();
      expect(controller.isSuspended, isFalse);
    },
  );
}
