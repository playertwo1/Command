import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/connection_event_log.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/phone_companion_service.dart';
import 'package:command/src/services/phone_media_bridge_service.dart';
import 'package:command/src/services/pinned_signalr_transport.dart';
import 'package:command/src/services/signalr/signalr_clipboard_sync_bridge.dart';
import 'package:command/src/services/signalr/signalr_hub_event_binder.dart';
import 'package:command/src/services/signalr/signalr_phone_companion_bridge.dart';
import 'package:command/src/services/signalr/signalr_provider_state_registry.dart';
import 'package:command/src/services/signalr/signalr_share_push_bridge.dart';
import 'package:command/src/services/signalr/signalr_telemetry_store.dart';
import 'package:command/src/services/signalr/signalr_tuya_state_merger.dart';
import 'package:command/src/services/signalr/telemetry_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:signalr_netcore/iretry_policy.dart';
import 'package:signalr_netcore/signalr_client.dart';

export 'package:command/src/services/signalr/signalr_clipboard_sync_bridge.dart'
    show ClipboardUpdatePayload;
export 'package:command/src/services/signalr/telemetry_models.dart';

/// Reconecta indefinidamente com backoff limitado. A politica padrao do
/// signalr_netcore desiste apos ~30s ([0,2,10,30]s).
class _InfiniteRetryPolicy implements IRetryPolicy {
  @override
  int? nextRetryDelayInMilliseconds(RetryContext retryContext) {
    if (isTlsCertificateMismatchError(retryContext.retryReason)) {
      return null;
    }
    const steps = [0, 2000, 5000, 10000, 20000, 30000];
    final n = retryContext.previousRetryCount;
    return n < steps.length ? steps[n] : 30000;
  }
}

class SignalRService {
  static const int maxHistorySamples = SignalRTelemetryStore.maxHistorySamples;
  static const String autoClipboardSyncPrefsKey =
      SignalRClipboardSyncBridge.autoClipboardSyncPrefsKey;

  HubConnection? _hubConnection;
  final _logger = Logger('SignalRService');

  // Public reactive signals
  final systemStats = signal<SystemStats>(SystemStats());
  final lastStatsAt = signal<DateTime?>(null);
  final connectionStatus = signal<String>("Disconnected");
  final isRevoked = signal<bool>(false);
  final isCertMismatch = signal<bool>(false);
  final lastSeen = signal<DateTime?>(null);
  final callAudioState = signal<CallAudioPolicyState?>(null);
  final displayState = signal<DisplayControlState?>(null);
  final powerSchedule = signal<ScheduledPowerAction?>(null);
  final currentUrl = signal<String>("Not Initialized");
  final volumeUpdates = signal<Map<String, dynamic>>({});
  final sliderValues = signal<Map<String, SliderValue>>({});
  final mediaStateUpdates = signal<Map<String, dynamic>?>(null);
  final deckUpdated = signal<int>(0);
  final iconPacksUpdated = signal<int>(0);
  final muteStates = signal<Map<String, bool>>({});
  final discordState = signal<Map<String, dynamic>>({
    'connected': false,
    'mute': false,
    'deaf': false,
  });
  final deckLayout = signal<Map<String, int>>({'rows': 3, 'columns': 5});
  final mediaPlaying = signal<bool>(false);
  final obsState = signal<Map<String, dynamic>>({'connected': false});
  final tuyaState = signal<Map<String, dynamic>>({
    'paired': false,
    'devices': [],
  });
  final autoProfile = signal<Map<String, dynamic>>({});
  final isPhoneRinging = signal<bool>(false);
  final phoneBattery = signal<PhoneBatteryState?>(null);
  final phoneMediaState = signal<PhoneMediaState?>(null);
  final latestSharePush = signal<SharePushPayload?>(null);
  final autoClipboardSyncEnabled = signal<bool>(false);
  final lastClipboardUpdate = signal<ClipboardUpdatePayload?>(null);
  final lastClipboardImageUpdate = signal<ClipboardImageUpdatePayload?>(null);
  final actionStates = signal<Map<String, Map<String, dynamic>>>({});

  // Connection & reconnect state
  String? _lastBaseUrl;
  String? _lastApiKey;
  String? _lastBearerToken;
  String? _lastCertificatePin;
  Timer? _retryTimer;
  int _retryCount = 0;
  bool _stopped = false;

  final Future<String?> Function(SavedPc pc)? _addressResolver;
  final Future<SavedPc?> Function()? _activePcLoader;
  final void Function(String baseUrl, {String? apiKey})? _onBaseUrlResolved;
  final void Function(SavedPc pc)? _onPcResolved;
  final List<int> _retryDelaysMs;
  final Future<Object?> Function(String method, List<Object> args)?
  _invokeOverride;
  final bool Function()? _isConnectedOverride;
  final HubConnection Function(String hubUrl, HttpConnectionOptions? options)?
  _hubConnectionFactory;

  // Internal domain collaborators
  late final _telemetryStore = SignalRTelemetryStore(
    systemStats: systemStats,
    lastStatsAt: lastStatsAt,
    lastSeen: lastSeen,
    logger: _logger,
  );
  late final _tuyaStateMerger = SignalRTuyaStateMerger(
    tuyaState: tuyaState,
    logger: _logger,
  );
  late final _sharePushBridge = SignalRSharePushBridge(
    latestSharePush: latestSharePush,
    acknowledgePush: (pushId) =>
        _hubConnection?.invoke('AcknowledgeSharePush', args: [pushId]),
    logger: _logger,
  );
  late final _clipboardSyncBridge = SignalRClipboardSyncBridge(
    autoClipboardSyncEnabled: autoClipboardSyncEnabled,
    lastClipboardUpdate: lastClipboardUpdate,
    lastClipboardImageUpdate: lastClipboardImageUpdate,
    isHubConnected: () => _isHubConnected,
    invokeHub: _invokeHub,
    logger: _logger,
  );
  late final _providerStateRegistry = SignalRProviderStateRegistry(
    actionStates: actionStates,
    obsState: obsState,
    discordState: discordState,
    tuyaState: tuyaState,
    registerEvent: (event, handler) => _hubConnection?.on(event, handler),
    logger: _logger,
  );
  late final SignalRPhoneCompanionBridge _phoneCompanionBridge;
  late final _eventBinder = SignalRHubEventBinder(
    onReceiveSystemStats: handleReceiveSystemStats,
    onReceiveSystemStatsHistory: handleReceiveSystemStatsHistory,
    volumeUpdates: volumeUpdates,
    sliderValues: sliderValues,
    mediaStateUpdates: mediaStateUpdates,
    callAudioState: callAudioState,
    displayState: displayState,
    powerSchedule: powerSchedule,
    deckUpdated: deckUpdated,
    iconPacksUpdated: iconPacksUpdated,
    muteStates: muteStates,
    discordState: discordState,
    deckLayout: deckLayout,
    mediaPlaying: mediaPlaying,
    obsState: obsState,
    tuyaStateMerger: _tuyaStateMerger,
    providerStateRegistry: _providerStateRegistry,
    autoProfile: autoProfile,
    onRingDevice: handleRingDevice,
    onReceiveSharePush: handleReceiveSharePush,
    onReceiveClipboardUpdate: handleReceiveClipboardUpdate,
    onReceiveClipboardImageUpdate: handleReceiveClipboardImageUpdate,
    onReceiveNotificationAction: handleReceiveNotificationAction,
    onReceivePhoneMediaState: (args) =>
        _phoneCompanionBridge.handleReceivePhoneMediaState(args),
    onPhoneMediaCommand: (args) =>
        _phoneCompanionBridge.handlePhoneMediaCommand(args),
    logger: _logger,
  );

  @visibleForTesting
  static IRetryPolicy createRetryPolicy() => _InfiniteRetryPolicy();
  @visibleForTesting
  bool get hasPendingRetry => _retryTimer?.isActive ?? false;
  String? get activeBaseUrl =>
      _lastBaseUrl ??
      (currentUrl.value.startsWith('http') ? currentUrl.value : null);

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
    Future<Object?> Function(String method, List<Object> args)? invokeOverride,
    bool Function()? isConnectedOverride,
    @visibleForTesting
    HubConnection Function(String hubUrl, HttpConnectionOptions? options)?
    hubConnectionFactory,
  }) : _addressResolver = addressResolver,
       _activePcLoader = activePcLoader,
       _onBaseUrlResolved = onBaseUrlResolved,
       _onPcResolved = onPcResolved,
       _retryDelaysMs = retryDelaysMs,
       _invokeOverride = invokeOverride,
       _isConnectedOverride = isConnectedOverride,
       _hubConnectionFactory = hubConnectionFactory {
    _phoneCompanionBridge = SignalRPhoneCompanionBridge(
      phoneCompanion: phoneCompanion ?? PhoneCompanionService.instance,
      isPhoneRinging: isPhoneRinging,
      phoneBattery: phoneBattery,
      phoneMediaState: phoneMediaState,
      isHubConnected: () => _isHubConnected,
      invokeHub: _invokeHub,
      logger: _logger,
    );
  }

  // ---- Domain facade delegations ----
  String get lastDebugData => _telemetryStore.lastDebugData;
  void recordSystemStats(SystemStats stats, {DateTime? collectedAt}) =>
      _telemetryStore.recordSystemStats(stats, collectedAt: collectedAt);
  @visibleForTesting
  void handleReceiveSystemStatsHistory(List<Object?>? arguments) =>
      _telemetryStore.handleReceiveSystemStatsHistory(arguments);
  @visibleForTesting
  void handleReceiveSystemStats(List<Object?>? arguments) =>
      _telemetryStore.handleReceiveSystemStats(arguments);
  void applyTuyaButtonState(Map<String, dynamic> msg) =>
      _tuyaStateMerger.applyButtonState(msg);
  @visibleForTesting
  void handleReceiveSliderValue(List<Object?>? arguments) {
    if (arguments == null || arguments.isEmpty || arguments[0] is! Map) return;
    final value = SliderValue.fromJson(
      Map<String, dynamic>.from(arguments[0] as Map),
    );
    if (value.target.isEmpty || value.entityId.isEmpty) return;
    final next = Map<String, SliderValue>.from(sliderValues.value);
    next[value.key] = value;
    sliderValues.value = next;
  }

  void listenState(String event) => _providerStateRegistry.listenState(event);
  void seedState(String event, Map<String, dynamic> state) =>
      _providerStateRegistry.seedState(event, state);
  Map<String, dynamic> stateOf(String event) =>
      _providerStateRegistry.stateOf(event);
  Stream<SharePushPayload> get sharePushStream => _sharePushBridge.stream;
  MobileNotificationService? get sharePushNotificationService =>
      _sharePushBridge.notificationService;
  set sharePushNotificationService(MobileNotificationService? value) =>
      _sharePushBridge.notificationService = value;
  @visibleForTesting
  void handleReceiveSharePush(List<Object?>? arguments) =>
      _sharePushBridge.handleReceiveSharePush(arguments);

  Future<void> Function(String text)? get clipboardWriter =>
      _clipboardSyncBridge.clipboardWriter;
  set clipboardWriter(Future<void> Function(String text)? value) =>
      _clipboardSyncBridge.clipboardWriter = value;
  Future<Uint8List?> Function(ClipboardUpdatePayload payload)?
  get clipboardImageDownloader => _clipboardSyncBridge.clipboardImageDownloader;
  set clipboardImageDownloader(
    Future<Uint8List?> Function(ClipboardUpdatePayload payload)? value,
  ) => _clipboardSyncBridge.clipboardImageDownloader = value;
  Future<bool> Function(Uint8List bytes, String mimeType)?
  get clipboardImageWriter => _clipboardSyncBridge.clipboardImageWriter;
  set clipboardImageWriter(
    Future<bool> Function(Uint8List bytes, String mimeType)? value,
  ) => _clipboardSyncBridge.clipboardImageWriter = value;
  Future<bool> loadAutoClipboardSyncPreference() =>
      _clipboardSyncBridge.loadPreference();
  Future<void> setAutoClipboardSyncEnabled(bool enabled) =>
      _clipboardSyncBridge.setEnabled(enabled);
  Future<void> _syncAutoClipboardSyncToHub([bool? explicitValue]) =>
      _clipboardSyncBridge.syncToHub(explicitValue);
  @visibleForTesting
  Future<bool> handleReceiveClipboardUpdate(List<Object?>? arguments) =>
      _clipboardSyncBridge.handleReceiveClipboardUpdate(arguments);
  @visibleForTesting
  Future<bool> handleReceiveClipboardImageUpdate(List<Object?>? arguments) =>
      _clipboardSyncBridge.handleReceiveClipboardImageUpdate(arguments);

  static const MethodChannel _notificationMirrorChannel = MethodChannel(
    'command/notification_mirror',
  );

  @visibleForTesting
  Future<void> handleReceiveNotificationAction(List<Object?>? arguments) async {
    if (arguments == null || arguments.isEmpty || arguments[0] is! Map) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final payload = Map<String, dynamic>.from(arguments[0] as Map);
    final key = payload['notificationKey']?.toString().trim() ?? '';
    final actionType = payload['actionType']?.toString().trim() ?? '';
    if (key.isEmpty || actionType.isEmpty) return;

    try {
      switch (actionType) {
        case 'dismiss':
          await _notificationMirrorChannel.invokeMethod<bool>(
            'dismissNotification',
            {'notificationKey': key},
          );
          break;
        case 'reply':
          final replyText = payload['replyText']?.toString().trim() ?? '';
          if (replyText.isNotEmpty) {
            await _notificationMirrorChannel.invokeMethod<bool>(
              'replyNotification',
              {'notificationKey': key, 'replyText': replyText},
            );
          }
          break;
        case 'action':
          final rawIdx = payload['actionIndex'];
          final idx = rawIdx is num ? rawIdx.toInt() : -1;
          if (idx >= 0) {
            await _notificationMirrorChannel.invokeMethod<bool>(
              'triggerNotificationAction',
              {'notificationKey': key, 'actionIndex': idx},
            );
          }
          break;
      }
    } on MissingPluginException {
      // Ignored in tests or non-Android environments.
    } catch (_) {
      // Never log replyText or notification content.
    }
  }

  bool get _isHubConnected =>
      _isConnectedOverride?.call() ??
      (_hubConnection?.state == HubConnectionState.Connected);

  Future<Object?> _invokeHubWithResult(String method, List<Object> args) async {
    if (_invokeOverride != null) return await _invokeOverride(method, args);
    return await _hubConnection?.invoke(method, args: args);
  }

  Future<void> _invokeHub(String method, List<Object> args) async {
    await _invokeHubWithResult(method, args);
  }

  void handleNativeRingStateChanged(bool ringing) =>
      _phoneCompanionBridge.handleNativeRingStateChanged(ringing);
  Future<void> handleRingDevice(List<Object?>? arguments) =>
      _phoneCompanionBridge.handleRingDevice(arguments);
  Future<void> stopPhoneRing() => _phoneCompanionBridge.stopPhoneRing();
  Future<void> handlePhoneBatteryUpdate(
    PhoneBatteryState state, {
    bool force = false,
  }) => _phoneCompanionBridge.handlePhoneBatteryUpdate(state, force: force);
  Future<void> syncPhoneBattery({bool force = true}) =>
      _phoneCompanionBridge.syncPhoneBattery(force: force);

  // ---- Connection lifecycle & retry ----

  void _recordConnectionEvent(ConnectionEventLevel level, String message) {
    ConnectionEventLog.instance.record(
      category: 'signalr',
      level: level,
      message: message,
      targetHost: Uri.tryParse(currentUrl.value)?.host,
    );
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
          configureCommandClientForPc(Injector.get<CommandClient>(), updatedPc);
        } catch (e) {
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

  /// Encerra [HubConnection] sem acionar o deadlock do `signalr_netcore` durante `Connecting`.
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
    if (url == null || url.isEmpty || (_retryTimer?.isActive ?? false)) return;

    final steps = _retryDelaysMs.isNotEmpty
        ? _retryDelaysMs
        : const [2000, 5000, 10000, 20000, 30000];
    final delay =
        steps[_retryCount < steps.length ? _retryCount : steps.length - 1];
    _retryCount++;
    connectionStatus.value = 'Reconnecting in ${delay ~/ 1000}s...';

    _retryTimer = Timer(Duration(milliseconds: delay), () async {
      if (_stopped || isCertMismatch.value) return;
      final dead = _hubConnection;
      _hubConnection = null;
      await _stopHubConnection(
        dead,
        'antes de reconectar (${_redactUrl(url)})',
      );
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
    await _phoneCompanionBridge.dispose();
    final conn = _hubConnection;
    _hubConnection = null;
    await _stopHubConnection(conn, 'no dispose');
  }

  /// Mascara o access_token da URL para log/exibição (a chave é um segredo).
  static String _redactUrl(String url) => url
      .replaceAll(RegExp(r'access_token=[^&\s]+'), 'access_token=***')
      .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer ***');

  void _markCertMismatch() {
    isCertMismatch.value = true;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _onHubConnected(String eventMessage) {
    connectionStatus.value = "Connected";
    isRevoked.value = false;
    isCertMismatch.value = false;
    _retryCount = 0;
    _recordConnectionEvent(ConnectionEventLevel.info, eventMessage);
    unawaited(syncPhoneBattery(force: true));
    unawaited(_phoneCompanionBridge.syncPhoneMedia(force: true));
    unawaited(_syncAutoClipboardSyncToHub());
  }

  Future<void> init(
    String baseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    if (_hubConnection != null) return;
    _lastBaseUrl = baseUrl;
    _lastApiKey = apiKey;
    _lastBearerToken = bearerToken;
    _lastCertificatePin = certificatePin;
    _stopped = false;

    final effectiveToken = (bearerToken != null && bearerToken.isNotEmpty)
        ? bearerToken
        : apiKey;
    String hubUrl = baseUrl;
    if (hubUrl.isEmpty) {
      if (kIsWeb) {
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
    if (effectiveToken != null && effectiveToken.isNotEmpty) {
      final sep = hubUrl.contains('?') ? '&' : '?';
      hubUrl +=
          '${sep}access_token=${Uri.encodeQueryComponent(effectiveToken)}';
    }
    if (kIsWeb) {
      final sep = hubUrl.contains('?') ? '&' : '?';
      hubUrl += '${sep}client=web';
    }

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

    final conn = _hubConnection;
    if (conn == null) return;
    _eventBinder.bindConnection(conn);
    _attachLifecycleHandlers(conn);

    try {
      await conn.start();
      if (_stopped || !identical(_hubConnection, conn)) {
        unawaited(_stopHubConnection(conn, 'conexao obsoleta apos start'));
        return;
      }
      _logger.info('SignalR Connected');
      _retryTimer?.cancel();
      _onHubConnected('SignalR conectado');
    } catch (e) {
      if (_stopped || !identical(_hubConnection, conn)) return;
      final certMismatch = isTlsCertificateMismatchError(e);
      final safeError = _redactUrl('$e');
      _logger.severe('SignalR Connection Failed: $safeError');
      connectionStatus.value = "Conn Error: $safeError";
      if (safeError.contains('401')) isRevoked.value = true;
      if (certMismatch) _markCertMismatch();
      _recordConnectionEvent(
        ConnectionEventLevel.error,
        'Falha ao conectar SignalR: $safeError',
      );
      if (certMismatch) return;
      _scheduleRetry();
    }
  }

  void _attachLifecycleHandlers(HubConnection conn) {
    conn.onclose(({error}) {
      if (_stopped || !identical(_hubConnection, conn)) return;
      final certMismatch = isTlsCertificateMismatchError(error);
      connectionStatus.value = "Disconnected: $error";
      if ('$error'.contains('401')) isRevoked.value = true;
      if (certMismatch) _markCertMismatch();
      _recordConnectionEvent(
        ConnectionEventLevel.warning,
        'Conexão SignalR encerrada: ${_redactUrl('$error')}',
      );
      if (certMismatch) return;
      _scheduleRetry();
    });
    conn.onreconnecting(({error}) {
      if (_stopped || !identical(_hubConnection, conn)) return;
      connectionStatus.value = "Reconnecting...";
      _recordConnectionEvent(
        ConnectionEventLevel.warning,
        'Reconectando SignalR…',
      );
    });
    conn.onreconnected(({connectionId}) {
      if (_stopped || !identical(_hubConnection, conn)) return;
      _onHubConnected('SignalR reconectado');
    });
  }

  Future<bool> holdKey(String profileId, String buttonId) async {
    if (!_isHubConnected) return false;
    try {
      final result = await _invokeHubWithResult('HoldKey', [
        profileId,
        buttonId,
      ]);
      return result == true;
    } catch (e) {
      _logger.warning('HoldKey failed: $e');
      return false;
    }
  }

  Future<bool> renewHoldKey(String profileId, String buttonId) async {
    if (!_isHubConnected) return false;
    try {
      final result = await _invokeHubWithResult('RenewHoldKey', [
        profileId,
        buttonId,
      ]);
      return result == true;
    } catch (e) {
      _logger.warning('RenewHoldKey failed: $e');
      return false;
    }
  }

  Future<bool> releaseKey(String profileId, String buttonId) async {
    if (!_isHubConnected) return false;
    try {
      final result = await _invokeHubWithResult('ReleaseKey', [
        profileId,
        buttonId,
      ]);
      return result == true;
    } catch (e) {
      _logger.warning('ReleaseKey failed: $e');
      return false;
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
    _telemetryStore.clearHistory();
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
