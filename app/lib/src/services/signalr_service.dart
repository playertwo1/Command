import 'dart:async';
import 'dart:convert';

import 'package:command/core/command_client/models/json_parse_helpers.dart';
import 'package:command/core/core.dart';
import 'package:command/src/connection/connection_event_log.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/phone_companion_service.dart';

import 'package:command/src/services/mobile_notification_service.dart';

import 'package:command/src/services/pinned_signalr_transport.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signalr_netcore/signalr_client.dart';
import 'package:signalr_netcore/iretry_policy.dart';
import 'package:logging/logging.dart';

/// Reconecta indefinidamente com backoff limitado. A politica padrao do
/// signalr_netcore desiste apos ~30s ([0,2,10,30]s), entao um celular que perde
/// a rede por mais que isso nunca reconectava sozinho (so reabrindo a tela).
class _InfiniteRetryPolicy implements IRetryPolicy {
  @override
  int? nextRetryDelayInMilliseconds(RetryContext retryContext) {
    if (isTlsCertificateMismatchError(retryContext.retryReason)) {
      return null;
    }
    const steps = [0, 2000, 5000, 10000, 20000, 30000];
    final n = retryContext.previousRetryCount;
    return n < steps.length ? steps[n] : 30000; // depois, 30s pra sempre
  }
}

class MetricSample {
  final DateTime timestampUtc;
  final double cpu;
  final double ram;
  final double gpu;
  final double? cpuTempC;
  final double? gpuTempC;

  MetricSample({
    required this.timestampUtc,
    this.cpu = 0,
    this.ram = 0,
    this.gpu = 0,
    this.cpuTempC,
    this.gpuTempC,
  });

  factory MetricSample.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic val) {
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    return MetricSample(
      timestampUtc: parseDate(json['timestampUtc'] ?? json['TimestampUtc']),
      cpu: parseJsonDouble(json['cpu'] ?? json['Cpu']),
      ram: parseJsonDouble(json['ram'] ?? json['Ram']),
      gpu: parseJsonDouble(json['gpu'] ?? json['Gpu']),
      cpuTempC: parseJsonNullableDouble(json['cpuTempC'] ?? json['CpuTempC']),
      gpuTempC: parseJsonNullableDouble(json['gpuTempC'] ?? json['GpuTempC']),
    );
  }
}

class DiskVolume {
  final String name;
  final String label;
  final double totalGb;
  final double availableGb;
  final double usagePercent;

  DiskVolume({
    this.name = '',
    this.label = '',
    this.totalGb = 0,
    this.availableGb = 0,
    this.usagePercent = 0,
  });

  factory DiskVolume.fromJson(Map<String, dynamic> json) {
    return DiskVolume(
      name: (json['name'] ?? json['Name'] ?? '').toString(),
      label: (json['label'] ?? json['Label'] ?? '').toString(),
      totalGb: parseJsonDouble(json['totalGB'] ?? json['TotalGB']),
      availableGb: parseJsonDouble(json['availableGB'] ?? json['AvailableGB']),
      usagePercent: parseJsonDouble(
        json['usagePercent'] ?? json['UsagePercent'],
      ),
    );
  }
}

class SystemStats {
  final double cpuUsage; // % (0-100)
  final double ramUsage; // % usada (0-100)
  final double ramTotal; // MB
  final double ramAvailable; // MB
  final double netUp; // KB/s
  final double netDown; // KB/s
  final double gpuUsage; // % (0-100)
  final double diskUsage; // % (0-100)
  final double diskTotalGb; // GB
  final double diskAvailableGb; // GB
  final int uptimeSeconds; // segundos

  // Telemetria v0.2: Térmica, Bateria e Multi-Disco
  final double? cpuTempC;
  final double? gpuTempC;
  final int? batteryPercent;
  final bool? isCharging;
  final bool hasBattery;
  final List<MetricSample> history;
  final List<DiskVolume> disks;

  SystemStats({
    this.cpuUsage = 0,
    this.ramUsage = 0,
    this.ramTotal = 0,
    this.ramAvailable = 0,
    this.netUp = 0,
    this.netDown = 0,
    this.gpuUsage = 0,
    this.diskUsage = 0,
    this.diskTotalGb = 0,
    this.diskAvailableGb = 0,
    this.uptimeSeconds = 0,
    this.cpuTempC,
    this.gpuTempC,
    this.batteryPercent,
    this.isCharging,
    this.hasBattery = false,
    this.history = const [],
    this.disks = const [],
  });

  /// % de RAM em uso (usa o valor do backend; se faltar, calcula de total/disponível).
  double get ramUsedPercent => ramUsage > 0
      ? ramUsage
      : (ramTotal > 0 ? (ramTotal - ramAvailable) / ramTotal * 100 : 0);
  double get ramUsedGb => (ramTotal - ramAvailable) / 1024.0;
  double get ramTotalGb => ramTotal / 1024.0;

  String get formattedUptime {
    if (uptimeSeconds <= 0) return '0m';
    final d = Duration(seconds: uptimeSeconds);
    final days = d.inDays;
    final hours = d.inHours % 24;
    final minutes = d.inMinutes % 60;
    if (days > 0) return '${days}d ${hours}h ${minutes}m';
    if (hours > 0) return '${hours}h ${minutes}m';
    return '${minutes}m';
  }

  SystemStats withHistory(List<MetricSample> history) {
    return SystemStats(
      cpuUsage: cpuUsage,
      ramUsage: ramUsage,
      ramTotal: ramTotal,
      ramAvailable: ramAvailable,
      netUp: netUp,
      netDown: netDown,
      gpuUsage: gpuUsage,
      diskUsage: diskUsage,
      diskTotalGb: diskTotalGb,
      diskAvailableGb: diskAvailableGb,
      uptimeSeconds: uptimeSeconds,
      cpuTempC: cpuTempC,
      gpuTempC: gpuTempC,
      batteryPercent: batteryPercent,
      isCharging: isCharging,
      hasBattery: hasBattery,
      history: history,
      disks: disks,
    );
  }

  factory SystemStats.fromJson(Map<String, dynamic> json) {
    int? parseNullableInt(dynamic val) {
      if (val == null) return null;
      if (val is int) return val;
      if (val is num) return val.toInt();
      if (val is String) return int.tryParse(val);
      return null;
    }

    bool? parseNullableBool(dynamic val) {
      if (val == null) return null;
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return null;
    }

    List<MetricSample> parseHistory(dynamic list) {
      if (list is List) {
        return list
            .whereType<Map<String, dynamic>>()
            .map(MetricSample.fromJson)
            .toList();
      }
      return const [];
    }

    List<DiskVolume> parseDisks(dynamic list) {
      if (list is List) {
        return list
            .whereType<Map<String, dynamic>>()
            .map(DiskVolume.fromJson)
            .toList();
      }
      return const [];
    }

    return SystemStats(
      cpuUsage: parseJsonDouble(json['cpuUsage'] ?? json['CpuUsage']),
      ramUsage: parseJsonDouble(json['ramUsage'] ?? json['RamUsage']),
      ramTotal: parseJsonDouble(json['ramTotal'] ?? json['RamTotal']),
      ramAvailable: parseJsonDouble(
        json['ramAvailable'] ?? json['RamAvailable'],
      ),
      netUp: parseJsonDouble(json['netUpKBps'] ?? json['NetUpKBps']),
      netDown: parseJsonDouble(json['netDownKBps'] ?? json['NetDownKBps']),
      gpuUsage: parseJsonDouble(json['gpuUsage'] ?? json['GpuUsage']),
      diskUsage: parseJsonDouble(json['diskUsage'] ?? json['DiskUsage']),
      diskTotalGb: parseJsonDouble(json['diskTotalGB'] ?? json['DiskTotalGB']),
      diskAvailableGb: parseJsonDouble(
        json['diskAvailableGB'] ?? json['DiskAvailableGB'],
      ),
      uptimeSeconds: parseJsonInt(
        json['uptimeSeconds'] ?? json['UptimeSeconds'],
      ),
      cpuTempC: parseJsonNullableDouble(json['cpuTempC'] ?? json['CpuTempC']),
      gpuTempC: parseJsonNullableDouble(json['gpuTempC'] ?? json['GpuTempC']),
      batteryPercent: parseNullableInt(
        json['batteryPercent'] ?? json['BatteryPercent'],
      ),
      isCharging: parseNullableBool(json['isCharging'] ?? json['IsCharging']),
      hasBattery: json['hasBattery'] == true || json['HasBattery'] == true,
      history: parseHistory(json['history'] ?? json['History']),
      disks: parseDisks(json['disks'] ?? json['Disks']),
    );
  }
}

enum _StatsDebugState { none, data, parseError, emptyArgs }

class ClipboardUpdatePayload {
  final String text;
  final int byteLength;
  final String contentHash;
  final DateTime timestampUtc;

  const ClipboardUpdatePayload({
    required this.text,
    required this.byteLength,
    required this.contentHash,
    required this.timestampUtc,
  });

  factory ClipboardUpdatePayload.fromJson(Map<String, dynamic> json) {
    final text = (json['text'] ?? json['Text'] ?? '').toString();
    final utf8Bytes = utf8.encode(text);
    final rawByteLength = parseJsonInt(json['byteLength'] ?? json['ByteLength']);
    final rawHash = (json['contentHash'] ?? json['ContentHash'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final contentHash = rawHash.isNotEmpty
        ? rawHash
        : sha256.convert(utf8Bytes).toString().toLowerCase();
    final rawTs = json['timestampUtc'] ?? json['TimestampUtc'];
    final timestampUtc = rawTs is String
        ? (DateTime.tryParse(rawTs)?.toUtc() ?? DateTime.now().toUtc())
        : DateTime.now().toUtc();

    return ClipboardUpdatePayload(
      text: text,
      byteLength: rawByteLength > 0 ? rawByteLength : utf8Bytes.length,
      contentHash: contentHash,
      timestampUtc: timestampUtc,
    );
  }
}

class SignalRService {
  HubConnection? _hubConnection;
  final _logger = Logger('SignalRService');
  // Signals
  final systemStats = signal<SystemStats>(SystemStats());
  final lastStatsAt = signal<DateTime?>(null);
  final connectionStatus = signal<String>("Disconnected");
  final isRevoked = signal<bool>(false);
  final isCertMismatch = signal<bool>(false);
  final lastSeen = signal<DateTime?>(null);
  final callAudioState = signal<CallAudioPolicyState?>(null);
  /// Updates [systemStats] and records the client-side collection timestamp.
  void recordSystemStats(SystemStats stats, {DateTime? collectedAt}) {
    final timestamp = collectedAt ?? DateTime.now();
    systemStats.value = stats;
    lastStatsAt.value = timestamp;
    lastSeen.value = timestamp;
  }

  static const int maxHistorySamples = 60;
  final List<MetricSample> _historyBuffer = [];

  _StatsDebugState _statsDebugState = _StatsDebugState.none;
  Object? _lastStatsDebugPayload;

  /// Formata sob demanda o último payload ou erro de `ReceiveSystemStats`,
  /// evitando `toString()` a cada tick de 1 Hz quando o diálogo de debug está fechado.
  String get lastDebugData {
    switch (_statsDebugState) {
      case _StatsDebugState.none:
        return 'No Data';
      case _StatsDebugState.emptyArgs:
        return 'Empty Args';
      case _StatsDebugState.parseError:
        return 'Parse Error: $_lastStatsDebugPayload';
      case _StatsDebugState.data:
        return 'Data: $_lastStatsDebugPayload';
    }
  }

  void _replaceHistoryBuffer(List<MetricSample> samples) {
    _historyBuffer.clear();
    for (final sample in samples) {
      _appendHistorySample(sample);
    }
  }

  void _appendHistorySample(MetricSample sample) {
    final sampleUtc = sample.timestampUtc.toUtc();
    final existingIndex = _historyBuffer.indexWhere(
      (s) => s.timestampUtc.toUtc() == sampleUtc,
    );
    if (existingIndex >= 0) {
      _historyBuffer[existingIndex] = sample;
    } else {
      _historyBuffer.add(sample);
      if (_historyBuffer.length > maxHistorySamples) {
        _historyBuffer.removeRange(
          0,
          _historyBuffer.length - maxHistorySamples,
        );
      }
    }
  }

  List<MetricSample> _mergeIncomingHistory(List<MetricSample> incoming) {
    if (incoming.length > 1) {
      // Compatibilidade com servidores CommandPC antigos que enviam o histórico completo.
      _replaceHistoryBuffer(incoming);
    } else if (incoming.length == 1) {
      _appendHistorySample(incoming.first);
    }
    return List<MetricSample>.unmodifiable(_historyBuffer);
  }

  @visibleForTesting
  void handleReceiveSystemStatsHistory(List<Object?>? arguments) {
    if (arguments == null || arguments.isEmpty) return;
    try {
      final raw = arguments[0];
      if (raw is! List) return;
      final incoming = raw
          .whereType<Map>()
          .map(
            (item) => MetricSample.fromJson(
              item is Map<String, dynamic>
                  ? item
                  : Map<String, dynamic>.from(item),
            ),
          )
          .toList();
      _replaceHistoryBuffer(incoming);
      systemStats.value = systemStats.value.withHistory(
        List<MetricSample>.unmodifiable(_historyBuffer),
      );
    } catch (e) {
      _logger.warning('Error parsing system stats history: $e');
    }
  }

  @visibleForTesting
  void handleReceiveSystemStats(List<Object?>? arguments) {
    if (arguments != null && arguments.isNotEmpty) {
      try {
        final raw = arguments[0];
        // SignalR parses JSON for us roughly, but we check type
        final data = raw as Map<String, dynamic>;
        final parsed = SystemStats.fromJson(data);
        final mergedHistory = _mergeIncomingHistory(parsed.history);
        recordSystemStats(parsed.withHistory(mergedHistory));
        _statsDebugState = _StatsDebugState.data;
        _lastStatsDebugPayload = raw;
      } catch (e) {
        _logger.warning('Error parsing stats: $e');
        _statsDebugState = _StatsDebugState.parseError;
        _lastStatsDebugPayload = e;
      }
    } else {
      _statsDebugState = _StatsDebugState.emptyArgs;
      _lastStatsDebugPayload = null;
    }
  }
  final currentUrl = signal<String>(
    "Not Initialized",
  ); // DEBUG: Track current URL

  // NEW: Real-time Volume/Media signals
  final volumeUpdates = signal<Map<String, dynamic>>({});
  final mediaStateUpdates = signal<Map<String, dynamic>?>(null);

  // Incrementa quando o backend avisa que um perfil do deck mudou (sync ao vivo).
  final deckUpdated = signal<int>(0);

  // Estado de mute por processo (para botões toggle refletirem a realidade).
  final muteStates = signal<Map<String, bool>>({});

  // Estado do Discord (connected/mute/deaf) para botões de Discord refletirem.
  final discordState = signal<Map<String, dynamic>>({
    'connected': false,
    'mute': false,
    'deaf': false,
  });

  // Grade física do deck (rows/cols) reportada pelo celular; usada pelo configurador web.
  final deckLayout = signal<Map<String, int>>({'rows': 3, 'columns': 5});

  // Mídia tocando agora no PC (pra botões play/pause do deck refletirem o estado).
  final mediaPlaying = signal<bool>(false);

  // Estado do OBS (connected/currentScene/recording/streaming/...) pros botões refletirem.
  final obsState = signal<Map<String, dynamic>>({'connected': false});

  // Estado do plugin Tuya + os dispositivos. O backend só manda o snapshot completo em
  // eventos raros (conectou, reenumerou); mudança de estado de aparelho chega em
  // ReceiveTuyaDeviceState e é fundida aqui, pra não repassar a lista inteira a cada clique.
  final tuyaState = signal<Map<String, dynamic>>({
    'paired': false,
    'devices': [],
  });

  /// Funde a fase de um botão Tuya no snapshot. Reatribui o mapa inteiro (mutar em
  /// profundidade não dispara o signal).
  void applyTuyaButtonState(Map<String, dynamic> msg) {
    final key = '${msg['deviceId']}/${msg['code']}';
    final snapshot = Map<String, dynamic>.from(tuyaState.value);
    final buttons = Map<String, dynamic>.from(snapshot['buttons'] as Map? ?? const {});
    buttons[key] = msg;
    snapshot['buttons'] = buttons;
    tuyaState.value = snapshot;
  }

  // Perfil do app em foco no PC ({profileId, app}); profileId nulo = app sem perfil.
  final autoProfile = signal<Map<String, dynamic>>({});

  // Estado local do alarme "Tocar celular" e último snapshot de bateria do aparelho.
  final isPhoneRinging = signal<bool>(false);
  final phoneBattery = signal<PhoneBatteryState?>(null);

  // Último arquivo ou URL enviado do PC via ReceiveSharePush.
  final latestSharePush = signal<SharePushPayload?>(null);
  final StreamController<SharePushPayload> _sharePushController =
      StreamController<SharePushPayload>.broadcast();
  Stream<SharePushPayload> get sharePushStream => _sharePushController.stream;
  final Set<String> _seenSharePushIds = {};

  /// Serviço de notificações usado ao receber ReceiveSharePush (injetável em testes).
  MobileNotificationService? sharePushNotificationService;

  @visibleForTesting
  void handleReceiveSharePush(List<Object?>? arguments) {
    if (arguments == null || arguments.isEmpty) return;
    try {
      final raw = arguments[0];
      if (raw is! Map) return;
      final payload = SharePushPayload.fromJson(Map<String, dynamic>.from(raw));
      if (payload.pushId.isEmpty) return;
      if (payload.isUrl && !payload.hasValidHttpUrl) {
        _logger.warning('Rejected ReceiveSharePush with invalid URL scheme');
        return;
      }
      if (payload.isFile &&
          ((payload.fileName ?? '').trim().isEmpty ||
              (payload.token ?? '').trim().isEmpty)) {
        _logger.warning('Rejected ReceiveSharePush with incomplete file payload');
        return;
      }
      if (!payload.isFile && !payload.isUrl) return;

      if (!_seenSharePushIds.add(payload.pushId)) {
        return;
      }
      if (_seenSharePushIds.length > 200) {
        _seenSharePushIds.remove(_seenSharePushIds.first);
      }

      latestSharePush.value = payload;
      if (!_sharePushController.isClosed) {
        _sharePushController.add(payload);
      }

      if (!kIsWeb) {
        final notifications =
            sharePushNotificationService ?? MobileNotificationService.instance;
        notifications.notifySharePush(payload);

        final conn = _hubConnection;
        if (conn != null) {
          unawaited(
            conn.invoke('AcknowledgeSharePush', args: [payload.pushId]).catchError(
              (Object e) {
                _logger.fine('Failed to acknowledge share push ${payload.pushId}: $e');
                return null;
              },
            ),
          );
        }
      }
    } catch (e) {
      _logger.warning('Error parsing ReceiveSharePush: $e');
    }
  }

  /// Chave de persistência do toggle opt-in de sincronização automática PC -> celular.
  static const String autoClipboardSyncPrefsKey =
      'clipboard_auto_sync_enabled';

  /// Opt-in de sincronização automática da área de transferência do PC (desativado por padrão).
  final autoClipboardSyncEnabled = signal<bool>(false);
  final lastClipboardUpdate = signal<ClipboardUpdatePayload?>(null);

  String? _lastClipboardContentHash;
  bool _autoClipboardPrefLoaded = false;

  /// Escritor de área de transferência injetável para testes unitários.
  Future<void> Function(String text)? clipboardWriter;

  Future<bool> loadAutoClipboardSyncPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(autoClipboardSyncPrefsKey) ?? false;
      autoClipboardSyncEnabled.value = enabled;
      _autoClipboardPrefLoaded = true;
      if (!kIsWeb && _isHubConnected) {
        await _syncAutoClipboardSyncToHub(enabled);
      }
      return enabled;
    } catch (e) {
      _logger.fine('Failed to load auto clipboard sync preference: $e');
      return autoClipboardSyncEnabled.value;
    }
  }

  Future<void> setAutoClipboardSyncEnabled(bool enabled) async {
    autoClipboardSyncEnabled.value = enabled;
    _autoClipboardPrefLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(autoClipboardSyncPrefsKey, enabled);
    } catch (e) {
      _logger.warning('Failed to persist auto clipboard sync preference: $e');
    }

    if (!kIsWeb && _isHubConnected) {
      await _syncAutoClipboardSyncToHub(enabled);
    }
  }

  Future<void> _syncAutoClipboardSyncToHub([bool? explicitValue]) async {
    if (kIsWeb || !_isHubConnected) return;
    if (explicitValue == null && !_autoClipboardPrefLoaded) {
      await loadAutoClipboardSyncPreference();
      return;
    }
    final enabled = explicitValue ?? autoClipboardSyncEnabled.value;
    try {
      await _invokeHub('SetClipboardAutoSync', [enabled]);
    } catch (e) {
      _logger.fine('Failed to sync SetClipboardAutoSync($enabled): $e');
    }
  }

  @visibleForTesting
  Future<bool> handleReceiveClipboardUpdate(List<Object?>? arguments) async {
    if (kIsWeb || !autoClipboardSyncEnabled.value) {
      return false;
    }
    if (arguments == null || arguments.isEmpty) {
      return false;
    }

    try {
      final raw = arguments[0];
      if (raw is! Map) {
        return false;
      }

      final payload = ClipboardUpdatePayload.fromJson(
        Map<String, dynamic>.from(raw),
      );
      if (payload.text.isEmpty) {
        return false;
      }

      final utf8Length = utf8.encode(payload.text).length;
      if (utf8Length > kMaxClipboardUtf8Bytes) {
        return false;
      }

      if (_lastClipboardContentHash == payload.contentHash) {
        return false;
      }
      _lastClipboardContentHash = payload.contentHash;

      final writer = clipboardWriter;
      if (writer != null) {
        await writer(payload.text);
      } else {
        await Clipboard.setData(ClipboardData(text: payload.text));
      }

      lastClipboardUpdate.value = payload;
      return true;
    } catch (e) {
      _logger.warning('Error handling ReceiveClipboardUpdate: $e');
      return false;
    }
  }


  // Estado dos demais provedores de ação (timers...), por evento SignalR. Os eventos
  // vêm do schema (stateEvent) e são assinados sob demanda via [listenState].
  final actionStates = signal<Map<String, Map<String, dynamic>>>({});
  final Set<String> _stateEvents = {
    // Botões de dois estados ligados e botões de informação (não vêm do schema).
    'ReceiveButtonToggles',
    'ReceiveInfoState',
    'ReceiveNowPlaying',
  };

  /// Assina um evento de estado de provedor. Idempotente; vale também depois de
  /// reconectar (init re-registra tudo).
  void listenState(String event) {
    if (!_stateEvents.add(event)) return;
    _registerStateHandler(event);
  }

  void _registerStateHandler(String event) {
    // Os eventos que já têm signal próprio continuam nele.
    if (const {
      'ReceiveObsState',
      'ReceiveDiscordState',
      'ReceiveTuyaState',
    }.contains(event)) {
      return;
    }
    _hubConnection?.on(event, (arguments) {
      if (arguments == null || arguments.isEmpty) return;
      try {
        seedState(event, Map<String, dynamic>.from(arguments[0] as Map));
      } catch (e) {
        _logger.warning('Error parsing $event: $e');
      }
    });
  }

  /// Guarda o estado de um provedor. `_receivedAt` (ms) deixa o app extrapolar valores
  /// que andam sozinhos, como o tempo de um timer, sem o PC mandar a cada segundo.
  void seedState(String event, Map<String, dynamic> state) {
    actionStates.value = {
      ...actionStates.value,
      event: {...state, '_receivedAt': DateTime.now().millisecondsSinceEpoch},
    };
  }

  /// Estado atual publicado num evento de provedor ({} se nada chegou ainda).
  Map<String, dynamic> stateOf(String event) {
    switch (event) {
      case 'ReceiveObsState':
        return obsState.value;
      case 'ReceiveDiscordState':
        return discordState.value;
      case 'ReceiveTuyaState':
        return tuyaState.value;
      default:
        return actionStates.value[event] ?? const {};
    }
  }

  // ---- Reconexao quando o hub nunca chegou a conectar ----
  //
  // O withAutomaticReconnect do signalr_netcore so vale para conexoes que FORAM
  // estabelecidas e cairam depois. Se o start() inicial falha (backend fora do ar
  // na hora em que o app abriu, ou queda enquanto o app ficou aberto), nao existe
  // nenhuma nova tentativa: o servico ficava morto ate reiniciar o app, enquanto o
  // REST voltava sozinho — dando o sintoma "os controles funcionam mas os dados
  // nao atualizam", porque comando e REST e todo estado ao vivo e hub.
  String? _lastBaseUrl;
  String? _lastApiKey;
  String? _lastBearerToken;
  String? _lastCertificatePin;
  Timer? _retryTimer;
  int _retryCount = 0;

  /// Parada deliberada (updateUrl/dispose): nao reagendar reconexao.
  bool _stopped = false;

  final Future<String?> Function(SavedPc pc)? _addressResolver;
  final Future<SavedPc?> Function()? _activePcLoader;
  final void Function(String baseUrl, {String? apiKey})? _onBaseUrlResolved;
  final void Function(SavedPc pc)? _onPcResolved;
  final List<int> _retryDelaysMs;
  final PhoneCompanionService _phoneCompanion;
  final Future<void> Function(String method, List<Object> args)?
  _invokeOverride;
  final bool Function()? _isConnectedOverride;
  final HubConnection Function(String hubUrl, HttpConnectionOptions? options)?
  _hubConnectionFactory;
  StreamSubscription<PhoneBatteryState>? _batterySub;
  PhoneBatteryState? _lastReportedBattery;

  @visibleForTesting
  static IRetryPolicy createRetryPolicy() => _InfiniteRetryPolicy();

  @visibleForTesting
  bool get hasPendingRetry => _retryTimer?.isActive ?? false;

  @visibleForTesting
  String? get lastBaseUrl => _lastBaseUrl;

  @visibleForTesting
  String? get lastBearerToken => _lastBearerToken;

  @visibleForTesting
  String? get lastCertificatePin => _lastCertificatePin;

  SignalRService({
    Future<String?> Function(SavedPc pc)? addressResolver,
    Future<SavedPc?> Function()? activePcLoader,
    void Function(String baseUrl, {String? apiKey})? onBaseUrlResolved,
    void Function(SavedPc pc)? onPcResolved,
    List<int> retryDelaysMs = const [2000, 5000, 10000, 20000, 30000],
    PhoneCompanionService? phoneCompanion,
    Future<void> Function(String method, List<Object> args)? invokeOverride,
    bool Function()? isConnectedOverride,
    @visibleForTesting
    HubConnection Function(String hubUrl, HttpConnectionOptions? options)?
    hubConnectionFactory,
  }) : _addressResolver = addressResolver,
       _activePcLoader = activePcLoader,
       _onBaseUrlResolved = onBaseUrlResolved,
       _onPcResolved = onPcResolved,
       _retryDelaysMs = retryDelaysMs,
       _phoneCompanion = phoneCompanion ?? PhoneCompanionService.instance,
       _invokeOverride = invokeOverride,
       _isConnectedOverride = isConnectedOverride,
       _hubConnectionFactory = hubConnectionFactory {
    _phoneCompanion.onRingStateChanged = handleNativeRingStateChanged;
  }

  bool get _isHubConnected =>
      _isConnectedOverride?.call() ??
      (_hubConnection?.state == HubConnectionState.Connected);

  Future<void> _invokeHub(String method, List<Object> args) async {
    if (_invokeOverride != null) {
      await _invokeOverride(method, args);
      return;
    }
    await _hubConnection?.invoke(method, args: args);
  }

  void handleNativeRingStateChanged(bool ringing) {
    isPhoneRinging.value = ringing;
  }

  /// Aciona o alarme sonoro nativo quando o PC envia `RingDevice` pelo DeckHub.
  Future<void> handleRingDevice(List<Object?>? arguments) async {
    isPhoneRinging.value = true;
    await _phoneCompanion.startRing();
  }

  /// Interrompe o alarme sonoro disparado pelo PC.
  Future<void> stopPhoneRing() async {
    isPhoneRinging.value = false;
    await _phoneCompanion.stopRing();
  }

  void _ensureBatteryStreamSubscribed() {
    if (kIsWeb || _batterySub != null) return;
    _batterySub = _phoneCompanion.batteryStream.listen(
      (state) {
        unawaited(handlePhoneBatteryUpdate(state));
      },
      onError: (Object error) {
        _logger.fine('Erro no stream de bateria do celular: $error');
      },
    );
  }

  /// Reporta a bateria do celular ao DeckHub quando o valor muda (ou quando `force` é true).
  Future<void> handlePhoneBatteryUpdate(
    PhoneBatteryState state, {
    bool force = false,
  }) async {
    phoneBattery.value = state;
    if (!_isHubConnected) return;
    if (!force && _lastReportedBattery == state) return;
    try {
      await _invokeHub('ReportPhoneBattery', [state.percent, state.isCharging]);
      _lastReportedBattery = state;
    } catch (e) {
      _logger.fine('Falha ao reportar bateria do celular: $e');
    }
  }

  /// Sincroniza a bateria atual do celular com o DeckHub (ao conectar e reconectar).
  Future<void> syncPhoneBattery({bool force = true}) async {
    if (kIsWeb) return;
    _ensureBatteryStreamSubscribed();
    final current = phoneBattery.value ?? await _phoneCompanion.getBattery();
    if (current != null) {
      await handlePhoneBatteryUpdate(current, force: force);
    }
  }

  Future<String> _resolveRetryBaseUrl(String currentUrl) async {
    if (kIsWeb ||
        isRevoked.value ||
        isCertMismatch.value ||
        _addressResolver == null) {
      return currentUrl;
    }
    try {
      final activePc = await (_activePcLoader?.call() ?? PcStore.current());
      if (activePc == null) return currentUrl;

      final resolvedIp = await _addressResolver(activePc);
      if (resolvedIp == null || resolvedIp.isEmpty) return currentUrl;

      final updatedPc = activePc.copyWith(ip: resolvedIp);
      final resolvedBaseUrl = updatedPc.baseUrl;
      _lastBaseUrl = resolvedBaseUrl;
      if (updatedPc.hasPinnedControl) {
        _lastBearerToken = updatedPc.controlCredential;
        _lastCertificatePin = updatedPc.controlCertificatePin;
        _lastApiKey = null;
      }
      final apiKey = updatedPc.apiKey ?? _lastApiKey;
      if (_onPcResolved != null) {
        _onPcResolved(updatedPc);
      } else if (_onBaseUrlResolved != null) {
        _onBaseUrlResolved(
          resolvedBaseUrl,
          apiKey: updatedPc.hasPinnedControl
              ? updatedPc.controlCredential
              : apiKey,
        );
      } else {
        try {
          final client = Injector.get<CommandClient>();
          configureCommandClientForPc(client, updatedPc);
        } catch (e) {
          // Injector pode não estar inicializado em testes isolados.
          _logger.fine(
            'CommandClient indisponivel ao atualizar URL resolvida: ${_redactUrl('$e')}',
          );
        }
      }
      return resolvedBaseUrl;
    } catch (e) {
      _logger.warning('Fallback address resolution failed: $e');
      return currentUrl;
    }
  }

  /// Encerra uma instância de [HubConnection] sem acionar o deadlock conhecido
  /// do `signalr_netcore` quando `stop()` é chamado durante `start()` e a
  /// negociação HTTP falha (`HttpConnection._startInternal` marca `Disconnected`
  /// antes de `_stopConnection()` completar `_stopPromiseCompleter`).
  ///
  /// Quando a conexão ainda está em [HubConnectionState.Connecting], apenas
  /// desanexamos a referência: se `start()` falhar, ela já fica desconectada;
  /// se eventualmente concluir, `init()` detecta a referência obsoleta e chama
  /// `_stopHubConnection` já no estado `Connected`.
  Future<void> _stopHubConnection(HubConnection? conn, String context) async {
    if (conn == null ||
        conn.state == HubConnectionState.Disconnected ||
        conn.state == HubConnectionState.Connecting) {
      return;
    }
    try {
      await conn.stop().timeout(const Duration(seconds: 2));
    } catch (e) {
      _logger.fine(
        'Ignorando erro ao encerrar conexao SignalR ($context): ${_redactUrl('$e')}',
      );
    }
  }

  void _scheduleRetry() {
    if (_stopped || isCertMismatch.value) return;
    final url = _lastBaseUrl;
    if (url == null || url.isEmpty) return;
    if (_retryTimer?.isActive ?? false) return; // ja tem uma tentativa agendada

    final steps = _retryDelaysMs.isNotEmpty
        ? _retryDelaysMs
        : const [2000, 5000, 10000, 20000, 30000];
    final delay =
        steps[_retryCount < steps.length ? _retryCount : steps.length - 1];
    _retryCount++;
    connectionStatus.value = 'Reconnecting in ${delay ~/ 1000}s...';

    _retryTimer = Timer(Duration(milliseconds: delay), () async {
      if (_stopped || isCertMismatch.value) return;
      // init() e no-op enquanto _hubConnection nao for null, entao a instancia
      // morta precisa sair da frente antes da nova tentativa.
      final dead = _hubConnection;
      _hubConnection = null;
      await _stopHubConnection(dead, 'antes de reconectar (${_redactUrl(url)})');
      if (_stopped) return;
      final targetUrl = await _resolveRetryBaseUrl(_lastBaseUrl ?? url);
      if (_stopped) return;
      await init(
        targetUrl,
        apiKey: _lastApiKey,
        bearerToken: _lastBearerToken,
        certificatePin: _lastCertificatePin,
      );
    });
  }

  /// Encerra a conexao e cancela reconexoes pendentes.
  Future<void> dispose() async {
    _stopped = true;
    connectionStatus.value = 'Suspended';
    _retryTimer?.cancel();
    _retryTimer = null;
    final batterySub = _batterySub;
    _batterySub = null;
    _lastReportedBattery = null;
    if (batterySub != null) {
      await batterySub.cancel();
    }
    final conn = _hubConnection;
    _hubConnection = null;
    await _stopHubConnection(conn, 'no dispose');
  }

  /// Mascara o access_token da URL para log/exibição (a chave é um segredo).
  static String _redactUrl(String url) => url
      .replaceAll(RegExp(r'access_token=[^&\s]+'), 'access_token=***')
      .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer ***');

  Future<void> init(
    String baseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    if (_hubConnection != null) return;

    // Guardado para as retentativas — sem isto nao ha como refazer a conexao.
    _lastBaseUrl = baseUrl;
    _lastApiKey = apiKey;
    _lastBearerToken = bearerToken;
    _lastCertificatePin = certificatePin;
    _stopped = false;

    final effectiveToken =
        (bearerToken != null && bearerToken.isNotEmpty) ? bearerToken : apiKey;

    // Normalize Base URL (handle relative path)
    String hubUrl = baseUrl;
    if (hubUrl.isEmpty) {
      if (kIsWeb) {
        // Use current window origin
        hubUrl = '${Uri.base.origin}/deckHub';
      } else {
        _logger.warning('SignalR init skipped: Base URL is empty on mobile');
        connectionStatus.value = "URL Empty";
        currentUrl.value = "Empty (init called with empty baseUrl)";
        return;
      }
    } else {
      hubUrl = '$baseUrl/deckHub';
    }

    // SignalR via WebSocket autentica pela query string (?access_token=).
    if (effectiveToken != null && effectiveToken.isNotEmpty) {
      final sep = hubUrl.contains('?') ? '&' : '?';
      hubUrl += '${sep}access_token=${Uri.encodeQueryComponent(effectiveToken)}';
    }
    if (kIsWeb) {
      final sep = hubUrl.contains('?') ? '&' : '?';
      hubUrl += '${sep}client=web';
    }

    // SEGURANÇA: o token vai na query string (?access_token=) por exigência do
    // WebSocket do SignalR, mas NÃO deve vazar em log nem no diálogo de debug (que
    // mostra currentUrl). Guarda/loga só a versão com o token mascarado.
    currentUrl.value = _redactUrl(hubUrl);
    _logger.info('Connecting to SignalR Hub at ${_redactUrl(hubUrl)}');
    connectionStatus.value = "Connecting...";

    try {
      final pinnedConfig = !kIsWeb
          ? PinnedTlsConfig.tryFromBaseUrl(baseUrl, certificatePin)
          : null;
      final pinnedOptions = pinnedConfig != null
          ? createPinnedSignalROptions(
              pinnedConfig,
              accessTokenFactory:
                  effectiveToken != null && effectiveToken.isNotEmpty
                      ? () async => effectiveToken
                      : null,
              logger: _logger,
            )
          : null;
      _hubConnection = _hubConnectionFactory != null
          ? _hubConnectionFactory(hubUrl, pinnedOptions)
          : HubConnectionBuilder()
              .withUrl(hubUrl, options: pinnedOptions)
              .withAutomaticReconnect(reconnectPolicy: _InfiniteRetryPolicy())
              .build();
    } catch (e) {
      final safeError = _redactUrl('$e');
      _logger.severe('Error building HubConnection: $safeError');
      connectionStatus.value = "Build Error";
      return;
    }

    _hubConnection?.on('ReceiveSystemStats', handleReceiveSystemStats);
    _hubConnection?.on(
      'ReceiveSystemStatsHistory',
      handleReceiveSystemStatsHistory,
    );

    // NEW: Listen for Volume updates
    _hubConnection?.on('ReceiveVolumeChange', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final update = arguments[0] as Map<String, dynamic>;
          final deviceId = update['deviceId'] as String;
          final type = update['type'] as String;
          final data = update['data'] as Map<String, dynamic>;

          final current = Map<String, dynamic>.from(volumeUpdates.value);
          final now = DateTime.now().millisecondsSinceEpoch;
          final prevEntry = current[deviceId];
          final prevTs = prevEntry is Map ? prevEntry['timestamp'] : null;
          final timestamp =
              (prevTs is int && now <= prevTs) ? prevTs + 1 : now;
          current[deviceId] = {
            'type': type,
            'data': data,
            'timestamp': timestamp,
          };
          volumeUpdates.value = current;

          _logger.info('Volume update: $deviceId ($type)');
        } catch (e) {
          _logger.warning('Error parsing ReceiveVolumeChange: $e');
        }
      }
    });

    // NEW: Listen for Media State updates
    _hubConnection?.on('ReceiveMediaState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final update = arguments[0] as Map<String, dynamic>;
          mediaStateUpdates.value = update;
          _logger.info('Media update: ${update['sessionId']}');
        } catch (e) {
          _logger.warning('Error parsing ReceiveMediaState: $e');
        }
      }
    });

    // Política de áudio durante ligação (banner ativo / retomado no PC).
    _hubConnection?.on('ReceiveCallAudioState', (arguments) {
      if (arguments != null && arguments.isNotEmpty && arguments[0] is Map) {
        try {
          final map = Map<String, dynamic>.from(arguments[0] as Map);
          callAudioState.value = CallAudioPolicyState.fromJson(map);
        } catch (e) {
          _logger.warning('Error parsing ReceiveCallAudioState: $e');
        }
      }
    });

    // Deck mudou em outro cliente (ex.: editor no PC) → sinaliza para recarregar.
    _hubConnection?.on('ReceiveDeckUpdate', (arguments) {
      deckUpdated.value = deckUpdated.value + 1;
      _logger.info('Deck update recebido');
    });

    // Estado de mute de um processo mudou → atualiza para os botões toggle.
    _hubConnection?.on('ReceiveMuteState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final u = arguments[0] as Map<String, dynamic>;
          final pn = u['processName'] as String?;
          final muted = u['muted'];
          if (pn != null && muted is bool) {
            final cur = Map<String, bool>.from(muteStates.value);
            cur[pn] = muted;
            muteStates.value = cur;
          }
        } catch (e) {
          _logger.warning('Error parsing ReceiveMuteState: $e');
        }
      }
    });

    // Estado do Discord mudou (mute/deaf) → atualiza para os botões de Discord.
    _hubConnection?.on('ReceiveDiscordState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          discordState.value = Map<String, dynamic>.from(arguments[0] as Map);
        } catch (e) {
          _logger.warning('Error parsing ReceiveDiscordState: $e');
        }
      }
    });

    // Grade física mudou (o celular reportou) → o configurador web reage.
    _hubConnection?.on('ReceiveLayoutUpdate', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final m = arguments[0] as Map;
          deckLayout.value = {
            'rows': (m['rows'] as num).toInt(),
            'columns': (m['columns'] as num).toInt(),
          };
        } catch (e) {
          _logger.warning('Error parsing ReceiveLayoutUpdate: $e');
        }
      }
    });

    // Estado de reprodução de mídia (tocando?) → botões play/pause do deck refletem.
    _hubConnection?.on('ReceiveMediaStatus', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          final m = arguments[0] as Map;
          mediaPlaying.value = m['playing'] == true;
        } catch (e) {
          _logger.warning('Error parsing ReceiveMediaStatus: $e');
        }
      }
    });

    // Estado do OBS mudou (cena/gravando/transmitindo) → botões do deck refletem.
    _hubConnection?.on('ReceiveObsState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          obsState.value = Map<String, dynamic>.from(arguments[0] as Map);
        } catch (e) {
          _logger.warning('Error parsing ReceiveObsState: $e');
        }
      }
    });

    // Snapshot completo do plugin Tuya (conectou, reenumerou dispositivos).
    _hubConnection?.on('ReceiveTuyaState', (arguments) {
      if (arguments != null && arguments.isNotEmpty) {
        try {
          tuyaState.value = Map<String, dynamic>.from(arguments[0] as Map);
        } catch (e) {
          _logger.warning('Error parsing ReceiveTuyaState: $e');
        }
      }
    });

    // Fase de um botão (enviando/confirmado/falha/offline/desatualizado), publicada pelo
    // TuyaService a partir do push real. Fundida em snapshot['buttons'] por "id/code".
    _hubConnection?.on('ReceiveTuyaButtonState', (arguments) {
      if (arguments == null || arguments.isEmpty) return;
      try {
        applyTuyaButtonState(Map<String, dynamic>.from(arguments[0] as Map));
      } catch (e) {
        _logger.warning('Error parsing ReceiveTuyaButtonState: $e');
      }
    });

    // Um aparelho mudou de estado (push MQTT). Chega só o que mudou; fundimos no
    // snapshot pra que o botão do deck repinte sem uma nova ida ao servidor.
    _hubConnection?.on('ReceiveTuyaDeviceState', (arguments) {
      if (arguments == null || arguments.isEmpty) return;
      try {
        final msg = Map<String, dynamic>.from(arguments[0] as Map);
        final deviceId = msg['deviceId'];
        final changes = Map<String, dynamic>.from(msg['status'] as Map);

        final snapshot = Map<String, dynamic>.from(tuyaState.value);
        final devices = List<dynamic>.from(
          snapshot['devices'] as List? ?? const [],
        );

        final index = devices.indexWhere((d) => (d as Map)['id'] == deviceId);
        if (index < 0) {
          return; // aparelho fora do cache: ignora até a próxima enumeração
        }

        final device = Map<String, dynamic>.from(devices[index] as Map);
        device['status'] = {
          ...Map<String, dynamic>.from(device['status'] as Map? ?? const {}),
          ...changes,
        };
        devices[index] = device;

        // Reatribui o mapa inteiro: mutar em profundidade não dispara o signal.
        snapshot['devices'] = devices;
        tuyaState.value = snapshot;
      } catch (e) {
        _logger.warning('Error parsing ReceiveTuyaDeviceState: $e');
      }
    });

    for (final event in _stateEvents) {
      _registerStateHandler(event);
    }

    _hubConnection?.on('ReceiveAutoProfile', (arguments) {
      if (arguments == null || arguments.isEmpty) return;
      try {
        autoProfile.value = Map<String, dynamic>.from(arguments[0] as Map);
      } catch (e) {
        _logger.warning('Error parsing ReceiveAutoProfile: $e');
      }
    });

    _hubConnection?.on('RingDevice', (arguments) {
      unawaited(handleRingDevice(arguments));
    });

    _hubConnection?.on('ReceiveSharePush', handleReceiveSharePush);
    _hubConnection?.on('ReceiveClipboardUpdate', (arguments) {
      unawaited(handleReceiveClipboardUpdate(arguments));
    });

    final conn = _hubConnection;
    if (conn == null) return;

    conn.onclose(({error}) {
      if (_stopped || !identical(_hubConnection, conn)) return;
      final certMismatch = isTlsCertificateMismatchError(error);
      connectionStatus.value = "Disconnected: $error";
      if ('$error'.contains('401')) isRevoked.value = true;
      if (certMismatch) {
        isCertMismatch.value = true;
        _retryTimer?.cancel();
        _retryTimer = null;
      }
      ConnectionEventLog.instance.record(
        category: 'signalr',
        level: ConnectionEventLevel.warning,
        message: 'Conexão SignalR encerrada: ${_redactUrl('$error')}',
        targetHost: Uri.tryParse(currentUrl.value)?.host,
      );
      if (certMismatch) return;
      // Cai aqui quando o servidor fecha a conexao ou o reconnect automatico
      // desiste. Sem reagendar, o estado ao vivo nunca mais voltava.
      _scheduleRetry();
    });

    conn.onreconnecting(({error}) {
      if (_stopped || !identical(_hubConnection, conn)) return;
      connectionStatus.value = "Reconnecting...";
      ConnectionEventLog.instance.record(
        category: 'signalr',
        level: ConnectionEventLevel.warning,
        message: 'Reconectando SignalR…',
        targetHost: Uri.tryParse(currentUrl.value)?.host,
      );
    });

    conn.onreconnected(({connectionId}) {
      if (_stopped || !identical(_hubConnection, conn)) return;
      connectionStatus.value = "Connected";
      isRevoked.value = false;
      isCertMismatch.value = false;
      _retryCount = 0;
      ConnectionEventLog.instance.record(
        category: 'signalr',
        level: ConnectionEventLevel.info,
        message: 'SignalR reconectado',
        targetHost: Uri.tryParse(currentUrl.value)?.host,
      );
      unawaited(syncPhoneBattery(force: true));
      unawaited(_syncAutoClipboardSyncToHub());
    });

    try {
      await conn.start();
      if (_stopped || !identical(_hubConnection, conn)) {
        unawaited(_stopHubConnection(conn, 'conexao obsoleta apos start'));
        return;
      }
      _logger.info('SignalR Connected');
      connectionStatus.value = "Connected";
      isRevoked.value = false;
      isCertMismatch.value = false;
      _retryCount = 0;
      _retryTimer?.cancel();
      ConnectionEventLog.instance.record(
        category: 'signalr',
        level: ConnectionEventLevel.info,
        message: 'SignalR conectado',
        targetHost: Uri.tryParse(currentUrl.value)?.host,
      );
      unawaited(syncPhoneBattery(force: true));
      unawaited(_syncAutoClipboardSyncToHub());
    } catch (e) {
      if (_stopped || !identical(_hubConnection, conn)) return;
      final certMismatch = isTlsCertificateMismatchError(e);
      final safeError = _redactUrl('$e');
      _logger.severe('SignalR Connection Failed: $safeError');
      connectionStatus.value = "Conn Error: $safeError";
      if (safeError.contains('401')) isRevoked.value = true;
      if (certMismatch) {
        isCertMismatch.value = true;
        _retryTimer?.cancel();
        _retryTimer = null;
      }
      ConnectionEventLog.instance.record(
        category: 'signalr',
        level: ConnectionEventLevel.error,
        message: 'Falha ao conectar SignalR: $safeError',
        targetHost: Uri.tryParse(currentUrl.value)?.host,
      );
      if (certMismatch) return;
      _scheduleRetry();
    }
  }

  Future<void> updateUrl(
    String baseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    lastSeen.value = null;
    isRevoked.value = false;
    isCertMismatch.value = false;
    _historyBuffer.clear();
    if (systemStats.value.history.isNotEmpty) {
      systemStats.value = systemStats.value.withHistory(const []);
    }
    // Marca como parada deliberada para o onclose do stop() abaixo nao agendar
    // uma reconexao para a URL ANTIGA; o init() em seguida limpa a flag.
    _stopped = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryCount = 0;

    if (_hubConnection != null) {
      final conn = _hubConnection!;
      _hubConnection = null;
      await _stopHubConnection(conn, 'em updateUrl (${_redactUrl(baseUrl)})');
    }
    await init(
      baseUrl,
      apiKey: apiKey,
      bearerToken: bearerToken,
      certificatePin: certificatePin,
    );
  }
}
