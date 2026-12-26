import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../connection/pc_client_config.dart';
import '../connection/pc_connections.dart';
import '../connection/pc_store.dart';
import '../connection/reconnection_fallback_service.dart';
import '../desktop_stream/desktop_stream_controller.dart';
import '../power/wake_info_provisioner.dart';
import '../services/health_alert_service.dart';
import '../services/signalr_service.dart';
import '../transfers/async_sha256.dart';
import 'friendly_pc_error.dart';
import 'local_quick_command_bar.dart';

class ActivityEntry {
  const ActivityEntry({required this.pc, required this.job});

  final SavedPc pc;
  final CommandJob job;
}

class DownloadProgressInfo {
  const DownloadProgressInfo({
    required this.receivedBytes,
    required this.totalBytes,
    this.bytesPerSecond,
  });

  final int receivedBytes;
  final int totalBytes;
  final double? bytesPerSecond;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;

  int? get percent => fraction == null ? null : (fraction! * 100).round();
}

class DownloadFileResult {
  const DownloadFileResult({
    required this.fileName,
    required this.isValid,
    this.shaPrefix,
    this.errorMessage,
    this.cancelled = false,
  });

  final String fileName;
  final bool isValid;
  final String? shaPrefix;
  final String? errorMessage;
  final bool cancelled;
}

class ClearJobsResult {
  const ClearJobsResult({
    required this.clearedLabels,
    required this.failedLabels,
  });

  final List<String> clearedLabels;
  final List<String> failedLabels;
}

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
  }) : healthAlertService = healthAlertService ?? HealthAlertService.instance;

  final SignalRService? signalRServiceOverride;
  final CommandClient? clientOverride;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final HealthAlertService healthAlertService;
  final ReconnectionFallbackService? fallbackServiceOverride;
  final Future<bool> Function(SavedPc pc)? wakeInfoProvisioner;

  final DesktopStreamController streamController = DesktopStreamController(
    decodePreview: true,
  );
  final Map<String, CommandClient> _targetClients = {};
  final Set<String> _pendingDownloads = {};
  final Map<String, DownloadProgressInfo> _downloadProgress = {};
  final Map<String, CancelToken> _downloadCancelTokens = {};
  final Set<String> _provisioningWakeInfoPcIds = {};

  SavedPc? _currentPc;
  List<SavedPc> _savedPcs = [];
  String? _targetPcId;
  bool _switchingPc = false;
  int _targetGeneration = 0;
  int _jobsGeneration = -1;
  int _transfersGeneration = -1;
  int _routinesGeneration = -1;
  int _routinesLoadedGeneration = -1;

  List<ActivityEntry> _jobs = [];
  Set<String> _unavailableActivityPcIds = {};
  String _activityPcFilter = 'all';
  bool _loadingJobs = false;

  List<RoutineDefinitionData> _routines = [];
  bool _loadingRoutines = false;
  String? _routinesError;
  String? _runningRoutineId;

  ScreenshotInfo? _lastScreenshot;
  Uint8List? _lastScreenshotBytes;
  bool _capturingScreenshot = false;
  String? _screenshotError;

  List<DisplayInfo> _displays = const [];
  String? _selectedDisplayId;

  List<TransferItem> _outboundFiles = [];
  bool _loadingTransfers = false;
  String? _transferError;
  bool _uploadingInbound = false;

  TopProcessesData? _topProcesses;
  bool _loadingProcesses = false;
  String? _processesError;
  int _processSortIndex = 0;

  int? _latencyMs;
  int? _jitterMs;
  int? _previousLatencyMs;
  bool _measuringLatency = false;

  Future<void>? _initFuture;
  bool _disposed = false;

  SavedPc? get currentPc => _currentPc;
  List<SavedPc> get savedPcs => _savedPcs;
  String? get targetPcId => _targetPcId;
  bool get switchingPc => _switchingPc;
  List<ActivityEntry> get jobs => _jobs;
  Set<String> get unavailableActivityPcIds => _unavailableActivityPcIds;
  bool get loadingJobs => _loadingJobs;

  List<RoutineDefinitionData> get routines => _routines;
  bool get loadingRoutines => _loadingRoutines;
  String? get routinesError => _routinesError;
  String? get runningRoutineId => _runningRoutineId;

  ScreenshotInfo? get lastScreenshot => _lastScreenshot;
  Uint8List? get lastScreenshotBytes => _lastScreenshotBytes;
  bool get capturingScreenshot => _capturingScreenshot;
  String? get screenshotError => _screenshotError;

  List<DisplayInfo> get displays => List<DisplayInfo>.unmodifiable(_displays);
  String? get selectedDisplayId => _selectedDisplayId;

  List<TransferItem> get outboundFiles => _outboundFiles;
  bool get loadingTransfers => _loadingTransfers;
  String? get transferError => _transferError;
  Set<String> get pendingDownloads => _pendingDownloads;
  Map<String, DownloadProgressInfo> get downloadProgress =>
      Map<String, DownloadProgressInfo>.unmodifiable(_downloadProgress);
  bool get uploadingInbound => _uploadingInbound;

  TopProcessesData? get topProcesses => _topProcesses;
  bool get loadingProcesses => _loadingProcesses;
  String? get processesError => _processesError;
  int get processSortIndex => _processSortIndex;

  int? get latencyMs => _latencyMs;
  int? get jitterMs => _jitterMs;

  SignalRService? get signalR {
    if (signalRServiceOverride != null) return signalRServiceOverride;
    try {
      return Injector.get<SignalRService>();
    } catch (e) {
      debugPrint(
        '[PcOverviewController] SignalRService unavailable in Injector: $e',
      );
      return null;
    }
  }

  CommandClient? get client {
    if (clientOverride != null) return clientOverride;
    try {
      return Injector.get<CommandClient>();
    } catch (e) {
      debugPrint(
        '[PcOverviewController] CommandClient unavailable in Injector: $e',
      );
      return null;
    }
  }

  ReconnectionFallbackService get _fallbackService {
    if (fallbackServiceOverride != null) return fallbackServiceOverride!;
    try {
      return Injector.get<ReconnectionFallbackService>();
    } catch (e) {
      debugPrint(
        '[PcOverviewController] ReconnectionFallbackService unavailable in Injector: $e',
      );
      return ReconnectionFallbackService();
    }
  }

  SavedPc? get targetPc =>
      _savedPcs.where((pc) => pc.id == _targetPcId).firstOrNull ?? _currentPc;

  SavedPc? get secondaryPc {
    PcConnections? connections;
    try {
      connections = Injector.get<PcConnections>();
    } catch (e) {
      debugPrint(
        '[PcOverviewController] PcConnections unavailable in Injector: $e',
      );
    }
    return connections?.secondaryPc ??
        _savedPcs.where((pc) => pc.id != _currentPc?.id).firstOrNull;
  }

  SignalRService? get secondaryConnection {
    try {
      return Injector.get<PcConnections>().secondary;
    } catch (e) {
      debugPrint(
        '[PcOverviewController] PcConnections secondary unavailable: $e',
      );
      return null;
    }
  }

  List<SavedPc> get activityPcs {
    final pcs = <SavedPc>[];
    if (_currentPc != null) pcs.add(_currentPc!);
    SavedPc? secondary;
    try {
      secondary = Injector.get<PcConnections>().secondaryPc;
    } catch (e) {
      debugPrint(
        '[PcOverviewController] PcConnections secondaryPc unavailable: $e',
      );
    }
    secondary ??= _savedPcs.where((pc) => pc.id != _currentPc?.id).firstOrNull;
    if (secondary != null && !pcs.any((pc) => pc.id == secondary!.id)) {
      pcs.add(secondary);
    }
    if (pcs.isEmpty && client != null) {
      pcs.add(
        const SavedPc(id: 'current', name: 'PC atual', ip: '', port: '4787'),
      );
    }
    return pcs;
  }

  String get activityPcFilter {
    if (_activityPcFilter == 'all') return 'all';
    if (activityPcs.any((pc) => pc.id == _activityPcFilter)) {
      return _activityPcFilter;
    }
    return 'all';
  }

  List<ActivityEntry> get visibleJobs {
    final filter = activityPcFilter;
    return filter == 'all'
        ? _jobs
        : _jobs.where((entry) => entry.pc.id == filter).toList();
  }

  String activityPcLabel(SavedPc pc) {
    final duplicateName =
        activityPcs.where((item) => item.name == pc.name).length > 1;
    if (!duplicateName) return pc.name;
    final suffix = pc.id.length > 6 ? pc.id.substring(0, 6) : pc.id;
    return '${pc.name} · $suffix';
  }

  CommandClient? get targetClient {
    final pc = targetPc;
    if (pc == null || pc.id == _currentPc?.id) return client;
    final existing = _targetClients.putIfAbsent(
      pc.id,
      () => clientForPc?.call(pc) ?? createCommandClientForPc(pc),
    );
    configureCommandClientForPc(existing, pc);
    return existing;
  }

  CommandClient? activityClientFor(SavedPc pc) {
    if (pc.id == _currentPc?.id || pc.id == 'current') return client;
    return _targetClients.putIfAbsent(
      pc.id,
      () => clientForPc?.call(pc) ?? createCommandClientForPc(pc),
    );
  }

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

  Future<void> loadPc({bool resetTarget = false}) async {
    try {
      final pcs = await PcStore.load();
      if (_disposed) return;
      _savedPcs = pcs;
      _currentPc =
          pcs.where((p) => p.id == PcStore.currentId).firstOrNull ??
          (pcs.isNotEmpty ? pcs.first : null);
      if (resetTarget ||
          _targetPcId == null ||
          !pcs.any((pc) => pc.id == _targetPcId)) {
        _targetPcId = _currentPc?.id;
      }
      final validIds = pcs.map((pc) => pc.id).toSet();
      final staleIds = _targetClients.keys
          .where((id) => !validIds.contains(id))
          .toList();
      for (final id in staleIds) {
        _targetClients.remove(id)?.close();
      }
      _notify();
    } catch (e) {
      debugPrint('[PcOverviewController] Failed to load saved PCs: $e');
    }
  }

  Future<void> loadAppsAndJobs() async {
    unawaited(fetchDisplays());
    await Future.wait([
      fetchJobs(),
      fetchTransfers(),
      fetchTopProcesses(),
      measureLatency(),
    ]);
  }

  Future<void> fetchDisplays() async {
    final c = targetClient;
    if (c == null) return;
    final generation = _targetGeneration;
    try {
      final fetched = await c.getDisplays(deviceId: targetPc?.id);
      if (_disposed || generation != _targetGeneration) return;
      _displays = fetched;
      if (_selectedDisplayId != null &&
          !_displays.any((d) => d.id == _selectedDisplayId)) {
        _selectedDisplayId = null;
      }
      if (_selectedDisplayId == null && _displays.isNotEmpty) {
        final primary = _displays.firstWhere(
          (d) => d.isPrimary,
          orElse: () => _displays.first,
        );
        _selectedDisplayId = primary.id;
      }
      streamController.setDisplays(_displays);
      streamController.setDisplayId(_selectedDisplayId);
      _notify();
    } catch (_) {
      // Older PC servers without /api/v1/stream/displays stay on single-monitor mode.
    }
  }

  void selectDisplay(String? displayId) {
    final normalized = (displayId != null && displayId.trim().isNotEmpty)
        ? displayId.trim()
        : null;
    if (_selectedDisplayId == normalized) return;
    _selectedDisplayId = normalized;
    streamController.setDisplayId(normalized);
    _notify();
  }

  /// Reloads saved PCs, reconnects SignalR when disconnected, and refreshes
  /// remote jobs, transfers, top processes, and latency without artificial delay.
  Future<void> refreshAll() async {
    await loadPc();
    final sr = signalR;
    final activePc = _currentPc;
    if (sr != null &&
        sr.connectionStatus.value != 'Connected' &&
        activePc != null) {
      if (activePc.hasPinnedControl) {
        await sr.updateUrl(
          activePc.baseUrl,
          bearerToken: activePc.controlCredential,
          certificatePin: activePc.controlCertificatePin,
        );
      } else {
        await sr.updateUrl(activePc.baseUrl, apiKey: activePc.apiKey);
      }
    }
    await loadAppsAndJobs();
  }

  Future<void> reconnect() async {
    final sr = signalR;
    final activePc = _currentPc;
    if (sr != null && activePc != null) {
      var targetIp = activePc.ip;
      if (!kIsWeb && !sr.isRevoked.value && !sr.isCertMismatch.value) {
        try {
          final resolvedIp = await _fallbackService.resolveWorkingAddress(
            activePc,
          );
          if (resolvedIp != null && resolvedIp.isNotEmpty) {
            targetIp = resolvedIp;
          }
        } catch (e) {
          // Mantém o IP salvo se a resolução falhar.
          debugPrint(
            '[PcOverviewController] Reconnection address resolution failed: $e',
          );
        }
      }
      final updatedPc = activePc.copyWith(ip: targetIp);
      final c = client;
      if (c != null) {
        configureCommandClientForPc(c, updatedPc);
      }
      if (updatedPc.hasPinnedControl) {
        await sr.updateUrl(
          updatedPc.baseUrl,
          bearerToken: updatedPc.controlCredential,
          certificatePin: updatedPc.controlCertificatePin,
        );
      } else {
        await sr.updateUrl(updatedPc.baseUrl, apiKey: updatedPc.apiKey);
      }
      await loadPc();
    }
    await loadAppsAndJobs();
  }

  Future<bool> switchPc(SavedPc pc) async {
    if (_switchingPc || pc.id == _currentPc?.id) return false;
    _switchingPc = true;
    _targetGeneration++;
    _routines = [];
    _routinesError = null;
    _runningRoutineId = null;
    _routinesLoadedGeneration = -1;
    _lastScreenshot = null;
    _lastScreenshotBytes = null;
    _screenshotError = null;
    _outboundFiles = [];
    _topProcesses = null;
    _processesError = null;
    _displays = const [];
    _selectedDisplayId = null;
    streamController.setDisplays(const []);
    streamController.setDisplayId(null);
    _notify();
    try {
      final previous = await PcStore.current();
      await PcStore.select(pc);
      final c = client;
      if (c != null) {
        configureCommandClientForPc(c, pc);
      }
      final sr = signalR;
      if (sr != null) {
        if (pc.hasPinnedControl) {
          await sr.updateUrl(
            pc.baseUrl,
            bearerToken: pc.controlCredential,
            certificatePin: pc.controlCertificatePin,
          );
        } else {
          await sr.updateUrl(pc.baseUrl, apiKey: pc.apiKey);
        }
      }
      await loadPc(resetTarget: true);
      try {
        await Injector.get<PcConnections>().onFocusChanged(previous);
      } catch (e) {
        // Widget tests may run without PcConnections binding.
        debugPrint(
          '[PcOverviewController] PcConnections.onFocusChanged skipped: $e',
        );
      }
      await loadAppsAndJobs();
      return true;
    } finally {
      _switchingPc = false;
      _notify();
    }
  }

  void setActivityPcFilter(String filter) {
    if (_activityPcFilter == filter) return;
    _activityPcFilter = filter;
    _notify();
  }

  void setProcessSortIndex(int index) {
    if (_processSortIndex == index) return;
    _processSortIndex = index;
    _notify();
  }

  void setUploadingInbound(bool value) {
    if (_uploadingInbound == value) return;
    _uploadingInbound = value;
    _notify();
  }

  Future<void> fetchJobs() async {
    final generation = _targetGeneration;
    if (_loadingJobs && _jobsGeneration == generation) return;
    _jobsGeneration = generation;
    _loadingJobs = true;
    _notify();
    final results = await Future.wait(
      activityPcs.map((pc) async {
        try {
          final c = activityClientFor(pc);
          if (c == null) {
            return (pc: pc, jobs: const <CommandJob>[], available: false);
          }
          final jobs = await c.getJobs();
          return (pc: pc, jobs: jobs, available: true);
        } catch (e) {
          debugPrint(
            '[PcOverviewController] Failed to fetch jobs for ${pc.id}: $e',
          );
          return (pc: pc, jobs: const <CommandJob>[], available: false);
        }
      }),
    );
    if (_disposed || generation != _targetGeneration) return;
    final entries = <ActivityEntry>[];
    final unavailable = <String>{};
    for (final result in results) {
      if (!result.available) {
        unavailable.add(result.pc.id);
      } else if (!result.pc.hasWakeOnLan && result.pc.id != 'current') {
        unawaited(provisionWakeInfoIfMissing(result.pc));
      }
      entries.addAll(
        result.jobs.map((job) => ActivityEntry(pc: result.pc, job: job)),
      );
    }
    entries.sort((a, b) => b.job.createdAtUtc.compareTo(a.job.createdAtUtc));
    _jobs = entries;
    _unavailableActivityPcIds = unavailable;
    _loadingJobs = false;
    _notify();
  }

  Future<void> clearActivityFor(SavedPc pc) async {
    final c = activityClientFor(pc);
    if (c == null) throw StateError(tr('PC indisponível'));
    await c.clearJobs();
  }

  Future<ClearJobsResult> clearVisibleJobs(List<SavedPc> pcs) async {
    final cleared = <String>{};
    final failed = <String>{};
    for (final pc in pcs) {
      try {
        await clearActivityFor(pc);
        cleared.add(pc.id);
      } catch (e) {
        debugPrint(
          '[PcOverviewController] Failed to clear jobs for ${pc.id}: $e',
        );
        failed.add(pc.id);
      }
    }
    if (!_disposed) {
      _jobs = _jobs.where((entry) => !cleared.contains(entry.pc.id)).toList();
      _unavailableActivityPcIds = {..._unavailableActivityPcIds, ...failed};
      _notify();
    }
    return ClearJobsResult(
      clearedLabels: pcs
          .where((pc) => cleared.contains(pc.id))
          .map(activityPcLabel)
          .toList(),
      failedLabels: pcs
          .where((pc) => failed.contains(pc.id))
          .map(activityPcLabel)
          .toList(),
    );
  }

  Future<void> ensureRoutinesLoaded() async {
    if (_routinesLoadedGeneration == _targetGeneration) return;
    await fetchRoutines();
  }

  Future<void> fetchRoutines() async {
    final c = targetClient;
    if (c == null) {
      if (_routines.isNotEmpty || _routinesError != null || _loadingRoutines) {
        _routines = [];
        _routinesError = null;
        _loadingRoutines = false;
        _notify();
      }
      return;
    }
    final generation = _targetGeneration;
    if (_loadingRoutines && _routinesGeneration == generation) return;
    _routinesGeneration = generation;
    _loadingRoutines = true;
    _routinesError = null;
    _notify();
    try {
      final list = await c.getRoutines();
      if (!_disposed && generation == _targetGeneration) {
        _routines = list;
        _routinesError = null;
        _routinesLoadedGeneration = generation;
      }
    } catch (e) {
      if (!_disposed && generation == _targetGeneration) {
        _routinesError = friendlyPcError(e);
        _routinesLoadedGeneration = generation;
      }
    } finally {
      if (!_disposed && generation == _targetGeneration) {
        _loadingRoutines = false;
        _notify();
      }
    }
  }

  Future<RoutineExecutionResult> executeRoutine(
    RoutineDefinitionData routine,
  ) async {
    final c = targetClient;
    if (c == null) {
      throw StateError(tr('Nenhum PC conectado está selecionado.'));
    }
    if (_runningRoutineId != null) {
      throw StateError(tr('Já existe uma rotina em execução.'));
    }
    _runningRoutineId = routine.id;
    _notify();
    try {
      final result = await c.executeRoutine(
        routine.id,
        confirmed: true,
        deviceId: targetPc?.id,
      );
      if (!_disposed) {
        unawaited(fetchJobs());
      }
      return result;
    } finally {
      if (!_disposed) {
        _runningRoutineId = null;
        _notify();
      }
    }
  }

  Future<void> captureScreenshot({
    bool rethrowOnError = false,
    String? displayId,
  }) async {
    final c = targetClient;
    if (c == null) {
      final message = tr('Nenhum PC conectado está selecionado.');
      if (!_disposed) {
        _screenshotError = message;
        _notify();
      }
      if (rethrowOnError) {
        throw StateError(message);
      }
      return;
    }
    if (_capturingScreenshot) {
      if (rethrowOnError) {
        throw StateError(tr('Já existe uma captura de tela em andamento.'));
      }
      return;
    }

    _capturingScreenshot = true;
    _screenshotError = null;
    _notify();

    final reqId = 'sc_${DateTime.now().millisecondsSinceEpoch}';
    final effectiveDisplayId = displayId ?? _selectedDisplayId;

    try {
      final info = await c.captureScreenshot(
        requestId: reqId,
        deviceId: targetPc?.id,
        displayId: effectiveDisplayId,
      );

      final bytes = await c.getScreenshotBytes(info.id, deviceId: targetPc?.id);

      if (!_disposed) {
        _lastScreenshot = info;
        _lastScreenshotBytes = bytes;
        _screenshotError = null;
        _notify();
        unawaited(fetchJobs());
      }
    } catch (e) {
      if (!_disposed) {
        _screenshotError = friendlyScreenshotError(e);
        _notify();
        unawaited(fetchJobs());
      }
      if (rethrowOnError) rethrow;
    } finally {
      if (!_disposed) {
        _capturingScreenshot = false;
        _notify();
      }
    }
  }

  Future<void> lockTargetPc() async {
    final c = targetClient;
    if (c == null) {
      throw StateError(tr('Nenhum PC conectado está selecionado.'));
    }
    final result = await c.executePowerAction(action: 'lock', confirmed: true);
    if (!result.success) {
      throw StateError(result.errorMessage ?? result.status);
    }
  }

  Future<void> fetchTransfers() async {
    final c = targetClient;
    if (c == null) return;
    final generation = _targetGeneration;
    if (_loadingTransfers && _transfersGeneration == generation) return;
    _transfersGeneration = generation;
    _loadingTransfers = true;
    _transferError = null;
    _notify();
    try {
      final files = await c.listOutboundTransfers(deviceId: targetPc?.id);
      if (!_disposed && generation == _targetGeneration) {
        _outboundFiles = files;
        _transferError = null;
      }
    } catch (e) {
      if (!_disposed && generation == _targetGeneration) {
        _transferError = friendlyPcError(e);
      }
    } finally {
      if (!_disposed && generation == _targetGeneration) {
        _loadingTransfers = false;
        _notify();
      }
    }
  }

  void cancelDownload(String fileName) {
    final token = _downloadCancelTokens[fileName];
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
  }

  Future<DownloadFileResult?> downloadFile(TransferItem file) async {
    final c = targetClient;
    if (c == null || _pendingDownloads.contains(file.fileName)) return null;

    final cancelToken = CancelToken();
    final startTime = DateTime.now();
    DateTime lastSampleAt = startTime;
    DateTime lastNotifyAt = startTime;
    int lastSampleBytes = 0;
    double? rollingBps;

    _pendingDownloads.add(file.fileName);
    _downloadCancelTokens[file.fileName] = cancelToken;
    _downloadProgress[file.fileName] = DownloadProgressInfo(
      receivedBytes: 0,
      totalBytes: file.sizeBytes,
    );
    _notify();

    try {
      final downloadData = await c.downloadOutboundFile(
        file.fileName,
        deviceId: targetPc?.id,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (_disposed) return;
          final now = DateTime.now();
          final elapsedMs = now.difference(lastSampleAt).inMilliseconds;
          if (elapsedMs >= 250) {
            final delta = received - lastSampleBytes;
            if (delta >= 0) {
              final instant = delta * 1000.0 / elapsedMs;
              rollingBps = rollingBps == null
                  ? instant
                  : (rollingBps! * 0.6 + instant * 0.4);
            }
            lastSampleAt = now;
            lastSampleBytes = received;
          }
          final effectiveTotal = total > 0 ? total : file.sizeBytes;
          final isComplete = effectiveTotal > 0 && received >= effectiveTotal;
          final notifyElapsedMs = now.difference(lastNotifyAt).inMilliseconds;
          if (isComplete || notifyElapsedMs >= 100) {
            lastNotifyAt = now;
            _downloadProgress[file.fileName] = DownloadProgressInfo(
              receivedBytes: received,
              totalBytes: effectiveTotal,
              bytesPerSecond: rollingBps,
            );
            _notify();
          }
        },
      );

      final calculatedHash = await computeSha256Hex(downloadData.bytes);
      if (_disposed) return null;
      final expectedHash = downloadData.checksumSha256;

      final isValid =
          expectedHash.isNotEmpty &&
          calculatedHash.toLowerCase() == expectedHash.toLowerCase();

      await fetchJobs();
      return DownloadFileResult(
        fileName: file.fileName,
        isValid: isValid,
        shaPrefix: calculatedHash.substring(0, 8),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || cancelToken.isCancelled) {
        return DownloadFileResult(
          fileName: file.fileName,
          isValid: false,
          cancelled: true,
        );
      }
      return DownloadFileResult(
        fileName: file.fileName,
        isValid: false,
        errorMessage: friendlyPcError(e),
      );
    } catch (e) {
      return DownloadFileResult(
        fileName: file.fileName,
        isValid: false,
        errorMessage: friendlyPcError(e),
      );
    } finally {
      _downloadCancelTokens.remove(file.fileName);
      _downloadProgress.remove(file.fileName);
      if (!_disposed) {
        _pendingDownloads.remove(file.fileName);
        _notify();
      }
    }
  }

  final Set<int> _terminatingPids = <int>{};
  Set<int> get terminatingPids => Set.unmodifiable(_terminatingPids);

  Future<ProcessTerminateResult> terminateProcess(
    TopProcessItem process, {
    String mode = 'graceful',
  }) async {
    final c = targetClient;
    if (c == null) {
      return ProcessTerminateResult(
        success: false,
        errorCode: 'disconnected',
        errorMessage: tr('Conecte-se ao PC para encerrar processos.'),
      );
    }
    if (_terminatingPids.contains(process.pid)) {
      return const ProcessTerminateResult(
        success: false,
        errorCode: 'already_in_progress',
      );
    }
    _terminatingPids.add(process.pid);
    _notify();
    try {
      final requestId =
          'proc-term-${process.pid}-${DateTime.now().microsecondsSinceEpoch}';
      final result = await c.terminateProcess(
        pid: process.pid,
        requestId: requestId,
        mode: mode,
        expectedStartTimeUtc: process.startTimeUtc,
      );
      if (result.success && !_disposed) {
        await fetchTopProcesses();
      }
      return result;
    } catch (e) {
      return ProcessTerminateResult(
        success: false,
        errorMessage: friendlyPcError(e),
      );
    } finally {
      _terminatingPids.remove(process.pid);
      if (!_disposed) {
        _notify();
      }
    }
  }

  Future<void> fetchTopProcesses() async {
    final c = targetClient;
    if (c == null || _loadingProcesses) return;
    _loadingProcesses = true;
    _notify();
    try {
      final procs = await c.getTopProcesses();
      if (!_disposed) {
        _topProcesses = procs;
        _processesError = null;
      }
    } catch (e) {
      if (!_disposed) _processesError = friendlyPcError(e);
    } finally {
      if (!_disposed) {
        _loadingProcesses = false;
        _notify();
      }
    }
  }

  Future<void> measureLatency() async {
    final c = client;
    if (c == null || _measuringLatency) return;
    _measuringLatency = true;
    try {
      final res = await c.ping();
      if (!_disposed) {
        final currentLatency = res.latencyMs;
        int? jitter;
        if (_previousLatencyMs != null) {
          jitter = (currentLatency - _previousLatencyMs!).abs();
        }
        _latencyMs = currentLatency;
        _jitterMs = jitter;
        _previousLatencyMs = currentLatency;
        _notify();
        final activePc = _currentPc;
        if (activePc != null && !activePc.hasWakeOnLan) {
          unawaited(provisionWakeInfoIfMissing(activePc));
        }
      }
    } catch (e) {
      // Silent latency measurement failure when offline.
      debugPrint('[PcOverviewController] Latency ping failed: $e');
    } finally {
      if (!_disposed) {
        _measuringLatency = false;
      }
    }
  }

  /// Silently fetches and persists Wake-on-LAN parameters for an online [pc]
  /// when `hasWakeOnLan` is `false`, then refreshes cached [savedPcs].
  Future<bool> provisionWakeInfoIfMissing(SavedPc pc) async {
    if (_disposed ||
        pc.id == 'current' ||
        pc.hasWakeOnLan ||
        _provisioningWakeInfoPcIds.contains(pc.id)) {
      return false;
    }

    _provisioningWakeInfoPcIds.add(pc.id);
    try {
      final provisioned = wakeInfoProvisioner != null
          ? await wakeInfoProvisioner!(pc)
          : await provisionWakeInfoForPc(
              pc,
              fetchWakeInfo: (target) async {
                final c = activityClientFor(target);
                if (c != null) {
                  return c.getWakeInfo().timeout(wakeInfoProvisionTimeout);
                }
                return fetchPcWakeInfo(target);
              },
            );
      if (provisioned && !_disposed) {
        await loadPc();
      }
      return provisioned;
    } catch (_) {
      return false;
    } finally {
      _provisioningWakeInfoPcIds.remove(pc.id);
    }
  }

  Future<void> executeConfirmedQuickCommand(QuickCommandAction action) async {
    final c = targetClient;
    if (c == null) {
      throw StateError(tr('Nenhum PC conectado está selecionado.'));
    }
    final reqId = 'quick_${DateTime.now().microsecondsSinceEpoch}';
    if (action.actionType == 'app.launch') {
      final job = await c.launchApp(action.targetId, requestId: reqId);
      await fetchJobs();
      if (job.status != 'succeeded') {
        throw StateError(
          job.errorMessage ??
              tr('O Bridge não confirmou a abertura do aplicativo.'),
        );
      }
    } else if (action.actionType == 'app.kill') {
      final job = await c.killApp(
        action.targetId,
        requestId: reqId,
        confirmed: true,
      );
      await fetchJobs();
      if (job.status != 'succeeded') {
        throw StateError(
          job.errorMessage ??
              tr('O Bridge não confirmou o encerramento do aplicativo.'),
        );
      }
    } else if (action.actionType == 'screenshot.capture') {
      await captureScreenshot(rethrowOnError: true);
    } else {
      throw StateError(tr('Ação local não autorizada.'));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final token in _downloadCancelTokens.values) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    _downloadCancelTokens.clear();
    _downloadProgress.clear();
    for (final target in _targetClients.values) {
      target.close();
    }
    _targetClients.clear();
    streamController.dispose();
    super.dispose();
  }
}
