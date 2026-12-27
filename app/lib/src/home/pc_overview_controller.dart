import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../connection/pc_store.dart';
import '../connection/reconnection_fallback_service.dart';
import '../desktop_stream/desktop_stream_controller.dart';
import '../services/health_alert_service.dart';
import '../services/signalr_service.dart';
import 'local_quick_command_bar.dart';
import 'pc_overview_activity_coordinator.dart';
import 'pc_overview_commands_coordinator.dart';
import 'pc_overview_routines_coordinator.dart';
import 'pc_overview_screen_coordinator.dart';
import 'pc_overview_session_coordinator.dart';
import 'pc_overview_telemetry_coordinator.dart';
import 'pc_overview_transfers_coordinator.dart';

export 'pc_overview_activity_coordinator.dart'
    show ActivityEntry, ClearJobsResult;
export 'pc_overview_transfers_coordinator.dart'
    show DownloadFileResult, DownloadProgressInfo;

/// Shared controller coordinating PC target selection, CommandClient resolution,
/// SignalR reconnection, and remote fetches across Início, Detalhe do PC, Ações,
/// and Atividade.
class PcOverviewController extends ChangeNotifier {
  PcOverviewController({
    this.signalRServiceOverride,
    this.clientOverride,
    this.clientForPc,
    HealthAlertService? healthAlertService,
    this.fallbackServiceOverride,
    this.wakeInfoProvisioner,
  }) : healthAlertService = healthAlertService ?? HealthAlertService.instance {
    _session = PcOverviewSessionCoordinator(
      notifyChanged: _notify,
      signalRServiceOverride: signalRServiceOverride,
      clientOverride: clientOverride,
      clientForPc: clientForPc,
      fallbackServiceOverride: fallbackServiceOverride,
    );
    _activity = PcOverviewActivityCoordinator(
      session: _session,
      notifyChanged: _notify,
    );
    _routines = PcOverviewRoutinesCoordinator(
      session: _session,
      notifyChanged: _notify,
    );
    _screen = PcOverviewScreenCoordinator(
      session: _session,
      notifyChanged: _notify,
    );
    _transfers = PcOverviewTransfersCoordinator(
      session: _session,
      notifyChanged: _notify,
    );
    _telemetry = PcOverviewTelemetryCoordinator(
      session: _session,
      notifyChanged: _notify,
    );
    _commands = PcOverviewCommandsCoordinator(
      session: _session,
      wakeInfoProvisioner: wakeInfoProvisioner,
    );

    _session.registerTargetResetCallback(_routines.resetForTargetSwitch);
    _session.registerTargetResetCallback(_screen.resetForTargetSwitch);
    _session.registerTargetResetCallback(_transfers.resetForTargetSwitch);
    _session.registerTargetResetCallback(_telemetry.resetForTargetSwitch);
  }

  final SignalRService? signalRServiceOverride;
  final CommandClient? clientOverride;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final HealthAlertService healthAlertService;
  final ReconnectionFallbackService? fallbackServiceOverride;
  final Future<bool> Function(SavedPc pc)? wakeInfoProvisioner;

  late final PcOverviewSessionCoordinator _session;
  late final PcOverviewActivityCoordinator _activity;
  late final PcOverviewRoutinesCoordinator _routines;
  late final PcOverviewScreenCoordinator _screen;
  late final PcOverviewTransfersCoordinator _transfers;
  late final PcOverviewTelemetryCoordinator _telemetry;
  late final PcOverviewCommandsCoordinator _commands;

  Future<void>? _initFuture;
  bool _disposed = false;

  DesktopStreamController get streamController => _screen.streamController;

  SavedPc? get currentPc => _session.currentPc;
  List<SavedPc> get savedPcs => _session.savedPcs;
  String? get targetPcId => _session.targetPcId;
  bool get switchingPc => _session.switchingPc;

  List<ActivityEntry> get jobs => _activity.jobs;
  Set<String> get unavailableActivityPcIds =>
      _activity.unavailableActivityPcIds;
  bool get loadingJobs => _activity.loadingJobs;
  String get activityPcFilter => _activity.activityPcFilter;
  List<ActivityEntry> get visibleJobs => _activity.visibleJobs;

  List<RoutineDefinitionData> get routines => _routines.routines;
  bool get loadingRoutines => _routines.loadingRoutines;
  String? get routinesError => _routines.routinesError;
  String? get runningRoutineId => _routines.runningRoutineId;

  ScreenshotInfo? get lastScreenshot => _screen.lastScreenshot;
  Uint8List? get lastScreenshotBytes => _screen.lastScreenshotBytes;
  bool get capturingScreenshot => _screen.capturingScreenshot;
  String? get screenshotError => _screen.screenshotError;
  List<DisplayInfo> get displays => _screen.displays;
  String? get selectedDisplayId => _screen.selectedDisplayId;

  List<TransferItem> get outboundFiles => _transfers.outboundFiles;
  bool get loadingTransfers => _transfers.loadingTransfers;
  String? get transferError => _transfers.transferError;
  Set<String> get pendingDownloads => _transfers.pendingDownloads;
  Map<String, DownloadProgressInfo> get downloadProgress =>
      _transfers.downloadProgress;
  bool get uploadingInbound => _transfers.uploadingInbound;

  TopProcessesData? get topProcesses => _telemetry.topProcesses;
  bool get loadingProcesses => _telemetry.loadingProcesses;
  String? get processesError => _telemetry.processesError;
  int get processSortIndex => _telemetry.processSortIndex;
  int? get latencyMs => _telemetry.latencyMs;
  int? get jitterMs => _telemetry.jitterMs;

  SignalRService? get signalR => _session.signalR;
  CommandClient? get client => _session.client;
  SavedPc? get targetPc => _session.targetPc;
  SavedPc? get secondaryPc => _session.secondaryPc;
  SignalRService? get secondaryConnection => _session.secondaryConnection;
  List<SavedPc> get activityPcs => _session.activityPcs;
  CommandClient? get targetClient => _session.targetClient;

  String activityPcLabel(SavedPc pc) => _session.activityPcLabel(pc);

  CommandClient? activityClientFor(SavedPc pc) =>
      _session.activityClientFor(pc);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() {
    return _initFuture ??= _runInitialize();
  }

  Future<void> _runInitialize() async {
    unawaited(healthAlertService.loadThresholds());
    await loadPc();
    await loadAppsAndJobs();
  }

  Future<void> loadPc({bool resetTarget = false}) =>
      _session.loadPc(resetTarget: resetTarget);

  Future<void> loadAppsAndJobs() async {
    unawaited(fetchDisplays());
    await Future.wait([
      fetchJobs(),
      fetchTransfers(),
      fetchTopProcesses(),
      measureLatency(),
    ]);
  }

  Future<void> fetchDisplays() => _screen.fetchDisplays();

  void selectDisplay(String? displayId) => _screen.selectDisplay(displayId);

  /// Reloads saved PCs, reconnects SignalR when disconnected, and refreshes
  /// remote jobs, transfers, top processes, and latency without artificial delay.
  Future<void> refreshAll() async {
    await loadPc();
    await _session.reconnectSignalRIfDisconnected();
    await loadAppsAndJobs();
  }

  Future<void> reconnect() async {
    await _session.reconnect();
    await loadAppsAndJobs();
  }

  Future<bool> switchPc(SavedPc pc) =>
      _session.switchPc(pc, onReloadData: loadAppsAndJobs);

  void setActivityPcFilter(String filter) =>
      _activity.setActivityPcFilter(filter);

  void setProcessSortIndex(int index) => _telemetry.setProcessSortIndex(index);

  void setUploadingInbound(bool value) => _transfers.setUploadingInbound(value);

  Future<void> fetchJobs() => _activity.fetchJobs(
    onMissingWakeInfo: (pc) => unawaited(provisionWakeInfoIfMissing(pc)),
  );

  Future<void> clearActivityFor(SavedPc pc) => _activity.clearActivityFor(pc);

  Future<ClearJobsResult> clearVisibleJobs(List<SavedPc> pcs) =>
      _activity.clearVisibleJobs(pcs);

  Future<void> ensureRoutinesLoaded() => _routines.ensureRoutinesLoaded();

  Future<void> fetchRoutines() => _routines.fetchRoutines();

  Future<RoutineExecutionResult> executeRoutine(
    RoutineDefinitionData routine,
  ) => _routines.executeRoutine(
    routine,
    onExecuted: () => unawaited(fetchJobs()),
  );

  Future<void> captureScreenshot({
    bool rethrowOnError = false,
    String? displayId,
  }) => _screen.captureScreenshot(
    rethrowOnError: rethrowOnError,
    displayId: displayId,
    onFinished: () => unawaited(fetchJobs()),
  );

  Future<void> lockTargetPc() => _commands.lockTargetPc();

  Future<void> fetchTransfers() => _transfers.fetchTransfers();

  void cancelDownload(String fileName) => _transfers.cancelDownload(fileName);

  Future<DownloadFileResult?> downloadFile(TransferItem file) =>
      _transfers.downloadFile(file, onDownloaded: fetchJobs);

  Future<void> fetchTopProcesses() => _telemetry.fetchTopProcesses();

  Set<int> get terminatingPids => _telemetry.terminatingPids;

  Future<ProcessTerminateResult> terminateProcess(
    TopProcessItem process, {
    String mode = 'graceful',
  }) => _telemetry.terminateProcess(process, mode: mode);

  Future<void> measureLatency() => _telemetry.measureLatency(
    onMissingWakeInfo: (pc) => unawaited(provisionWakeInfoIfMissing(pc)),
  );

  /// Silently fetches and persists Wake-on-LAN parameters for an online [pc]
  /// when `hasWakeOnLan` is `false`, then refreshes cached [savedPcs].
  Future<bool> provisionWakeInfoIfMissing(SavedPc pc) =>
      _commands.provisionWakeInfoIfMissing(pc);

  Future<void> executeConfirmedQuickCommand(QuickCommandAction action) =>
      _commands.executeConfirmedQuickCommand(
        action,
        onJobsChanged: fetchJobs,
        onCaptureScreenshot: () => captureScreenshot(rethrowOnError: true),
      );

  @override
  void dispose() {
    _disposed = true;
    _transfers.dispose();
    _activity.dispose();
    _routines.dispose();
    _telemetry.dispose();
    _commands.dispose();
    _session.dispose();
    _screen.dispose();
    super.dispose();
  }
}
