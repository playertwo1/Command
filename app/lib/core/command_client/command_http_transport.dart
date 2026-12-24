import 'package:command/core/i18n/i18n.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:logging/logging.dart';

import 'pinned_tls_client.dart';

/// Transporte HTTP compartilhado por todos os módulos de domínio do [CommandClient].
/// Centraliza a instância do [Dio], `baseUrl`, autenticação (`Authorization: Bearer`
/// sobre HTTPS com certificate pinning ou `X-API-KEY` em loopback/web), `Accept-Language`
/// e a construção padronizada do cabeçalho `X-Device-Id`.
class CommandHttpTransport {
  static const String apiKeyHeader = 'X-API-KEY';
  static const String authorizationHeader = 'Authorization';
  static const String acceptLanguageHeader = 'Accept-Language';
  static const String deviceIdHeader = 'X-Device-Id';
  static final Logger _logger = Logger('CommandClient');

  static String sanitizeError(Object error) => error
      .toString()
      .replaceAll(RegExp(r'access_token=[^&\s]+'), 'access_token=***')
      .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer ***');

  void logWarning(String operation, Object error) {
    _logger.warning('$operation failed: ${sanitizeError(error)}');
  }

  final Dio dio;
  final String baseUrl;
  final bool _customDio;
  String? _certificatePin;
  PinnedTlsConfig? _activePinnedConfig;
  bool _isPinnedAdapterActive = false;

  CommandHttpTransport({required this.baseUrl, Dio? dio})
    : _customDio = dio != null,
      dio = dio ?? Dio() {
    this.dio.options.baseUrl = baseUrl;
    if (dio == null) {
      this.dio.options.connectTimeout = const Duration(seconds: 5);
    }
    // O PC traduz o que manda (tipos de ação, erros) pelo idioma do app.
    this.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          options.headers[acceptLanguageHeader] = AppLanguage.header;
          handler.next(options);
        },
      ),
    );
  }

  void setBaseUrl(String url) {
    dio.options.baseUrl = url;
    _applyPinnedAdapter();
  }

  /// Endereço em uso agora (muda ao trocar de PC).
  String get currentBaseUrl => dio.options.baseUrl;

  /// Define (ou remove) a chave de API enviada em todas as requisições (header X-API-KEY).
  void setApiKey(String? key) {
    if (key == null || key.isEmpty) {
      dio.options.headers.remove(apiKeyHeader);
    } else {
      dio.options.headers.remove(authorizationHeader);
      dio.options.headers[apiKeyHeader] = key;
    }
  }

  /// Retorna a chave de API configurada no cliente, se houver.
  String? get apiKey => dio.options.headers[apiKeyHeader] as String?;

  /// Define (ou remove) o token Bearer por dispositivo (`Authorization: Bearer <token>`).
  /// Quando definido, remove `X-API-KEY` para garantir autenticação exclusiva por dispositivo.
  void setBearerToken(String? token) {
    if (token == null || token.isEmpty) {
      dio.options.headers.remove(authorizationHeader);
    } else {
      dio.options.headers.remove(apiKeyHeader);
      dio.options.headers[authorizationHeader] = 'Bearer $token';
    }
  }

  /// Retorna o token Bearer configurado no cliente, se houver.
  String? get bearerToken {
    final header = dio.options.headers[authorizationHeader] as String?;
    if (header == null || !header.toLowerCase().startsWith('bearer ')) {
      return null;
    }
    final value = header.substring('Bearer '.length).trim();
    return value.isEmpty ? null : value;
  }

  /// Define (ou limpa) o pin SHA-256 do certificado TLS esperado para o [currentBaseUrl].
  void setCertificatePin(String? pin, {String? baseUrl}) {
    if (baseUrl != null) {
      dio.options.baseUrl = baseUrl;
    }
    _certificatePin = (pin == null || pin.trim().isEmpty)
        ? null
        : pin.trim().toLowerCase();
    _applyPinnedAdapter();
  }

  /// Retorna o pin SHA-256 configurado, se houver.
  String? get certificatePin => _certificatePin;

  /// Configura o transporte para HTTPS com certificate pinning e token Bearer por dispositivo.
  void configurePinnedHttps({
    required String baseUrl,
    required String bearerToken,
    required String certificatePin,
  }) {
    dio.options.baseUrl = baseUrl;
    _certificatePin = certificatePin.trim().toLowerCase();
    setBearerToken(bearerToken);
    _applyPinnedAdapter();
  }

  /// Configura o transporte para HTTP sem certificate pinning, limpando
  /// credenciais Bearer e aplicando a chave de API informada em uma única etapa.
  void configureUnpinnedHttp({required String baseUrl, String? apiKey}) {
    dio.options.baseUrl = baseUrl;
    _certificatePin = null;
    setBearerToken(null);
    setApiKey(apiKey);
    _applyPinnedAdapter();
  }

  /// Fecha o [Dio] gerenciado internamente por este transporte.
  /// Não altera nem fecha instâncias injetadas externamente (`dio` customizado).
  void close({bool force = false}) {
    if (_customDio) return;
    dio.close(force: force);
  }

  void _applyPinnedAdapter() {
    if (_customDio || kIsWeb) return;
    final config = PinnedTlsConfig.tryFromBaseUrl(
      dio.options.baseUrl,
      _certificatePin,
    );
    final shouldBePinned = config != null;
    if (shouldBePinned == _isPinnedAdapterActive &&
        config == _activePinnedConfig) {
      return;
    }

    final previousAdapter = dio.httpClientAdapter;
    dio.httpClientAdapter = config != null
        ? createPinnedDioAdapter(config)
        : HttpClientAdapter();
    _activePinnedConfig = config;
    _isPinnedAdapterActive = shouldBePinned;
    previousAdapter.close(force: true);
  }

  /// Monta o mapa de cabeçalhos incluindo `X-Device-Id` quando informado.
  Map<String, dynamic> deviceHeaders(
    String? deviceId, {
    Map<String, dynamic>? extra,
  }) {
    return <String, dynamic>{
      if (deviceId != null) deviceIdHeader: deviceId,
      if (extra != null) ...extra,
    };
  }

  /// Cria [Options] com `X-Device-Id` e opções extras, ou `null` quando nada é necessário.
  Options? deviceOptions(
    String? deviceId, {
    Map<String, dynamic>? extraHeaders,
    ResponseType? responseType,
    String? contentType,
  }) {
    final headers = deviceHeaders(deviceId, extra: extraHeaders);
    if (headers.isEmpty && responseType == null && contentType == null) {
      return null;
    }
    return Options(
      headers: headers.isNotEmpty ? headers : null,
      responseType: responseType,
      contentType: contentType,
    );
  }

  Future<dynamic> getJson(String path) async {
    final response = await dio.get(path);
    return response.data;
  }

  Future<dynamic> postJson(String path, [Object? body]) async {
    final response = await dio.post(path, data: body);
    return response.data;
  }

  Future<dynamic> deleteJson(String path) async {
    final response = await dio.delete(path);
    return response.data;
  }
}
