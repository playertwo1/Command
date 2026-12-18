import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/screen_coordinate_mapper.dart';
import 'package:command/src/remote_input/keyboard_input_queue.dart';
import 'package:command/src/remote_input/pointer_input_queue.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

final trackpadRouteObserver = RouteObserver<PageRoute<dynamic>>();

class _TrackpadOrientation {
  static Object? _owner;
  static bool _updating = false;
  static bool _dirty = false;

  static void update(Object owner, bool visible) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!visible && _owner != owner) return;
    _owner = visible ? owner : null;
    _dirty = true;
    if (_updating) return;
    _updating = true;
    unawaited(_drain());
  }

  static Future<void> _drain() async {
    try {
      while (_dirty) {
        _dirty = false;
        final target = _owner == null
            ? const <DeviceOrientation>[] // Command's default: use the platform orientation policy.
            : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight];
        try {
          await SystemChrome.setPreferredOrientations(target);
        } on PlatformException {
          // The responsive layout also works when the platform denies rotation.
        }
      }
    } finally {
      _updating = false;
    }
  }
}

enum RemoteInputStatus {
  connecting,
  connected,
  locked,
  forbidden,
  conflict,
  expired,
  error,
}

enum KeyboardInputMode {
  live,
  compose,
}

class _ShortcutItem {
  final String key;
  final String label;

  const _ShortcutItem(this.key, {String? label}) : label = label ?? key;
}

class _TrackpadScrollUpIntent extends Intent {
  const _TrackpadScrollUpIntent();
}

class _TrackpadScrollDownIntent extends Intent {
  const _TrackpadScrollDownIntent();
}

/// Tela de Controle Remoto via Trackpad e Teclado Virtual (Fase R1 + R3 Live Screen).
class TrackpadPage extends StatefulWidget {
  final CommandClient? client;
  final SavedPc? initialPc;
  final List<SavedPc>? availablePcs;
  final CommandClient Function(SavedPc pc)? clientForPc;
  final DesktopStreamController? streamController;

  const TrackpadPage({
    super.key,
    this.client,
    this.initialPc,
    this.availablePcs,
    this.clientForPc,
    this.streamController,
  });

  @override
  State<TrackpadPage> createState() => _TrackpadPageState();
}

class _TrackpadPageState extends State<TrackpadPage> with RouteAware {
  static const Color amethystAccent = Color(0xFFA78BFA);
  static const Color background = Color(0xFF0F0D17);
  static const Color surface = Color(0xFF161424);
  static const Color trackpadColor = Color(0xFF13101C);
  static const Color buttonBg = Color(0xFF1E1B2E);
  static const Color borderColor = Color(0xFF2E2A4A);
  static const Duration _rateLimitSnackBarCooldown = Duration(seconds: 4);
  static const int _scrollStepDelta = 120;
  static const Duration _scrollRepeatInterval = Duration(milliseconds: 120);
  static const Map<ShortcutActivator, Intent> _trackpadShortcuts = {
    SingleActivator(LogicalKeyboardKey.pageUp): _TrackpadScrollUpIntent(),
    SingleActivator(LogicalKeyboardKey.pageDown): _TrackpadScrollDownIntent(),
  };

  CommandClient? _client;
  SavedPc? _activePc;
  List<SavedPc> _availablePcs = [];

  late final DesktopStreamController _streamController;
  late final PointerInputQueue _pointerQueue;
  late final KeyboardInputQueue _keyboardQueue;
  PageRoute<dynamic>? _route;
  bool _switchingPc = false;
  Future<void>? _sessionStart;
  bool _createdLocalController = false;
  bool _directTouchMode = false;
  bool _streamEnabled = true;
  Offset? _tapRipplePosition;
  Timer? _rippleTimer;
  Timer? _rateLimitSnackBarTimer;

  RemoteInputStatus _status = RemoteInputStatus.connecting;
  String? _statusMessage;
  bool _showKeyboardPanel = false;
  KeyboardInputMode _keyboardMode = KeyboardInputMode.live;
  int _pointerCount = 0;

  static const Duration _twoFingerTapTimeout = Duration(milliseconds: 300);
  final Map<int, Offset> _pointerDownPositions = <int, Offset>{};
  int _maxPointerCountInGesture = 0;
  bool _twoFingerTapCandidate = false;
  bool _pointerMovedBeyondSlop = false;
  Duration? _gestureStartTimestamp;
  bool _suppressNextSingleTap = false;

  static const String _liveSentinel = '\u200B';
  static const TextEditingValue _initialLiveValue = TextEditingValue(
    text: _liveSentinel,
    selection: TextSelection.collapsed(offset: 1),
  );
  final TextEditingController _liveTextController =
      TextEditingController.fromValue(_initialLiveValue);
  bool _isUpdatingLiveController = false;

  final TextEditingController _textController = TextEditingController();
  final FocusNode _textFocusNode = FocusNode();
  final FocusNode _trackpadFocusNode = FocusNode();
  bool _trackpadFocused = false;
  Timer? _scrollRepeatTimer;

  static const List<String> _modifierOrder = ['Ctrl', 'Alt', 'Shift', 'Win'];
  final Set<String> _activeModifiers = <String>{};

  static const List<_ShortcutItem> _commonShortcuts = [
    _ShortcutItem('Esc'),
    _ShortcutItem('Tab'),
    _ShortcutItem('Alt+Tab'),
    _ShortcutItem('Win'),
    _ShortcutItem('Ctrl+C'),
    _ShortcutItem('Ctrl+V'),
    _ShortcutItem('Ctrl+Z'),
    _ShortcutItem('Ctrl+A'),
    _ShortcutItem('Enter'),
    _ShortcutItem('Backspace'),
  ];

  static const List<_ShortcutItem> _arrowShortcuts = [
    _ShortcutItem('Up', label: '↑'),
    _ShortcutItem('Down', label: '↓'),
    _ShortcutItem('Left', label: '←'),
    _ShortcutItem('Right', label: '→'),
  ];

  static const List<_ShortcutItem> _navigationShortcuts = [
    _ShortcutItem('Home'),
    _ShortcutItem('End'),
    _ShortcutItem('PgUp'),
    _ShortcutItem('PgDn'),
    _ShortcutItem('Delete', label: 'Del'),
    _ShortcutItem('Insert', label: 'Ins'),
    _ShortcutItem('Space'),
    _ShortcutItem('PrtSc'),
  ];

  static const List<_ShortcutItem> _functionShortcuts = [
    _ShortcutItem('F1'),
    _ShortcutItem('F2'),
    _ShortcutItem('F3'),
    _ShortcutItem('F4'),
    _ShortcutItem('F5'),
    _ShortcutItem('F6'),
    _ShortcutItem('F7'),
    _ShortcutItem('F8'),
    _ShortcutItem('F9'),
    _ShortcutItem('F10'),
    _ShortcutItem('F11'),
    _ShortcutItem('F12'),
  ];

  @override
  void initState() {
    super.initState();
    _activePc = widget.initialPc;
    _availablePcs = widget.availablePcs != null ? List.from(widget.availablePcs!) : [];
    _client = widget.client;
    _pointerQueue = PointerInputQueue(
      onSendMove: _dispatchMouseMove,
      onSendScroll: _dispatchMouseScroll,
      onError: _handleException,
    );
    _keyboardQueue = KeyboardInputQueue(
      onSendText: _dispatchTextInput,
      onSendKey: _dispatchKeyInput,
      onError: _handleException,
    );
    _liveTextController.addListener(_ensureLiveCursorAfterSentinel);

    if (widget.streamController != null) {
      _streamController = widget.streamController!;
    } else {
      _streamController = DesktopStreamController(
        initialPreset: StreamQualityPreset.fluid,
        decodePreview: true,
      );
      _createdLocalController = true;
    }

    _bootstrapAndStartSession();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _route) {
      trackpadRouteObserver.unsubscribe(this);
      _route = route;
      trackpadRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPush() => _TrackpadOrientation.update(this, _route?.isCurrent ?? false);

  @override
  void didPopNext() => _TrackpadOrientation.update(this, true);

  @override
  void didPushNext() => _TrackpadOrientation.update(this, false);

  @override
  void didPop() => _TrackpadOrientation.update(this, false);

  @override
  void dispose() {
    trackpadRouteObserver.unsubscribe(this);
    _TrackpadOrientation.update(this, false);
    _pointerQueue.dispose();
    _keyboardQueue.dispose();
    _liveTextController.removeListener(_ensureLiveCursorAfterSentinel);
    _liveTextController.dispose();
    _rateLimitSnackBarTimer?.cancel();
    _rateLimitSnackBarTimer = null;
    _rippleTimer?.cancel();
    _scrollRepeatTimer?.cancel();
    _streamController.stop();
    if (_createdLocalController) {
      _streamController.dispose();
    }
    _textController.dispose();
    _textFocusNode.dispose();
    _trackpadFocusNode.dispose();
    _endSession();
    super.dispose();
  }

  Future<void> _bootstrapAndStartSession() async {
    if (_activePc == null || _availablePcs.isEmpty) {
      try {
        final pcs = await PcStore.load();
        final current = await PcStore.current();
        if (mounted) {
          setState(() {
            _availablePcs = pcs;
            _activePc ??= current ?? (pcs.isNotEmpty ? pcs.first : null);
          });
        }
      } catch (_) {}
    }

    if (!mounted) return;

    if (_client == null && _activePc != null) {
      if (widget.clientForPc != null) {
        _client = widget.clientForPc!(_activePc!);
      } else {
        _client = CommandClient(baseUrl: _activePc!.baseUrl)
          ..setApiKey(_activePc!.apiKey);
      }
    }

    await _startSession();
  }

  void _startStream() {
    if (!_streamEnabled || _activePc == null) return;
    final url = _activePc!.baseUrl;
    if (url.isEmpty) return;
    _streamController.start(
      baseUrl: url,
      apiKey: _activePc!.apiKey,
    );
  }

  Future<void> _startSession() async {
    if (_sessionStart != null || _switchingPc) return;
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
      setState(() {
        _status = RemoteInputStatus.error;
        _statusMessage = tr('Bridge não configurada.');
      });
      return;
    }

    setState(() {
      _status = RemoteInputStatus.connecting;
      _statusMessage = null;
    });

    try {
      await _client!.startRemoteInputSession(deviceId: _activePc?.id);
      if (mounted) {
        setState(() {
          _status = RemoteInputStatus.connected;
          _statusMessage = null;
        });
        if (!_switchingPc) _startStream();
      }
    } on RemoteInputLockedException catch (e) {
      _pointerQueue.reset();
      _keyboardQueue.reset();
      if (mounted) {
        setState(() {
          _status = RemoteInputStatus.locked;
          _statusMessage = e.message;
        });
      }
    } on RemoteInputForbiddenException catch (e) {
      _pointerQueue.reset();
      _keyboardQueue.reset();
      if (mounted) {
        setState(() {
          _status = RemoteInputStatus.forbidden;
          _statusMessage = e.message;
        });
      }
    } on RemoteInputSessionExpiredException catch (e) {
      _pointerQueue.reset();
      _keyboardQueue.reset();
      if (mounted) {
        setState(() {
          _status = RemoteInputStatus.expired;
          _statusMessage = _formatExpiredMessage(e.message);
        });
      }
    } on RemoteInputConflictException catch (e) {
      _pointerQueue.reset();
      _keyboardQueue.reset();
      if (mounted) {
        setState(() {
          _status = RemoteInputStatus.conflict;
          _statusMessage = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _status = RemoteInputStatus.error;
          _statusMessage = tr('Falha ao iniciar sessão de controle remoto.');
        });
      }
    }
  }

  Future<void> _endSession() async {
    final client = _client;
    final deviceId = _activePc?.id;
    try {
      await _sessionStart;
      await client?.endRemoteInputSession(deviceId: deviceId);
    } catch (_) {}
  }

  Future<void> _switchPc(SavedPc pc) async {
    if (_switchingPc || pc.id == _activePc?.id) return;
    _switchingPc = true;
    _pointerQueue.reset();
    _keyboardQueue.reset();
    _rateLimitSnackBarTimer?.cancel();
    _rateLimitSnackBarTimer = null;
    try {
      await _endSession();
      if (!mounted) return;
      await _streamController.stop();
      if (!mounted) return;

      setState(() {
        _activePc = pc;
        _client = widget.clientForPc?.call(pc) ??
            (CommandClient(baseUrl: pc.baseUrl)..setApiKey(pc.apiKey));
      });
    } finally {
      _switchingPc = false;
    }

    await _startSession();
  }

  bool get _isInputBlocked =>
      _client == null ||
      _switchingPc ||
      _status == RemoteInputStatus.locked ||
      _status == RemoteInputStatus.forbidden ||
      _status == RemoteInputStatus.conflict ||
      _status == RemoteInputStatus.expired;

  bool get _canSendInput => !_isInputBlocked;

  void _handleException(Object e) {
    if (!mounted) return;
    if (e is RemoteInputLockedException) {
      _pointerQueue.reset();
      _keyboardQueue.reset();
      setState(() {
        _status = RemoteInputStatus.locked;
        _statusMessage = e.message;
      });
    } else if (e is RemoteInputForbiddenException) {
      _pointerQueue.reset();
      _keyboardQueue.reset();
      setState(() {
        _status = RemoteInputStatus.forbidden;
        _statusMessage = e.message;
      });
    } else if (e is RemoteInputSessionExpiredException) {
      _pointerQueue.reset();
      _keyboardQueue.reset();
      setState(() {
        _status = RemoteInputStatus.expired;
        _statusMessage = _formatExpiredMessage(e.message);
      });
    } else if (e is RemoteInputConflictException) {
      _pointerQueue.reset();
      _keyboardQueue.reset();
      setState(() {
        _status = RemoteInputStatus.conflict;
        _statusMessage = e.message;
      });
    } else if (e is RemoteInputTextTooLargeException) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: Colors.redAccent,
        ),
      );
    } else if (e is RemoteInputRateLimitException) {
      if (_rateLimitSnackBarTimer != null) return;
      _rateLimitSnackBarTimer = Timer(_rateLimitSnackBarCooldown, () {
        _rateLimitSnackBarTimer = null;
      });
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: Colors.orangeAccent,
          ),
        );
    }
  }

  String _formatExpiredMessage(String rawMessage) {
    if (rawMessage.trim().isEmpty || rawMessage.toUpperCase() == 'NO_ACTIVE_SESSION') {
      return tr('Sessão expirada por inatividade (60s). Toque para reconectar.');
    }
    return rawMessage;
  }

  bool get _shouldShowStatusBanner =>
      _statusMessage != null ||
      _status == RemoteInputStatus.locked ||
      _status == RemoteInputStatus.forbidden ||
      _status == RemoteInputStatus.conflict ||
      _status == RemoteInputStatus.expired;

  String _buildKeyCombo(String key) {
    if (_activeModifiers.isEmpty) return key;

    final parts = key.split('+').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return key;

    final baseKey = parts.last;
    final existingModsLower = parts
        .sublist(0, parts.length - 1)
        .map((m) => m.toLowerCase())
        .toSet();
    final combinedModsLower = {
      ...existingModsLower,
      ..._activeModifiers.map((m) => m.toLowerCase()),
    };

    final orderedMods = _modifierOrder
        .where((mod) => combinedModsLower.contains(mod.toLowerCase()))
        .toList();

    if (orderedMods.isEmpty) return key;
    return '${orderedMods.join('+')}+$baseKey';
  }

  void _handleShortcutTap(String key) {
    final combo = _buildKeyCombo(key);
    if (_activeModifiers.isNotEmpty) {
      setState(() {
        _activeModifiers.clear();
      });
    }
    _sendKey(combo);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_pointerDownPositions.isEmpty) {
      _maxPointerCountInGesture = 0;
      _twoFingerTapCandidate = false;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = event.timeStamp;
      _suppressNextSingleTap = false;
    }

    _pointerDownPositions[event.pointer] = event.position;
    final count = _pointerDownPositions.length;
    if (count > _maxPointerCountInGesture) {
      _maxPointerCountInGesture = count;
    }

    if (!_directTouchMode && _maxPointerCountInGesture == 2 && !_pointerMovedBeyondSlop) {
      _twoFingerTapCandidate = true;
    } else if (_maxPointerCountInGesture > 2) {
      _twoFingerTapCandidate = false;
    }

    setState(() {
      _pointerCount = count;
    });
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final start = _pointerDownPositions[event.pointer];
    if (start != null && (event.position - start).distance > kTouchSlop) {
      _pointerMovedBeyondSlop = true;
      _twoFingerTapCandidate = false;
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    _pointerDownPositions.remove(event.pointer);
    final count = _pointerDownPositions.length;

    bool shouldSendTwoFingerRightClick = false;
    if (count == 0) {
      final elapsed = _gestureStartTimestamp != null
          ? event.timeStamp - _gestureStartTimestamp!
          : Duration.zero;
      if (!_directTouchMode &&
          _twoFingerTapCandidate &&
          _maxPointerCountInGesture == 2 &&
          !_pointerMovedBeyondSlop &&
          elapsed <= _twoFingerTapTimeout) {
        shouldSendTwoFingerRightClick = true;
        _suppressNextSingleTap = true;
      }
      _maxPointerCountInGesture = 0;
      _twoFingerTapCandidate = false;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = null;
    }

    setState(() {
      _pointerCount = count;
    });

    if (shouldSendTwoFingerRightClick) {
      _sendMouseClick('right');
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _pointerDownPositions.remove(event.pointer);
    _twoFingerTapCandidate = false;
    final count = _pointerDownPositions.length;
    if (count == 0) {
      _maxPointerCountInGesture = 0;
      _pointerMovedBeyondSlop = false;
      _gestureStartTimestamp = null;
    }
    setState(() {
      _pointerCount = count;
    });
  }

  void _handleTrackpadTap() {
    if (_suppressNextSingleTap) {
      _suppressNextSingleTap = false;
      return;
    }
    _sendMouseClick('left');
  }

  Future<void> _dispatchMouseMove(double dx, double dy) async {
    final client = _client;
    if (client == null || !_canSendInput) return;
    await client.sendMouseMove(dx, dy, deviceId: _activePc?.id);
  }

  Future<void> _dispatchMouseScroll(int deltaX, int deltaY) async {
    final client = _client;
    if (client == null || !_canSendInput) return;
    await client.sendMouseScroll(deltaX, deltaY, deviceId: _activePc?.id);
  }

  void _sendMouseMove(double dx, double dy) {
    if (!_canSendInput) return;
    _pointerQueue.enqueueMove(dx, dy);
  }

  Future<void> _sendMouseClick(String button, {String action = 'click'}) async {
    if (!_canSendInput) return;
    final targetClient = _client;
    final targetDeviceId = _activePc?.id;
    await _pointerQueue.flushMoves();
    if (!mounted || !_canSendInput || _client != targetClient) {
      return;
    }
    try {
      await targetClient!.sendMouseClick(button, action: action, deviceId: targetDeviceId);
    } catch (e) {
      _handleException(e);
    }
  }

  Future<void> _handleDirectTapAt(Offset localPosition, Size containerSize, {String button = 'left'}) async {
    if (_isInputBlocked) {
      return;
    }

    final norm = ScreenCoordinateMapper.mapContainerToNormalized(
      localPosition: localPosition,
      containerSize: containerSize,
      imageAspectRatio: _streamController.aspectRatio,
    );

    if (norm == null) {
      return;
    }

    setState(() {
      _tapRipplePosition = localPosition;
    });
    _rippleTimer?.cancel();
    _rippleTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        setState(() {
          _tapRipplePosition = null;
        });
      }
    });

    try {
      await _client!.sendMouseClick(
        button,
        normalizedX: norm.dx,
        normalizedY: norm.dy,
        deviceId: _activePc?.id,
      );
    } catch (e) {
      _handleException(e);
    }
  }

  void _sendMouseScroll(int deltaX, int deltaY) {
    if (!_canSendInput) return;
    _pointerQueue.enqueueScroll(deltaX, deltaY);
  }

  void _startContinuousScroll(int deltaY) {
    _scrollRepeatTimer?.cancel();
    _sendMouseScroll(0, deltaY);
    _scrollRepeatTimer = Timer.periodic(_scrollRepeatInterval, (_) {
      if (!mounted) {
        _stopContinuousScroll();
        return;
      }
      _sendMouseScroll(0, deltaY);
    });
  }

  void _stopContinuousScroll() {
    _scrollRepeatTimer?.cancel();
    _scrollRepeatTimer = null;
  }

  Future<void> _dispatchKeyInput(String key) async {
    final client = _client;
    if (client == null || !_canSendInput) return;
    await client.sendKeyInput(key, deviceId: _activePc?.id);
  }

  Future<void> _dispatchTextInput(String text) async {
    final client = _client;
    if (client == null || !_canSendInput) return;
    await client.sendTextInput(text, deviceId: _activePc?.id);
  }

  void _sendKey(String key) {
    if (_isInputBlocked) {
      return;
    }
    _keyboardQueue.enqueueKey(key);
  }

  void _resetLiveBuffer() {
    _isUpdatingLiveController = true;
    _liveTextController.value = _initialLiveValue;
    _isUpdatingLiveController = false;
  }

  void _ensureLiveCursorAfterSentinel() {
    if (_isUpdatingLiveController) return;
    final value = _liveTextController.value;
    if (value.text == _liveSentinel &&
        value.selection.isCollapsed &&
        value.selection.baseOffset == 0 &&
        (!value.composing.isValid || value.composing.isCollapsed)) {
      _resetLiveBuffer();
    }
  }

  void _focusLiveInputPostFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _showKeyboardPanel &&
          _keyboardMode == KeyboardInputMode.live) {
        _textFocusNode.requestFocus();
      }
    });
  }

  String _consumeModifiersForKey(String key) {
    final combo = _buildKeyCombo(key);
    if (_activeModifiers.isNotEmpty) {
      setState(() {
        _activeModifiers.clear();
      });
    }
    return combo;
  }

  void _handleLiveEnter() {
    if (!_isInputBlocked) {
      final combo = _consumeModifiersForKey('Enter');
      _keyboardQueue.enqueueKey(combo);
    }
    _resetLiveBuffer();
    if (mounted &&
        _showKeyboardPanel &&
        _keyboardMode == KeyboardInputMode.live &&
        !_textFocusNode.hasFocus) {
      _textFocusNode.requestFocus();
    }
  }

  void _handleLiveTextChanged(String newText) {
    if (_isUpdatingLiveController) return;
    final value = _liveTextController.value;
    if (value.composing.isValid && !value.composing.isCollapsed) {
      return;
    }

    if (newText == _liveSentinel) {
      return;
    }

    if (newText.isEmpty) {
      if (!_isInputBlocked) {
        final combo = _consumeModifiersForKey('Backspace');
        _keyboardQueue.enqueueKey(combo);
      }
      _resetLiveBuffer();
      return;
    }

    final inserted = newText.replaceAll(_liveSentinel, '');
    _resetLiveBuffer();

    if (inserted.isEmpty || _isInputBlocked) {
      return;
    }

    _processLiveInsertedText(inserted);
  }

  void _processLiveInsertedText(String inserted) {
    if (_activeModifiers.isNotEmpty && inserted.length == 1) {
      if (inserted == '\n' || inserted == '\r') {
        _keyboardQueue.enqueueKey(_consumeModifiersForKey('Enter'));
        return;
      }
      if (inserted == '\t') {
        _keyboardQueue.enqueueKey(_consumeModifiersForKey('Tab'));
        return;
      }
      if (inserted == ' ') {
        _keyboardQueue.enqueueKey(_consumeModifiersForKey('Space'));
        return;
      }
      if (KeyboardInputQueue.isAllowlistedSingleKeyChar(inserted)) {
        _keyboardQueue.enqueueKey(_consumeModifiersForKey(inserted));
        return;
      }
      setState(() {
        _activeModifiers.clear();
      });
      if (!KeyboardInputQueue.containsControlCharacter(inserted)) {
        _keyboardQueue.enqueueText(inserted);
      }
      return;
    }

    final buffer = StringBuffer();
    void flushBuffer() {
      if (buffer.isNotEmpty) {
        _keyboardQueue.enqueueText(buffer.toString());
        buffer.clear();
      }
    }

    for (var i = 0; i < inserted.length; i++) {
      final code = inserted.codeUnitAt(i);
      if (code == 0x0D) {
        flushBuffer();
        _keyboardQueue.enqueueKey('Enter');
        if (i + 1 < inserted.length && inserted.codeUnitAt(i + 1) == 0x0A) {
          i++;
        }
      } else if (code == 0x0A) {
        flushBuffer();
        _keyboardQueue.enqueueKey('Enter');
      } else if (code == 0x09) {
        flushBuffer();
        _keyboardQueue.enqueueKey('Tab');
      } else if (code <= 0x1F || code == 0x7F) {
        // Skip unsupported control characters.
      } else {
        buffer.writeCharCode(code);
      }
    }
    flushBuffer();
  }

  void _setKeyboardMode(KeyboardInputMode mode) {
    if (_keyboardMode == mode) return;
    setState(() {
      _keyboardMode = mode;
    });
    if (mode == KeyboardInputMode.live) {
      _resetLiveBuffer();
      _focusLiveInputPostFrame();
    }
  }

  Future<void> _sendText() async {
    final text = _textController.text;
    if (text.isEmpty || _isInputBlocked) return;
    if (text.length > 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Texto excede o limite máximo permitido de 500 caracteres.')),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    _textController.clear();
    _keyboardQueue.enqueueText(text);
  }

  Widget _buildStatusBadge() {
    Color color;
    String text;
    IconData icon;

    switch (_status) {
      case RemoteInputStatus.connecting:
        color = Colors.amber;
        text = tr('Conectando');
        icon = Icons.sync;
        break;
      case RemoteInputStatus.connected:
        color = const Color(0xFF4ADE80);
        text = tr('Conectado');
        icon = Icons.check_circle_outline;
        break;
      case RemoteInputStatus.locked:
        color = const Color(0xFFF87171);
        text = 'Bloqueado (423)';
        icon = Icons.lock_outline;
        break;
      case RemoteInputStatus.forbidden:
        color = const Color(0xFFFBBF24);
        text = 'ViewerOnly (403)';
        icon = Icons.visibility_outlined;
        break;
      case RemoteInputStatus.conflict:
        color = const Color(0xFFF87171);
        text = 'Conflito (409)';
        icon = Icons.warning_amber_rounded;
        break;
      case RemoteInputStatus.expired:
        color = const Color(0xFFFBBF24);
        text = tr('Expirada');
        icon = Icons.timer_off_outlined;
        break;
      case RemoteInputStatus.error:
        color = const Color(0xFFEF4444);
        text = tr('Erro');
        icon = Icons.error_outline;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPcSelector() {
    if (_availablePcs.length <= 1) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.computer, size: 14, color: amethystAccent),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                _activePc?.name ?? 'PC',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          ],
        ),
      );
    }

    return PopupMenuButton<SavedPc>(
      key: const Key('pc-selector-button'),
      tooltip: tr('Selecionar PC'),
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: borderColor),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.computer, size: 14, color: amethystAccent),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                _activePc?.name ?? 'PC',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.arrow_drop_down, size: 16, color: Colors.white70),
          ],
        ),
      ),
      itemBuilder: (context) => _availablePcs.map((pc) {
        final isSelected = pc.id == _activePc?.id;
        return PopupMenuItem<SavedPc>(
          value: pc,
          child: Row(
            children: [
              Icon(
                Icons.computer,
                size: 16,
                color: isSelected ? amethystAccent : Colors.white60,
              ),
              const SizedBox(width: 8),
              Text(
                pc.name,
                style: TextStyle(
                  color: isSelected ? amethystAccent : Colors.white,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        );
      }).toList(),
      onSelected: (pc) => _switchPc(pc),
    );
  }

  Widget _buildErrorBanner() {
    if (!_shouldShowStatusBanner) {
      return const SizedBox.shrink();
    }

    final String message;
    final Color bannerColor;
    final IconData icon;

    if (_status == RemoteInputStatus.locked) {
      bannerColor = const Color(0xFFF87171);
      message = _statusMessage ?? tr('Sessão do Windows bloqueada ou sem display ativo. Desbloqueie o PC localmente para habilitar o controle.');
      icon = Icons.lock_outline;
    } else if (_status == RemoteInputStatus.forbidden) {
      bannerColor = const Color(0xFFFBBF24);
      message = _statusMessage ?? tr('Dispositivo com permissão somente leitura (ViewerOnly). Controle remoto não permitido.');
      icon = Icons.visibility_outlined;
    } else if (_status == RemoteInputStatus.conflict) {
      bannerColor = const Color(0xFFF87171);
      message = _statusMessage ?? tr('Outro dispositivo já está controlando esta sessão.');
      icon = Icons.warning_amber_rounded;
    } else if (_status == RemoteInputStatus.expired) {
      bannerColor = const Color(0xFFFBBF24);
      message = _statusMessage ?? tr('Sessão expirada por inatividade (60s). Toque para reconectar.');
      icon = Icons.timer_off_outlined;
    } else {
      bannerColor = const Color(0xFFEF4444);
      message = _statusMessage ?? tr('Ocorreu um erro na sessão remota.');
      icon = Icons.error_outline;
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bannerColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: bannerColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, color: bannerColor, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: bannerColor,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh, size: 18),
            color: bannerColor,
            tooltip: tr('Tentar reconectar'),
            onPressed: _startSession,
          ),
        ],
      ),
    );
  }

  Widget _buildTrackpadArea() {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
        child: ListenableBuilder(
          listenable: _streamController,
          builder: (context, _) {
            final preview = _streamController.previewImage;
            final hasFrame = _streamEnabled &&
                (_streamController.decodePreview ? preview != null : _streamController.latestFrame != null);
            if (hasFrame && preview != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _streamEnabled && (_route?.isCurrent ?? true)) {
                  _streamController.markRendered(preview);
                }
              });
            }

            return LayoutBuilder(
              builder: (context, constraints) {
                final containerSize = Size(constraints.maxWidth, constraints.maxHeight);
                final focusRingColor = AccessibleSurface.resolveFocusColor(
                  context,
                  backgroundColor: background,
                );

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Semantics(
                      container: true,
                      label: tr('Superfície do trackpad'),
                      hint: tr('Use PageUp e PageDown para rolar'),
                      child: FocusableActionDetector(
                        key: const Key('trackpad-focus-surface'),
                        focusNode: _trackpadFocusNode,
                        shortcuts: _trackpadShortcuts,
                        actions: <Type, Action<Intent>>{
                          _TrackpadScrollUpIntent:
                              CallbackAction<_TrackpadScrollUpIntent>(
                            onInvoke: (_) {
                              _sendMouseScroll(0, _scrollStepDelta);
                              return null;
                            },
                          ),
                          _TrackpadScrollDownIntent:
                              CallbackAction<_TrackpadScrollDownIntent>(
                            onInvoke: (_) {
                              _sendMouseScroll(0, -_scrollStepDelta);
                              return null;
                            },
                          ),
                        },
                        onShowFocusHighlight: (focused) {
                          if (_trackpadFocused != focused) {
                            setState(() => _trackpadFocused = focused);
                          }
                        },
                        child: DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: _trackpadFocused
                              ? BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: focusRingColor,
                                    width: 2.5,
                                    strokeAlign: BorderSide.strokeAlignOutside,
                                  ),
                                )
                              : const BoxDecoration(),
                          child: Listener(
                            onPointerDown: _handlePointerDown,
                            onPointerMove: _handlePointerMove,
                            onPointerUp: _handlePointerUp,
                            onPointerCancel: _handlePointerCancel,
                            onPointerSignal: (signal) {
                              if (signal is PointerScrollEvent) {
                                _sendMouseScroll(
                                  signal.scrollDelta.dx.round(),
                                  signal.scrollDelta.dy.round(),
                                );
                              }
                            },
                            child: GestureDetector(
                              key: const Key('trackpad-gesture-area'),
                              behavior: HitTestBehavior.opaque,
                              onPanUpdate: _directTouchMode
                                  ? null
                                  : (details) {
                                      if (_pointerCount >= 2) {
                                        _sendMouseScroll(
                                          details.delta.dx.round(),
                                          details.delta.dy.round(),
                                        );
                                      } else {
                                        _sendMouseMove(
                                          details.delta.dx,
                                          details.delta.dy,
                                        );
                                      }
                                    },
                              onTapUp: _directTouchMode
                                  ? (details) => _handleDirectTapAt(
                                        details.localPosition,
                                        containerSize,
                                        button: 'left',
                                      )
                                  : null,
                              onSecondaryTapUp: _directTouchMode
                                  ? (details) => _handleDirectTapAt(
                                        details.localPosition,
                                        containerSize,
                                        button: 'right',
                                      )
                                  : null,
                              onLongPressStart: _directTouchMode
                                  ? (details) {
                                      HapticFeedback.mediumImpact();
                                      _handleDirectTapAt(
                                        details.localPosition,
                                        containerSize,
                                        button: 'right',
                                      );
                                    }
                                  : null,
                              onTap: _directTouchMode ? null : _handleTrackpadTap,
                              onSecondaryTap: _directTouchMode
                                  ? null
                                  : () => _sendMouseClick('right'),
                              onDoubleTap: _directTouchMode
                                  ? null
                                  : () => _sendMouseClick(
                                        'left',
                                        action: 'double_click',
                                      ),
                              onLongPress: _directTouchMode
                                  ? null
                                  : () => _sendMouseClick('right'),
                              child: Container(
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  color: trackpadColor,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: borderColor),
                                ),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (hasFrame) ...[
                                      if (preview != null)
                                        RawImage(image: preview, fit: BoxFit.contain)
                                      else
                                        AccessibleImage.memory(
                                          _streamController.latestFrame!,
                                          semanticLabel: tr(
                                              'Transmissão ao vivo da tela do PC'),
                                          fit: BoxFit.contain,
                                          gaplessPlayback: true,
                                        ),
                                      if (_tapRipplePosition != null)
                                        Positioned(
                                          left: _tapRipplePosition!.dx - 18,
                                          top: _tapRipplePosition!.dy - 18,
                                          child: IgnorePointer(
                                            child: Container(
                                              width: 36,
                                              height: 36,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: amethystAccent.withValues(alpha: 0.4),
                                                border: Border.all(color: amethystAccent, width: 2),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: amethystAccent.withValues(alpha: 0.6),
                                                    blurRadius: 10,
                                                    spreadRadius: 2,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                    ] else ...[
                                      Center(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Padding(
                                            padding: const EdgeInsets.all(8),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (_streamEnabled && _streamController.isPlaying) ...[
                                                  const SizedBox(
                                                    width: 28,
                                                    height: 28,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 2.5,
                                                      color: amethystAccent,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 12),
                                                  Text(
                                                    tr('Aguardando transmissão da tela...'),
                                                    style: TextStyle(
                                                      color: Colors.white.withValues(alpha: 0.6),
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ] else ...[
                                                  Icon(
                                                    Icons.touch_app,
                                                    size: 40,
                                                    color: amethystAccent.withValues(alpha: 0.35),
                                                  ),
                                                  const SizedBox(height: 8),
                                                  Text(
                                                    tr('Trackpad Tátil'),
                                                    style: TextStyle(
                                                      color: Colors.white.withValues(alpha: 0.6),
                                                      fontSize: 14,
                                                      fontWeight: FontWeight.w500,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    tr('Arraste: mover · Toque: esquerdo · Duplo: abrir\n2 dedos: direito · Arraste 2 dedos: rolar'),
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                      color: ensureMinContrast(
                                                        Theme.of(
                                                          context,
                                                        ).colorScheme.onSurfaceVariant,
                                                        trackpadColor,
                                                        minRatio: kWcagMinNormalTextContrast,
                                                      ),
                                                      fontSize: 11,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Indicador de modo e FPS no canto superior direito
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (hasFrame && _streamController.fps > 0)
                            Container(
                              margin: const EdgeInsets.only(right: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFF34D5A0).withValues(alpha: 0.4)),
                              ),
                              child: Text(
                                _streamController.decodePreview
                                    ? tr('{rendered} FPS exib. · {received} receb.', {'rendered': _streamController.renderedFps, 'received': _streamController.fps})
                                    : '${_streamController.fps} FPS',
                                style: const TextStyle(
                                  color: Color(0xFF34D5A0),
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          AccessibleSurface(
                            key: const Key('mode-pill-toggle'),
                            minHeight: 28,
                            toggled: _directTouchMode,
                            semanticLabel: _directTouchMode
                                ? tr('Modo: Toque Direto. Alternar para Trackpad')
                                : tr('Modo: Trackpad. Alternar para Toque Direto'),
                            excludeSemantics: true,
                            borderRadius: BorderRadius.circular(10),
                            focusBackgroundColor: Colors.black,
                            onTap: () {
                              setState(() {
                                _directTouchMode = !_directTouchMode;
                              });
                            },
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 28),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: _directTouchMode
                                      ? const Color(0xFF34D5A0).withValues(alpha: 0.6)
                                      : amethystAccent.withValues(alpha: 0.6),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _directTouchMode ? Icons.touch_app : Icons.mouse,
                                    size: 13,
                                    color: _directTouchMode ? const Color(0xFF34D5A0) : amethystAccent,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _directTouchMode ? tr('Toque Direto') : 'Trackpad',
                                    style: TextStyle(
                                      color: _directTouchMode ? const Color(0xFF34D5A0) : amethystAccent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildScrollActionButton({
    required Key buttonKey,
    required IconData icon,
    required String tooltip,
    required int deltaY,
  }) {
    return GestureDetector(
      onLongPressStart: (_) => _startContinuousScroll(deltaY),
      onLongPressEnd: (_) => _stopContinuousScroll(),
      onLongPressCancel: _stopContinuousScroll,
      child: IconButton.filled(
        key: buttonKey,
        style: IconButton.styleFrom(
          backgroundColor: buttonBg,
          foregroundColor: Colors.white,
          minimumSize: const Size(44, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: borderColor),
          ),
          padding: const EdgeInsets.all(10),
        ),
        tooltip: tooltip,
        icon: Icon(icon, size: 22),
        onPressed: () => _sendMouseScroll(0, deltaY),
      ),
    );
  }

  Widget _buildBottomActions() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: background,
      child: Row(
        children: [
          Expanded(
            child: ElevatedButton(
              key: const Key('left-click-button'),
              style: ElevatedButton.styleFrom(
                backgroundColor: buttonBg,
                foregroundColor: Colors.white,
                side: const BorderSide(color: borderColor),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
              ),
              onPressed: () => _sendMouseClick('left'),
              child: Text(
                tr('Clique Esquerdo'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          ),
          const SizedBox(width: 6),
          _buildScrollActionButton(
            buttonKey: const Key('scroll-up-button'),
            icon: Icons.keyboard_arrow_up,
            tooltip: tr('Rolar para cima'),
            deltaY: _scrollStepDelta,
          ),
          const SizedBox(width: 6),
          IconButton.filled(
            key: const Key('toggle-keyboard-button'),
            style: IconButton.styleFrom(
              backgroundColor: _showKeyboardPanel ? amethystAccent : buttonBg,
              foregroundColor: _showKeyboardPanel ? Colors.black : Colors.white,
              minimumSize: const Size(44, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(color: borderColor),
              ),
              padding: const EdgeInsets.all(12),
            ),
            tooltip: tr('Alternar Teclado'),
            icon: const Icon(Icons.keyboard, size: 20),
            onPressed: () {
              final opening = !_showKeyboardPanel;
              setState(() {
                _showKeyboardPanel = opening;
                if (!opening) {
                  _activeModifiers.clear();
                }
              });
              if (!opening) {
                _keyboardQueue.reset();
                _resetLiveBuffer();
                _textFocusNode.unfocus();
              } else if (_keyboardMode == KeyboardInputMode.live) {
                _resetLiveBuffer();
                _focusLiveInputPostFrame();
              }
            },
          ),
          const SizedBox(width: 6),
          _buildScrollActionButton(
            buttonKey: const Key('scroll-down-button'),
            icon: Icons.keyboard_arrow_down,
            tooltip: tr('Rolar para baixo'),
            deltaY: -_scrollStepDelta,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: ElevatedButton(
              key: const Key('right-click-button'),
              style: ElevatedButton.styleFrom(
                backgroundColor: buttonBg,
                foregroundColor: Colors.white,
                side: const BorderSide(color: borderColor),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
              ),
              onPressed: () => _sendMouseClick('right'),
              child: Text(
                tr('Clique Direito'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShortcutGroup({
    required String title,
    required List<Widget> chips,
    required bool wrapShortcuts,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ),
        if (wrapShortcuts)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: chips,
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: chips
                  .map((chip) => Padding(padding: const EdgeInsets.only(right: 6), child: chip))
                  .toList(),
            ),
          ),
      ],
    );
  }

  List<Widget> _buildShortcutChips(List<_ShortcutItem> items) {
    return items.map((item) {
      return ActionChip(
        key: Key('shortcut-${item.key}'),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
        backgroundColor: buttonBg,
        side: const BorderSide(color: borderColor),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        label: Text(
          item.label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        onPressed: () => _handleShortcutTap(item.key),
      );
    }).toList();
  }

  Widget _buildKeyboardPanel({bool wrapShortcuts = false}) {
    if (!_showKeyboardPanel) return const SizedBox.shrink();

    final modifierChips = _modifierOrder.map((modifier) {
      final selected = _activeModifiers.contains(modifier);
      return FilterChip(
        key: Key('modifier-$modifier'),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
        showCheckmark: false,
        selected: selected,
        backgroundColor: buttonBg,
        selectedColor: amethystAccent.withValues(alpha: 0.25),
        side: BorderSide(color: selected ? amethystAccent : borderColor),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        label: Text(
          modifier,
          style: TextStyle(
            color: selected ? amethystAccent : Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        onSelected: (isSelected) {
          setState(() {
            if (isSelected) {
              _activeModifiers.add(modifier);
            } else {
              _activeModifiers.remove(modifier);
            }
          });
        },
      );
    }).toList();

    return Container(
      decoration: const BoxDecoration(
        color: surface,
        border: Border(top: BorderSide(color: borderColor)),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ChoiceChip(
                key: const Key('keyboard-mode-live'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                showCheckmark: false,
                selected: _keyboardMode == KeyboardInputMode.live,
                backgroundColor: buttonBg,
                selectedColor: amethystAccent.withValues(alpha: 0.25),
                side: BorderSide(
                  color: _keyboardMode == KeyboardInputMode.live
                      ? amethystAccent
                      : borderColor,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                avatar: Icon(
                  Icons.bolt,
                  size: 14,
                  color: _keyboardMode == KeyboardInputMode.live
                      ? amethystAccent
                      : Colors.white70,
                ),
                label: Text(
                  tr('Ao vivo'),
                  style: TextStyle(
                    color: _keyboardMode == KeyboardInputMode.live
                        ? amethystAccent
                        : Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onSelected: (_) => _setKeyboardMode(KeyboardInputMode.live),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                key: const Key('keyboard-mode-compose'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                showCheckmark: false,
                selected: _keyboardMode == KeyboardInputMode.compose,
                backgroundColor: buttonBg,
                selectedColor: amethystAccent.withValues(alpha: 0.25),
                side: BorderSide(
                  color: _keyboardMode == KeyboardInputMode.compose
                      ? amethystAccent
                      : borderColor,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                avatar: Icon(
                  Icons.edit_note,
                  size: 14,
                  color: _keyboardMode == KeyboardInputMode.compose
                      ? amethystAccent
                      : Colors.white70,
                ),
                label: Text(
                  tr('Compor'),
                  style: TextStyle(
                    color: _keyboardMode == KeyboardInputMode.compose
                        ? amethystAccent
                        : Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onSelected: (_) => _setKeyboardMode(KeyboardInputMode.compose),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_keyboardMode == KeyboardInputMode.live)
            Stack(
              alignment: Alignment.centerLeft,
              children: [
                TextField(
                  key: const Key('live-text-input'),
                  controller: _liveTextController,
                  focusNode: _textFocusNode,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  maxLines: 1,
                  textInputAction: TextInputAction.send,
                  onChanged: _handleLiveTextChanged,
                  onEditingComplete: () {},
                  onSubmitted: (_) => _handleLiveEnter(),
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.bolt, size: 18, color: amethystAccent),
                    prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    filled: true,
                    fillColor: trackpadColor,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: borderColor),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: borderColor),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: amethystAccent),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _liveTextController,
                      builder: (context, value, _) {
                        if (value.text != _liveSentinel) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(left: 38, right: 12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              tr('Digite aqui — enviado em tempo real ao PC...'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('remote-text-input'),
                    controller: _textController,
                    focusNode: _textFocusNode,
                    maxLength: 500,
                    maxLines: 2,
                    minLines: 1,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: tr('Digite o texto para enviar ao PC...'),
                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                      filled: true,
                      fillColor: trackpadColor,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      counterStyle: const TextStyle(color: Colors.white38, fontSize: 11),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: borderColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: borderColor),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: amethystAccent),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  key: const Key('send-text-button'),
                  style: IconButton.styleFrom(
                    backgroundColor: amethystAccent,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.all(12),
                  ),
                  tooltip: tr('Enviar texto'),
                  icon: const Icon(Icons.send, size: 18),
                  onPressed: _sendText,
                ),
              ],
            ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Modificadores'),
            chips: modifierChips,
            wrapShortcuts: wrapShortcuts,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Atalhos'),
            chips: _buildShortcutChips(_commonShortcuts),
            wrapShortcuts: wrapShortcuts,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Setas'),
            chips: _buildShortcutChips(_arrowShortcuts),
            wrapShortcuts: wrapShortcuts,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Navegação'),
            chips: _buildShortcutChips(_navigationShortcuts),
            wrapShortcuts: wrapShortcuts,
          ),
          const SizedBox(height: 8),
          _buildShortcutGroup(
            title: tr('Teclas F1-F12'),
            chips: _buildShortcutChips(_functionShortcuts),
            wrapShortcuts: wrapShortcuts,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: surface,
        elevation: 0,
        titleSpacing: 8,
        title: Text(
          tr('Trackpad & Teclado'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        actions: [
          if (_streamEnabled)
            PopupMenuButton<StreamQualityPreset>(
              tooltip: tr('Qualidade do vídeo'),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.tune, size: 20),
              initialValue: _streamController.preset,
              onSelected: (preset) {
                if (preset == _streamController.preset) return;
                _streamController.setPreset(preset);
                if (_status == RemoteInputStatus.connected) _startStream();
              },
              itemBuilder: (_) => [
                for (final preset in StreamQualityPreset.values)
                  PopupMenuItem(value: preset, child: Text(tr(preset.label))),
              ],
            ),
          IconButton(
            key: const Key('toggle-stream-button'),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            tooltip: _streamEnabled ? tr('Pausar vídeo') : tr('Transmitir vídeo'),
            icon: Icon(
              _streamEnabled ? Icons.videocam : Icons.videocam_off,
              color: _streamEnabled ? const Color(0xFF34D5A0) : Colors.white60,
              size: 20,
            ),
            onPressed: () {
              setState(() {
                _streamEnabled = !_streamEnabled;
                if (_streamEnabled) {
                  _startStream();
                } else {
                  _streamController.stop();
                }
              });
            },
          ),
          IconButton(
            key: const Key('toggle-input-mode-button'),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            tooltip: _directTouchMode ? tr('Mudar para Trackpad') : tr('Mudar para Toque Direto'),
            icon: Icon(
              _directTouchMode ? Icons.touch_app : Icons.mouse,
              color: _directTouchMode ? const Color(0xFF34D5A0) : amethystAccent,
              size: 20,
            ),
            onPressed: () {
              setState(() {
                _directTouchMode = !_directTouchMode;
              });
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4.0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: _buildPcSelector(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: Center(child: _buildStatusBadge()),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final sideKeyboard = _showKeyboardPanel &&
                (constraints.maxWidth >= 600 || constraints.maxHeight < 300);
            final trackpad = Column(
              children: [
                if (_shouldShowStatusBanner)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.32),
                    child: SingleChildScrollView(child: _buildErrorBanner()),
                  ),
                _buildTrackpadArea(),
                if (!sideKeyboard && _showKeyboardPanel)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.45),
                    child: SingleChildScrollView(child: _buildKeyboardPanel()),
                  ),
                if (constraints.maxHeight >= 100) _buildBottomActions(),
              ],
            );
            if (!sideKeyboard) return trackpad;

            return Row(
              children: [
                Expanded(child: trackpad),
                SizedBox(
                  width: (constraints.maxWidth * 0.42).clamp(0.0, 360.0),
                  child: SingleChildScrollView(
                    child: _buildKeyboardPanel(wrapShortcuts: constraints.maxHeight >= 360),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
