import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Ações suportadas por atalhos do launcher Android e toques em notificações.
enum AndroidShortcutAction {
  statusPc,
  captureScreen,
  workMode,
  wakeOnLan,
  openActions,
  openAudio,
  wolSetup,
  deckButton,
}

/// Requisição parseada a partir de uma URI de atalho (`command://shortcut/...`).
class AndroidShortcutRequest {
  const AndroidShortcutRequest({
    required this.action,
    required this.rawUri,
    this.routineId,
    this.profileId,
    this.buttonId,
  });

  final AndroidShortcutAction action;
  final String rawUri;
  final String? routineId;
  final String? profileId;
  final String? buttonId;

  @override
  bool operator ==(Object other) =>
      other is AndroidShortcutRequest &&
      other.action == action &&
      other.rawUri == rawUri &&
      other.routineId == routineId &&
      other.profileId == profileId &&
      other.buttonId == buttonId;

  @override
  int get hashCode =>
      Object.hash(action, rawUri, routineId, profileId, buttonId);

  @override
  String toString() =>
      'AndroidShortcutRequest(action: $action, routineId: $routineId, profileId: $profileId, buttonId: $buttonId, rawUri: $rawUri)';
}

/// Faz o parsing de URIs `command://shortcut/<ação>` ou `command://notification/<destino>`.
/// Retorna `null` para URIs vazias, desconhecidas ou malformadas.
AndroidShortcutRequest? parseShortcutUri(String? rawUri) {
  if (rawUri == null) return null;
  final trimmed = rawUri.trim();
  if (trimmed.isEmpty) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;

  // Aceita esquema `command://shortcut/<id>` ou `command://notification/<destino>`
  // e também o identificador puro (`status_pc`, `capture_screen`, `work_mode`, `wake_on_lan`, `wol_setup`, `deck_button`).
  String? actionSlug;
  String? routineId;
  String? profileId;
  String? buttonId;

  if (uri.hasScheme) {
    if (uri.scheme.toLowerCase() != 'command') return null;
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();

    if (host == 'shortcut' || host == 'action') {
      actionSlug = segments.isNotEmpty ? segments.first.toLowerCase() : null;
    } else if (host == 'notification') {
      final target = segments.isNotEmpty
          ? segments.first.toLowerCase()
          : 'status';
      actionSlug = switch (target) {
        'status' || 'status_pc' => 'status_pc',
        'actions' => 'open_actions',
        'audio' => 'open_audio',
        'wol_setup' => 'wol_setup',
        'deck_button' => 'deck_button',
        _ => null,
      };
    } else if (host == 'status_pc' ||
        host == 'capture_screen' ||
        host == 'work_mode' ||
        host == 'wake_on_lan' ||
        host == 'wol_setup' ||
        host == 'open_actions' ||
        host == 'open_audio' ||
        host == 'deck_button') {
      actionSlug = host;
    }
    routineId = uri.queryParameters['routineId']?.trim();
    if (routineId != null && routineId.isEmpty) routineId = null;
    profileId = uri.queryParameters['profileId']?.trim();
    if (profileId != null && profileId.isEmpty) profileId = null;
    buttonId = uri.queryParameters['buttonId']?.trim();
    if (buttonId != null && buttonId.isEmpty) buttonId = null;
  } else {
    actionSlug = trimmed.toLowerCase();
  }

  final action = switch (actionSlug) {
    'status_pc' || 'status' => AndroidShortcutAction.statusPc,
    'capture_screen' || 'screenshot' => AndroidShortcutAction.captureScreen,
    'work_mode' || 'routine' => AndroidShortcutAction.workMode,
    'wake_on_lan' || 'wol' => AndroidShortcutAction.wakeOnLan,
    'open_actions' || 'actions' => AndroidShortcutAction.openActions,
    'open_audio' || 'audio' => AndroidShortcutAction.openAudio,
    'wol_setup' => AndroidShortcutAction.wolSetup,
    'deck_button' => AndroidShortcutAction.deckButton,
    _ => null,
  };

  if (action == null) return null;

  return AndroidShortcutRequest(
    action: action,
    rawUri: trimmed,
    routineId: routineId,
    profileId: profileId,
    buttonId: buttonId,
  );
}

/// Ponte de canal de plataforma (`command/android_shortcuts`) entre `MainActivity.kt` e Flutter.
class AndroidShortcutService {
  AndroidShortcutService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'command/android_shortcuts';
  static final AndroidShortcutService instance = AndroidShortcutService();

  final MethodChannel _channel;
  final _controller = StreamController<AndroidShortcutRequest>.broadcast();
  bool _listening = false;

  Stream<AndroidShortcutRequest> get requests => _controller.stream;

  /// Inicia o listener de intents recebidos em tempo de execução (`onNewIntent`).
  void startListening() {
    if (_listening) return;
    _listening = true;
    if (kIsWeb || !Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShortcut') {
        final raw = call.arguments as String?;
        emitUri(raw);
      }
    });
  }

  /// Consome o atalho pendente caso o app tenha sido aberto a frio por um `ACTION_VIEW`.
  Future<AndroidShortcutRequest?> consumeInitialShortcut() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<String>('consumeInitialShortcut');
      return parseShortcutUri(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Emite manualmente uma URI (usado por toques em notificações e testes).
  AndroidShortcutRequest? emitUri(String? rawUri) {
    final parsed = parseShortcutUri(rawUri);
    if (parsed != null && !_controller.isClosed) {
      _controller.add(parsed);
    }
    return parsed;
  }

  void stopListening() {
    if (!_listening) return;
    _listening = false;
    if (!kIsWeb && Platform.isAndroid) {
      _channel.setMethodCallHandler(null);
    }
  }
}
