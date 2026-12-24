import 'package:command/core/i18n/i18n.dart';
import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/integration_models.dart';

class IntegrationsClient {
  final CommandHttpTransport _transport;

  IntegrationsClient(this._transport);

  // ---- Lista e integrações com conta ----

  /// Lista todas as integrações com seu estado de conexão (`GET /api/integrations`).
  Future<List<IntegrationSummary>> getIntegrations() async {
    final response = await _transport.dio.get('/api/integrations');
    final data = response.data;
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => IntegrationSummary.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// Consulta o estado de uma integração com conta (`GET /api/integrations/{name}`).
  Future<AccountIntegrationStatus> getAccountIntegration(String name) async {
    final response = await _transport.dio.get('/api/integrations/$name');
    return AccountIntegrationStatus.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  /// Configura/conecta uma integração com conta (`POST /api/integrations/{name}`).
  Future<AccountIntegrationStatus> configureAccountIntegration(
    String name,
    Map<String, String> fields,
  ) async {
    final response = await _transport.dio.post(
      '/api/integrations/$name',
      data: fields,
    );
    return AccountIntegrationStatus.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  /// Desconecta/remove credenciais de uma integração com conta (`DELETE /api/integrations/{name}`).
  Future<AccountIntegrationStatus> logoutAccountIntegration(String name) async {
    final response = await _transport.dio.delete('/api/integrations/$name');
    return AccountIntegrationStatus.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  // ---- Discord ----

  /// Estado atual do Discord ou null se indisponível.
  Future<DiscordState?> getDiscordState({bool throwOnError = false}) async {
    try {
      final response = await _transport.dio.get('/api/discord/state');
      return DiscordState.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } catch (e) {
      _transport.logWarning('getDiscordState', e);
      if (throwOnError) rethrow;
      return null;
    }
  }

  /// Servidores do Discord do usuário.
  Future<List<DiscordGuild>> getDiscordGuilds() async {
    try {
      final r = await _transport.dio.get('/api/discord/guilds');
      return (r.data as List)
          .map(
            (e) => DiscordGuild.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
    } catch (e) {
      _transport.logWarning('getDiscordGuilds', e);
      return [];
    }
  }

  /// Canais de voz de um servidor.
  Future<List<DiscordChannel>> getDiscordChannels(String guildId) async {
    try {
      final r = await _transport.dio.get('/api/discord/channels/$guildId');
      return (r.data as List)
          .map(
            (e) => DiscordChannel.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
    } catch (e) {
      _transport.logWarning('getDiscordChannels', e);
      return [];
    }
  }

  /// Salva as credenciais do app Discord (Client ID + Secret) no PC.
  Future<void> setDiscordConfig(String clientId, String clientSecret) async {
    await _transport.dio.post(
      '/api/discord/config',
      data: {'clientId': clientId, 'clientSecret': clientSecret},
    );
  }

  /// Conecta ao Discord (abre o popup de autorização no PC na 1ª vez).
  /// Preserva [DioException] ou lança [StateError] com mensagem legível para `friendlyPcError`.
  Future<DiscordState> connectDiscord() async {
    try {
      final r = await _transport.dio.post('/api/discord/connect');
      return DiscordState.fromJson(Map<String, dynamic>.from(r.data as Map));
    } on DioException catch (e) {
      _rethrowOrStateError(
        e,
        tr('Falha ao conectar — o Discord está aberto no PC?'),
      );
    }
  }

  /// Sons da soundboard NATIVA do Discord.
  Future<List<DiscordSoundboardSound>> getDiscordSoundboardSounds() async {
    try {
      final r = await _transport.dio.get('/api/discord/soundboard-sounds');
      return (r.data as List)
          .map(
            (e) => DiscordSoundboardSound.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList();
    } catch (e) {
      _transport.logWarning('getDiscordSoundboardSounds', e);
      return [];
    }
  }

  /// Toca um som da soundboard nativa do Discord no canal de voz atual.
  Future<void> playDiscordSoundboard(String soundId, String? guildId) async {
    await _transport.dio.post(
      '/api/discord/play-soundboard',
      data: {'soundId': soundId, 'guildId': guildId},
    );
  }

  // ---- OBS ----

  /// Estado do OBS ou null se indisponível.
  Future<ObsState?> getObsState({bool throwOnError = false}) async {
    try {
      final r = await _transport.dio.get('/api/obs/state');
      return ObsState.fromJson(Map<String, dynamic>.from(r.data as Map));
    } catch (e) {
      _transport.logWarning('getObsState', e);
      if (throwOnError) rethrow;
      return null;
    }
  }

  /// Salva a config do OBS (host/porta/senha do obs-websocket).
  Future<void> setObsConfig(String host, int port, String? password) async {
    await _transport.dio.post(
      '/api/obs/config',
      data: {'host': host, 'port': port, 'password': password},
    );
  }

  /// Conecta no OBS (obs-websocket). Preserva [DioException] ou lança [StateError] legível.
  Future<ObsState> connectObs() async {
    try {
      final r = await _transport.dio.post('/api/obs/connect');
      return ObsState.fromJson(Map<String, dynamic>.from(r.data as Map));
    } on DioException catch (e) {
      _rethrowOrStateError(
        e,
        tr('Falha ao conectar no OBS (obs-websocket ativo?)'),
      );
    }
  }

  // ---- Tuya / Smart Life ----

  /// Estado do plugin: paired/connected/push + os dispositivos com status e funções.
  Future<TuyaState?> getTuyaState({bool throwOnError = false}) async {
    try {
      final r = await _transport.dio.get('/api/tuya/state');
      return TuyaState.fromJson(Map<String, dynamic>.from(r.data as Map));
    } catch (e) {
      _transport.logWarning('getTuyaState', e);
      if (throwOnError) rethrow;
      return null;
    }
  }

  /// Passo 1 do pareamento: devolve `qrPayload` para renderizar o QR na tela.
  Future<TuyaPairingStartResult> startTuyaPairing(String userCode) async {
    try {
      final r = await _transport.dio.post(
        '/api/tuya/pair/start',
        data: {'userCode': userCode},
      );
      return TuyaPairingStartResult.fromJson(
        Map<String, dynamic>.from(r.data as Map),
      );
    } on DioException catch (e) {
      _rethrowOrStateError(e, tr('Falha ao gerar o QR de pareamento'));
    }
  }

  /// Passo 2: chamar em laço. `false` = ainda não escaneado (não é erro).
  /// Preserva [DioException] quando o QR expirou (HTTP 410) e outro precisa ser gerado.
  Future<bool> pollTuyaPairing() async {
    try {
      final r = await _transport.dio.post('/api/tuya/pair/poll');
      return (r.data as Map)['scanned'] == true;
    } on DioException catch (e) {
      _rethrowOrStateError(e, tr('Falha ao verificar o pareamento'));
    }
  }

  /// Reenumera os dispositivos na nuvem. Caro em cota — só a pedido do usuário.
  Future<TuyaState> refreshTuyaDevices() async {
    try {
      final r = await _transport.dio.post('/api/tuya/devices/refresh');
      return TuyaState.fromJson(Map<String, dynamic>.from(r.data as Map));
    } on DioException catch (e) {
      _rethrowOrStateError(e, tr('Falha ao atualizar os dispositivos'));
    }
  }

  /// Dispara um comando avulso (usado pelo botão "testar" do editor).
  Future<void> sendTuyaCommand(
    String deviceId,
    String code,
    Object? value,
  ) async {
    try {
      await _transport.dio.post(
        '/api/tuya/command',
        data: {'deviceId': deviceId, 'code': code, 'value': value},
      );
    } on DioException catch (e) {
      _rethrowOrStateError(e, tr('Falha ao enviar o comando'));
    }
  }

  /// Revoga a sessão local da Tuya no configurador (sem desparear apps OEM).
  Future<TuyaState> revokeTuyaAccount() async {
    try {
      final r = await _transport.dio.post('/api/tuya/revoke');
      return TuyaState.fromJson(Map<String, dynamic>.from(r.data as Map));
    } on DioException catch (e) {
      _rethrowOrStateError(e, tr('Falha ao desvincular conta'));
    }
  }

  static Never _rethrowOrStateError(DioException e, String fallback) {
    final status = e.response?.statusCode;
    final data = e.response?.data;
    if (e.response == null ||
        status == 401 ||
        status == 403 ||
        (data is Map && data['error'] != null)) {
      throw e;
    }
    throw StateError(fallback);
  }
}
