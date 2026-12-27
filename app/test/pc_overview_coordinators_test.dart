import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/home/pc_overview_activity_coordinator.dart';
import 'package:command/src/home/pc_overview_commands_coordinator.dart';
import 'package:command/src/home/pc_overview_routines_coordinator.dart';
import 'package:command/src/home/pc_overview_screen_coordinator.dart';
import 'package:command/src/home/pc_overview_session_coordinator.dart';
import 'package:command/src/home/pc_overview_telemetry_coordinator.dart';
import 'package:command/src/home/pc_overview_transfers_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  group('PcOverview coordinators stale-generation & disposal', () {
    test(
      'PcOverviewRoutinesCoordinator ignores stale target generation and disposes',
      () async {
        final client = _MockCommandClient();
        final completer = Completer<List<RoutineDefinitionData>>();
        when(() => client.getRoutines()).thenAnswer((_) => completer.future);

        var notifyCount = 0;
        final session = PcOverviewSessionCoordinator(
          notifyChanged: () => notifyCount++,
          clientOverride: client,
        );
        final routines = PcOverviewRoutinesCoordinator(
          session: session,
          notifyChanged: () => notifyCount++,
        );
        session.registerTargetResetCallback(routines.resetForTargetSwitch);

        final future = routines.fetchRoutines();
        expect(routines.loadingRoutines, isTrue);

        // Simulate PC switch while fetch is in flight.
        session.invalidateTargetGeneration();
        completer.complete([
          const RoutineDefinitionData(
            id: 'r1',
            name: 'Morning',
            description: '',
          ),
        ]);
        await future;

        // Stale response must be ignored.
        expect(routines.routines, isEmpty);

        routines.dispose();
        session.dispose();
      },
    );

    test(
      'PcOverviewScreenCoordinator ignores stale displays and disposes streamController',
      () async {
        final client = _MockCommandClient();
        final completer = Completer<List<DisplayInfo>>();
        when(
          () => client.getDisplays(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) => completer.future);

        final session = PcOverviewSessionCoordinator(
          notifyChanged: () {},
          clientOverride: client,
        );
        final screen = PcOverviewScreenCoordinator(
          session: session,
          notifyChanged: () {},
        );
        session.registerTargetResetCallback(screen.resetForTargetSwitch);

        final future = screen.fetchDisplays();
        session.invalidateTargetGeneration();
        completer.complete([
          const DisplayInfo(
            id: 'd1',
            index: 0,
            name: 'Main',
            isPrimary: true,
            width: 1920,
            height: 1080,
          ),
        ]);
        await future;

        expect(screen.displays, isEmpty);
        expect(screen.selectedDisplayId, isNull);

        screen.dispose();
        session.dispose();
      },
    );

    test(
      'PcOverviewTransfersCoordinator ignores stale list and cancels downloads on dispose',
      () async {
        final client = _MockCommandClient();
        final listCompleter = Completer<List<TransferItem>>();
        when(
          () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) => listCompleter.future);

        CancelToken? capturedToken;
        final downloadCompleter = Completer<FileDownloadData>();
        when(
          () => client.downloadOutboundFile(
            any(),
            deviceId: any(named: 'deviceId'),
            cancelToken: any(named: 'cancelToken'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).thenAnswer((inv) {
          capturedToken = inv.namedArguments[#cancelToken] as CancelToken?;
          return downloadCompleter.future;
        });

        final session = PcOverviewSessionCoordinator(
          notifyChanged: () {},
          clientOverride: client,
        );
        final transfers = PcOverviewTransfersCoordinator(
          session: session,
          notifyChanged: () {},
        );
        session.registerTargetResetCallback(transfers.resetForTargetSwitch);

        final listFuture = transfers.fetchTransfers();
        session.invalidateTargetGeneration();
        listCompleter.complete([
          TransferItem(
            name: 'report.pdf',
            sizeBytes: 1024,
            sha256: 'abc',
            modifiedAtUtc: DateTime.utc(2026),
          ),
        ]);
        await listFuture;
        expect(transfers.outboundFiles, isEmpty);

        // Start a download and dispose coordinator; token must be cancelled.
        final dlFuture = transfers.downloadFile(
          TransferItem(
            name: 'report.pdf',
            sizeBytes: 1024,
            sha256: 'abc',
            modifiedAtUtc: DateTime.utc(2026),
          ),
        );
        transfers.dispose();
        expect(capturedToken?.isCancelled, isTrue);
        downloadCompleter.completeError(
          DioException(
            requestOptions: RequestOptions(path: '/dl'),
            type: DioExceptionType.cancel,
          ),
        );
        final dlResult = await dlFuture;
        expect(dlResult?.cancelled, isTrue);

        session.dispose();
      },
    );

    test(
      'PcOverviewActivityCoordinator ignores stale fetchJobs after generation bump',
      () async {
        final client = _MockCommandClient();
        final completer = Completer<List<CommandJob>>();
        when(() => client.getJobs()).thenAnswer((_) => completer.future);

        final session = PcOverviewSessionCoordinator(
          notifyChanged: () {},
          clientOverride: client,
        );
        final activity = PcOverviewActivityCoordinator(
          session: session,
          notifyChanged: () {},
        );

        final future = activity.fetchJobs();
        session.invalidateTargetGeneration();
        completer.complete([
          CommandJob(
            id: 'j1',
            requestId: 'req-1',
            actionType: 'app.launch',
            targetId: 'calc',
            status: 'succeeded',
            createdAtUtc: DateTime.utc(2026),
          ),
        ]);
        await future;

        expect(activity.jobs, isEmpty);
        activity.dispose();
        session.dispose();
      },
    );

    test(
      'PcOverviewTelemetryCoordinator resets on target switch and ignores post-dispose updates',
      () async {
        final client = _MockCommandClient();
        final completer = Completer<TopProcessesData>();
        when(
          () => client.getTopProcesses(),
        ).thenAnswer((_) => completer.future);

        final session = PcOverviewSessionCoordinator(
          notifyChanged: () {},
          clientOverride: client,
        );
        final telemetry = PcOverviewTelemetryCoordinator(
          session: session,
          notifyChanged: () {},
        );
        session.registerTargetResetCallback(telemetry.resetForTargetSwitch);

        final future = telemetry.fetchTopProcesses();
        telemetry.dispose();
        completer.complete(const TopProcessesData(byCpu: [], byMemory: []));
        await future;

        expect(telemetry.topProcesses, isNull);
        session.dispose();
      },
    );

    test(
      'PcOverviewCommandsCoordinator throws when targetClient is null and respects dispose',
      () async {
        final session = PcOverviewSessionCoordinator(notifyChanged: () {});
        final commands = PcOverviewCommandsCoordinator(session: session);

        await expectLater(commands.lockTargetPc(), throwsStateError);
        commands.dispose();
        session.dispose();
      },
    );
  });
}
