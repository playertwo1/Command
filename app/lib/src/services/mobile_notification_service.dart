import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Ação exibida em uma notificação Android (ex.: controles de mídia).
class NotificationActionItem {
  const NotificationActionItem({
    required this.id,
    required this.title,
    this.showsUserInterface = false,
    this.cancelNotification = false,
  });

  final String id;
  final String title;
  final bool showsUserInterface;
  final bool cancelNotification;
}

/// Adaptador de plataforma para notificações locais (permite testes isolados sem plugin nativo).
abstract class NotificationPlatformAdapter {
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload)
    onNotificationAction,
  });

  /// Solicita permissão `POST_NOTIFICATIONS` no Android 13+ (retorna false se negada/indisponível).
  Future<bool> requestPermission();

  Future<void> show({
    required int id,
    required String channelId,
    required String channelName,
    required String channelDescription,
    required String title,
    required String body,
    bool highImportance = false,
    String? payload,
    bool ongoing = false,
    bool silent = false,
    List<NotificationActionItem> actions = const [],
  });

  Future<void> cancel(int id);
}

/// Implementação real baseada em `flutter_local_notifications`.
class FlutterLocalNotificationsAdapter implements NotificationPlatformAdapter {
  FlutterLocalNotificationsAdapter([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  bool get _isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload)
    onNotificationAction,
  }) async {
    if (_initialized || !_isSupportedPlatform) return;
    try {
      const androidSettings = AndroidInitializationSettings(
        '@mipmap/ic_launcher',
      );
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const settings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
      );
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final actionId = response.actionId;
          if (actionId != null && actionId.isNotEmpty) {
            onNotificationAction(actionId, response.payload);
          } else {
            onNotificationTap(response.payload);
          }
        },
      );
      _initialized = true;
    } on MissingPluginException {
      // Ambiente sem plugin nativo (ex.: testes ou desktop).
    } on PlatformException {
      // Degrada sem falhar o fluxo principal.
    } catch (_) {
      // Degrada silenciosamente.
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (!_isSupportedPlatform) return false;
    try {
      if (Platform.isAndroid) {
        final androidPlugin = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        if (androidPlugin == null) return false;
        final granted = await androidPlugin.requestNotificationsPermission();
        return granted ?? true;
      }
      if (Platform.isIOS) {
        final iosPlugin = _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >();
        final granted = await iosPlugin?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        return granted ?? false;
      }
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
    return false;
  }

  @override
  Future<void> show({
    required int id,
    required String channelId,
    required String channelName,
    required String channelDescription,
    required String title,
    required String body,
    bool highImportance = false,
    String? payload,
    bool ongoing = false,
    bool silent = false,
    List<NotificationActionItem> actions = const [],
  }) async {
    if (!_isSupportedPlatform) return;
    try {
      final androidDetails = AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: silent
            ? Importance.low
            : highImportance
            ? Importance.high
            : Importance.defaultImportance,
        priority: silent
            ? Priority.low
            : highImportance
            ? Priority.high
            : Priority.defaultPriority,
        ongoing: ongoing,
        autoCancel: !ongoing,
        onlyAlertOnce: ongoing || silent,
        silent: silent,
        playSound: !silent,
        enableVibration: !silent && highImportance,
        actions: [
          for (final action in actions)
            AndroidNotificationAction(
              action.id,
              action.title,
              showsUserInterface: action.showsUserInterface,
              cancelNotification: action.cancelNotification,
            ),
        ],
      );
      const iosDetails = DarwinNotificationDetails();
      await _plugin.show(
        id,
        title,
        body,
        NotificationDetails(android: androidDetails, iOS: iosDetails),
        payload: payload,
      );
    } on MissingPluginException {
      // Sem plugin nativo.
    } on PlatformException {
      // Degrada sem derrubar o app (ex.: permissão negada no Android 13+).
    } catch (_) {}
  }

  @override
  Future<void> cancel(int id) async {
    if (!_isSupportedPlatform) return;
    try {
      await _plugin.cancel(id);
    } catch (_) {}
  }
}

/// Serviço de notificações locais com sanitização defensiva de privacidade (Onda v0.6 - W2 / Regra 4).
class MobileNotificationService {
  static final MobileNotificationService instance = MobileNotificationService();

  MobileNotificationService({NotificationPlatformAdapter? adapter})
    : _adapter = adapter ?? FlutterLocalNotificationsAdapter();

  final NotificationPlatformAdapter _adapter;

  bool notificationsEnabled = true;
  bool permissionGranted = true;
  bool _initialized = false;
  int _nextId = 1000;

  final List<Map<String, String>> dispatchedNotifications = [];

  static const String channelCriticalAlerts = 'command_critical_alerts';
  static const String channelTransferJobs = 'command_transfer_jobs';
  static const String channelMediaControls = 'command_media_controls';

  static const int mediaNotificationId = 4001;

  static const String mediaActionPrevious = 'media_previous';
  static const String mediaActionPlayPause = 'media_play_pause';
  static const String mediaActionNext = 'media_next';

  static const String sharePushActionDownload = 'share_push_download';
  static const String sharePushActionOpenUrl = 'share_push_open_url';
  static const String sharePushActionCopyUrl = 'share_push_copy_url';

  static const String sharePushPayloadPrefix = 'command://share-push/';
  static const String statusTapPayload = 'command://notification/status';
  static const String actionsTapPayload = 'command://notification/actions';
  static const String audioTapPayload = 'command://notification/audio';
  static const String wolSetupPayload = 'command://shortcut/wol_setup';
  static const String workModeTapPayload = 'command://shortcut/work_mode';
  static const String deckButtonTapPayload = 'command://shortcut/deck_button';

  /// Constrói a URI de deep-link `command://shortcut/work_mode` com `routineId` opcional codificado.
  static String workModePayload({String? routineId}) {
    final trimmed = routineId?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return workModeTapPayload;
    }
    return Uri(
      scheme: 'command',
      host: 'shortcut',
      path: '/work_mode',
      queryParameters: {'routineId': trimmed},
    ).toString();
  }

  /// Constrói a URI de deep-link `command://shortcut/deck_button` com `profileId` e `buttonId`.
  static String deckButtonPayload({
    required String profileId,
    required String buttonId,
  }) {
    final trimmedProfile = profileId.trim();
    final trimmedButton = buttonId.trim();
    if (trimmedProfile.isEmpty || trimmedButton.isEmpty) {
      return deckButtonTapPayload;
    }
    return Uri(
      scheme: 'command',
      host: 'shortcut',
      path: '/deck_button',
      queryParameters: {'profileId': trimmedProfile, 'buttonId': trimmedButton},
    ).toString();
  }

  final Map<String, SharePushPayload> _sharePushes = {};

  void Function(String? payload)? onNotificationTap;
  void Function(String command)? onMediaAction;
  void Function(String actionId, String? payload)? onSharePushAction;

  /// Inicializa o plugin nativo e solicita permissão no Android 13+ quando apropriado.
  Future<bool> initialize({bool requestPermission = true}) async {
    if (!_initialized) {
      await _adapter.initialize(
        onNotificationTap: (payload) {
          onNotificationTap?.call(payload);
        },
        onNotificationAction: (actionId, payload) {
          final command = _mediaCommandForActionId(actionId);
          if (command != null) {
            onMediaAction?.call(command);
          } else if (_isSharePushAction(actionId)) {
            onSharePushAction?.call(actionId, payload);
          } else {
            onNotificationTap?.call(payload);
          }
        },
      );
      _initialized = true;
    }
    if (requestPermission) {
      return requestNotificationPermission();
    }
    return permissionGranted;
  }

  static bool _isSharePushAction(String actionId) =>
      actionId == sharePushActionDownload ||
      actionId == sharePushActionOpenUrl ||
      actionId == sharePushActionCopyUrl;

  void registerSharePush(SharePushPayload push) {
    if (push.pushId.isEmpty) return;
    _sharePushes[push.pushId] = push;
    if (_sharePushes.length > 64) {
      _sharePushes.remove(_sharePushes.keys.first);
    }
  }

  SharePushPayload? getSharePush(String pushId) => _sharePushes[pushId];

  static String sharePushPayloadUri(SharePushPayload push) =>
      '$sharePushPayloadPrefix${push.kind}/${push.pushId}';

  static String? parseSharePushIdFromPayload(String? payload) {
    if (payload == null || !payload.startsWith(sharePushPayloadPrefix)) {
      return null;
    }
    final rest = payload.substring(sharePushPayloadPrefix.length);
    final slash = rest.indexOf('/');
    if (slash < 0 || slash >= rest.length - 1) return null;
    final id = rest.substring(slash + 1).trim();
    return id.isEmpty ? null : id;
  }

  /// Solicita a permissão `POST_NOTIFICATIONS` no Android 13+ e degrada de forma segura se negada.
  Future<bool> requestNotificationPermission() async {
    try {
      permissionGranted = await _adapter.requestPermission();
    } catch (_) {
      permissionGranted = false;
    }
    return permissionGranted;
  }

  static String? _mediaCommandForActionId(String actionId) =>
      switch (actionId) {
        mediaActionPrevious => 'previous',
        mediaActionPlayPause => 'play_pause',
        mediaActionNext => 'next',
        _ => null,
      };

  /// Sanitiza dados privados (caminhos de usuário, IPs privados e tokens) antes de exibir em notificações.
  static String sanitizeNotificationText(String input) {
    if (input.isEmpty) return input;

    String sanitized = input;

    // 1. Mascara caminhos de usuários do Windows (C:\Users\<nome>\...)
    sanitized = sanitized.replaceAllMapped(
      RegExp(r'[A-Za-z]:\\Users\\[^\s\\]+', caseSensitive: false),
      (m) => r'C:\Users\***',
    );

    // 2. Mascara IPs privados 192.168.x.y
    sanitized = sanitized.replaceAllMapped(
      RegExp(r'\b192\.168\.\d{1,3}\.\d{1,3}\b'),
      (m) => '192.168.*.***',
    );

    // 3. Mascara IPs privados 10.x.y.z
    sanitized = sanitized.replaceAllMapped(
      RegExp(r'\b10\.\d{1,3}\.\d{1,3}\.\d{1,3}\b'),
      (m) => '10.*.*.***',
    );

    // 4. Mascara IPs privados 172.16.x.y - 172.31.x.y
    sanitized = sanitized.replaceAllMapped(
      RegExp(r'\b172\.(1[6-9]|2\d|3[0-1])\.\d{1,3}\.\d{1,3}\b'),
      (m) => '172.*.*.***',
    );

    // 5. Mascara tokens, chaves ou senhas
    sanitized = sanitized.replaceAllMapped(
      RegExp(
        r'(key|token|password|secret|bearer)\s*[:=]\s*[^\s,]+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}=***',
    );

    return sanitized;
  }

  /// Dispara notificação de alerta crítico (temperatura, recursos) sanitizada.
  void notifyCriticalAlert({required String title, required String message}) {
    if (!notificationsEnabled) return;

    final safeTitle = sanitizeNotificationText(title);
    final safeMessage = sanitizeNotificationText(message);

    dispatchedNotifications.add({
      'channel': channelCriticalAlerts,
      'title': safeTitle,
      'message': safeMessage,
      'timestamp': DateTime.now().toIso8601String(),
    });

    if (!permissionGranted) return;
    unawaited(
      _dispatchOsNotification(
        id: _nextId++,
        channelId: channelCriticalAlerts,
        channelName: tr('Alertas Críticos do PC'),
        channelDescription: tr(
          'Alertas de temperatura, CPU, RAM, disco e bateria do PC.',
        ),
        title: safeTitle,
        body: safeMessage,
        highImportance: true,
        payload: statusTapPayload,
      ),
    );
  }

  /// Dispara notificação de conclusão de transferência de arquivo ou rotina.
  void notifyJobCompleted({
    required String title,
    required String message,
    String? payload,
  }) {
    if (!notificationsEnabled) return;

    final safeTitle = sanitizeNotificationText(title);
    final safeMessage = sanitizeNotificationText(message);
    final effectivePayload = (payload != null && payload.trim().isNotEmpty)
        ? payload.trim()
        : statusTapPayload;

    dispatchedNotifications.add({
      'channel': channelTransferJobs,
      'title': safeTitle,
      'message': safeMessage,
      'payload': effectivePayload,
      'timestamp': DateTime.now().toIso8601String(),
    });

    if (!permissionGranted) return;
    unawaited(
      _dispatchOsNotification(
        id: _nextId++,
        channelId: channelTransferJobs,
        channelName: tr('Transferências e Ações'),
        channelDescription: tr(
          'Conclusão de transferências de arquivos, rotinas e ações rápidas.',
        ),
        title: safeTitle,
        body: safeMessage,
        highImportance: false,
        payload: effectivePayload,
      ),
    );
  }

  /// Dispara notificação acionável para arquivo ou link enviado do PC para o celular.
  /// Sanitiza todos os textos e rejeita links fora dos esquemas http/https.
  bool notifySharePush(SharePushPayload push) {
    if (!notificationsEnabled) return false;
    if (push.pushId.isEmpty) return false;

    final host = push.senderHost.trim().isNotEmpty
        ? push.senderHost.trim()
        : 'PC';
    final payloadUri = sharePushPayloadUri(push);

    late final String rawTitle;
    late final String rawBody;
    late final List<NotificationActionItem> actions;

    if (push.isFile) {
      final name = (push.fileName ?? '').trim();
      if (name.isEmpty || (push.token ?? '').trim().isEmpty) return false;
      rawTitle = tr('Arquivo recebido de {host}', {'host': host});
      rawBody = push.sizeBytes != null ? '$name (${push.formattedSize})' : name;
      actions = [
        NotificationActionItem(
          id: sharePushActionDownload,
          title: tr('Baixar'),
          showsUserInterface: true,
          cancelNotification: true,
        ),
      ];
    } else if (push.isFileBatch) {
      if (push.files.isEmpty ||
          push.files.any(
            (f) => f.fileName.trim().isEmpty || f.token.trim().isEmpty,
          )) {
        return false;
      }
      final count = push.files.length;
      final previewNames = push.files
          .map((f) => f.fileName.trim())
          .take(2)
          .join(', ');
      final extra = count > 2 ? ' +${count - 2}' : '';
      rawTitle = tr('{count} arquivos recebidos de {host}', {
        'count': '$count',
        'host': host,
      });
      rawBody = '$previewNames$extra (${push.formattedSize})';
      actions = [
        NotificationActionItem(
          id: sharePushActionDownload,
          title: tr('Baixar todos'),
          showsUserInterface: true,
          cancelNotification: true,
        ),
      ];
    } else if (push.isUrl) {
      if (!push.hasValidHttpUrl) return false;
      rawTitle = tr('Link recebido de {host}', {'host': host});
      rawBody = push.url!.trim();
      actions = [
        NotificationActionItem(
          id: sharePushActionOpenUrl,
          title: tr('Abrir'),
          showsUserInterface: true,
          cancelNotification: true,
        ),
        NotificationActionItem(
          id: sharePushActionCopyUrl,
          title: tr('Copiar'),
          showsUserInterface: false,
          cancelNotification: true,
        ),
      ];
    } else {
      return false;
    }

    registerSharePush(push);

    final safeTitle = sanitizeNotificationText(rawTitle);
    final safeBody = sanitizeNotificationText(rawBody);

    dispatchedNotifications.add({
      'channel': channelTransferJobs,
      'title': safeTitle,
      'message': safeBody,
      'payload': payloadUri,
      'kind': push.kind,
      'pushId': push.pushId,
      'timestamp': DateTime.now().toIso8601String(),
    });

    if (!permissionGranted) return true;
    unawaited(
      _dispatchOsNotification(
        id: _nextId++,
        channelId: channelTransferJobs,
        channelName: tr('Transferências e Ações'),
        channelDescription: tr(
          'Conclusão de transferências de arquivos, rotinas e ações rápidas.',
        ),
        title: safeTitle,
        body: safeBody,
        highImportance: true,
        payload: payloadUri,
        actions: actions,
      ),
    );
    return true;
  }

  /// Exibe ou atualiza a notificação de controles de mídia do PC enquanto o SignalR estiver conectado.
  Future<void> showMediaControlsNotification({
    required String title,
    String? artist,
    required bool isPlaying,
    bool canGoPrevious = true,
    bool canPlayPause = true,
    bool canGoNext = true,
  }) async {
    if (!notificationsEnabled || !permissionGranted) return;

    final safeTitle = sanitizeNotificationText(
      title.trim().isEmpty ? tr('Mídia no PC') : title.trim(),
    );
    final rawSubtitle = artist != null && artist.trim().isNotEmpty
        ? artist.trim()
        : (isPlaying ? tr('Reproduzindo no PC') : tr('Pausado no PC'));
    final safeBody = sanitizeNotificationText(rawSubtitle);

    final actions = <NotificationActionItem>[
      if (canGoPrevious)
        NotificationActionItem(id: mediaActionPrevious, title: tr('Anterior')),
      if (canPlayPause)
        NotificationActionItem(
          id: mediaActionPlayPause,
          title: isPlaying ? tr('Pausar') : tr('Reproduzir'),
        ),
      if (canGoNext)
        NotificationActionItem(id: mediaActionNext, title: tr('Próxima')),
    ];

    await _dispatchOsNotification(
      id: mediaNotificationId,
      channelId: channelMediaControls,
      channelName: tr('Controles de Mídia do PC'),
      channelDescription: tr(
        'Controles de reprodução da mídia ativa no PC conectado.',
      ),
      title: safeTitle,
      body: safeBody,
      highImportance: false,
      ongoing: true,
      silent: true,
      payload: audioTapPayload,
      actions: actions,
    );
  }

  /// Remove a notificação de controles de mídia (ao desconectar SignalR ou encerrar reprodução).
  Future<void> cancelMediaControlsNotification() async {
    try {
      await _adapter.cancel(mediaNotificationId);
    } catch (_) {}
  }

  Future<void> _dispatchOsNotification({
    required int id,
    required String channelId,
    required String channelName,
    required String channelDescription,
    required String title,
    required String body,
    required bool highImportance,
    String? payload,
    bool ongoing = false,
    bool silent = false,
    List<NotificationActionItem> actions = const [],
  }) async {
    try {
      if (!_initialized) {
        await initialize(requestPermission: false);
      }
      await _adapter.show(
        id: id,
        channelId: channelId,
        channelName: channelName,
        channelDescription: channelDescription,
        title: title,
        body: body,
        highImportance: highImportance,
        payload: payload,
        ongoing: ongoing,
        silent: silent,
        actions: actions,
      );
    } catch (_) {
      // Notificação OS nunca pode quebrar o fluxo principal do app.
    }
  }

  /// Limpa histórico de notificações em memória.
  void clearHistory() {
    dispatchedNotifications.clear();
  }
}
