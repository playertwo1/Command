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
typedef PcNameFetcher = Future<void> Function(SavedPc pc);
typedef WakeInfoProvisioner = Future<void> Function(SavedPc pc);
typedef ConnectionApplier = Future<void> Function(
  String baseUrl,
  String credential, {
  String? certificatePin,
});
typedef EmptyDeckChecker = Future<bool> Function();
typedef PostPairingTemplatePicker = Future<void> Function(BuildContext context);

/// Fluxo compartilhado de pareamento via QR usado por [WelcomePage] e [ConfigPage].
/// Suporta o QR unificado (`command://control-pair`, que devolve API key + credencial
/// de controle sobre HTTPS com certificate pinning) e mantém compatibilidade retroativa
/// com QRs legados (`command://pair` e `droiddeck://`).
class PairingFlow {
  const PairingFlow({
    this.exchangeTicket = exchangeControlPairingTicket,
    this.fetchName = fetchPcName,
    this.provisionWakeInfo = provisionWakeInfoForPc,
    this.applyConnection = _defaultApplyConnection,
    this.isDeckEmpty = _defaultIsDeckEmpty,
    this.showTemplatePicker = _defaultShowTemplatePicker,
  });

  final TicketExchanger exchangeTicket;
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

  Future<bool> _finishPairingAndNavigate(BuildContext context) async {
    if (!context.mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Pareado com sucesso!'))),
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
  }) async {
    final controlQr = ControlPairingQr.tryParse(rawQr);
    if (controlQr != null) {
      return _pairUnifiedOrControl(context, controlQr, onUpdated: onUpdated);
    }

    final legacyQr = LegacyPairingQr.tryParse(rawQr);
    if (legacyQr != null) {
      return _pairLegacy(context, legacyQr);
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Esse QR não é de pareamento do Command. Use o da janela "Parear dispositivo (QR)" do PC.',
            ),
          ),
        ),
      );
    }
    return false;
  }

  Future<bool> _pairUnifiedOrControl(
    BuildContext context,
    ControlPairingQr qr, {
    Future<void> Function()? onUpdated,
  }) async {
    try {
      final credential = await exchangeTicket(qr);
      final apiKey = credential.apiKey;

      if (apiKey != null && apiKey.isNotEmpty) {
        final httpPort = '${qr.httpPort}';
        final controlPort = '${qr.port}';
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(Constants.ipAddrKey, qr.ip);
        await prefs.setString(Constants.portKey, httpPort);
        await prefs.setString(Constants.controlPortKey, controlPort);
        await prefs.setString(Constants.apiKeyKey, apiKey);

        final isPrimaryTailscale =
            ReconnectionFallbackService.isTailscaleIp(qr.ip);
        final pc = await PcStore.upsert(
          ip: qr.ip,
          port: httpPort,
          lanIp: isPrimaryTailscale ? null : qr.ip,
          tailscaleIp: qr.tailscaleIp ?? (isPrimaryTailscale ? qr.ip : null),
          controlPort: controlPort,
          apiKey: apiKey,
        );
        final stored = await PcStore.setControlCredential(
          pcId: pc.id,
          deviceId: credential.deviceId,
          certificatePin: qr.pin,
          credential: credential.credential,
          controlPort: controlPort,
        );
        if (!stored) throw StateError('Saved PC disappeared during pairing.');

        final pairedPc = pc.copyWith(
          controlPort: controlPort,
          controlDeviceId: credential.deviceId,
          controlCertificatePin: qr.pin,
          controlCredential: credential.credential,
        );

        await fetchName(pairedPc);
        await _provisionWakeInfoSafely(pairedPc);
        await applyConnection(
          pairedPc.baseUrl,
          credential.credential,
          certificatePin: qr.pin,
        );

        if (!context.mounted) return true;
        return await _finishPairingAndNavigate(context);
      }

      // Compatibilidade com builds antigos do PC que ainda não retornam apiKey no exchange.
      final matches = (await PcStore.load())
          .where((pc) => pc.ip == qr.ip)
          .toList();
      if (matches.length != 1) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr(
                  'Pareie primeiro este PC pelo QR normal e tente o QR de controle novamente.',
                ),
              ),
            ),
          );
        }
        return false;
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
      if (!context.mounted) return true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Controle remoto autorizado para este PC.'))),
      );
      return true;
    } catch (_) {
      if (!context.mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Não foi possível autorizar o controle remoto. O QR pode ter expirado ou o certificado não corresponde.',
            ),
          ),
        ),
      );
      return false;
    }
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
