import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Resultado de uma ação rápida disparada em segundo plano (widget ou Quick Settings tile).
class BackgroundActionResult {
  const BackgroundActionResult({
    required this.ok,
    required this.message,
    this.errorCode,
    this.launchUri,
  });

  final bool ok;
  final String message;
  final String? errorCode;
  final String? launchUri;

  Map<String, dynamic> toMap() => {
        'ok': ok,
        'message': message,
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
  })  : _loadCurrentPc = loadCurrentPc ?? PcStore.current,
        _clientFactory = clientFactory ?? _defaultClientFactory,
        _wakeSender = wakeSender,
        _notificationService =
            notificationService ?? MobileNotificationService.instance;

  final Future<SavedPc?> Function() _loadCurrentPc;
  final CommandClient Function(SavedPc pc) _clientFactory;
  final WakePacketSender? _wakeSender;
  final MobileNotificationService _notificationService;

  static CommandClient _defaultClientFactory(SavedPc pc) =>
      createCommandClientForPc(pc);

  /// Executa a ação solicitada (`wake_on_lan`, `capture_screen`, `work_mode` / `routine`).
  Future<BackgroundActionResult> execute(
    String action, {
    String? routineId,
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
          return await _executeWorkModeRoutine(pc, routineId: routineId);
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
    final reqId = 'bg_sc_${DateTime.now().millisecondsSinceEpoch}';
    await client.captureScreenshot(
      requestId: reqId,
      deviceId: pc.id,
    );
    final msg = MobileNotificationService.sanitizeNotificationText(
      tr('Tela capturada em {name}.', {'name': pc.name}),
    );
    _notificationService.notifyJobCompleted(
      title: tr('Captura de Tela'),
      message: msg,
      payload: MobileNotificationService.actionsTapPayload,
    );
    return BackgroundActionResult(ok: true, message: msg);
  }

  Future<BackgroundActionResult> _executeWorkModeRoutine(
    SavedPc pc, {
    String? routineId,
  }) async {
    final client = _clientFactory(pc);
    final routines = await client.getRoutines();
    if (routines.isEmpty) {
      final msg = MobileNotificationService.sanitizeNotificationText(
        tr('Nenhuma rotina salva encontrada em {name}.', {'name': pc.name}),
      );
      _notificationService.notifyJobCompleted(
        title: tr('Modo Trabalho'),
        message: msg,
        payload: MobileNotificationService.statusTapPayload,
      );
      return BackgroundActionResult(ok: false, message: msg);
    }

    final target = selectWorkModeRoutine(routines, preferredId: routineId);
    await client.executeRoutine(
      target.id,
      confirmed: true,
      deviceId: pc.id,
    );
    final msg = MobileNotificationService.sanitizeNotificationText(
      tr('Rotina "{routine}" executada em {name}.', {
        'routine': target.name,
        'name': pc.name,
      }),
    );
    return BackgroundActionResult(ok: true, message: msg);
  }

  /// Seleciona a rotina desejada por ID explícito, ou prioriza rotinas de trabalho/dev.
  static RoutineDefinitionData selectWorkModeRoutine(
    List<RoutineDefinitionData> routines, {
    String? preferredId,
  }) {
    if (preferredId != null && preferredId.isNotEmpty) {
      for (final r in routines) {
        if (r.id == preferredId) return r;
      }
    }
    for (final r in routines) {
      final idLower = r.id.toLowerCase();
      final nameLower = r.name.toLowerCase();
      if (idLower == 'work_mode' ||
          nameLower.contains('trabalho') ||
          nameLower.contains('work')) {
        return r;
      }
    }
    for (final r in routines) {
      final idLower = r.id.toLowerCase();
      final nameLower = r.name.toLowerCase();
      if (idLower.contains('dev') || nameLower.contains('dev')) {
        return r;
      }
    }
    return routines.first;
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
      final result = await executor.execute(action, routineId: routineId);
      return result.toMap();
    }
    throw MissingPluginException('Method ${call.method} not implemented');
  });

  try {
    await channel.invokeMethod<void>('ready');
  } catch (_) {}
}
