import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/keyboard_input_queue.dart';
import 'package:command/src/remote_input/pointer_input_queue.dart';
import 'package:flutter/foundation.dart';

enum RemoteInputStatus {
  connecting,
  connected,
  locked,
  forbidden,
  conflict,
  expired,
  error,
}

enum TrackpadFeedbackSeverity { error, warning }

class TrackpadFeedbackMessage {
  final String message;
  final TrackpadFeedbackSeverity severity;
  final bool replaceCurrent;

  const TrackpadFeedbackMessage({
    required this.message,
    required this.severity,
    this.replaceCurrent = false,
  });
}

/// Coordinates remote-input session lifecycle, PC switching, desktop stream
/// start/stop, pointer queue flushing, and exception classification without
/// depending on `BuildContext`.
class TrackpadSessionCoordinator extends ChangeNotifier {
  static const Duration defaultRateLimitFeedbackCooldown = Duration(seconds: 4);

  final CommandClient Function(SavedPc pc)? _clientForPc;
  final Future<List<SavedPc>> Function() _loadPcs;
  final Future<SavedPc?> Function() _loadCurrentPc;
  final DesktopStreamController _streamController;
  final void Function(TrackpadFeedbackMessage feedback)? _onFeedback;
  final VoidCallback? _onInputBlocked;
  final Duration rateLimitFeedbackCooldown;

  CommandClient? _client;
  bool _ownsClient = false;
  SavedPc? _activePc;
  List<SavedPc> _availablePcs;
  List<DisplayInfo> _displays = const [];
  String? _selectedDisplayId;

  late final PointerInputQueue _pointerQueue;
  late final KeyboardInputQueue _keyboardQueue;
  bool _switchingPc = false;
  Future<void>? _sessionStart;
  bool _streamEnabled;
  String? _heldMouseButton;
  Timer? _rateLimitSnackBarTimer;
  bool _disposed = false;

  RemoteInputStatus _status = RemoteInputStatus.connecting;
  String? _statusMessage;

  TrackpadSessionCoordinator({
    CommandClient? client,
    SavedPc? initialPc,
    List<SavedPc>? availablePcs,
    CommandClient Function(SavedPc pc)? clientForPc,
    required DesktopStreamController streamController,
    void Function(TrackpadFeedbackMessage feedback)? onFeedback,
    VoidCallback? onInputBlocked,
    Future<List<SavedPc>> Function()? loadPcs,
    Future<SavedPc?> Function()? loadCurrentPc,
    bool initialStreamEnabled = true,
    this.rateLimitFeedbackCooldown = defaultRateLimitFeedbackCooldown,
    Duration pointerQueueMinDispatchInterval =
        PointerInputQueue.defaultMinDispatchInterval,
    Duration keyboardQueueMinDispatchInterval =
        KeyboardInputQueue.defaultMinDispatchInterval,
  }) : _client = client,
       _activePc = initialPc,
       _availablePcs = availablePcs != null
           ? List<SavedPc>.from(availablePcs)
           : <SavedPc>[],
       _clientForPc = clientForPc,
       _streamController = streamController,
       _onFeedback = onFeedback,
       _onInputBlocked = onInputBlocked,
       _loadPcs = loadPcs ?? PcStore.load,
       _loadCurrentPc = loadCurrentPc ?? PcStore.current,
       _streamEnabled = initialStreamEnabled {
    _pointerQueue = PointerInputQueue(
      onSendMove: _dispatchMouseMove,
      onSendScroll: _dispatchMouseScroll,
      onError: handleException,
      minDispatchInterval: pointerQueueMinDispatchInterval,
    );
    _keyboardQueue = KeyboardInputQueue(
      onSendText: _dispatchTextInput,
      onSendKey: _dispatchKeyInput,
      onError: handleException,
      minDispatchInterval: keyboardQueueMinDispatchInterval,
    );
  }

  CommandClient? get client => _client;
  SavedPc? get activePc => _activePc;
  List<SavedPc> get availablePcs => List<SavedPc>.unmodifiable(_availablePcs);
  List<DisplayInfo> get displays => List<DisplayInfo>.unmodifiable(_displays);
  String? get selectedDisplayId => _selectedDisplayId;
  DisplayInfo? get activeDisplay =>
      DisplayInfo.resolveActive(_displays, _selectedDisplayId);
  RemoteInputStatus get status => _status;
  String? get statusMessage => _statusMessage;
  bool get streamEnabled => _streamEnabled;
  bool get isSwitchingPc => _switchingPc;

  bool get isInputBlocked =>
      _client == null ||
      _switchingPc ||
      _status == RemoteInputStatus.locked ||
      _status == RemoteInputStatus.forbidden ||
      _status == RemoteInputStatus.conflict ||
      _status == RemoteInputStatus.expired;

  bool get canSendInput => !isInputBlocked;

  bool get shouldShowStatusBanner =>
      _statusMessage != null ||
      _status == RemoteInputStatus.locked ||
      _status == RemoteInputStatus.forbidden ||
      _status == RemoteInputStatus.conflict ||
      _status == RemoteInputStatus.expired;

  Future<void> bootstrapAndStartSession() async {
    if (_activePc == null || _availablePcs.isEmpty) {
      try {
        final pcs = await _loadPcs();
        final current = await _loadCurrentPc();
        if (!_disposed) {
          _availablePcs = pcs;
          _activePc ??= current ?? (pcs.isNotEmpty ? pcs.first : null);
          _notify();
        }
      } catch (_) {}
    }

    if (_disposed) return;

    if (_client == null && _activePc != null) {
      if (_clientForPc != null) {
        _client = _clientForPc(_activePc!);
      } else {
        _client = createCommandClientForPc(_activePc!);
      }
      _ownsClient = true;
    }

    await startSession();
  }

  Future<void> loadDisplays() async {
    final targetClient = _client;
    if (targetClient == null || _disposed) return;
    try {
      final fetched = await targetClient.getDisplays(deviceId: _activePc?.id);
      if (_disposed || _client != targetClient) return;
      _displays = fetched;
      if (_selectedDisplayId != null &&
          !_displays.any((d) => d.id == _selectedDisplayId)) {
        _selectedDisplayId = null;
      }
      if (_selectedDisplayId == null && _displays.isNotEmpty) {
        _selectedDisplayId = DisplayInfo.resolveActive(_displays, null)?.id;
      }
      _streamController.setDisplays(_displays);
      _streamController.setDisplayId(_selectedDisplayId);
      _notify();
    } catch (_) {
      // Older PC servers without /api/v1/stream/displays stay on single-monitor mode.
    }
  }

  void selectDisplay(String displayId) {
    final normalized = displayId.trim();
    if (normalized.isEmpty || _selectedDisplayId == normalized) return;
    _selectedDisplayId = normalized;
    _streamController.setDisplayId(normalized);
    if (_streamEnabled && _status == RemoteInputStatus.connected) {
      startStream();
    }
    _notify();
  }

  void startStream() {
    if (!_streamEnabled || _activePc == null) return;
    final pc = _activePc!;
    final url = pc.baseUrl;
    if (url.isEmpty) return;
    _streamController.start(
      baseUrl: url,
      apiKey: pc.hasPinnedControl ? null : pc.apiKey,
      bearerToken: pc.hasPinnedControl ? pc.controlCredential : null,
      certificatePin: pc.hasPinnedControl ? pc.controlCertificatePin : null,
      displayId: _selectedDisplayId,
    );
  }

  void toggleStream() {
    _streamEnabled = !_streamEnabled;
    if (_streamEnabled) {
      startStream();
    } else {
      _streamController.stop();
    }
    _notify();
  }

  void setStreamPreset(StreamQualityPreset preset) {
    if (preset == _streamController.preset) return;
    _streamController.setPreset(preset);
    if (_status == RemoteInputStatus.connected) {
      startStream();
    }
  }

  Future<void> startSession() async {
    if (_sessionStart != null || _switchingPc || _disposed) return;
    final start = _connectSession();
    _sessionStart = start;
    try {
      await start;
    } finally {
      _sessionStart = null;
    }
  }

  Future<void> _connectSession() async {
    if (_client == null) {
      _status = RemoteInputStatus.error;
      _statusMessage = tr('Bridge não configurada.');
      _notify();
      return;
    }

    _status = RemoteInputStatus.connecting;
    _statusMessage = null;
    _notify();

    try {
      await _client!.startRemoteInputSession(deviceId: _activePc?.id);
      if (!_disposed) {
        _status = RemoteInputStatus.connected;
        _statusMessage = null;
        _notify();
        if (!_switchingPc) {
          startStream();
          unawaited(loadDisplays());
        }
      }
    } on RemoteInputLockedException catch (e) {
      _clearInputStateOnBlocked();
      if (!_disposed) {
        _status = RemoteInputStatus.locked;
        _statusMessage = e.message;
        _notify();
      }
    } on RemoteInputForbiddenException catch (e) {
      _clearInputStateOnBlocked();
      if (!_disposed) {
        _status = RemoteInputStatus.forbidden;
        _statusMessage = e.message;
        _notify();
      }
    } on RemoteInputSessionExpiredException catch (e) {
      _clearInputStateOnBlocked();
      if (!_disposed) {
        _status = RemoteInputStatus.expired;
        _statusMessage = _formatExpiredMessage(e.message);
        _notify();
      }
    } on RemoteInputConflictException catch (e) {
      _clearInputStateOnBlocked();
      if (!_disposed) {
        _status = RemoteInputStatus.conflict;
        _statusMessage = e.message;
        _notify();
      }
    } catch (_) {
      if (!_disposed) {
        _status = RemoteInputStatus.error;
        _statusMessage = tr('Falha ao iniciar sessão de controle remoto.');
        _notify();
      }
    }
  }

  void _clearInputStateOnBlocked() {
    _pointerQueue.reset();
    _keyboardQueue.reset();
    _heldMouseButton = null;
    _onInputBlocked?.call();
  }

  Future<void> _releaseHeldMouseButtonIfNeeded(
    CommandClient? client,
    String? deviceId,
  ) async {
    final heldButton = _heldMouseButton;
    if (heldButton == null) return;
    _heldMouseButton = null;
    try {
      await client?.sendMouseClick(
        heldButton,
        action: 'up',
        deviceId: deviceId,
      );
    } catch (_) {}
  }

  Future<void> endSession() async {
    final client = _client;
    final deviceId = _activePc?.id;
    try {
      await _sessionStart;
      await _releaseHeldMouseButtonIfNeeded(client, deviceId);
      await client?.endRemoteInputSession(deviceId: deviceId);
    } catch (_) {}
  }

  Future<void> switchPc(SavedPc pc) async {
    if (_switchingPc || pc.id == _activePc?.id) return;
    _switchingPc = true;
    _pointerQueue.reset();
    _keyboardQueue.reset();
    _onInputBlocked?.call();
    _rateLimitSnackBarTimer?.cancel();
    _rateLimitSnackBarTimer = null;
    try {
      await endSession();
      if (_disposed) return;
      await _streamController.stop();
      if (_disposed) return;

      _activePc = pc;
      _displays = const [];
      _selectedDisplayId = null;
      _streamController.setDisplays(const []);
      _streamController.setDisplayId(null);
      _closeOwnedClient();
      _client = _clientForPc?.call(pc) ?? createCommandClientForPc(pc);
      _ownsClient = true;
      _notify();
    } finally {
      _switchingPc = false;
    }

    if (_disposed) return;
    await startSession();
  }

  void handleException(Object e) {
    if (_disposed) return;
    if (e is RemoteInputLockedException) {
      _clearInputStateOnBlocked();
      _status = RemoteInputStatus.locked;
      _statusMessage = e.message;
      _notify();
    } else if (e is RemoteInputForbiddenException) {
      _clearInputStateOnBlocked();
      _status = RemoteInputStatus.forbidden;
      _statusMessage = e.message;
      _notify();
    } else if (e is RemoteInputSessionExpiredException) {
      _clearInputStateOnBlocked();
      _status = RemoteInputStatus.expired;
      _statusMessage = _formatExpiredMessage(e.message);
      _notify();
    } else if (e is RemoteInputConflictException) {
      _clearInputStateOnBlocked();
      _status = RemoteInputStatus.conflict;
      _statusMessage = e.message;
      _notify();
    } else if (e is RemoteInputTextTooLargeException) {
      _onFeedback?.call(
        TrackpadFeedbackMessage(
          message: e.message,
          severity: TrackpadFeedbackSeverity.error,
        ),
      );
    } else if (e is RemoteInputRateLimitException) {
      if (_rateLimitSnackBarTimer != null) return;
      _rateLimitSnackBarTimer = Timer(rateLimitFeedbackCooldown, () {
        _rateLimitSnackBarTimer = null;
      });
      _onFeedback?.call(
        TrackpadFeedbackMessage(
          message: e.message,
          severity: TrackpadFeedbackSeverity.warning,
          replaceCurrent: true,
        ),
      );
    }
  }

  String _formatExpiredMessage(String rawMessage) {
    if (rawMessage.trim().isEmpty ||
        rawMessage.toUpperCase() == 'NO_ACTIVE_SESSION') {
      return tr(
        'Sessão expirada por inatividade (60s). Toque para reconectar.',
      );
    }
    return rawMessage;
  }

  Future<void> _dispatchMouseMove(double dx, double dy) async {
    final client = _client;
    if (client == null || !canSendInput) return;
    await client.sendMouseMove(dx, dy, deviceId: _activePc?.id);
  }

  Future<void> _dispatchMouseScroll(int deltaX, int deltaY) async {
    final client = _client;
    if (client == null || !canSendInput) return;
    await client.sendMouseScroll(deltaX, deltaY, deviceId: _activePc?.id);
  }

  void sendMouseMove(double dx, double dy) {
    if (!canSendInput) return;
    _pointerQueue.enqueueMove(dx, dy);
  }

  void sendMouseScroll(int deltaX, int deltaY) {
    if (!canSendInput) return;
    _pointerQueue.enqueueScroll(deltaX, deltaY);
  }

  Future<void> sendMouseClick(String button, {String action = 'click'}) async {
    if (!canSendInput) return;
    final targetClient = _client;
    final targetDeviceId = _activePc?.id;
    await _pointerQueue.flushMoves();
    if (_disposed || !canSendInput || _client != targetClient) {
      return;
    }
    if (action == 'down') {
      _heldMouseButton = button;
    } else if (action == 'up' && _heldMouseButton == button) {
      _heldMouseButton = null;
    }
    try {
      await targetClient!.sendMouseClick(
        button,
        action: action,
        deviceId: targetDeviceId,
      );
    } catch (e) {
      handleException(e);
    }
  }

  Future<void> sendDirectMouseClick(
    String button, {
    required double normalizedX,
    required double normalizedY,
  }) async {
    if (isInputBlocked) return;
    try {
      await _client!.sendMouseClick(
        button,
        normalizedX: normalizedX,
        normalizedY: normalizedY,
        deviceId: _activePc?.id,
        displayId: _selectedDisplayId,
      );
    } catch (e) {
      handleException(e);
    }
  }

  Future<void> _dispatchKeyInput(String key) async {
    final client = _client;
    if (client == null || !canSendInput) return;
    await client.sendKeyInput(key, deviceId: _activePc?.id);
  }

  Future<void> _dispatchTextInput(String text) async {
    final client = _client;
    if (client == null || !canSendInput) return;
    await client.sendTextInput(text, deviceId: _activePc?.id);
  }

  void resetKeyboardQueue() {
    _keyboardQueue.reset();
  }

  void sendKey(String key) {
    if (isInputBlocked) {
      return;
    }
    _keyboardQueue.enqueueKey(key);
  }

  void enqueueText(String text) {
    if (isInputBlocked) {
      return;
    }
    _keyboardQueue.enqueueText(text);
  }

  bool sendText(String text) {
    if (text.isEmpty || isInputBlocked) return false;
    if (text.length > 500) {
      _onFeedback?.call(
        TrackpadFeedbackMessage(
          message: tr(
            'Texto excede o limite máximo permitido de 500 caracteres.',
          ),
          severity: TrackpadFeedbackSeverity.error,
        ),
      );
      return false;
    }
    _keyboardQueue.enqueueText(text);
    return true;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _closeOwnedClient() {
    final existing = _client;
    final owns = _ownsClient;
    _client = null;
    _ownsClient = false;
    if (owns && existing != null) {
      existing.close();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pointerQueue.dispose();
    _keyboardQueue.dispose();
    _rateLimitSnackBarTimer?.cancel();
    _rateLimitSnackBarTimer = null;
    _streamController.stop();
    final clientToClose = _ownsClient ? _client : null;
    _ownsClient = false;
    unawaited(
      endSession().whenComplete(() {
        clientToClose?.close();
      }),
    );
    super.dispose();
  }
}
