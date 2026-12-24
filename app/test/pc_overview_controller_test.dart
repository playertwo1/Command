import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/transfers/async_sha256.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  int closeCalls = 0;

  @override
  void close({bool force = false}) {
    closeCalls++;
    super.close(force: force);
  }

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

class _BurstDownloadClient extends _FakeCommandClient {
  _BurstDownloadClient({required this.payload, required this.expectedSha});

  final Uint8List payload;
  final String expectedSha;

  @override
  Future<FileDownloadData> downloadOutboundFile(
    String fileName, {
    String? deviceId,
    int? offset,
    int? length,
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    const chunks = 400;
    for (var i = 1; i <= chunks; i++) {
      onReceiveProgress?.call((payload.length * i) ~/ chunks, payload.length);
    }
    return FileDownloadData(
      fileName: fileName,
      bytes: payload,
      checksumSha256: expectedSha,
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

  void seedSavedPcs(List<SavedPc> pcs, {String? currentId}) {
    SharedPreferences.setMockInitialValues({
      'pcs': jsonEncode(pcs.map((pc) => pc.toJson()).toList()),
      if (currentId != null) 'pc_current': currentId,
    });
    PcStore.currentId = currentId;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PcStore.currentId = null;
  });

  group('PcOverviewController latency measurement', () {
    test(
      'measures RTT, calculates jitter, guards concurrent calls, and preserves readings on offline ping',
      () async {
        // Null client is a safe no-op.
        final noClientController = PcOverviewController();
        addTearDown(noClientController.dispose);
        await noClientController.measureLatency();
        expect(noClientController.latencyMs, isNull);
        expect(noClientController.jitterMs, isNull);

        final client = _FakeCommandClient(latencyMs: 30);
        final controller = PcOverviewController(clientOverride: client);
        addTearDown(controller.dispose);

        // First ping records latency with null jitter.
        await controller.measureLatency();
        expect(controller.latencyMs, 30);
        expect(controller.jitterMs, isNull);
        expect(client.pingCalls, 1);

        // Second ping computes jitter as |current - previous|.
        client.latencyMs = 75;
        await controller.measureLatency();
        expect(controller.latencyMs, 75);
        expect(controller.jitterMs, 45);
        expect(client.pingCalls, 2);

        // Concurrent ping guard prevents overlapping requests while in-flight.
        final completer = Completer<PingResult>();
        client.pingCompleter = completer;
        final pending = controller.measureLatency();
        await controller.measureLatency();
        expect(client.pingCalls, 3);

        completer.complete(
          PingResult(
            hostName: 'TEST-PC',
            status: 'ok',
            serverTimeUtc: DateTime.utc(2026, 1, 1),
            latencyMs: 55,
          ),
        );
        await pending;
        expect(controller.latencyMs, 55);
        expect(controller.jitterMs, 20);

        // Silent failure on offline ping preserves previous readings.
        client.pingCompleter = null;
        client.failPing = true;
        await controller.measureLatency();
        expect(controller.latencyMs, 55);
        expect(controller.jitterMs, 20);
      },
    );
  });

  group('PcOverviewController client resolution and caching', () {
    test(
      'resolves primary client and caches per-PC clients across lookups',
      () async {
        seedSavedPcs(const [pcPrimary, pcSecondary], currentId: pcPrimary.id);
        final primaryClient = _FakeCommandClient(baseUrl: pcPrimary.baseUrl);
        var factoryCalls = 0;
        final controller = PcOverviewController(
          clientOverride: primaryClient,
          clientForPc: (pc) {
            factoryCalls++;
            return _FakeCommandClient(baseUrl: pc.baseUrl)
              ..setApiKey(pc.apiKey);
          },
        );
        addTearDown(controller.dispose);

        await controller.loadPc();

        expect(controller.client, same(primaryClient));
        expect(controller.targetPc?.id, pcPrimary.id);
        expect(controller.targetPc?.name, pcPrimary.name);
        expect(controller.targetClient, same(primaryClient));
        expect(controller.activityClientFor(pcPrimary), same(primaryClient));

        final secClientFirst = controller.activityClientFor(pcSecondary);
        expect(secClientFirst, isNotNull);
        expect(secClientFirst, isNot(same(primaryClient)));
        expect(secClientFirst?.baseUrl, pcSecondary.baseUrl);
        expect(secClientFirst?.apiKey, pcSecondary.apiKey);
        expect(factoryCalls, 1);

        // Subsequent lookup reuses cached instance without invoking factory again.
        final secClientSecond = controller.activityClientFor(pcSecondary);
        expect(secClientSecond, same(secClientFirst));
        expect(factoryCalls, 1);
      },
    );

    test(
      'activityPcs includes primary and secondary, or falls back to current when none saved',
      () async {
        seedSavedPcs(const [pcPrimary, pcSecondary], currentId: pcPrimary.id);
        final primaryClient = _FakeCommandClient();
        final controller = PcOverviewController(clientOverride: primaryClient);
        addTearDown(controller.dispose);

        await controller.loadPc();
        expect(controller.activityPcs.map((pc) => pc.id), [
          pcPrimary.id,
          pcSecondary.id,
        ]);

        // Fallback when no PCs are saved but a primary client is available.
        SharedPreferences.setMockInitialValues({});
        PcStore.currentId = null;
        final fallbackController = PcOverviewController(
          clientOverride: primaryClient,
        );
        addTearDown(fallbackController.dispose);

        await fallbackController.loadPc();
        expect(fallbackController.activityPcs.length, 1);
        expect(fallbackController.activityPcs.first.id, 'current');
        expect(
          fallbackController.activityClientFor(
            fallbackController.activityPcs.first,
          ),
          same(primaryClient),
        );
      },
    );
  });

  group('PcOverviewController activity labels, jobs, and clearing', () {
    test(
      'activityPcLabel disambiguates duplicate names using ID prefix',
      () async {
        seedSavedPcs(const [pcPrimary, pcSecondary], currentId: pcPrimary.id);
        final uniqueController = PcOverviewController(
          clientOverride: _FakeCommandClient(),
        );
        addTearDown(uniqueController.dispose);
        await uniqueController.loadPc();
        expect(uniqueController.activityPcLabel(pcPrimary), 'Workstation');
        expect(uniqueController.activityPcLabel(pcSecondary), 'Laptop');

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
        seedSavedPcs(const [dup1, dup2], currentId: dup1.id);
        final dupController = PcOverviewController(
          clientOverride: _FakeCommandClient(),
        );
        addTearDown(dupController.dispose);
        await dupController.loadPc();

        expect(dupController.activityPcLabel(dup1), 'Desktop · abcdef');
        expect(dupController.activityPcLabel(dup2), 'Desktop · 987654');
      },
    );

    test(
      'fetchJobs merges and sorts descending, filters visibleJobs, and tracks unavailable PCs',
      () async {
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

        seedSavedPcs(const [pcPrimary, pcSecondary], currentId: pcPrimary.id);
        final c1 = _FakeCommandClient(jobs: [olderJob]);
        final c2 = _FakeCommandClient(jobs: [newerJob]);
        final controller = PcOverviewController(
          clientOverride: c1,
          clientForPc: (_) => c2,
        );
        addTearDown(controller.dispose);
        await controller.loadPc();

        await controller.fetchJobs();
        expect(controller.jobs.map((e) => e.job.id), ['j2', 'j1']);
        expect(controller.unavailableActivityPcIds, isEmpty);

        controller.setActivityPcFilter(pcPrimary.id);
        expect(controller.visibleJobs.map((e) => e.job.id), ['j1']);

        controller.setActivityPcFilter('unknown-id');
        expect(controller.activityPcFilter, 'all');
        expect(controller.visibleJobs.length, 2);

        // Unavailable secondary PC is recorded in unavailableActivityPcIds.
        final offlineController = PcOverviewController(
          clientOverride: c1,
          clientForPc: (_) => _FakeCommandClient(failJobs: true),
        );
        addTearDown(offlineController.dispose);
        await offlineController.loadPc();

        await offlineController.fetchJobs();
        expect(offlineController.jobs.map((e) => e.job.id), ['j1']);
        expect(offlineController.unavailableActivityPcIds, {pcSecondary.id});
      },
    );

    test('clearVisibleJobs separates cleared and failed PCs', () async {
      seedSavedPcs(const [pcPrimary, pcSecondary], currentId: pcPrimary.id);
      final okClient = _FakeCommandClient(
        jobs: [
          CommandJob(
            id: 'j1',
            requestId: 'r1',
            actionType: 'app.launch',
            targetId: 'code',
            status: 'succeeded',
            createdAtUtc: DateTime.utc(2026, 5, 1, 10, 0),
          ),
        ],
      );
      final failClient = _FakeCommandClient(failClear: true);

      final controller = PcOverviewController(
        clientOverride: okClient,
        clientForPc: (_) => failClient,
      );
      addTearDown(controller.dispose);
      await controller.loadPc();
      await controller.fetchJobs();
      expect(controller.jobs.length, 1);

      final result = await controller.clearVisibleJobs(const [
        pcPrimary,
        pcSecondary,
      ]);

      expect(result.clearedLabels, ['Workstation']);
      expect(result.failedLabels, ['Laptop']);
      expect(okClient.clearCalls, 1);
      expect(failClient.clearCalls, 1);
      expect(controller.jobs, isEmpty);
      expect(controller.unavailableActivityPcIds, {pcSecondary.id});
    });

    test(
      'prunes removed PC clients on loadPc and closes all target clients on dispose',
      () async {
        const pcThird = SavedPc(
          id: 'pc-gamma-9999',
          name: 'Studio',
          ip: '192.168.1.30',
          port: '4787',
          apiKey: 'key-c',
        );
        seedSavedPcs(const [
          pcPrimary,
          pcSecondary,
          pcThird,
        ], currentId: pcPrimary.id);

        final primaryClient = _FakeCommandClient();
        final secondaryClient = _FakeCommandClient();
        final thirdClient = _FakeCommandClient();
        final controller = PcOverviewController(
          clientOverride: primaryClient,
          clientForPc: (pc) =>
              pc.id == pcSecondary.id ? secondaryClient : thirdClient,
        );

        await controller.loadPc();
        // Populate _targetClients for both non-current PCs.
        expect(
          controller.activityClientFor(pcSecondary),
          same(secondaryClient),
        );
        expect(controller.activityClientFor(pcThird), same(thirdClient));
        expect(secondaryClient.closeCalls, 0);
        expect(thirdClient.closeCalls, 0);

        // Remove pcThird from saved PCs and reload -> thirdClient must be closed, secondaryClient stays open.
        seedSavedPcs(const [pcPrimary, pcSecondary], currentId: pcPrimary.id);
        await controller.loadPc();
        expect(thirdClient.closeCalls, 1);
        expect(secondaryClient.closeCalls, 0);

        // Dispose -> remaining cached target clients are closed; primaryClient is untouched.
        controller.dispose();
        expect(secondaryClient.closeCalls, 1);
        expect(primaryClient.closeCalls, 0);
      },
    );

    test(
      'downloadFile throttles high-frequency chunk notifications and verifies async SHA-256',
      () async {
        final payload = Uint8List.fromList(
          List<int>.generate(4096, (i) => i % 251),
        );
        final sha = await computeSha256Hex(payload);
        final client = _BurstDownloadClient(payload: payload, expectedSha: sha);
        final controller = PcOverviewController(clientOverride: client);
        addTearDown(controller.dispose);

        var notifications = 0;
        controller.addListener(() => notifications++);

        final item = TransferItem(
          name: 'bundle.bin',
          sizeBytes: payload.length,
          sha256: sha,
          modifiedAtUtc: DateTime.utc(2026, 12, 20),
        );

        final result = await controller.downloadFile(item);
        expect(result, isNotNull);
        expect(result!.isValid, isTrue);
        expect(result.shaPrefix, sha.substring(0, 8));
        // 400 synchronous chunk callbacks must not trigger 400 listener notifications.
        expect(notifications, lessThan(20));
        expect(controller.downloadProgress.containsKey('bundle.bin'), isFalse);
      },
    );
  });
}
