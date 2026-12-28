import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import 'package:share_plus/share_plus.dart';
import 'desktop_fullscreen_overlays.dart';
import 'desktop_stream_controller.dart';
import 'pc_mic_uplink_bridge.dart';
import 'desktop_stream_diagnostics_hud.dart';
import 'desktop_stream_video_surface.dart';
import 'desktop_window_switcher_sheet.dart';
import 'live_screen_viewport_controller.dart';
import '../home/friendly_pc_error.dart';
import '../remote_input/keyboard_input_queue.dart';
import '../remote_input/pointer_input_queue.dart';
import '../remote_input/trackpad_gesture_controller.dart';
import '../remote_input/trackpad_keyboard_panel.dart';
import '../remote_input/trackpad_settings.dart';

export 'desktop_fullscreen_overlays.dart' show DesktopFullScreenInteractionMode;

class DesktopFullScreenViewerPage extends StatefulWidget {
  final DesktopStreamController controller;
  final String baseUrl;
  final String? apiKey;
  final CommandClient? client;
  final List<DisplayInfo>? displays;
  final String? selectedDisplayId;
  final ValueChanged<DisplayInfo>? onSelectDisplay;
  final TrackpadSettingsStore? settingsStore;
  final Future<void> Function(XFile file, String text)? onShareFile;

  const DesktopFullScreenViewerPage({
    super.key,
    required this.controller,
    required this.baseUrl,
    this.apiKey,
    this.client,
    this.displays,
    this.selectedDisplayId,
    this.onSelectDisplay,
    this.settingsStore,
    this.onShareFile,
  });

  @override
  State<DesktopFullScreenViewerPage> createState() =>
      _DesktopFullScreenViewerPageState();
}

class _DesktopFullScreenViewerPageState
    extends State<DesktopFullScreenViewerPage>
    with WidgetsBindingObserver {
  final LiveScreenViewportController _viewportController =
      LiveScreenViewportController();
  late final KeyboardInputQueue _keyboardQueue;
  late final TrackpadKeyboardController _keyboardController;
  late final PointerInputQueue _pointerQueue;
  late final TrackpadGestureController _gestureController;
  late final TrackpadSettingsStore _settingsStore;

  DesktopFullScreenInteractionMode _interactionMode =
      DesktopFullScreenInteractionMode.touch;
  String? _statusBannerMessage;
  bool _statusBannerIsError = true;
  IconData? _statusBannerIcon;
  Timer? _statusBannerTimer;
  bool _showDiagnosticsHud = false;
  bool _isPrivacyModeEnabled = false;
  bool _isTogglingPrivacyMode = false;
  bool _privacyManualToggleStarted = false;
  final PcMicUplinkBridge _micUplinkBridge = PcMicUplinkBridge();
  bool _isMicUplinkActive = false;
  bool _isTogglingMicUplink = false;
  bool _micManualToggleStarted = false;
  bool _sessionStarted = false;
  Future<void>? _sessionStartFuture;

  Size? _lastContainerSize;
  Orientation? _lastOrientation;

  void _handleStreamChanged() {
    final containerSize = _lastContainerSize;
    if (containerSize == null) return;
    _viewportController.syncLayout(
      viewportSize: containerSize,
      aspectRatio: widget.controller.aspectRatio,
      orientation: _lastOrientation,
      targetId: widget.baseUrl,
      notify: true,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _keyboardQueue = KeyboardInputQueue(
      onSendText: _dispatchTextInput,
      onSendKey: _dispatchKeyInput,
      onError: _handleKeyboardError,
    );
    _keyboardController = TrackpadKeyboardController(
      isInputBlocked: () => false,
      onSendKey: _sendKeyboardKey,
      onEnqueueText: _enqueueKeyboardText,
      onSendComposeText: _sendComposeText,
      onResetQueue: _keyboardQueue.reset,
    );
    _pointerQueue = PointerInputQueue(
      onSendMove: _dispatchMouseMove,
      onSendScroll: _dispatchMouseScroll,
      onError: _handlePointerError,
    );
    _gestureController = TrackpadGestureController(
      onMouseMove: _enqueueMouseMove,
      onMouseScroll: _enqueueMouseScroll,
      onMouseClick: _sendRelativeMouseClick,
      onDirectTap: _sendDirectMouseClick,
      isInputBlocked: () => false,
      getAspectRatio: () => widget.controller.aspectRatio,
      viewportController: _viewportController,
      initialDirectTouchMode: true,
    );
    _settingsStore = widget.settingsStore ?? const TrackpadSettingsStore();

    widget.controller.addListener(_handleStreamChanged);
    unawaited(_loadTrackpadSettings());
    _syncHostToggleStates();
    _initSessionIfNeeded();
  }

  void _syncHostToggleStates() {
    final client = widget.client;
    if (client == null) return;
    _privacyManualToggleStarted = false;
    _micManualToggleStarted = false;
    unawaited(_syncPrivacyModeState(client));
    unawaited(_syncMicUplinkState(client));
  }

  Future<void> _syncPrivacyModeState(CommandClient client) async {
    try {
      final privacyEnabled = await client.getPrivacyMode();
      if (mounted &&
          widget.client == client &&
          !_isTogglingPrivacyMode &&
          !_privacyManualToggleStarted) {
        setState(() {
          _isPrivacyModeEnabled = privacyEnabled;
        });
      }
    } catch (_) {
      // Ignore sync errors on older or offline hosts.
    }
  }

  Future<void> _syncMicUplinkState(CommandClient client) async {
    try {
      final micStatus = await client.getMicUplinkStatus();
      final micActive = micStatus['active'] == true;
      if (mounted &&
          widget.client == client &&
          !_isTogglingMicUplink &&
          !_micManualToggleStarted) {
        setState(() {
          _isMicUplinkActive = micActive;
        });
      }
    } catch (_) {
      // Ignore sync errors on older or offline hosts.
    }
  }

  Future<void> _loadTrackpadSettings() async {
    final loaded = await _settingsStore.load();
    if (!mounted) return;
    _gestureController.setSettings(loaded);
  }

  @override
  void didUpdateWidget(covariant DesktopFullScreenViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleStreamChanged);
      widget.controller.addListener(_handleStreamChanged);
      _viewportController.reset();
    } else if (oldWidget.baseUrl != widget.baseUrl) {
      _viewportController.reset();
    }
    if (oldWidget.client != widget.client ||
        oldWidget.baseUrl != widget.baseUrl) {
      unawaited(_gestureController.releaseDragLockIfActive());
      _pointerQueue.reset();
      _keyboardQueue.reset();
      _sessionStarted = false;
      _syncHostToggleStates();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_gestureController.releaseDragLockIfActive());
    }
  }

  Future<void> _initSessionIfNeeded() async {
    final client = widget.client;
    if (client == null || _sessionStarted) return;
    if (_interactionMode == DesktopFullScreenInteractionMode.view &&
        !_keyboardController.showPanel) {
      return;
    }
    if (_sessionStartFuture != null) {
      await _sessionStartFuture;
      return;
    }
    final future = _startSession(client);
    _sessionStartFuture = future;
    try {
      await future;
    } finally {
      if (identical(_sessionStartFuture, future)) {
        _sessionStartFuture = null;
      }
    }
  }

  Future<void> _startSession(CommandClient client) async {
    try {
      await client.startRemoteInputSession();
      _sessionStarted = true;
    } on RemoteInputLockedException catch (e) {
      _gestureController.clearDragLockState();
      _setStatusMessage(e.message, isError: true);
    } on RemoteInputForbiddenException catch (e) {
      _gestureController.clearDragLockState();
      _setStatusMessage(e.message, isError: true);
    } on RemoteInputConflictException catch (e) {
      _gestureController.clearDragLockState();
      _setStatusMessage(e.message, isError: true);
    } on RemoteInputSessionExpiredException catch (e) {
      _gestureController.clearDragLockState();
      _setStatusMessage(e.message, isError: true);
    } catch (_) {}
  }

  void _cycleInteractionMode() {
    final nextMode = switch (_interactionMode) {
      DesktopFullScreenInteractionMode.touch =>
        DesktopFullScreenInteractionMode.view,
      DesktopFullScreenInteractionMode.view =>
        DesktopFullScreenInteractionMode.mouse,
      DesktopFullScreenInteractionMode.mouse =>
        DesktopFullScreenInteractionMode.touch,
    };

    if (_interactionMode == DesktopFullScreenInteractionMode.mouse &&
        nextMode != DesktopFullScreenInteractionMode.mouse) {
      unawaited(_gestureController.releaseDragLockIfActive());
      _pointerQueue.reset();
    }

    setState(() {
      _interactionMode = nextMode;
    });
    _gestureController.setDirectTouchMode(
      nextMode != DesktopFullScreenInteractionMode.mouse,
    );

    if (nextMode != DesktopFullScreenInteractionMode.view) {
      unawaited(_initSessionIfNeeded());
    }
  }

  void _toggleDragLock() {
    if (_interactionMode != DesktopFullScreenInteractionMode.mouse) return;
    if (widget.client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    unawaited(_gestureController.toggleDragLock());
  }

  void _toggleKeyboardPanel() {
    _keyboardController.togglePanel();
    if (_keyboardController.showPanel) {
      unawaited(_initSessionIfNeeded());
    }
  }

  void _sendKeyboardKey(String key) {
    if (widget.client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    _keyboardQueue.enqueueKey(key);
  }

  void _enqueueKeyboardText(String text) {
    if (widget.client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    _keyboardQueue.enqueueText(text);
  }

  bool _sendComposeText(String text) {
    if (text.isEmpty) return false;
    if (widget.client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return false;
    }
    if (text.length > KeyboardInputQueue.maxTextLengthPerRequest) {
      _setStatusMessage(
        tr('Texto excede o limite máximo permitido de 500 caracteres.'),
        isError: true,
      );
      return false;
    }
    _keyboardQueue.enqueueText(text);
    return true;
  }

  Future<void> _dispatchTextInput(String text) async {
    final client = widget.client;
    if (client == null) return;
    if (!_sessionStarted) {
      await _initSessionIfNeeded();
      if (!_sessionStarted) return;
    }
    await client.sendTextInput(text);
    _clearStatusMessage();
  }

  Future<void> _dispatchKeyInput(String key) async {
    final client = widget.client;
    if (client == null) return;
    if (!_sessionStarted) {
      await _initSessionIfNeeded();
      if (!_sessionStarted) return;
    }
    await client.sendKeyInput(key);
    _clearStatusMessage();
  }

  void _enqueueMouseMove(double dx, double dy) {
    if (_interactionMode != DesktopFullScreenInteractionMode.mouse) return;
    if (widget.client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    _pointerQueue.enqueueMove(dx, dy);
  }

  void _enqueueMouseScroll(int deltaX, int deltaY) {
    if (_interactionMode != DesktopFullScreenInteractionMode.mouse) return;
    if (widget.client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    _pointerQueue.enqueueScroll(deltaX, deltaY);
  }

  Future<void> _dispatchMouseMove(double dx, double dy) async {
    final client = widget.client;
    if (client == null) return;
    if (!_sessionStarted) {
      await _initSessionIfNeeded();
      if (!_sessionStarted) return;
    }
    await client.sendMouseMove(dx, dy);
    _clearStatusMessage();
  }

  Future<void> _dispatchMouseScroll(int deltaX, int deltaY) async {
    final client = widget.client;
    if (client == null) return;
    if (!_sessionStarted) {
      await _initSessionIfNeeded();
      if (!_sessionStarted) return;
    }
    await client.sendMouseScroll(deltaX, deltaY);
    _clearStatusMessage();
  }

  Future<void> _sendRelativeMouseClick(
    String button, {
    String action = 'click',
  }) async {
    final client = widget.client;
    if (client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    await _pointerQueue.flushMoves();
    if (!_sessionStarted) {
      await _initSessionIfNeeded();
      if (!_sessionStarted) return;
    }
    try {
      await client.sendMouseClick(button, action: action);
      _clearStatusMessage();
    } catch (e) {
      _handlePointerError(e);
    }
  }

  Future<void> _handleDirectTouchTap(
    Offset localPosition,
    Size containerSize, {
    String button = 'left',
  }) async {
    if (_interactionMode != DesktopFullScreenInteractionMode.touch) return;
    if (widget.client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    await _gestureController.handleDirectTapAt(
      localPosition,
      containerSize,
      button: button,
    );
  }

  Future<void> _sendDirectMouseClick(
    String button, {
    required double normalizedX,
    required double normalizedY,
  }) async {
    final client = widget.client;
    if (client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    try {
      await client.sendMouseClick(
        button,
        normalizedX: normalizedX,
        normalizedY: normalizedY,
        displayId: widget.controller.displayId ?? widget.selectedDisplayId,
      );
      _clearStatusMessage();
    } on RemoteInputLockedException catch (e) {
      _setStatusMessage(e.message, isError: true, icon: Icons.lock_outline);
    } on RemoteInputForbiddenException catch (e) {
      _setStatusMessage(e.message, isError: true, icon: Icons.lock_outline);
    } on RemoteInputConflictException catch (e) {
      _setStatusMessage(e.message, isError: true);
    } catch (e) {
      _setStatusMessage(
        '${tr("Falha ao enviar clique")}: ${friendlyPcError(e)}',
        isError: true,
      );
    }
  }

  void _handlePointerError(Object error) {
    if (error is RemoteInputLockedException) {
      _pointerQueue.reset();
      _gestureController.clearDragLockState();
      _setStatusMessage(error.message, isError: true, icon: Icons.lock_outline);
    } else if (error is RemoteInputForbiddenException) {
      _pointerQueue.reset();
      _gestureController.clearDragLockState();
      _setStatusMessage(error.message, isError: true, icon: Icons.lock_outline);
    } else if (error is RemoteInputConflictException) {
      _pointerQueue.reset();
      _gestureController.clearDragLockState();
      _setStatusMessage(error.message, isError: true);
    } else if (error is RemoteInputSessionExpiredException) {
      _sessionStarted = false;
      _pointerQueue.reset();
      _gestureController.clearDragLockState();
      final raw = error.message.trim();
      final message = (raw.isEmpty || raw.toUpperCase() == 'NO_ACTIVE_SESSION')
          ? tr('Sessão expirada por inatividade (60s). Toque para reconectar.')
          : error.message;
      _setStatusMessage(message, isError: true);
    } else if (error is RemoteInputRateLimitException) {
      _setStatusMessage(error.message, isError: true);
    } else {
      _gestureController.clearDragLockState();
      _setStatusMessage(
        '${tr("Falha ao enviar clique")}: ${friendlyPcError(error)}',
        isError: true,
      );
    }
  }

  void _handleKeyboardError(Object error) {
    if (error is RemoteInputLockedException) {
      _keyboardQueue.reset();
      _setStatusMessage(error.message, isError: true, icon: Icons.lock_outline);
    } else if (error is RemoteInputForbiddenException) {
      _keyboardQueue.reset();
      _setStatusMessage(error.message, isError: true, icon: Icons.lock_outline);
    } else if (error is RemoteInputConflictException) {
      _keyboardQueue.reset();
      _setStatusMessage(error.message, isError: true);
    } else if (error is RemoteInputSessionExpiredException) {
      _sessionStarted = false;
      _keyboardQueue.reset();
      _gestureController.clearDragLockState();
      final raw = error.message.trim();
      final message = (raw.isEmpty || raw.toUpperCase() == 'NO_ACTIVE_SESSION')
          ? tr('Sessão expirada por inatividade (60s). Toque para reconectar.')
          : error.message;
      _setStatusMessage(message, isError: true);
    } else if (error is RemoteInputTextTooLargeException) {
      _setStatusMessage(error.message, isError: true);
    } else if (error is RemoteInputRateLimitException) {
      _setStatusMessage(error.message, isError: true);
    } else {
      _setStatusMessage(
        '${tr("Falha ao enviar entrada de teclado")}: ${friendlyPcError(error)}',
        isError: true,
      );
    }
  }

  void _setStatusMessage(
    String message, {
    bool isError = true,
    IconData? icon,
  }) {
    _statusBannerTimer?.cancel();
    _statusBannerTimer = null;
    if (!mounted) return;
    setState(() {
      _statusBannerMessage = message;
      _statusBannerIsError = isError;
      _statusBannerIcon = icon;
    });
    if (!isError) {
      _statusBannerTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _statusBannerMessage == message) {
          _clearStatusMessage();
        }
      });
    }
  }

  void _clearStatusMessage() {
    _statusBannerTimer?.cancel();
    _statusBannerTimer = null;
    if (_statusBannerMessage != null && mounted) {
      setState(() {
        _statusBannerMessage = null;
        _statusBannerIcon = null;
      });
    }
  }

  void _handleToggleCursor() {
    final wasH264 = widget.controller.isH264Active;
    widget.controller.setShowCursor(!widget.controller.showCursor);
    if (widget.controller.isPlaying && !wasH264) {
      unawaited(
        widget.controller.start(
          baseUrl: widget.baseUrl,
          apiKey: widget.apiKey,
          bearerToken: widget.client?.bearerToken,
          certificatePin: widget.client?.certificatePin,
          displayId: widget.controller.displayId ?? widget.selectedDisplayId,
        ),
      );
    }
  }

  void _handleSelectDisplay(DisplayInfo display) {
    _viewportController.reset();
    final wasH264 = widget.controller.isH264Active;
    widget.controller.setDisplayId(display.id);
    widget.onSelectDisplay?.call(display);
    if (widget.controller.isPlaying && !wasH264) {
      unawaited(
        widget.controller.start(
          baseUrl: widget.baseUrl,
          apiKey: widget.apiKey,
          bearerToken: widget.client?.bearerToken,
          certificatePin: widget.client?.certificatePin,
          displayId: display.id,
        ),
      );
    }
  }

  void _handleSelectPreset(StreamQualityPreset preset) {
    final wasH264 = widget.controller.isH264Active;
    widget.controller.setPreset(preset);
    if (widget.controller.isPlaying && !wasH264) {
      widget.controller.start(
        baseUrl: widget.baseUrl,
        apiKey: widget.apiKey,
        bearerToken: widget.client?.bearerToken,
        certificatePin: widget.client?.certificatePin,
      );
    }
  }

  void _handleTogglePlayback() {
    if (widget.controller.isPlaying) {
      widget.controller.stop();
    } else {
      widget.controller.start(
        baseUrl: widget.baseUrl,
        apiKey: widget.apiKey,
        bearerToken: widget.client?.bearerToken,
        certificatePin: widget.client?.certificatePin,
      );
    }
  }

  void _handleToggleAudio(bool enabled) {
    unawaited(
      widget.controller.setAudioEnabled(
        enabled,
        baseUrl: widget.baseUrl,
        apiKey: widget.apiKey,
        bearerToken: widget.client?.bearerToken,
        certificatePin: widget.client?.certificatePin,
      ),
    );
  }

  void _handleBackPressed() {
    unawaited(_gestureController.releaseDragLockIfActive());
    Navigator.of(context).pop();
  }

  void _openWindowSwitcher() {
    final client = widget.client;
    if (client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    unawaited(
      showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (_) => DesktopWindowSwitcherSheet(
          client: client,
          onStatusMessage: (message, {bool isError = false}) =>
              _setStatusMessage(message, isError: isError),
        ),
      ),
    );
  }

  void _handleSystemAction(DesktopSystemMenuAction action) {
    switch (action) {
      case DesktopSystemMenuAction.taskManager:
        _sendKeyboardKey('Ctrl+Shift+Esc');
      case DesktopSystemMenuAction.showDesktop:
        _sendKeyboardKey('Win+D');
      case DesktopSystemMenuAction.privacyMode:
        unawaited(_togglePrivacyMode());
      case DesktopSystemMenuAction.pcMicUplink:
        unawaited(_handleToggleMicUplink());
      case DesktopSystemMenuAction.lockPc:
        unawaited(
          _confirmAndExecutePowerAction(
            action: 'lock',
            dialogTitle: tr('Confirmar bloqueio do PC'),
            dialogBody: tr(
              'Deseja bloquear a sessão atual do Windows neste PC?',
            ),
            confirmLabel: tr('Bloquear PC'),
            successMessage: tr('PC bloqueado com sucesso.'),
          ),
        );
      case DesktopSystemMenuAction.displayOff:
        unawaited(
          _confirmAndExecutePowerAction(
            action: 'display_off',
            dialogTitle: tr('Confirmar desligamento da tela'),
            dialogBody: tr(
              'Deseja desligar a tela do PC sem bloquear ou suspender a sessão?',
            ),
            confirmLabel: tr('Desligar tela'),
            successMessage: tr('Tela do PC desligada.'),
          ),
        );
    }
  }

  Future<void> _confirmAndExecutePowerAction({
    required String action,
    required String dialogTitle,
    required String dialogBody,
    required String confirmLabel,
    required String successMessage,
  }) async {
    final client = widget.client;
    if (client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogTitle),
        content: Text(dialogBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: ValueKey('confirm_system_power_$action'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final result = await client.executePowerAction(
        action: action,
        confirmed: true,
      );
      if (!mounted) return;
      if (result.success) {
        _setStatusMessage(result.message ?? successMessage, isError: false);
      } else {
        _setStatusMessage(
          result.errorMessage ?? tr('Falha ao executar ação do sistema'),
          isError: true,
        );
      }
    } catch (e) {
      if (!mounted) return;
      _setStatusMessage(
        '${tr("Falha ao executar ação do sistema")}: ${friendlyPcError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _togglePrivacyMode() async {
    final client = widget.client;
    if (client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    if (_isTogglingPrivacyMode) return;
    _privacyManualToggleStarted = true;
    setState(() {
      _isTogglingPrivacyMode = true;
    });
    try {
      final target = !_isPrivacyModeEnabled;
      if (target && !_sessionStarted) {
        await _initSessionIfNeeded();
      }
      final enabled = await client.setPrivacyMode(target);
      if (!mounted) return;
      setState(() {
        _isPrivacyModeEnabled = enabled;
      });
      _setStatusMessage(
        enabled
            ? tr('Modo privacidade ativado: tela e entrada local bloqueadas.')
            : tr('Modo privacidade desativado.'),
        isError: false,
      );
    } catch (e) {
      if (!mounted) return;
      _setStatusMessage(
        '${tr("Falha ao alternar modo privacidade")}: ${friendlyPcError(e)}',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isTogglingPrivacyMode = false;
        });
      } else {
        _isTogglingPrivacyMode = false;
      }
    }
  }

  Future<void> _handleToggleMicUplink() async {
    final client = widget.client;
    if (client == null) {
      _setStatusMessage(
        tr('Cliente de controle não configurado.'),
        isError: true,
      );
      return;
    }
    if (_isTogglingMicUplink) return;
    _micManualToggleStarted = true;
    setState(() {
      _isTogglingMicUplink = true;
    });
    try {
      if (_isMicUplinkActive) {
        await _micUplinkBridge.stop();
        if (!mounted) return;
        setState(() => _isMicUplinkActive = false);
        _setStatusMessage(tr('Microfone remoto encerrado.'), isError: false);
        return;
      }

      if (!_micUplinkBridge.isSupportedPlatform) {
        _setStatusMessage(
          tr('Microfone remoto disponível apenas no app Android.'),
          isError: true,
        );
        return;
      }

      final status = await client.getMicUplinkStatus();
      if (!mounted) return;
      if (status['ready'] != true) {
        final msg = (status['missingDriverMessage'] as String?)?.trim();
        _setStatusMessage(
          (msg != null && msg.isNotEmpty)
              ? msg
              : tr(
                  'Instale um cabo virtual de áudio (ex.: VB-Cable) no PC para usar o celular como microfone.',
                ),
          isError: true,
        );
        return;
      }

      var hasPerm = await _micUplinkBridge.hasPermission();
      if (!hasPerm) {
        hasPerm = await _micUplinkBridge.requestPermission();
      }
      if (!mounted) return;
      if (!hasPerm) {
        _setStatusMessage(
          tr('Permissão de microfone necessária para transmitir ao PC.'),
          isError: true,
        );
        return;
      }

      final wsUrl = client.buildMicUplinkWebSocketUrl();
      await _micUplinkBridge.start(
        url: wsUrl,
        apiKey: client.apiKey,
        bearerToken: client.bearerToken,
        certificatePin: client.certificatePin,
      );
      if (!mounted) return;
      setState(() => _isMicUplinkActive = true);
      _setStatusMessage(
        tr('Microfone do celular ativo no PC.'),
        isError: false,
      );
    } catch (e) {
      if (!mounted) return;
      _setStatusMessage(
        '${tr("Falha no microfone remoto")}: ${friendlyPcError(e)}',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isTogglingMicUplink = false;
        });
      } else {
        _isTogglingMicUplink = false;
      }
    }
  }

  Future<void> _handleCaptureSnapshot() async {
    try {
      final bytes = await widget.controller.captureSnapshot(
        client: widget.client,
        displayId: widget.controller.displayId ?? widget.selectedDisplayId,
      );
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        _setStatusMessage(
          tr('Nenhum frame disponível para captura.'),
          isError: true,
        );
        return;
      }
      final isPng =
          bytes.length >= 4 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47;
      final ext = isPng ? 'png' : 'jpg';
      final mime = isPng ? 'image/png' : 'image/jpeg';
      final fileName =
          'command_snapshot_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final file = XFile.fromData(bytes, mimeType: mime, name: fileName);
      final shareText = tr('Captura de tela do PC');
      if (widget.onShareFile != null) {
        await widget.onShareFile!(file, shareText);
      } else {
        await SharePlus.instance.share(
          ShareParams(files: [file], text: shareText),
        );
      }
      if (!mounted) return;
      _setStatusMessage(tr('Snapshot capturado com sucesso.'), isError: false);
    } catch (e) {
      if (!mounted) return;
      _setStatusMessage(
        '${tr("Falha ao capturar snapshot")}: ${friendlyPcError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _handleToggleRecording() async {
    if (widget.controller.isRecording) {
      final savedPath = await widget.controller.stopRecording();
      if (!mounted) return;
      if (savedPath != null && savedPath.isNotEmpty) {
        final file = XFile(savedPath, mimeType: 'video/mp4');
        final shareText = tr('Gravação da tela do PC');
        if (widget.onShareFile != null) {
          await widget.onShareFile!(file, shareText);
        } else {
          await SharePlus.instance.share(
            ShareParams(files: [file], text: shareText),
          );
        }
        if (!mounted) return;
        _setStatusMessage(tr('Gravação salva com sucesso.'), isError: false);
      } else {
        _setStatusMessage(tr('Gravação encerrada.'), isError: false);
      }
      return;
    }

    if (kIsWeb) {
      _setStatusMessage(
        tr('Gravação não suportada neste dispositivo.'),
        isError: true,
      );
      return;
    }

    final fileName =
        'command_recording_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final outputPath = '${Directory.systemTemp.path}/$fileName';
    final startedPath = await widget.controller.startRecording(
      outputPath: outputPath,
    );
    if (!mounted) return;
    if (startedPath != null) {
      _setStatusMessage(tr('Gravação iniciada.'), isError: false);
    } else if (widget.controller.recordingErrorMessage != null) {
      _setStatusMessage(
        widget.controller.recordingErrorMessage!,
        isError: true,
      );
    }
  }

  @override
  void dispose() {
    _statusBannerTimer?.cancel();
    _statusBannerTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_handleStreamChanged);
    final wasDragLocked = _gestureController.isDragLocked;
    _gestureController.clearDragLockState();
    _keyboardController.textFocusNode.unfocus();
    _pointerQueue.dispose();
    _keyboardQueue.dispose();
    _gestureController.dispose();
    _keyboardController.dispose();
    _viewportController.dispose();
    // R2.1: Encerrar gravação, privacidade e stream ao sair da tela
    if (widget.controller.isRecording) {
      unawaited(widget.controller.stopRecording());
    }
    if (_isMicUplinkActive) {
      unawaited(_micUplinkBridge.stop().catchError((_) {}));
    }
    if (_isPrivacyModeEnabled && widget.client != null) {
      unawaited(widget.client!.setPrivacyMode(false).catchError((_) => false));
    }
    widget.controller.stop();
    if (_sessionStarted && widget.client != null) {
      final client = widget.client!;
      if (wasDragLocked) {
        unawaited(
          client
              .sendMouseClick('left', action: 'up')
              .catchError((_) => null)
              .whenComplete(
                () => client.endRemoteInputSession().catchError((_) => null),
              ),
        );
      } else {
        client.endRemoteInputSession().catchError((_) => null);
      }
    }
    super.dispose();
  }

  Widget _buildInteractiveVideo(
    BuildContext context,
    Size containerSize,
    DesktopStreamControlState state,
  ) {
    final colors = CommandColors.of(context);

    if (!state.hasFrame) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (state.isPlaying)
            AccessibleProgressIndicator.decorative(color: colors.onScrimPrimary)
          else
            Icon(
              Icons.tv_off,
              size: 48,
              color: colors.onScrimMuted.withValues(alpha: 0.6),
            ),
          const SizedBox(height: 12),
          Text(
            state.isPlaying
                ? tr('Carregando stream...')
                : tr('Transmissão pausada'),
            style: TextStyle(color: colors.onScrimMuted),
          ),
        ],
      );
    }

    final isTouch = _interactionMode == DesktopFullScreenInteractionMode.touch;
    final isMouse = _interactionMode == DesktopFullScreenInteractionMode.mouse;

    return Listener(
      onPointerDown: _gestureController.handlePointerDown,
      onPointerMove: _gestureController.handlePointerMove,
      onPointerUp: _gestureController.handlePointerUp,
      onPointerCancel: _gestureController.handlePointerCancel,
      child: GestureDetector(
        key: const ValueKey('desktop_preview_gesture_detector'),
        behavior: HitTestBehavior.opaque,
        onScaleStart: _gestureController.handleScaleStart,
        onScaleUpdate: _gestureController.handleScaleUpdate,
        onScaleEnd: _gestureController.handleScaleEnd,
        onTap: isMouse ? _gestureController.handleTrackpadTap : null,
        onDoubleTap: isMouse
            ? _gestureController.handleTrackpadDoubleTap
            : null,
        onTapUp: isTouch
            ? (details) {
                unawaited(
                  _handleDirectTouchTap(
                    details.localPosition,
                    containerSize,
                    button: 'left',
                  ),
                );
              }
            : null,
        onSecondaryTapUp: isTouch
            ? (details) {
                unawaited(
                  _handleDirectTouchTap(
                    details.localPosition,
                    containerSize,
                    button: 'right',
                  ),
                );
              }
            : isMouse
            ? (_) => unawaited(_sendRelativeMouseClick('right'))
            : null,
        onLongPressStart: isTouch
            ? (details) {
                if (_gestureController.pointerCount >= 2) {
                  return;
                }
                HapticFeedback.mediumImpact();
                unawaited(
                  _handleDirectTouchTap(
                    details.localPosition,
                    containerSize,
                    button: 'right',
                  ),
                );
              }
            : isMouse
            ? (_) {
                if (_gestureController.pointerCount >= 2) {
                  return;
                }
                HapticFeedback.mediumImpact();
                _gestureController.handleTrackpadLongPress();
              }
            : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: ListenableBuilder(
                listenable: _viewportController,
                child: DesktopStreamVideoSurface(controller: widget.controller),
                builder: (context, child) => Transform(
                  key: const ValueKey('desktop_viewport_transform'),
                  transform: _viewportController.transform,
                  child: child,
                ),
              ),
            ),
            ListenableBuilder(
              listenable: _gestureController,
              builder: (context, _) {
                final ripplePos = _gestureController.tapRipplePosition;
                if (ripplePos == null) return const SizedBox.shrink();
                return DesktopFullScreenTapRipple(position: ripplePos);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final orientation = MediaQuery.maybeOrientationOf(context);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          unawaited(_gestureController.releaseDragLockIfActive());
        }
      },
      child: ViewportZoomShortcuts(
        autofocus: true,
        onZoomIn: _viewportController.zoomIn,
        onZoomOut: _viewportController.zoomOut,
        onZoomReset: _viewportController.reset,
        child: Scaffold(
          backgroundColor: colors.mediaCanvas,
          body: SafeArea(
            child: ListenableBuilder(
              listenable: _keyboardController,
              builder: (context, _) {
                final showKeyboardPanel = _keyboardController.showPanel;
                return LayoutBuilder(
                  builder: (context, outerConstraints) {
                    final videoArea = LayoutBuilder(
                      builder: (context, constraints) {
                        final containerSize = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        _lastContainerSize = containerSize;
                        _lastOrientation = orientation;
                        _viewportController.syncLayout(
                          viewportSize: containerSize,
                          aspectRatio: widget.controller.aspectRatio,
                          orientation: orientation,
                          targetId: widget.baseUrl,
                          notify: false,
                        );

                        return Stack(
                          children: [
                            Center(
                              child:
                                  ValueListenableBuilder<
                                    DesktopStreamControlState
                                  >(
                                    valueListenable: widget
                                        .controller
                                        .controlStateListenable,
                                    builder: (context, state, _) =>
                                        _buildInteractiveVideo(
                                          context,
                                          containerSize,
                                          state,
                                        ),
                                  ),
                            ),
                            ListenableBuilder(
                              listenable: Listenable.merge([
                                _gestureController,
                                widget.controller.controlStateListenable,
                              ]),
                              builder: (context, _) => DesktopFullScreenTopBar(
                                controller: widget.controller,
                                viewportController: _viewportController,
                                showKeyboardPanel: showKeyboardPanel,
                                interactionMode: _interactionMode,
                                isDragLocked: _gestureController.isDragLocked,
                                displays: widget.displays,
                                selectedDisplayId: widget.selectedDisplayId,
                                onBack: _handleBackPressed,
                                onToggleKeyboard: _toggleKeyboardPanel,
                                onCycleMode: _cycleInteractionMode,
                                onToggleDragLock: _toggleDragLock,
                                onSelectDisplay: _handleSelectDisplay,
                                onSelectPreset: _handleSelectPreset,
                                onTogglePlayback: _handleTogglePlayback,
                                onToggleAudio: () => _handleToggleAudio(
                                  !widget.controller.audioEnabled,
                                ),
                                onOpenWindowSwitcher: _openWindowSwitcher,
                                onSelectSystemAction: _handleSystemAction,
                                showDiagnosticsHud: _showDiagnosticsHud,
                                onToggleDiagnosticsHud: () => setState(
                                  () => _showDiagnosticsHud =
                                      !_showDiagnosticsHud,
                                ),
                                onCaptureSnapshot: _handleCaptureSnapshot,
                                onToggleRecording: _handleToggleRecording,
                                isPrivacyModeEnabled: _isPrivacyModeEnabled,
                                isMicUplinkActive: _isMicUplinkActive,
                                isTogglingPrivacyMode: _isTogglingPrivacyMode,
                                isTogglingMicUplink: _isTogglingMicUplink,
                                onTogglePrivacyMode: () =>
                                    unawaited(_togglePrivacyMode()),
                                onToggleMicUplink: () =>
                                    unawaited(_handleToggleMicUplink()),
                                showCursor: widget.controller.showCursor,
                                onToggleCursor: _handleToggleCursor,
                              ),
                            ),
                            if (_showDiagnosticsHud)
                              Positioned(
                                top: _statusBannerMessage != null ? 140 : 68,
                                left: 12,
                                child: DesktopStreamDiagnosticsHud(
                                  controller: widget.controller,
                                ),
                              ),
                            ValueListenableBuilder<DesktopStreamControlState>(
                              valueListenable:
                                  widget.controller.controlStateListenable,
                              builder: (context, state, _) {
                                final audioError = state.audioErrorMessage;
                                if (_statusBannerMessage != null &&
                                    (_statusBannerIsError ||
                                        audioError == null)) {
                                  return DesktopFullScreenStatusBanner(
                                    message: _statusBannerMessage!,
                                    isError: _statusBannerIsError,
                                    icon: _statusBannerIcon,
                                    onDismiss: _clearStatusMessage,
                                  );
                                }
                                if (audioError != null) {
                                  return DesktopFullScreenStatusBanner(
                                    key: const ValueKey(
                                      'desktop_fullscreen_audio_error_banner',
                                    ),
                                    message: audioError,
                                    isError: true,
                                    icon: Icons.volume_off,
                                    actionLabel: tr('Tentar novamente'),
                                    onAction: () => _handleToggleAudio(true),
                                  );
                                }
                                return const SizedBox.shrink();
                              },
                            ),
                            if (!showKeyboardPanel)
                              DesktopFullScreenModeHint(
                                controller: widget.controller,
                                interactionMode: _interactionMode,
                              ),
                          ],
                        );
                      },
                    );

                    if (!showKeyboardPanel) {
                      return videoArea;
                    }

                    return DesktopFullScreenKeyboardDock(
                      keyboardController: _keyboardController,
                      outerConstraints: outerConstraints,
                      videoArea: videoArea,
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
