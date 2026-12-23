import 'package:command/core/core.dart';
import 'package:command/src/config/control_pairing_credential.dart';
import 'package:command/src/config/control_pairing_qr.dart';
import 'package:command/src/config/control_pairing_transport.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/power/wake_info_provisioner.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef TicketExchanger = Future<ControlPairingCredential> Function(
  ControlPairingQr qr,
);
typedef PinExchanger = Future<ControlPairingCredential> Function(
  ControlPairingPinRequest request,
);
typedef PcNameFetcher = Future<void> Function(SavedPc pc);
typedef WakeInfoProvisioner = Future<void> Function(SavedPc pc);
typedef ConnectionApplier = Future<void> Function(
  String baseUrl,
  String credential, {
  String? certificatePin,
});
typedef EmptyDeckChecker = Future<bool> Function();
typedef PostPairingTemplatePicker = Future<void> Function(BuildContext context);

/// Resultado estruturado de uma tentativa de pareamento via QR ou PIN.
class PairingFlowResult {
  const PairingFlowResult.success()
      : succeeded = true,
        errorMessage = null;

  const PairingFlowResult.failure(this.errorMessage) : succeeded = false;

  final bool succeeded;
  final String? errorMessage;
}

/// Fluxo compartilhado de pareamento via QR ou PIN usado por [WelcomePage] e [ConfigPage].
/// Suporta o QR unificado (`command://control-pair`, que devolve API key + credencial
/// de controle sobre HTTPS com certificate pinning), troca de PIN de 6 dígitos sobre HTTPS
/// e mantém compatibilidade retroativa com QRs legados (`command://pair` e `droiddeck://`).
class PairingFlow {
  const PairingFlow({
    this.exchangeTicket = exchangeControlPairingTicket,
    this.exchangePin = exchangeControlPairingPin,
    this.fetchName = fetchPcName,
    this.provisionWakeInfo = provisionWakeInfoForPc,
    this.applyConnection = _defaultApplyConnection,
    this.isDeckEmpty = _defaultIsDeckEmpty,
    this.showTemplatePicker = _defaultShowTemplatePicker,
  });

  final TicketExchanger exchangeTicket;
  final PinExchanger exchangePin;
  final PcNameFetcher fetchName;
  final WakeInfoProvisioner provisionWakeInfo;
  final ConnectionApplier applyConnection;
  final EmptyDeckChecker isDeckEmpty;
  final PostPairingTemplatePicker showTemplatePicker;

  Future<void> _provisionWakeInfoSafely(SavedPc pc) async {
    try {
      await provisionWakeInfo(pc);
    } catch (_) {
      // Best-effort: pairing must never fail if wake-info provisioning fails.
    }
  }

  static Future<bool> _defaultIsDeckEmpty() async {
    try {
      final profiles = await Injector.get<CommandClient>().getProfiles();
      return profiles.isEmpty || profiles.every((p) => p.buttons.isEmpty);
    } catch (_) {
      return false;
    }
  }

  static Future<void> _defaultShowTemplatePicker(BuildContext context) async {
    await StarterTemplatesDialog.show(context, onboardingMode: true);
  }

  Future<bool> _finishPairingAndNavigate(
    BuildContext context, {
    String? successMessage,
  }) async {
    if (!context.mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(successMessage ?? tr('Pareado com sucesso!'))),
    );
    var shouldOfferTemplates = false;
    try {
      shouldOfferTemplates = await isDeckEmpty();
    } catch (_) {
      shouldOfferTemplates = false;
    }
    if (!context.mounted) return true;
    if (shouldOfferTemplates) {
      await showTemplatePicker(context);
    }
    if (!context.mounted) return true;
    Navigator.of(context).pushNamedAndRemoveUntil('/home', (_) => false);
    return true;
  }

  static Future<void> _defaultApplyConnection(
    String baseUrl,
    String credential, {
    String? certificatePin,
  }) async {
    final client = Injector.get<CommandClient>();
    final signalR = Injector.get<SignalRService>();
    if (certificatePin != null && certificatePin.isNotEmpty) {
      client.configurePinnedHttps(
        baseUrl: baseUrl,
        bearerToken: credential,
        certificatePin: certificatePin,
      );
      await signalR.updateUrl(
        baseUrl,
        bearerToken: credential,
        certificatePin: certificatePin,
      );
    } else {
      client.configureUnpinnedHttp(
        baseUrl: baseUrl,
        apiKey: credential,
      );
      await signalR.updateUrl(baseUrl, apiKey: credential);
    }
  }

  /// Processa o conteúdo cru lido pelo scanner de QR.
  /// Retorna `true` se o pareamento concluiu com sucesso.
  Future<bool> handleScannedQr(
    BuildContext context,
    String rawQr, {
    Future<void> Function()? onUpdated,
    bool showErrorSnackBar = true,
  }) async {
    final result = await handleScannedQrDetailed(
      context,
      rawQr,
      onUpdated: onUpdated,
      showErrorSnackBar: showErrorSnackBar,
    );
    return result.succeeded;
  }

  /// Processa o conteúdo cru lido pelo scanner de QR (ou colado no sheet),
  /// retornando o resultado estruturado com mensagem de erro localizada.
  Future<PairingFlowResult> handleScannedQrDetailed(
    BuildContext context,
    String rawQr, {
    Future<void> Function()? onUpdated,
    bool showErrorSnackBar = true,
  }) async {
    final controlQr = ControlPairingQr.tryParse(rawQr);
    if (controlQr != null) {
      return _pairUnifiedOrControl(
        context,
        controlQr,
        onUpdated: onUpdated,
        showErrorSnackBar: showErrorSnackBar,
      );
    }

    final legacyQr = LegacyPairingQr.tryParse(rawQr);
    if (legacyQr != null) {
      final ok = await _pairLegacy(context, legacyQr);
      return ok
          ? const PairingFlowResult.success()
          : PairingFlowResult.failure(
              tr(
                'Não foi possível autorizar o controle remoto. O QR pode ter expirado ou o certificado não corresponde.',
              ),
            );
    }

    final message = tr(
      'Esse QR não é de pareamento do Command. Use o da janela "Parear dispositivo (QR)" do PC.',
    );
    if (showErrorSnackBar && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
    return PairingFlowResult.failure(message);
  }

  Future<PairingFlowResult> _pairUnifiedOrControl(
    BuildContext context,
    ControlPairingQr qr, {
    Future<void> Function()? onUpdated,
    bool showErrorSnackBar = true,
  }) async {
    try {
      final credential = await exchangeTicket(qr);
      final apiKey = credential.apiKey;

      if (apiKey != null && apiKey.isNotEmpty) {
        await _persistPinnedCredential(
          host: qr.ip,
          httpPort: qr.httpPort,
          controlPort: qr.port,
          apiKey: apiKey,
          deviceId: credential.deviceId,
          certificatePin: qr.pin,
          controlCredential: credential.credential,
          tailscaleIp: qr.tailscaleIp,
        );
        if (onUpdated != null) await onUpdated();
        if (!context.mounted) return const PairingFlowResult.success();
        await _finishPairingAndNavigate(context);
        return const PairingFlowResult.success();
      }

      // Compatibilidade com builds antigos do PC que ainda não retornam apiKey no exchange.
      final matches = (await PcStore.load())
          .where((pc) => pc.ip == qr.ip)
          .toList();
      if (matches.length != 1) {
        final message = tr(
          'Pareie primeiro este PC pelo QR normal e tente o QR de controle novamente.',
        );
        if (showErrorSnackBar && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(message)),
          );
        }
        return PairingFlowResult.failure(message);
      }

      final controlPort = '${qr.port}';
      final stored = await PcStore.setControlCredential(
        pcId: matches.single.id,
        deviceId: credential.deviceId,
        certificatePin: qr.pin,
        credential: credential.credential,
        controlPort: controlPort,
      );
      if (!stored) throw StateError('Saved PC disappeared during pairing.');
      if (qr.tailscaleIp != null) {
        await PcStore.refreshAddressesIfIdentityMatches(
          pcId: matches.single.id,
          certPin: qr.pin,
          tailscaleIp: qr.tailscaleIp,
        );
      }
      final upgradedPc = matches.single.copyWith(
        tailscaleIp: qr.tailscaleIp ?? matches.single.tailscaleIp,
        controlPort: controlPort,
        controlDeviceId: credential.deviceId,
        controlCertificatePin: qr.pin,
        controlCredential: credential.credential,
      );
      await _provisionWakeInfoSafely(upgradedPc);
      await applyConnection(
        upgradedPc.baseUrl,
        credential.credential,
        certificatePin: qr.pin,
      );
      if (onUpdated != null) await onUpdated();
      if (!context.mounted) return const PairingFlowResult.success();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Controle remoto autorizado para este PC.'))),
      );
      return const PairingFlowResult.success();
    } catch (_) {
      final message = tr(
        'Não foi possível autorizar o controle remoto. O QR pode ter expirado ou o certificado não corresponde.',
      );
      if (showErrorSnackBar && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
      return PairingFlowResult.failure(message);
    }
  }

  /// Pareia um dispositivo usando o PIN de 6 dígitos sobre HTTPS (porta 4788),
  /// capturando e validando o SHA-256 do certificado TLS do PC antes de salvar
  /// as credenciais fixadas no [PcStore].
  Future<bool> pairWithPin(
    BuildContext context,
    ControlPairingPinRequest request, {
    Future<void> Function()? onUpdated,
    bool showErrorSnackBar = true,
  }) async {
    final result = await pairWithPinDetailed(
      context,
      request,
      onUpdated: onUpdated,
      showErrorSnackBar: showErrorSnackBar,
    );
    return result.succeeded;
  }

  /// Pareia um dispositivo usando o PIN de 6 dígitos sobre HTTPS (porta 4788),
  /// retornando resultado estruturado com mensagem de erro localizada.
  Future<PairingFlowResult> pairWithPinDetailed(
    BuildContext context,
    ControlPairingPinRequest request, {
    Future<void> Function()? onUpdated,
    bool showErrorSnackBar = true,
  }) async {
    try {
      final credential = await exchangePin(request);
      final apiKey = credential.apiKey;
      final certificatePin = credential.certificatePin;
      if (apiKey == null ||
          apiKey.isEmpty ||
          certificatePin == null ||
          !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(certificatePin)) {
        throw const ControlPairingPinException(
          ControlPairingPinErrorKind.invalidResponse,
        );
      }

      final normalizedPin = certificatePin.toLowerCase();
      await _persistPinnedCredential(
        host: request.host.trim(),
        httpPort: request.httpPort,
        controlPort: request.port,
        apiKey: apiKey,
        deviceId: credential.deviceId,
        certificatePin: normalizedPin,
        controlCredential: credential.credential,
      );

      if (onUpdated != null) {
        await onUpdated();
      }
      if (!context.mounted) return const PairingFlowResult.success();
      final shortCode = formatControlCertificateCheckCode(normalizedPin);
      await _finishPairingAndNavigate(
        context,
        successMessage: tr(
          'Pareado com sucesso! Certificado: {code}',
          {'code': shortCode},
        ),
      );
      return const PairingFlowResult.success();
    } on ControlPairingPinException catch (e) {
      final message = switch (e.kind) {
        ControlPairingPinErrorKind.invalidPin => tr(
            'PIN inválido ou expirado. Gere um novo código na janela de pareamento do PC.',
          ),
        ControlPairingPinErrorKind.rateLimited => tr(
            'Muitas tentativas de PIN. Aguarde um minuto e tente novamente.',
          ),
        ControlPairingPinErrorKind.certificateMismatch => tr(
            'O código de verificação do certificado não corresponde ao PC. Pareamento cancelado por segurança.',
          ),
        ControlPairingPinErrorKind.invalidResponse => tr(
            'O PC retornou uma resposta de pareamento inválida. Atualize o Command no PC e tente novamente.',
          ),
        ControlPairingPinErrorKind.network => tr(
            'Não foi possível conectar ao PC na porta HTTPS 4788. Verifique o IP e se o Command está aberto no PC.',
          ),
      };
      if (showErrorSnackBar && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
      return PairingFlowResult.failure(message);
    } catch (_) {
      final message = tr(
        'Não foi possível parear com o PIN. Verifique o IP e se o código ainda está ativo no PC.',
      );
      if (showErrorSnackBar && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
      return PairingFlowResult.failure(message);
    }
  }

  Future<void> _persistPinnedCredential({
    required String host,
    required int httpPort,
    required int controlPort,
    required String apiKey,
    required String deviceId,
    required String certificatePin,
    required String controlCredential,
    String? tailscaleIp,
  }) async {
    final httpPortText = '$httpPort';
    final controlPortText = '$controlPort';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(Constants.ipAddrKey, host);
    await prefs.setString(Constants.portKey, httpPortText);
    await prefs.setString(Constants.controlPortKey, controlPortText);
    await prefs.setString(Constants.apiKeyKey, apiKey);

    final isPrimaryTailscale = ReconnectionFallbackService.isTailscaleIp(host);
    final pc = await PcStore.upsert(
      ip: host,
      port: httpPortText,
      lanIp: isPrimaryTailscale ? null : host,
      tailscaleIp: tailscaleIp ?? (isPrimaryTailscale ? host : null),
      controlPort: controlPortText,
      apiKey: apiKey,
    );
    final stored = await PcStore.setControlCredential(
      pcId: pc.id,
      deviceId: deviceId,
      certificatePin: certificatePin,
      credential: controlCredential,
      controlPort: controlPortText,
    );
    if (!stored) throw StateError('Saved PC disappeared during pairing.');

    final pairedPc = pc.copyWith(
      controlPort: controlPortText,
      controlDeviceId: deviceId,
      controlCertificatePin: certificatePin,
      controlCredential: controlCredential,
    );

    await fetchName(pairedPc);
    await _provisionWakeInfoSafely(pairedPc);
    await applyConnection(
      pairedPc.baseUrl,
      controlCredential,
      certificatePin: certificatePin,
    );
  }

  Future<bool> _pairLegacy(BuildContext context, LegacyPairingQr qr) async {
    final baseUrl = 'http://${qr.ip}:${qr.port}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(Constants.ipAddrKey, qr.ip);
    await prefs.setString(Constants.portKey, qr.port);
    await prefs.setString(Constants.apiKeyKey, qr.apiKey);

    final pc = await PcStore.upsert(
      ip: qr.ip,
      port: qr.port,
      apiKey: qr.apiKey,
    );
    await fetchName(pc);
    await _provisionWakeInfoSafely(pc);
    await applyConnection(baseUrl, qr.apiKey);

    if (!context.mounted) return true;
    return await _finishPairingAndNavigate(context);
  }
}
