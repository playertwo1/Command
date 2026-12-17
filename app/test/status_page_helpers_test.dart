import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/status_activity_helper.dart';
import 'package:command/src/home/status_latency_tracker.dart';
import 'package:command/src/home/status_pc_client_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeCommandClient extends CommandClient {
  _FakeCommandClient({
    super.baseUrl = 'http://127.0.0.1:4787',
    this.jobs = const [],
    this.failJobs = false,
    this.failClear = false,
    this.latencyMs = 20,
  });

  final List<CommandJob> jobs;
  final bool failJobs;
  final bool failClear;
  int latencyMs;
  bool failPing = false;
  Completer<PingResult>? pingCompleter;
  int clearCalls = 0;
  int pingCalls = 0;

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 50}) async {
    if (failJobs) throw Exception('offline');
    return jobs;
  }

  @override
  Future<void> clearJobs({String? deviceId}) async {
    clearCalls++;
    if (failClear) throw Exception('clear failed');
  }

  @override
  Future<PingResult> ping() async {
    pingCalls++;
    if (pingCompleter != null) return pingCompleter!.future;
    if (failPing) throw Exception('timeout');
    return PingResult(
      hostName: 'TEST-PC',
      status: 'ok',
      serverTimeUtc: DateTime.utc(2026, 1, 1),
      latencyMs: latencyMs,
    );
  }
}

void main() {
  const pcPrimary = SavedPc(
    id: 'pc-alpha-1234',
    name: 'Workstation',
    ip: '192.168.1.10',
    port: '4787',
    apiKey: 'key-a',
  );
  const pcSecondary = SavedPc(
    id: 'pc-beta-5678',
    name: 'Laptop',
    ip: '192.168.1.20',
    port: '4787',
    apiKey: 'key-b',
  );

  group('StatusPcClientResolver', () {
    test('resolves primary client, target PC, and caches per-PC clients', () {
      final primaryClient = _FakeCommandClient(baseUrl: pcPrimary.baseUrl);
      final customClients = <String, _FakeCommandClient>{};
      final resolver = StatusPcClientResolver(
        primaryClientOverride: primaryClient,
        secondaryPcProvider: () => pcSecondary,
        clientForPc: (pc) => customClients.putIfAbsent(
          pc.id,
          () => _FakeCommandClient(baseUrl: pc.baseUrl),
        ),
      );

      expect(resolver.resolvePrimaryClient(), same(primaryClient));
      expect(
        resolver.resolveTargetPc(
          savedPcs: const [pcPrimary, pcSecondary],
          targetPcId: pcSecondary.id,
          currentPc: pcPrimary,
        ),
        pcSecondary,
      );
      expect(
        resolver.resolveTargetPc(
          savedPcs: const [pcPrimary],
          targetPcId: 'missing',
          currentPc: pcPrimary,
        ),
        pcPrimary,
      );

      expect(
        resolver.resolveTargetClient(
          targetPc: pcPrimary,
          currentPc: pcPrimary,
        ),
        same(primaryClient),
      );

      final secActivityClient = resolver.resolveActivityClient(
        pc: pcSecondary,
        currentPc: pcPrimary,
      );
      expect(secActivityClient, same(customClients[pcSecondary.id]));

      // Subsequent lookup reuses cached instance.
      final secTargetClient = resolver.resolveTargetClient(
        targetPc: pcSecondary,
        currentPc: pcPrimary,
      );
      expect(secTargetClient, same(secActivityClient));
      expect(secTargetClient?.baseUrl, pcSecondary.baseUrl);
      expect(secTargetClient?.apiKey, pcSecondary.apiKey);
    });

    test('resolveActivityPcs includes primary, secondary, or fallback current', () {
      final primaryClient = _FakeCommandClient();
      final resolver = StatusPcClientResolver(
        primaryClientOverride: primaryClient,
        secondaryPcProvider: () => pcSecondary,
      );

      final both = resolver.resolveActivityPcs(
        savedPcs: const [pcPrimary, pcSecondary],
        currentPc: pcPrimary,
      );
      expect(both.map((p) => p.id), [pcPrimary.id, pcSecondary.id]);

      final fallbackResolver = StatusPcClientResolver(
        primaryClientOverride: primaryClient,
        secondaryPcProvider: () => null,
      );
      final fallback = fallbackResolver.resolveActivityPcs(
        savedPcs: const [],
        currentPc: null,
      );
      expect(fallback.length, 1);
      expect(fallback.first.id, 'current');
    });

    test('resolveLiveStreamConfig prefers currentPc and falls back to client', () {
      final primaryClient = _FakeCommandClient(baseUrl: 'http://10.0.0.5:4787')
        ..setApiKey('client-key');
      final resolver = StatusPcClientResolver(
        primaryClientOverride: primaryClient,
      );

      final fromPc = resolver.resolveLiveStreamConfig(currentPc: pcPrimary);
      expect(fromPc.baseUrl, 'http://192.168.1.10:4787');
      expect(fromPc.apiKey, 'key-a');

      final fromClient = resolver.resolveLiveStreamConfig(currentPc: null);
      expect(fromClient.baseUrl, 'http://10.0.0.5:4787');
      expect(fromClient.apiKey, 'client-key');
    });
  });

  group('StatusActivityHelper', () {
    test('pcLabel disambiguates duplicate names using ID prefix', () {
      const dup1 = SavedPc(
        id: 'abcdef123',
        name: 'Desktop',
        ip: '10.0.0.1',
        port: '4787',
      );
      const dup2 = SavedPc(
        id: '987654321',
        name: 'Desktop',
        ip: '10.0.0.2',
        port: '4787',
      );

      expect(StatusActivityHelper.pcLabel(pcPrimary, const [pcPrimary, pcSecondary]), 'Workstation');
      expect(StatusActivityHelper.pcLabel(dup1, const [dup1, dup2]), 'Desktop · abcdef');
      expect(StatusActivityHelper.pcLabel(dup2, const [dup1, dup2]), 'Desktop · 987654');
    });

    test('fetchAllJobs merges and sorts descending while tracking unavailable PCs', () async {
      final olderJob = CommandJob(
        id: 'j1',
        requestId: 'r1',
        actionType: 'app.launch',
        targetId: 'code',
        status: 'succeeded',
        createdAtUtc: DateTime.utc(2026, 5, 1, 10, 0),
      );
      final newerJob = CommandJob(
        id: 'j2',
        requestId: 'r2',
        actionType: 'screenshot.capture',
        targetId: 'screen',
        status: 'succeeded',
        createdAtUtc: DateTime.utc(2026, 5, 1, 12, 0),
      );

      final c1 = _FakeCommandClient(jobs: [olderJob]);
      final c2 = _FakeCommandClient(jobs: [newerJob]);
      final c3 = _FakeCommandClient(failJobs: true);
      const pcOffline = SavedPc(
        id: 'pc-offline',
        name: 'Offline',
        ip: '192.168.1.30',
        port: '4787',
      );

      final result = await StatusActivityHelper.fetchAllJobs(
        pcs: const [pcPrimary, pcSecondary, pcOffline],
        clientFor: (pc) => switch (pc.id) {
          'pc-alpha-1234' => c1,
          'pc-beta-5678' => c2,
          _ => c3,
        },
      );

      expect(result.entries.map((e) => e.job.id), ['j2', 'j1']);
      expect(result.unavailablePcIds, {'pc-offline'});

      final filtered = StatusActivityHelper.filterJobs(
        result.entries,
        pcPrimary.id,
      );
      expect(filtered.length, 1);
      expect(filtered.first.job.id, 'j1');
      expect(
        StatusActivityHelper.filterJobs(result.entries, 'all').length,
        2,
      );
    });

    test('clearJobsForPcs separates cleared and failed PCs', () async {
      final okClient = _FakeCommandClient();
      final failClient = _FakeCommandClient(failClear: true);

      final result = await StatusActivityHelper.clearJobsForPcs(
        pcs: const [pcPrimary, pcSecondary],
        clientFor: (pc) => pc.id == pcPrimary.id ? okClient : failClient,
      );

      expect(result.clearedPcIds, {pcPrimary.id});
      expect(result.failedPcIds, {pcSecondary.id});
      expect(okClient.clearCalls, 1);
      expect(failClient.clearCalls, 1);
    });
  });

  group('StatusLatencyTracker', () {
    test('measures RTT, calculates jitter, and guards concurrent calls', () async {
      final tracker = StatusLatencyTracker();
      final client = _FakeCommandClient(latencyMs: 30);

      expect(await tracker.measure(null), isNull);

      final first = await tracker.measure(client);
      expect(first?.latencyMs, 30);
      expect(first?.jitterMs, isNull);
      expect(tracker.latencyMs, 30);
      expect(tracker.jitterMs, isNull);

      client.latencyMs = 75;
      final second = await tracker.measure(client);
      expect(second?.latencyMs, 75);
      expect(second?.jitterMs, 45);
      expect(tracker.latencyMs, 75);
      expect(tracker.jitterMs, 45);

      // Concurrency guard while ping is in-flight.
      final completer = Completer<PingResult>();
      client.pingCompleter = completer;
      final pending = tracker.measure(client);
      expect(tracker.isMeasuring, isTrue);
      expect(await tracker.measure(client), isNull);
      expect(client.pingCalls, 3);

      completer.complete(
        PingResult(
          hostName: 'TEST-PC',
          status: 'ok',
          serverTimeUtc: DateTime.utc(2026, 1, 1),
          latencyMs: 55,
        ),
      );
      final third = await pending;
      expect(third?.latencyMs, 55);
      expect(third?.jitterMs, 20);
      expect(tracker.isMeasuring, isFalse);

      // Silent failure on offline ping preserves previous readings.
      client.pingCompleter = null;
      client.failPing = true;
      expect(await tracker.measure(client), isNull);
      expect(tracker.latencyMs, 55);
      expect(tracker.jitterMs, 20);
    });
  });
}
