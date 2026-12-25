import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/routines/routine_shortcut_store.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/call_audio_service.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Resultado de uma ação rápida disparada em segundo plano (widget ou Quick Settings tile).
class BackgroundActionResult {
  const BackgroundActionResult({
    required this.ok,
    required this.message,
    this.requiresForeground = false,
    this.routineId,
    this.errorCode,
    this.launchUri,
  });

  final bool ok;
  final String message;
  final bool requiresForeground;
  final String? routineId;
  final String? errorCode;
  final String? launchUri;

  Map<String, dynamic> toMap() => {
    'ok': ok,
    'message': message,
    'requiresForeground': requiresForeground,
    if (routineId != null) 'routineId': routineId,
    if (errorCode != null) 'errorCode': errorCode,
    if (launchUri != null) 'launchUri': launchUri,
  };
}

/// Executor de ações em segundo plano reutilizando `PcStore`, `CommandClient` e `WakeOnLanService`.
class BackgroundActionExecutor {
  BackgroundActionExecutor({
    Future<SavedPc?> Function()? loadCurrentPc,
    CommandClient Function(SavedPc pc)? clientFactory,
    WakePacketSender? wakeSender,
    MobileNotificationService? notificationService,
    Future<String?> Function(String pcId)? loadBoundRoutineId,
    Future<bool> Function()? isPinGuardEnabled,
  }) : _loadCurrentPc = loadCurrentPc ?? PcStore.current,
       _clientFactory = clientFactory ?? _defaultClientFactory,
       _wakeSender = wakeSender,
       _notificationService =
           notificationService ?? MobileNotificationService.instance,
       _loadBoundRoutineId = loadBoundRoutineId ?? _defaultLoadBoundRoutineId,
       _isPinGuardEnabled = isPinGuardEnabled ?? _defaultIsPinGuardEnabled;

  final Future<SavedPc?> Function() _loadCurrentPc;
  final CommandClient Function(SavedPc pc) _clientFactory;
  final WakePacketSender? _wakeSender;
  final MobileNotificationService _notificationService;
  final Future<String?> Function(String pcId) _loadBoundRoutineId;
  final Future<bool> Function() _isPinGuardEnabled;

  static CommandClient _defaultClientFactory(SavedPc pc) =>
      createCommandClientForPc(pc);

  static Future<String?> _defaultLoadBoundRoutineId(String pcId) =>
      RoutineShortcutStore.getBoundRoutineId(pcId: pcId);

  static Future<bool> _defaultIsPinGuardEnabled() async {
    if (BiometricGuardService.instance.isGuardEnabled) {
      return true;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(BiometricGuardService.enabledPrefKey) ?? false;
    } catch (_) {
      // Fail-closed se não for possível ler o estado do PIN em segundo plano.
      return true;
    }
  }

  /// Executa a ação solicitada (`wake_on_lan`, `capture_screen`, `work_mode` / `routine`, `deck_button`, `send_clipboard`).
  Future<BackgroundActionResult> execute(
    String action, {
    String? routineId,
    String? profileId,
    String? buttonId,
    String? clipboardText,
    Uint8List? clipboardImageBytes,
    String? clipboardImageMimeType,
    bool suppressForegroundNotification = false,
  }) async {
    final normalized = action.trim().toLowerCase();
    final pc = await _loadCurrentPc();

    if (pc == null) {
      final msg = tr('Nenhum PC pareado. Abra o Command para parear seu PC.');
      _notificationService.notifyJobCompleted(
        title: tr('Command — Ação rápida'),
        message: msg,
        payload: MobileNotificationService.statusTapPayload,
      );
      return BackgroundActionResult(
        ok: false,
        message: msg,
        errorCode: 'no_pc_paired',
      );
    }

    try {
      switch (normalized) {
        case 'wake_on_lan':
        case 'wol':
          return await _executeWakeOnLan(pc);
        case 'capture_screen':
        case 'screenshot':
          return await _executeCaptureScreen(pc);
        case 'work_mode':
        case 'routine':
          return await _executeWorkModeRoutine(
            pc,
            routineId: routineId,
            suppressForegroundNotification: suppressForegroundNotification,
          );
        case 'deck_button':
          return await _executeDeckButton(
            pc,
            profileId: profileId,
            buttonId: buttonId,
            suppressForegroundNotification: suppressForegroundNotification,
          );
        case 'send_clipboard':
          return await _executeSendClipboard(
            pc,
            clipboardText: clipboardText,
            clipboardImageBytes: clipboardImageBytes,
            clipboardImageMimeType: clipboardImageMimeType,
          );
        default:
          final msg = tr('Ação desconhecida: {action}', {'action': normalized});
          return BackgroundActionResult(ok: false, message: msg);
      }
    } catch (e) {
      final safeErr = MobileNotificationService.sanitizeNotificationText(
        tr('Não foi possível concluir a ação em {name}.', {'name': pc.name}),
      );
      _notificationService.notifyJobCompleted(
        title: 'Command — ${pc.name}',
        message: safeErr,
        payload: MobileNotificationService.statusTapPayload,
      );
      return BackgroundActionResult(ok: false, message: safeErr);
    }
  }

  Future<BackgroundActionResult> _executeSendClipboard(
    SavedPc pc, {
    String? clipboardText,
    Uint8List? clipboardImageBytes,
    String? clipboardImageMimeType,
  }) async {
    if (clipboardImageBytes != null && clipboardImageBytes.isNotEmpty) {
      final normalizedMime = normalizeAllowedClipboardImageMimeType(
        clipboardImageMimeType ?? 'image/png',
      );
      if (normalizedMime == null) {
        return BackgroundActionResult(
          ok: false,
          message: tr(
            'Formato de imagem da área de transferência não suportado.',
          ),
          errorCode: 'clipboard_image_unsupported',
        );
      }
      if (clipboardImageBytes.length > kMaxClipboardImageBytes) {
        return BackgroundActionResult(
          ok: false,
          message: tr('A imagem excede o limite de 10 MiB.'),
          errorCode: 'clipboard_too_large',
        );
      }

      final client = _clientFactory(pc);
      try {
        await client.setClipboardImage(
          clipboardImageBytes,
          mimeType: normalizedMime,
        );
        final sizeKb = (clipboardImageBytes.length / 1024).ceil();
        return BackgroundActionResult(
          ok: true,
          message: tr('Imagem enviada para o PC ({size} KiB).', {
            'size': '$sizeKb',
          }),
        );
      } on ClipboardTooLargeException {
        return BackgroundActionResult(
          ok: false,
          message: tr('A imagem excede o limite de 10 MiB.'),
          errorCode: 'clipboard_too_large',
        );
      } on ClipboardUnsupportedMediaTypeException {
        return BackgroundActionResult(
          ok: false,
          message: tr(
            'Formato de imagem da área de transferência não suportado.',
          ),
          errorCode: 'clipboard_image_unsupported',
        );
      } on ClipboardUnauthorizedException {
        return BackgroundActionResult(
          ok: false,
          message: tr('Permissão expirada. Confira o pareamento com o PC.'),
          errorCode: 'clipboard_unauthorized',
        );
      } catch (_) {
        return BackgroundActionResult(
          ok: false,
          message: tr(
            'Não foi possível enviar a imagem para o PC. Confira a conexão.',
          ),
          errorCode: 'clipboard_send_failed',
        );
      } finally {
        client.close();
      }
    }

    if (clipboardText == null || clipboardText.isEmpty) {
      return BackgroundActionResult(
        ok: false,
        message: tr('A área de transferência deste dispositivo está vazia.'),
        errorCode: 'clipboard_empty',
      );
    }

    if (utf8.encode(clipboardText).length > kMaxClipboardUtf8Bytes) {
      return BackgroundActionResult(
        ok: false,
        message: tr('O texto excede o limite de 64 KiB.'),
        errorCode: 'clipboard_too_large',
      );
    }

    final client = _clientFactory(pc);
    try {
      await client.setClipboardText(clipboardText);
      return BackgroundActionResult(
        ok: true,
        message: tr(
          'Área de transferência enviada para o PC ({chars} caracteres).',
          {'chars': '${clipboardText.length}'},
        ),
      );
    } on ClipboardTooLargeException {
      return BackgroundActionResult(
        ok: false,
        message: tr('O texto excede o limite de 64 KiB.'),
        errorCode: 'clipboard_too_large',
      );
    } on ClipboardUnauthorizedException {
      return BackgroundActionResult(
        ok: false,
        message: tr('Permissão expirada. Confira o pareamento com o PC.'),
        errorCode: 'clipboard_unauthorized',
      );
    } catch (_) {
      return BackgroundActionResult(
        ok: false,
        message: tr(
          'Não foi possível enviar o texto para o PC. Confira a conexão.',
        ),
        errorCode: 'clipboard_send_failed',
      );
    } finally {
      client.close();
    }
  }

  Future<BackgroundActionResult> _executeWakeOnLan(SavedPc pc) async {
    final wol = pc.wolConfig;
    if (wol == null || !wol.isConfigured) {
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Wake-on-LAN não configurado para {name}.', {'name': pc.name}),
      );
      _notificationService.notifyJobCompleted(
        title: 'Wake-on-LAN',
        message: msg,
        payload: MobileNotificationService.wolSetupPayload,
      );
      return BackgroundActionResult(
        ok: false,
        message: msg,
        errorCode: 'wol_not_configured',
        launchUri: MobileNotificationService.wolSetupPayload,
      );
    }

    final sent = await WakeOnLanService.sendWakeOnLan(
      macAddress: wol.macAddress,
      broadcastIp: wol.broadcastIp,
      port: wol.wolPort,
      sender: _wakeSender,
    );

    final msg = MobileNotificationService.sanitizeNotificationText(
      sent
          ? tr('Pacote Wake-on-LAN enviado para {name}.', {'name': pc.name})
          : tr('Falha ao enviar Wake-on-LAN para {name}.', {'name': pc.name}),
    );
    if (!sent) {
      _notificationService.notifyJobCompleted(
        title: 'Wake-on-LAN',
        message: msg,
        payload: MobileNotificationService.actionsTapPayload,
      );
    }
    return BackgroundActionResult(ok: sent, message: msg);
  }

  Future<BackgroundActionResult> _executeCaptureScreen(SavedPc pc) async {
    final client = _clientFactory(pc);
    try {
      final reqId = 'bg_sc_${DateTime.now().millisecondsSinceEpoch}';
      await client.captureScreenshot(requestId: reqId, deviceId: pc.id);
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Tela capturada em {name}.', {'name': pc.name}),
      );
      _notificationService.notifyJobCompleted(
        title: tr('Captura de Tela'),
        message: msg,
        payload: MobileNotificationService.actionsTapPayload,
      );
      return BackgroundActionResult(ok: true, message: msg);
    } finally {
      client.close();
    }
  }

  Future<BackgroundActionResult> _executeWorkModeRoutine(
    SavedPc pc, {
    String? routineId,
    bool suppressForegroundNotification = false,
  }) async {
    final explicitId = routineId?.trim();
    final effectiveId = (explicitId != null && explicitId.isNotEmpty)
        ? explicitId
        : await _loadBoundRoutineId(pc.id);

    if (effectiveId == null || effectiveId.isEmpty) {
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Nenhuma rotina vinculada em {name}. Abra Ações para escolher.', {
          'name': pc.name,
        }),
      );
      final launchUri = MobileNotificationService.workModePayload();
      if (!suppressForegroundNotification) {
        _notificationService.notifyJobCompleted(
          title: tr('Atalho Android'),
          message: msg,
          payload: launchUri,
        );
      }
      return BackgroundActionResult(
        ok: false,
        message: msg,
        requiresForeground: true,
        errorCode: 'routine_unbound',
        launchUri: launchUri,
      );
    }

    if (await _isPinGuardEnabled()) {
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Confirme com o PIN no Command para executar a rotina em {name}.', {
          'name': pc.name,
        }),
      );
      final launchUri = MobileNotificationService.workModePayload(
        routineId: effectiveId,
      );
      if (!suppressForegroundNotification) {
        _notificationService.notifyJobCompleted(
          title: tr('Confirmação necessária'),
          message: msg,
          payload: launchUri,
        );
      }
      return BackgroundActionResult(
        ok: false,
        message: msg,
        requiresForeground: true,
        routineId: effectiveId,
        errorCode: 'pin_guard_enabled',
        launchUri: launchUri,
      );
    }

    final client = _clientFactory(pc);
    try {
      final routines = await client.getRoutines();
      final target = selectWorkModeRoutine(routines, preferredId: effectiveId);
      if (target == null) {
        final msg = MobileNotificationService.sanitizeNotificationText(
          tr(
            'A rotina vinculada não foi encontrada em {name}. Escolha outra em Ações.',
            {'name': pc.name},
          ),
        );
        final launchUri = MobileNotificationService.workModePayload();
        if (!suppressForegroundNotification) {
          _notificationService.notifyJobCompleted(
            title: tr('Atalho Android'),
            message: msg,
            payload: launchUri,
          );
        }
        return BackgroundActionResult(
          ok: false,
          message: msg,
          requiresForeground: true,
          errorCode: 'routine_not_found',
          launchUri: launchUri,
        );
      }

      if (target.requiresConfirmation) {
        final msg = MobileNotificationService.sanitizeNotificationText(
          tr('Abra o Command para confirmar a execução de "{routine}".', {
            'routine': target.name,
          }),
        );
        final launchUri = MobileNotificationService.workModePayload(
          routineId: target.id,
        );
        if (!suppressForegroundNotification) {
          _notificationService.notifyJobCompleted(
            title: tr('Confirmação necessária'),
            message: msg,
            payload: launchUri,
          );
        }
        return BackgroundActionResult(
          ok: false,
          message: msg,
          requiresForeground: true,
          routineId: target.id,
          errorCode: 'confirmation_required',
          launchUri: launchUri,
        );
      }

      await client.executeRoutine(target.id, confirmed: true, deviceId: pc.id);
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Rotina "{routine}" executada em {name}.', {
          'routine': target.name,
          'name': pc.name,
        }),
      );
      return BackgroundActionResult(
        ok: true,
        message: msg,
        routineId: target.id,
      );
    } finally {
      client.close();
    }
  }

  Future<BackgroundActionResult> _executeDeckButton(
    SavedPc pc, {
    String? profileId,
    String? buttonId,
    bool suppressForegroundNotification = false,
  }) async {
    final effectiveProfileId = profileId?.trim();
    final effectiveButtonId = buttonId?.trim();
    if (effectiveProfileId == null ||
        effectiveProfileId.isEmpty ||
        effectiveButtonId == null ||
        effectiveButtonId.isEmpty) {
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Botão do Deck inválido. Reconfigure o atalho no Command.'),
      );
      return BackgroundActionResult(
        ok: false,
        message: msg,
        errorCode: 'invalid_deck_button',
      );
    }

    final launchUri = MobileNotificationService.deckButtonPayload(
      profileId: effectiveProfileId,
      buttonId: effectiveButtonId,
    );

    if (await _isPinGuardEnabled()) {
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Confirme com o PIN no Command para executar o botão em {name}.', {
          'name': pc.name,
        }),
      );
      if (!suppressForegroundNotification) {
        _notificationService.notifyJobCompleted(
          title: tr('Confirmação necessária'),
          message: msg,
          payload: launchUri,
        );
      }
      return BackgroundActionResult(
        ok: false,
        message: msg,
        requiresForeground: true,
        errorCode: 'pin_guard_enabled',
        launchUri: launchUri,
      );
    }

    final client = _clientFactory(pc);
    try {
      // Nunca envia confirmed: true em segundo plano; ações sensíveis exigem confirmação na UI.
      await client.pressButton(
        effectiveProfileId,
        effectiveButtonId,
        confirmed: false,
      );
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Botão do Deck executado em {name}.', {'name': pc.name}),
      );
      return BackgroundActionResult(ok: true, message: msg);
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final errorCode = _extractErrorCode(e.response?.data);
      if (statusCode == 409 && errorCode == 'CONFIRMATION_REQUIRED') {
        final msg = MobileNotificationService.sanitizeNotificationText(
          tr(
            'Abra o Command para confirmar a execução deste botão em {name}.',
            {'name': pc.name},
          ),
        );
        if (!suppressForegroundNotification) {
          _notificationService.notifyJobCompleted(
            title: tr('Confirmação necessária'),
            message: msg,
            payload: launchUri,
          );
        }
        return BackgroundActionResult(
          ok: false,
          message: msg,
          requiresForeground: true,
          errorCode: 'confirmation_required',
          launchUri: launchUri,
        );
      }
      if (errorCode == 'APP_NOT_FOUND') {
        final msg = MobileNotificationService.sanitizeNotificationText(
          tr('App não encontrado. Abra o Command para editar o botão.'),
        );
        if (!suppressForegroundNotification) {
          _notificationService.notifyJobCompleted(
            title: tr('Atalho Android'),
            message: msg,
            payload: launchUri,
          );
        }
        return BackgroundActionResult(
          ok: false,
          message: msg,
          requiresForeground: true,
          errorCode: 'app_not_found',
          launchUri: launchUri,
        );
      }
      if (statusCode == 404) {
        final msg = MobileNotificationService.sanitizeNotificationText(
          tr(
            'Botão do Deck não encontrado em {name}. Abra o Command para sincronizar.',
            {'name': pc.name},
          ),
        );
        return BackgroundActionResult(
          ok: false,
          message: msg,
          errorCode: 'deck_button_not_found',
        );
      }
      rethrow;
    } finally {
      client.close();
    }
  }

  static String? _extractErrorCode(Object? raw) {
    Map<dynamic, dynamic>? payload;
    if (raw is Map) {
      payload = raw;
    } else if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) payload = decoded;
      } catch (_) {}
    }
    final code = payload?['errorCode'];
    return code is String && code.trim().isNotEmpty ? code.trim() : null;
  }

  /// Seleciona exclusivamente a rotina cujo ID foi explicitamente vinculado.
  /// Nunca escolhe presets por tentativa ou fallback.
  static RoutineDefinitionData? selectWorkModeRoutine(
    List<RoutineDefinitionData> routines, {
    String? preferredId,
  }) {
    final targetId = preferredId?.trim();
    if (targetId == null || targetId.isEmpty) {
      return null;
    }
    for (final r in routines) {
      if (r.id == targetId) return r;
    }
    return null;
  }

  /// Encaminha uma notificação permitida do Android para o PC pareado via HTTPS autenticado.
  /// Descarta alertas >30s ou inválidos sem enfileirar e nunca persiste ou loga o corpo.
  Future<BackgroundActionResult> forwardMirroredNotification(
    Map<String, dynamic> args, {
    DateTime? now,
  }) async {
    final pc = await _loadCurrentPc();
    if (pc == null) {
      return const BackgroundActionResult(
        ok: false,
        message: '',
        errorCode: 'no_pc_paired',
      );
    }

    final rawTimestamp = args['timestamp']?.toString() ?? '';
    final parsedTimestamp =
        DateTime.tryParse(rawTimestamp) ??
        (args['postTimeMs'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                (args['postTimeMs'] as num).toInt(),
                isUtc: true,
              )
            : null);
    if (parsedTimestamp == null) {
      return const BackgroundActionResult(
        ok: false,
        message: '',
        errorCode: 'invalid_timestamp',
      );
    }

    final payload = NotificationMirroringService.prepareMirrorPayload(
      notificationKey: args['notificationKey']?.toString() ?? '',
      packageName: args['packageName']?.toString() ?? '',
      appLabel: args['appLabel']?.toString() ?? '',
      title: args['title']?.toString() ?? '',
      text: args['text']?.toString() ?? '',
      timestamp: parsedTimestamp,
      now: now,
    );
    if (payload == null) {
      return const BackgroundActionResult(
        ok: false,
        message: '',
        errorCode: 'dropped',
      );
    }

    final client = _clientFactory(pc);
    try {
      final response = await client.mirrorNotification(payload);
      return BackgroundActionResult(
        ok: response.accepted,
        message: '',
        errorCode: response.accepted ? null : response.status,
      );
    } catch (_) {
      // PC offline ou inacessível: descarta silenciosamente sem enfileirar nem criar alertas locais.
      return const BackgroundActionResult(
        ok: false,
        message: '',
        errorCode: 'forward_failed',
      );
    } finally {
      client.close();
    }
  }

  /// Encaminha um evento sanitizado de estado de ligação (`ringing`, `offhook`, `idle`)
  /// do Android para o PC pareado via HTTPS autenticado.
  Future<BackgroundActionResult> forwardCallState(
    Map<String, dynamic> args,
  ) async {
    final pc = await _loadCurrentPc();
    if (pc == null) {
      return const BackgroundActionResult(
        ok: false,
        message: '',
        errorCode: 'no_pc_paired',
      );
    }

    final payload = CallAudioService.prepareCallStatePayload(args);
    if (payload == null) {
      return const BackgroundActionResult(
        ok: false,
        message: '',
        errorCode: 'invalid_call_state',
      );
    }

    final client = _clientFactory(pc);
    try {
      final response = await client.sendCallState(payload);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(CallAudioService.pcUpdateRequiredPrefKey, false);
      } catch (_) {}
      return BackgroundActionResult(
        ok: response.accepted,
        message: '',
        errorCode: response.accepted ? null : response.action,
      );
    } on CallAudioUnsupportedException {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(CallAudioService.pcUpdateRequiredPrefKey, true);
      } catch (_) {}
      return const BackgroundActionResult(
        ok: false,
        message: '',
        errorCode: 'pc_update_required',
      );
    } catch (_) {
      return const BackgroundActionResult(
        ok: false,
        message: '',
        errorCode: 'forward_failed',
      );
    } finally {
      client.close();
    }
  }
}

/// Entry-point headless chamado pelo `BackgroundFlutterBridge.kt` em widgets e Quick Settings tiles.
@pragma('vm:entry-point')
Future<void> commandBackgroundEntryPoint() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLanguage.load();
  const channel = MethodChannel('command/background_actions');
  final notificationService = MobileNotificationService.instance;
  await notificationService.initialize(requestPermission: false);
  final executor = BackgroundActionExecutor(
    notificationService: notificationService,
  );

  channel.setMethodCallHandler((call) async {
    if (call.method == 'executeAction') {
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : const <String, dynamic>{};
      final action = args['action']?.toString() ?? '';
      final routineId = args['routineId']?.toString();
      final profileId = args['profileId']?.toString();
      final buttonId = args['buttonId']?.toString();
      final clipboardText = args['clipboardText']?.toString();
      final rawImageBytes = args['clipboardImageBytes'];
      final clipboardImageBytes = rawImageBytes is Uint8List
          ? rawImageBytes
          : (rawImageBytes is List<int>
                ? Uint8List.fromList(rawImageBytes)
                : null);
      final clipboardImageMimeType = args['clipboardImageMimeType']?.toString();
      final suppressForegroundNotification =
          args['suppressForegroundNotification'] == true;
      final result = await executor.execute(
        action,
        routineId: routineId,
        profileId: profileId,
        buttonId: buttonId,
        clipboardText: clipboardText,
        clipboardImageBytes: clipboardImageBytes,
        clipboardImageMimeType: clipboardImageMimeType,
        suppressForegroundNotification: suppressForegroundNotification,
      );
      return result.toMap();
    }
    if (call.method == 'mirrorNotification') {
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : const <String, dynamic>{};
      final result = await executor.forwardMirroredNotification(args);
      return result.toMap();
    }
    if (call.method == 'callStateChanged') {
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : const <String, dynamic>{};
      final result = await executor.forwardCallState(args);
      return result.toMap();
    }
    throw MissingPluginException('Method ${call.method} not implemented');
  });

  try {
    await channel.invokeMethod<void>('ready');
  } catch (_) {}
}
