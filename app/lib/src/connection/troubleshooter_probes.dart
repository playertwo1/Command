import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import 'connection_event_log.dart';
import 'connection_troubleshooter_service.dart';
import 'pc_store.dart';
import 'troubleshooter_network_helpers.dart';

class _PingProbeMessages {
  const _PingProbeMessages({
    required this.passSummary,
    required this.non2xxSummary,
    required this.non2xxRemediation,
    required this.timeoutSummary,
    required this.timeoutRemediation,
    required this.refusedSummary,
    required this.networkErrorSummary,
    required this.refusedRemediation,
    required this.networkErrorRemediation,
    required this.genericErrorSummary,
    required this.genericErrorRemediation,
  });

  final String Function(int elapsedMs) passSummary;
  final String Function(int statusCode) non2xxSummary;
  final String non2xxRemediation;
  final String timeoutSummary;
  final String timeoutRemediation;
  final String refusedSummary;
  final String networkErrorSummary;
  final String refusedRemediation;
  final String networkErrorRemediation;
  final String genericErrorSummary;
  final String genericErrorRemediation;
}

class _AuthProbeMessages {
  const _AuthProbeMessages({
    required this.passSummary,
    required this.unauthorizedSummary,
    required this.unauthorizedRemediation,
    required this.timeoutSummary,
  });

  final String passSummary;
  final String Function(int statusCode) unauthorizedSummary;
  final String unauthorizedRemediation;
  final String timeoutSummary;
}

typedef AuthProbeResult = ({
  ConnectionCheckResult check,
  PcNetworkDiagnosticsReport? diagnostics,
});

/// Encapsulates HTTP ping, HTTPS/TCP control port, and pinned/legacy auth
/// probes used by [ConnectionTroubleshooterService].
class TroubleshooterProbes {
  const TroubleshooterProbes({
    http.Client? httpClient,
    required http.Client Function(PinnedTlsConfig config) pinnedClientFactory,
    Future<TcpProbeOutcome> Function(String host, int port, Duration timeout)?
    probeTcpPort,
  }) : _httpClient = httpClient,
       _pinnedClientFactory = pinnedClientFactory,
       _probeTcpPort = probeTcpPort;

  final http.Client? _httpClient;
  final http.Client Function(PinnedTlsConfig config) _pinnedClientFactory;
  final Future<TcpProbeOutcome> Function(
    String host,
    int port,
    Duration timeout,
  )?
  _probeTcpPort;

  Future<ConnectionCheckResult> probeHttpPing(
    String host,
    int port,
    Duration timeout,
  ) {
    final client = _httpClient ?? http.Client();
    return _probePing(
      scheme: 'http',
      host: host,
      port: port,
      timeout: timeout,
      id: 'http_ping',
      title: tr('Conexão HTTP (/api/ping)'),
      client: client,
      ownsClient: _httpClient == null,
      handleTlsPinMismatch: false,
      messages: _PingProbeMessages(
        passSummary: (elapsedMs) => tr(
          'Bridge respondeu em {ms} ms na porta {port}.',
          {'ms': '$elapsedMs', 'port': '$port'},
        ),
        non2xxSummary: (statusCode) => tr(
          'Servidor HTTP respondeu com status {code}.',
          {'code': '$statusCode'},
        ),
        non2xxRemediation: tr(
          'Verifique se o Command Bridge está rodando normalmente no PC e se a porta {port} está correta.',
          {'port': '$port'},
        ),
        timeoutSummary: tr(
          'Tempo esgotado ao tentar acessar a porta HTTP {port}.',
          {'port': '$port'},
        ),
        timeoutRemediation: tr(
          'O Firewall do Windows pode estar bloqueando a porta TCP {port} ou o PC mudou de IP. Execute "Liberar no firewall (rede local)" na bandeja do Windows.',
          {'port': '$port'},
        ),
        refusedSummary: tr('Conexão recusada na porta HTTP {port}.', {
          'port': '$port',
        }),
        networkErrorSummary: tr(
          'Falha de rede ao acessar a porta HTTP {port}.',
          {'port': '$port'},
        ),
        refusedRemediation: tr(
          'Abra o Command Bridge no PC Windows e confirme que o ícone está ativo na bandeja do sistema.',
        ),
        networkErrorRemediation: tr(
          'Verifique se o PC está ligado, na mesma rede Wi-Fi e com o firewall liberado.',
        ),
        genericErrorSummary: tr(
          'Não foi possível conectar ao endpoint /api/ping.',
        ),
        genericErrorRemediation: kIsWeb
            ? tr(
                'Confirme o IP do PC em Configurações e verifique se o Command Bridge está aberto.',
              )
            : tr(
                'Verifique se o Command Bridge está aberto no PC e refaça o pareamento pelo QR Code em Configurações.',
              ),
      ),
    );
  }

  Future<ConnectionCheckResult> probeHttpsControlPort(
    String host,
    int port,
    Duration timeout, {
    String? certificatePin,
    bool isUsb = false,
  }) async {
    final title = httpsControlCheckTitle(port);
    final trimmedPin = certificatePin?.trim();
    if (!kIsWeb && trimmedPin != null && trimmedPin.isNotEmpty) {
      final result = await _probePinnedHttpsPing(
        host,
        port,
        trimmedPin,
        timeout,
        title: title,
      );
      if (isUsb &&
          result.status == TroubleshootStatus.fail &&
          !result.requiresRepair) {
        return result.copyWith(
          remediation: tr(
            'Verifique o cabo USB, aceite o aviso de depuração USB no Android e confirme que a opção Ponte USB está ativa na bandeja do Windows.',
          ),
        );
      }
      return result;
    }

    final sw = Stopwatch()..start();
    final outcome = _probeTcpPort != null
        ? await _probeTcpPort(host, port, timeout)
        : await defaultTcpProbe(host, port, timeout);
    sw.stop();

    final usbRemediation = tr(
      'Verifique o cabo USB, aceite o aviso de depuração USB no Android e confirme que a opção Ponte USB está ativa na bandeja do Windows.',
    );

    return switch (outcome) {
      TcpProbeOutcome.reachable => ConnectionCheckResult(
        id: 'https_control',
        title: title,
        status: TroubleshootStatus.pass,
        summary: tr('Porta HTTPS {port} acessível ({ms} ms).', {
          'port': '$port',
          'ms': '${sw.elapsedMilliseconds}',
        }),
        durationMs: sw.elapsedMilliseconds,
      ),
      TcpProbeOutcome.refused => ConnectionCheckResult(
        id: 'https_control',
        title: title,
        status: TroubleshootStatus.fail,
        summary: tr('Conexão recusada na porta HTTPS {port}.', {
          'port': '$port',
        }),
        remediation: isUsb
            ? usbRemediation
            : tr(
                'Reinicie o Command Bridge no PC para reativar o listener HTTPS da porta {port}.',
                {'port': '$port'},
              ),
        durationMs: sw.elapsedMilliseconds,
      ),
      TcpProbeOutcome.timeout => ConnectionCheckResult(
        id: 'https_control',
        title: title,
        status: TroubleshootStatus.fail,
        summary: tr('Tempo esgotado na porta HTTPS {port}.', {'port': '$port'}),
        remediation: isUsb
            ? usbRemediation
            : tr(
                'Use "Liberar no firewall (rede local)" na bandeja do Windows para liberar a porta TCP {port}.',
                {'port': '$port'},
              ),
        durationMs: sw.elapsedMilliseconds,
      ),
      TcpProbeOutcome.error => ConnectionCheckResult(
        id: 'https_control',
        title: title,
        status: TroubleshootStatus.warning,
        summary: tr('Não foi possível verificar a porta HTTPS {port}.', {
          'port': '$port',
        }),
        remediation: isUsb
            ? usbRemediation
            : tr(
                'Verifique o Firewall do Windows e confirme se o Command Bridge está em execução.',
              ),
        durationMs: sw.elapsedMilliseconds,
      ),
    };
  }

  Future<ConnectionCheckResult> _probePinnedHttpsPing(
    String host,
    int port,
    String certificatePin,
    Duration timeout, {
    required String title,
  }) {
    final client = _pinnedClientFactory(
      PinnedTlsConfig(
        host: host,
        port: port,
        certificatePin: certificatePin.toLowerCase(),
      ),
    );
    return _probePing(
      scheme: 'https',
      host: host,
      port: port,
      timeout: timeout,
      id: 'https_control',
      title: title,
      client: client,
      ownsClient: true,
      handleTlsPinMismatch: true,
      messages: _PingProbeMessages(
        passSummary: (elapsedMs) => tr(
          'Porta HTTPS {port} acessível com certificado validado ({ms} ms).',
          {'port': '$port', 'ms': '$elapsedMs'},
        ),
        non2xxSummary: (statusCode) => tr(
          'Servidor HTTPS respondeu com status {code} na porta {port}.',
          {'code': '$statusCode', 'port': '$port'},
        ),
        non2xxRemediation: tr(
          'Reinicie o Command Bridge no PC para reativar o listener HTTPS da porta {port}.',
          {'port': '$port'},
        ),
        timeoutSummary: tr('Tempo esgotado na porta HTTPS {port}.', {
          'port': '$port',
        }),
        timeoutRemediation: tr(
          'Use "Liberar no firewall (rede local)" na bandeja do Windows para liberar a porta TCP {port}.',
          {'port': '$port'},
        ),
        refusedSummary: tr('Conexão recusada na porta HTTPS {port}.', {
          'port': '$port',
        }),
        networkErrorSummary: tr('Falha de rede na porta HTTPS {port}.', {
          'port': '$port',
        }),
        refusedRemediation: tr(
          'Reinicie o Command Bridge no PC para reativar o listener HTTPS da porta {port}.',
          {'port': '$port'},
        ),
        networkErrorRemediation: tr(
          'Verifique o Firewall do Windows e confirme se o Command Bridge está em execução.',
        ),
        genericErrorSummary: tr(
          'Não foi possível validar a porta HTTPS {port}.',
          {'port': '$port'},
        ),
        genericErrorRemediation: tr(
          'Verifique o Firewall do Windows e confirme se o Command Bridge está em execução.',
        ),
      ),
    );
  }

  Future<ConnectionCheckResult> _probePing({
    required String scheme,
    required String host,
    required int port,
    required Duration timeout,
    required String id,
    required String title,
    required http.Client client,
    required bool ownsClient,
    required bool handleTlsPinMismatch,
    required _PingProbeMessages messages,
  }) async {
    final sw = Stopwatch()..start();
    ConnectionCheckResult buildGenericError() {
      sw.stop();
      return ConnectionCheckResult(
        id: id,
        title: title,
        status: TroubleshootStatus.fail,
        summary: messages.genericErrorSummary,
        remediation: messages.genericErrorRemediation,
        durationMs: sw.elapsedMilliseconds,
      );
    }

    try {
      final uri = Uri.parse('$scheme://$host:$port/api/ping');
      final response = await client.get(uri).timeout(timeout);
      sw.stop();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ConnectionCheckResult(
          id: id,
          title: title,
          status: TroubleshootStatus.pass,
          summary: messages.passSummary(sw.elapsedMilliseconds),
          durationMs: sw.elapsedMilliseconds,
        );
      }
      return ConnectionCheckResult(
        id: id,
        title: title,
        status: TroubleshootStatus.fail,
        summary: messages.non2xxSummary(response.statusCode),
        remediation: messages.non2xxRemediation,
        durationMs: sw.elapsedMilliseconds,
      );
    } on TlsException {
      if (handleTlsPinMismatch) {
        sw.stop();
        return _tlsPinMismatchResult(
          id: id,
          title: title,
          port: port,
          durationMs: sw.elapsedMilliseconds,
        );
      }
      return buildGenericError();
    } on TimeoutException {
      sw.stop();
      return ConnectionCheckResult(
        id: id,
        title: title,
        status: TroubleshootStatus.fail,
        summary: messages.timeoutSummary,
        remediation: messages.timeoutRemediation,
        durationMs: sw.elapsedMilliseconds,
      );
    } on SocketException catch (e) {
      sw.stop();
      final msg = e.message.toLowerCase();
      final isRefused = msg.contains('refused') || msg.contains('recusada');
      return ConnectionCheckResult(
        id: id,
        title: title,
        status: TroubleshootStatus.fail,
        summary: isRefused
            ? messages.refusedSummary
            : messages.networkErrorSummary,
        remediation: isRefused
            ? messages.refusedRemediation
            : messages.networkErrorRemediation,
        durationMs: sw.elapsedMilliseconds,
      );
    } catch (_) {
      return buildGenericError();
    } finally {
      if (ownsClient) client.close();
    }
  }

  Future<AuthProbeResult> probePinnedAuth(
    String host,
    int port,
    String certificatePin,
    String bearerToken,
    Duration timeout,
  ) {
    final client = _pinnedClientFactory(
      PinnedTlsConfig(
        host: host,
        port: port,
        certificatePin: certificatePin.toLowerCase(),
      ),
    );
    return _probeAuthEndpoint(
      scheme: 'https',
      host: host,
      port: port,
      timeout: timeout,
      title: tr('Autenticação (Bearer HTTPS)'),
      headers: {'Authorization': 'Bearer $bearerToken'},
      client: client,
      ownsClient: true,
      handleTlsPinMismatch: true,
      messages: _AuthProbeMessages(
        passSummary: tr(
          'Credencial do dispositivo aceita pela Bridge via HTTPS.',
        ),
        unauthorizedSummary: (statusCode) => tr(
          'Token do dispositivo revogado ou recusado pela Bridge (HTTP {code}).',
          {'code': '$statusCode'},
        ),
        unauthorizedRemediation: tr(
          'O pareamento foi revogado ou expirou no PC. Use "Re-parear via QR" para autorizar este dispositivo novamente.',
        ),
        timeoutSummary: tr('Tempo esgotado ao validar a credencial via HTTPS.'),
      ),
    );
  }

  Future<AuthProbeResult> probeAuth(
    String host,
    int port,
    String apiKey,
    Duration timeout,
  ) {
    final client = _httpClient ?? http.Client();
    return _probeAuthEndpoint(
      scheme: 'http',
      host: host,
      port: port,
      timeout: timeout,
      title: tr('Autenticação (API Key)'),
      headers: {'X-API-KEY': apiKey},
      client: client,
      ownsClient: _httpClient == null,
      handleTlsPinMismatch: false,
      messages: _AuthProbeMessages(
        passSummary: tr('Chave de acesso aceita pela Bridge.'),
        unauthorizedSummary: (statusCode) => tr(
          'API Key recusada pela Bridge (HTTP {code}).',
          {'code': '$statusCode'},
        ),
        unauthorizedRemediation: tr(
          'A chave foi revogada ou alterada no PC. Refaça o pareamento usando "Parear dispositivo (QR)…" no Windows.',
        ),
        timeoutSummary: tr('Tempo esgotado ao validar a API Key.'),
      ),
    );
  }

  Future<AuthProbeResult> _probeAuthEndpoint({
    required String scheme,
    required String host,
    required int port,
    required Duration timeout,
    required String title,
    required Map<String, String> headers,
    required http.Client client,
    required bool ownsClient,
    required bool handleTlsPinMismatch,
    required _AuthProbeMessages messages,
  }) async {
    final sw = Stopwatch()..start();

    AuthProbeResult? classifyStatus(
      int statusCode, {
      PcNetworkDiagnosticsReport? diagnostics,
    }) {
      if (statusCode >= 200 && statusCode < 300) {
        return (
          check: ConnectionCheckResult(
            id: 'auth',
            title: title,
            status: TroubleshootStatus.pass,
            summary: messages.passSummary,
            durationMs: sw.elapsedMilliseconds,
          ),
          diagnostics: diagnostics,
        );
      }
      if (statusCode == 401 || statusCode == 403) {
        return (
          check: ConnectionCheckResult(
            id: 'auth',
            title: title,
            status: TroubleshootStatus.fail,
            summary: messages.unauthorizedSummary(statusCode),
            remediation: messages.unauthorizedRemediation,
            durationMs: sw.elapsedMilliseconds,
            requiresRepair: true,
          ),
          diagnostics: null,
        );
      }
      return null;
    }

    AuthProbeResult buildGenericError() {
      sw.stop();
      return (
        check: ConnectionCheckResult(
          id: 'auth',
          title: title,
          status: TroubleshootStatus.fail,
          summary: tr('Falha ao validar a autenticação com a Bridge.'),
          remediation: tr(
            'Tente reconectar ou refaça o pareamento via QR Code.',
          ),
          durationMs: sw.elapsedMilliseconds,
        ),
        diagnostics: null,
      );
    }

    try {
      final uri = Uri.parse('$scheme://$host:$port/api/v1/diagnostics/network');
      final response = await client.get(uri, headers: headers).timeout(timeout);
      sw.stop();

      final primaryResult = classifyStatus(
        response.statusCode,
        diagnostics: response.statusCode >= 200 && response.statusCode < 300
            ? tryParseNetworkDiagnostics(response.body)
            : null,
      );
      if (primaryResult != null) return primaryResult;

      if (response.statusCode == 404) {
        final fallbackResp = await client
            .get(
              Uri.parse('$scheme://$host:$port/api/metrics'),
              headers: headers,
            )
            .timeout(timeout);
        final fallbackResult = classifyStatus(fallbackResp.statusCode);
        if (fallbackResult != null) return fallbackResult;
      }

      return (
        check: ConnectionCheckResult(
          id: 'auth',
          title: title,
          status: TroubleshootStatus.warning,
          summary: tr(
            'Resposta inesperada ao validar autenticação (HTTP {code}).',
            {'code': '${response.statusCode}'},
          ),
          durationMs: sw.elapsedMilliseconds,
        ),
        diagnostics: null,
      );
    } on TlsException {
      if (handleTlsPinMismatch) {
        sw.stop();
        return (
          check: _tlsPinMismatchResult(
            id: 'auth',
            title: title,
            port: port,
            durationMs: sw.elapsedMilliseconds,
          ),
          diagnostics: null,
        );
      }
      return buildGenericError();
    } on TimeoutException {
      sw.stop();
      return (
        check: ConnectionCheckResult(
          id: 'auth',
          title: title,
          status: TroubleshootStatus.fail,
          summary: messages.timeoutSummary,
          remediation: tr(
            'Verifique a estabilidade da rede local e tente novamente.',
          ),
          durationMs: sw.elapsedMilliseconds,
        ),
        diagnostics: null,
      );
    } catch (_) {
      return buildGenericError();
    } finally {
      if (ownsClient) client.close();
    }
  }

  Future<AuthProbeResult> runLanAuthStep({
    required ConnectionCheckResult base,
    required ConnectionCheckResult httpsCheck,
    required SavedPc? pc,
    required String? probeHost,
    required int probePort,
    required int probeControlPort,
    required String? certificatePin,
    required String? apiKey,
    required bool usePinnedControl,
    required bool httpReachable,
    required bool httpsControlReachable,
    required Duration timeout,
  }) async {
    if (probeHost == null || probeHost.isEmpty) {
      return (
        check: base.copyWith(
          status: TroubleshootStatus.warning,
          summary: tr('Nenhum PC selecionado para testar autenticação.'),
          durationMs: 0,
        ),
        diagnostics: null,
      );
    }
    if (usePinnedControl) {
      if (!httpsControlReachable) {
        return (
          check: base.copyWith(
            status: TroubleshootStatus.warning,
            summary: httpsCheck.requiresRepair
                ? tr(
                    'Verificação ignorada porque o certificado HTTPS da Bridge não foi validado.',
                  )
                : tr(
                    'Verificação ignorada porque a porta HTTPS de controle não respondeu.',
                  ),
            remediation: httpsCheck.requiresRepair
                ? tr(
                    'Refaça o pareamento via QR para atualizar o certificado antes de validar o token.',
                  )
                : tr(
                    'Resolva primeiro a conectividade da porta HTTPS para validar a credencial do dispositivo.',
                  ),
            durationMs: 0,
          ),
          diagnostics: null,
        );
      }
      return probePinnedAuth(
        probeHost,
        probeControlPort,
        certificatePin!,
        pc!.controlCredential!,
        timeout,
      );
    }
    if (!httpReachable) {
      return (
        check: base.copyWith(
          status: TroubleshootStatus.warning,
          summary: tr(
            'Verificação ignorada porque o servidor HTTP não respondeu.',
          ),
          remediation: tr(
            'Resolva primeiro a conectividade da porta HTTP para validar a chave de acesso.',
          ),
          durationMs: 0,
        ),
        diagnostics: null,
      );
    }
    if (apiKey == null || apiKey.isEmpty) {
      return (
        check: base.copyWith(
          status: TroubleshootStatus.warning,
          summary: tr('Nenhuma API Key salva para este PC.'),
          remediation: tr(
            'Abra "Parear dispositivo (QR)…" no ícone da bandeja do Windows e escaneie o código no app.',
          ),
          durationMs: 0,
        ),
        diagnostics: null,
      );
    }
    return probeAuth(probeHost, probePort, apiKey, timeout);
  }

  ConnectionCheckResult _tlsPinMismatchResult({
    required String id,
    required String title,
    required int port,
    required int durationMs,
  }) => ConnectionCheckResult(
    id: id,
    title: title,
    status: TroubleshootStatus.fail,
    summary: tr(
      'Certificado TLS da Bridge não corresponde ao pin salvo (porta {port}).',
      {'port': '$port'},
    ),
    remediation: tr(
      'O certificado do PC foi regenerado ou alterado. Use "Re-parear via QR" para atualizar a confiança do dispositivo.',
    ),
    durationMs: durationMs,
    requiresRepair: true,
  );
}
