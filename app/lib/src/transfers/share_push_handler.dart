import 'package:command/core/core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/mobile_notification_service.dart';

class SharePushActionResult {
  const SharePushActionResult({required this.success, required this.message});

  final bool success;
  final String message;
}

typedef UrlLauncherFn = Future<bool> Function(Uri uri);
typedef FileShareFn =
    Future<void> Function(Uint8List bytes, String fileName, String subject);
typedef ClipboardCopyFn = Future<void> Function(String text);

/// Trata toques e ações de notificações de share push (PC -> celular):
/// - URLs: valida http/https e abre com `url_launcher` ou copia para a área de transferência.
/// - Arquivos: baixa via token de uso único, valida SHA-256 e oferece folha de compartilhamento
///   com `share_plus` (nunca executa arquivos automaticamente).
class SharePushHandler {
  static const String autoOpenUrlsPrefKey = 'share_push_auto_open_urls';

  SharePushHandler({
    required CommandClient Function() clientProvider,
    MobileNotificationService? notificationService,
    UrlLauncherFn? launchUrlFn,
    FileShareFn? shareFileFn,
    ClipboardCopyFn? copyTextFn,
  }) : _clientProvider = clientProvider,
       _notificationService =
           notificationService ?? MobileNotificationService.instance,
       _launchUrlFn =
           launchUrlFn ??
           ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication)),
       _shareFileFn = shareFileFn ?? _defaultShareFile,
       _copyTextFn = copyTextFn ?? _defaultCopyText;

  final CommandClient Function() _clientProvider;
  final MobileNotificationService _notificationService;
  final UrlLauncherFn _launchUrlFn;
  final FileShareFn _shareFileFn;
  final ClipboardCopyFn _copyTextFn;

  static Future<bool> isAutoOpenUrlsEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(autoOpenUrlsPrefKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setAutoOpenUrlsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(autoOpenUrlsPrefKey, enabled);
  }

  static Future<void> _defaultShareFile(
    Uint8List bytes,
    String fileName,
    String subject,
  ) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, name: fileName)],
        fileNameOverrides: [fileName],
        subject: subject,
      ),
    );
  }

  static Future<void> _defaultCopyText(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  /// Valida estritamente se a URL usa esquema `http` ou `https` com host não vazio.
  static Uri? parseValidatedHttpUri(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    return uri;
  }

  Future<SharePushActionResult> handlePayloadUri({
    required String payloadUri,
    String? actionId,
  }) async {
    final pushId = MobileNotificationService.parseSharePushIdFromPayload(
      payloadUri,
    );
    if (pushId == null) {
      return SharePushActionResult(
        success: false,
        message: tr('Notificação de compartilhamento inválida.'),
      );
    }

    final push = _notificationService.getSharePush(pushId);
    if (push == null) {
      return SharePushActionResult(
        success: false,
        message: tr('Este envio expirou ou não está mais disponível.'),
      );
    }

    return handleSharePush(push, actionId: actionId);
  }

  Future<SharePushActionResult> handleSharePush(
    SharePushPayload push, {
    String? actionId,
  }) async {
    if (push.isUrl) {
      return _handleUrlPush(push, actionId: actionId);
    }
    if (push.isFile) {
      return _handleFilePush(push);
    }
    return SharePushActionResult(
      success: false,
      message: tr('Tipo de compartilhamento não suportado.'),
    );
  }

  Future<SharePushActionResult> _handleUrlPush(
    SharePushPayload push, {
    String? actionId,
  }) async {
    final uri = parseValidatedHttpUri(push.url);
    if (uri == null) {
      return SharePushActionResult(
        success: false,
        message: tr('Link bloqueado: apenas URLs http e https são permitidas.'),
      );
    }

    if (actionId == MobileNotificationService.sharePushActionCopyUrl) {
      await _copyTextFn(uri.toString());
      return SharePushActionResult(
        success: true,
        message: tr('Link copiado para a área de transferência.'),
      );
    }

    final launched = await _launchUrlFn(uri);
    if (!launched) {
      return SharePushActionResult(
        success: false,
        message: tr('Não foi possível abrir o link no navegador.'),
      );
    }

    return SharePushActionResult(
      success: true,
      message: tr('Link aberto no navegador.'),
    );
  }

  Future<SharePushActionResult> _handleFilePush(SharePushPayload push) async {
    final token = (push.token ?? '').trim();
    final fileName = (push.fileName ?? '').trim();
    if (token.isEmpty || fileName.isEmpty) {
      return SharePushActionResult(
        success: false,
        message: tr('Dados do arquivo recebido estão incompletos.'),
      );
    }

    try {
      final data = await _clientProvider().downloadPushedFile(
        token,
        fileName: fileName,
      );

      final actualSha = sha256.convert(data.bytes).toString().toLowerCase();
      final headerSha = data.checksumSha256.trim().toLowerCase();
      final eventSha = (push.sha256 ?? '').trim().toLowerCase();

      if (headerSha.isNotEmpty && actualSha != headerSha) {
        return SharePushActionResult(
          success: false,
          message: tr('Falha na verificação SHA-256 do arquivo baixado.'),
        );
      }
      if (eventSha.isNotEmpty && actualSha != eventSha) {
        return SharePushActionResult(
          success: false,
          message: tr('Falha na verificação SHA-256 do arquivo baixado.'),
        );
      }

      await _shareFileFn(
        data.bytes,
        data.fileName,
        tr('Arquivo recebido do PC: {name}', {'name': data.fileName}),
      );

      return SharePushActionResult(
        success: true,
        message: tr('{name} baixado e verificado com sucesso.', {
          'name': data.fileName,
        }),
      );
    } catch (_) {
      return SharePushActionResult(
        success: false,
        message: tr(
          'Não foi possível baixar o arquivo do PC. O link pode ter expirado.',
        ),
      );
    }
  }
}
