import 'dart:typed_data';
import 'package:crypto/crypto.dart';

import 'package:command/core/i18n/i18n.dart';
import 'package:dio/dio.dart';
import 'models/mixer_data.dart';
import 'models/audio_target.dart';
import 'models/mixer_entity.dart';
import 'models/mixer_master.dart';
import 'models/media_session.dart';
import 'models/deck_profile.dart';
import 'models/deck_action.dart';
import 'models/sound_result.dart';
import 'models/app_catalog_models.dart';
export 'models/app_catalog_models.dart';
import 'models/screenshot_models.dart';
export 'models/screenshot_models.dart';
import 'models/transfer_models.dart';
export 'models/transfer_models.dart';
import 'models/diagnostics_models.dart';
export 'models/diagnostics_models.dart';
import 'models/routine_models.dart';
export 'models/routine_models.dart';
import 'models/power_models.dart';
export 'models/power_models.dart';
import 'models/security_update_models.dart';
export 'models/security_update_models.dart';
import 'models/remote_input_models.dart';
export 'models/remote_input_models.dart';
import 'models/starter_template_models.dart';
export 'models/starter_template_models.dart';

class CommandClient {
  final Dio _dio;
  final String baseUrl;

  CommandClient({
    required String baseUrl,
    Dio? dio,
  })  : _dio = dio ?? Dio(),
        baseUrl = baseUrl {
    _dio.options.baseUrl = baseUrl;
    if (dio == null) {
      _dio.options.connectTimeout = const Duration(seconds: 5);
    }
    // O PC traduz o que manda (tipos de ação, erros) pelo idioma do app.
    _dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      options.headers['Accept-Language'] = AppLanguage.header;
      handler.next(options);
    }));
  }

  void setBaseUrl(String url) {
    _dio.options.baseUrl = url;
  }

  /// Endereço em uso agora (muda ao trocar de PC).
  String get currentBaseUrl => _dio.options.baseUrl;

  /// Define (ou remove) a chave de API enviada em todas as requisições (header X-API-KEY).
  void setApiKey(String? key) {
    if (key == null || key.isEmpty) {
      _dio.options.headers.remove('X-API-KEY');
    } else {
      _dio.options.headers['X-API-KEY'] = key;
    }
  }

  /// Retorna a chave de API configurada no cliente, se houver.
  String? get apiKey => _dio.options.headers['X-API-KEY'] as String?;

  Future<List<MixerEntity>> getOutputs() async {
    final response = await _dio.get('/api/v1/Mixer/out');
    return (response.data as List)
        .map((e) => MixerEntity.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<MixerEntity> getOutput(String id) async {
    final response = await _dio.get('/api/v1/Mixer/out/$id');
    return MixerEntity.fromJson(response.data as Map<String, dynamic>);
  }

  Future<MixerMaster> setOutput(String id, MixerData data) async {
    final response = await _dio.put(
      '/api/v1/Mixer/out/$id',
      data: data.toJson(),
    );
    return MixerMaster.fromJson(response.data as Map<String, dynamic>);
  }

  Future<List<MixerEntity>> getInputs() async {
    final response = await _dio.get('/api/v1/Mixer/in');
    return (response.data as List)
        .map((e) => MixerEntity.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<MixerEntity> getInput(String id) async {
    final response = await _dio.get('/api/v1/Mixer/in/$id');
    return MixerEntity.fromJson(response.data as Map<String, dynamic>);
  }

  Future<MixerMaster> setInput(String id, MixerData data) async {
    final response = await _dio.put(
      '/api/v1/Mixer/in/$id',
      data: data.toJson(),
    );
    return MixerMaster.fromJson(response.data as Map<String, dynamic>);
  }

  Future<Map<String, String?>> getDefaultDevices() async {
    final response = await _dio.get('/api/v1/Mixer/default');
    final data = response.data is Map ? response.data as Map : const {};
    return {
      'defaultOutput': data['defaultOutput'] as String?,
      'defaultInput': data['defaultInput'] as String?,
    };
  }

  Future<Map<String, String?>> setDefaultDevice(String id) async {
    final response = await _dio.put('/api/v1/Mixer/default/$id');
    final data = response.data is Map ? response.data as Map : const {};
    return {
      'defaultOutput': data['defaultOutput'] as String?,
      'defaultInput': data['defaultInput'] as String?,
    };
  }

  Future<Map<String, dynamic>> mute(AudioTarget target) async {
    final response = await _dio.post(
      '/api/Software/mute',
      data: target.toJson(),
    );
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> toggleMute(AudioTarget target) async {
    final response = await _dio.post(
      '/api/Software/toggle-mute',
      data: target.toJson(),
    );
    return response.data as Map<String, dynamic>;
  }

  /// Estado de mute atual de um processo (null se não houver sessão de áudio).
  Future<bool?> getMuteState(String process) async {
    final response = await _dio.get('/api/Software/mute-state/$process');
    final data = response.data;
    if (data is Map && data['muted'] is bool) return data['muted'] as bool;
    return null;
  }

  /// Estado atual do Discord (connected/mute/deaf/channelId/channelName/
  /// inputVolume/outputVolume/voiceMode/participants) ou null se indisponível.
  Future<Map<String, dynamic>?> getDiscordState() async {
    try {
      final response = await _dio.get('/api/discord/state');
      return (response.data as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// Servidores do Discord do usuário ([{id, name}]).
  Future<List<Map<String, String>>> getDiscordGuilds() async {
    try {
      final r = await _dio.get('/api/discord/guilds');
      return (r.data as List)
          .map<Map<String, String>>(
              (e) => {'id': '${e['id']}', 'name': '${e['name'] ?? ''}'})
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Canais de voz de um servidor ([{id, name}]).
  Future<List<Map<String, String>>> getDiscordChannels(String guildId) async {
    try {
      final r = await _dio.get('/api/discord/channels/$guildId');
      return (r.data as List)
          .map<Map<String, String>>(
              (e) => {'id': '${e['id']}', 'name': '${e['name'] ?? ''}'})
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Salva as credenciais do app Discord (Client ID + Secret) no PC.
  Future<void> setDiscordConfig(String clientId, String clientSecret) async {
    await _dio.post('/api/discord/config',
        data: {'clientId': clientId, 'clientSecret': clientSecret});
  }

  /// Conecta ao Discord (abre o popup de autorização no PC na 1ª vez).
  /// Lança [Exception] com mensagem legível em caso de erro.
  Future<Map<String, dynamic>> connectDiscord() async {
    try {
      final r = await _dio.post('/api/discord/connect');
      return (r.data as Map).cast<String, dynamic>();
    } on DioException catch (e) {
      final data = e.response?.data;
      final msg = (data is Map && data['error'] != null)
          ? '${data['error']}'
          : tr('Falha ao conectar — o Discord está aberto no PC?');
      throw Exception(msg);
    }
  }

  /// Sons da soundboard NATIVA do Discord ([{soundId, name, guildId, emojiName}]).
  Future<List<Map<String, String>>> getDiscordSoundboardSounds() async {
    try {
      final r = await _dio.get('/api/discord/soundboard-sounds');
      return (r.data as List)
          .map<Map<String, String>>((e) => {
                'soundId': '${e['soundId'] ?? ''}',
                'name': '${e['name'] ?? ''}',
                'guildId': '${e['guildId'] ?? ''}',
                'emojiName': '${e['emojiName'] ?? ''}',
              })
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Toca um som da soundboard nativa do Discord no canal de voz atual.
  Future<void> playDiscordSoundboard(String soundId, String? guildId) async {
    await _dio.post('/api/discord/play-soundboard',
        data: {'soundId': soundId, 'guildId': guildId});
  }

  // ---- OBS ----
  /// Estado do OBS (connected/currentScene/recording/streaming/virtualCam/
  /// replayBuffer/scenes/audioInputs) ou null se indisponível.
  Future<Map<String, dynamic>?> getObsState() async {
    try {
      final r = await _dio.get('/api/obs/state');
      return (r.data as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// Salva a config do OBS (host/porta/senha do obs-websocket).
  Future<void> setObsConfig(String host, int port, String? password) async {
    await _dio.post('/api/obs/config',
        data: {'host': host, 'port': port, 'password': password});
  }

  /// Conecta no OBS (obs-websocket). Lança [Exception] legível em caso de erro.
  Future<Map<String, dynamic>> connectObs() async {
    try {
      final r = await _dio.post('/api/obs/connect');
      return (r.data as Map).cast<String, dynamic>();
    } on DioException catch (e) {
      final data = e.response?.data;
      final msg = (data is Map && data['error'] != null)
          ? '${data['error']}'
          : tr('Falha ao conectar no OBS (obs-websocket ativo?)');
      throw Exception(msg);
    }
  }

  // ---- Tuya / Smart Life ----
  /// Estado do plugin: paired/connected/push + os dispositivos com status e funções.
  Future<Map<String, dynamic>?> getTuyaState() async {
    try {
      final r = await _dio.get('/api/tuya/state');
      return (r.data as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// Passo 1 do pareamento: devolve `qrPayload` para renderizar o QR na tela.
  Future<Map<String, dynamic>> startTuyaPairing(String userCode) async {
    try {
      final r = await _dio
          .post('/api/tuya/pair/start', data: {'userCode': userCode});
      return (r.data as Map).cast<String, dynamic>();
    } on DioException catch (e) {
      throw Exception(_tuyaError(e, tr('Falha ao gerar o QR de pareamento')));
    }
  }

  /// Passo 2: chamar em laço. `false` = ainda não escaneado (não é erro).
  /// Lança [Exception] quando o QR expirou (HTTP 410) e outro precisa ser gerado.
  Future<bool> pollTuyaPairing() async {
    try {
      final r = await _dio.post('/api/tuya/pair/poll');
      return (r.data as Map)['scanned'] == true;
    } on DioException catch (e) {
      throw Exception(_tuyaError(e, tr('Falha ao verificar o pareamento')));
    }
  }

  /// Reenumera os dispositivos na nuvem. Caro em cota — só a pedido do usuário.
  Future<Map<String, dynamic>> refreshTuyaDevices() async {
    try {
      final r = await _dio.post('/api/tuya/devices/refresh');
      return (r.data as Map).cast<String, dynamic>();
    } on DioException catch (e) {
      throw Exception(_tuyaError(e, tr('Falha ao atualizar os dispositivos')));
    }
  }

  /// Dispara um comando avulso (usado pelo botão "testar" do editor).
  Future<void> sendTuyaCommand(
      String deviceId, String code, Object? value) async {
    try {
      await _dio.post('/api/tuya/command',
          data: {'deviceId': deviceId, 'code': code, 'value': value});
    } on DioException catch (e) {
      throw Exception(_tuyaError(e, tr('Falha ao enviar o comando')));
    }
  }

  /// Revoga a sessão local da Tuya no configurador (sem desparear apps OEM).
  Future<Map<String, dynamic>> revokeTuyaAccount() async {
    try {
      final r = await _dio.post('/api/tuya/revoke');
      return (r.data as Map).cast<String, dynamic>();
    } on DioException catch (e) {
      throw Exception(_tuyaError(e, tr('Falha ao desvincular conta')));
    }
  }

  static String _tuyaError(DioException e, String fallback) {
    final data = e.response?.data;
    return (data is Map && data['error'] != null) ? '${data['error']}' : fallback;
  }

  // Media Control methods
  Future<List<MediaSession>> getMediaSessions() async {
    final response = await _dio.get('/api/v1/Media/sessions');
    return (response.data as List)
        .map((e) => MediaSession.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<MediaSession> getMediaSession(String id) async {
    final response = await _dio.get('/api/v1/Media/sessions/$id');
    return MediaSession.fromJson(response.data as Map<String, dynamic>);
  }

  /// Envia um comando de transporte e devolve o que o backend aplicou:
  /// `sessionId` (pode diferir do pedido, quando o id salvo nao existe mais) e
  /// `playing` (estado logo apos o comando). Mapa vazio se a resposta vier sem corpo.
  Future<Map<String, dynamic>> sendMediaCommand(String id, String command) async {
    final response = await _dio.post(
      '/api/v1/Media/sessions/$id/command',
      data: {'command': command},
    );
    final data = response.data;
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  // StreamDeck methods
  Future<List<DeckProfile>> getProfiles() async {
    final response = await _dio.get('/api/StreamDeck/profiles');
    return (response.data as List)
        .map((e) => DeckProfile.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<DeckProfile> getProfile(String id) async {
    final response = await _dio.get('/api/StreamDeck/profiles/$id');
    return DeckProfile.fromJson(response.data as Map<String, dynamic>);
  }

  Future<DeckProfile> saveProfile(DeckProfile profile) async {
    final response = await _dio.post(
      '/api/StreamDeck/profiles',
      data: profile.toJson(),
    );
    final payload = response.data;
    return payload is Map<String, dynamic> ? DeckProfile.fromJson(payload) : profile;
  }

  Future<void> transferDeckButton({
    required bool duplicate,
    required DeckProfile source,
    required DeckProfile target,
    required String buttonId,
    required int row,
    required int column,
  }) async {
    await _dio.post('/api/StreamDeck/buttons/transfer', data: {
      'operation': duplicate ? 'duplicate' : 'move',
      'sourceProfileId': source.id,
      'sourceRevision': source.revision,
      'targetProfileId': target.id,
      'targetRevision': target.revision,
      'buttonId': buttonId,
      'row': row,
      'column': column,
    });
  }

  Future<void> deleteProfile(String id) async {
    await _dio.delete('/api/StreamDeck/profiles/$id');
  }

  /// Aperta um botão salvo: o PC lê a ação do perfil. É o caminho do deck — o
  /// /execute com ação avulsa recusa (403), de fora do PC, ações que rodam código.
  /// Dispara uma ação tipada que não executa código arbitrário (mídia, volume, app do catálogo).
  Future<void> executeDeckAction(String type, Map<String, String> parameters) async {
    await _dio.post('/api/StreamDeck/execute', data: {
      'type': type,
      'parameters': parameters,
    });
  }

  Future<void> pressButton(String profileId, String buttonId,
      {String gesture = 'tap', bool confirmed = false}) async {
    await _dio.post(
      '/api/StreamDeck/press',
      data: {
        'profileId': profileId,
        'buttonId': buttonId,
        'gesture': gesture,
        'confirmed': confirmed,
      },
    );
  }

  /// Exporta backup .command (ZIP); também lê arquivos legados .droiddeck.
  Future<List<int>> exportBackup() async {
    final response = await _dio.get<List<int>>('/api/backup',
        options: Options(responseType: ResponseType.bytes));
    return response.data ?? const [];
  }

  /// Restaura backup .command, .droiddeck legado ou perfil Elgato .streamDeckProfile.
  /// Devolve o relatório completo da importação; lança [PrivilegedImportBlockedException]
  /// quando o servidor remoto bloqueia ações privilegiadas e oferece importação segura.
  Future<BackupImportResult> importBackupDetailed(
    List<int> bytes, {
    bool stripPrivileged = false,
  }) async {
    try {
      // Bytes direto (não Stream): no navegador o Dio só envia corpo binário assim.
      final response = await _dio.post(
        '/api/backup',
        queryParameters: stripPrivileged ? {'stripPrivileged': 'true'} : null,
        data: Uint8List.fromList(bytes),
        options: Options(contentType: 'application/octet-stream'),
      );
      final data = response.data;
      if (data is Map) {
        return BackupImportResult.fromJson(Map<String, dynamic>.from(data));
      }
      return const BackupImportResult(imported: 0);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (e.response?.statusCode == 403 &&
          data is Map &&
          data['errorCode'] == 'PRIVILEGED_ACTIONS_BLOCKED') {
        final map = Map<String, dynamic>.from(data);
        final rawBtns = map['privilegedButtons'] as List? ?? const [];
        throw PrivilegedImportBlockedException(
          message: map['error'] as String? ?? '',
          canStripPrivileged: map['canStripPrivileged'] == true,
          privilegedCount: (map['privilegedCount'] as num?)?.toInt() ?? 0,
          safeButtonCount: (map['safeButtonCount'] as num?)?.toInt() ?? 0,
          privilegedButtons: rawBtns.map((e) => '$e').toList(),
        );
      }
      rethrow;
    }
  }

  /// Restaura backup .command ou .droiddeck legado. Devolve quantos perfis entraram.
  Future<int> importBackup(List<int> bytes) async {
    final result = await importBackupDetailed(bytes);
    return result.imported;
  }

  /// Lista os modelos iniciais (starter templates) embutidos no CommandPC.
  Future<List<StarterTemplateSummary>> getStarterTemplates() async {
    final response = await _dio.get('/api/templates');
    final data = response.data;
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((m) => StarterTemplateSummary.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Aplica um modelo inicial criando um novo perfil populado no CommandPC.
  Future<DeckProfile> applyStarterTemplate(String templateId) async {
    final response = await _dio.post('/api/templates/$templateId/apply');
    return DeckProfile.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  /// Catálogo dos tipos de ação (GET /api/actions/schema). Servidores anteriores
  /// à 1.8 não têm o endpoint: aí lança, e o editor usa o catálogo embutido.
  Future<List<Map<String, dynamic>>> getActionSchema() async {
    final response = await _dio.get('/api/actions/schema');
    return (response.data as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  /// Estado atual de um provedor de ação (o mesmo que vai pelo SignalR).
  Future<Map<String, dynamic>?> getActionState(String type) async {
    final response = await _dio.get('/api/actions/state/$type');
    final data = response.data;
    return data is Map ? Map<String, dynamic>.from(data) : null;
  }

  /// GET genérico para as listas de opções que o schema aponta (cenas, filtros...).
  Future<dynamic> getJson(String path) async {
    final response = await _dio.get(path);
    return response.data;
  }

  Future<dynamic> postJson(String path, [Object? body]) async {
    final response = await _dio.post(path, data: body);
    return response.data;
  }

  Future<dynamic> deleteJson(String path) async {
    final response = await _dio.delete(path);
    return response.data;
  }

  Future<void> executeAction(DeckAction action) async {
    await _dio.post(
      '/api/StreamDeck/execute',
      data: action.toJson(),
    );
  }

  /// Grade física do deck persistida no PC ({rows, columns}).
  Future<Map<String, int>?> getLayout() async {
    try {
      final r = await _dio.get('/api/StreamDeck/layout');
      final m = (r.data as Map);
      return {
        'rows': (m['rows'] as num).toInt(),
        'columns': (m['columns'] as num).toInt(),
      };
    } catch (_) {
      return null;
    }
  }

  /// O celular reporta quantos botões cabem inteiros na tela.
  Future<void> saveLayout(int rows, int columns) async {
    await _dio.post(
      '/api/StreamDeck/layout',
      data: {'rows': rows, 'columns': columns},
    );
  }

  // ---- Soundboard (MyInstants) ----
  /// Busca sons no MyInstants (proxiado pelo backend).
  Future<List<SoundResult>> searchSounds(String query) async {
    try {
      final r = await _dio.get('/api/Soundboard/search',
          queryParameters: {'q': query});
      return (r.data as List)
          .map((e) => SoundResult.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Sons em alta no MyInstants.
  Future<List<SoundResult>> getTrendingSounds() async {
    try {
      final r = await _dio.get('/api/Soundboard/trending');
      return (r.data as List)
          .map((e) => SoundResult.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Toca um som no PC (sai pelo dispositivo configurado — cabo/monitor).
  Future<void> playSound(String id, String url, String title) async {
    await _dio.post('/api/Soundboard/play',
        data: {'id': id, 'url': url, 'title': title});
  }

  /// Para tudo que estiver tocando na soundboard.
  Future<void> stopSounds() async {
    await _dio.post('/api/Soundboard/stop');
  }

  /// Dispositivos de saída de áudio disponíveis ([{id, name}]).
  Future<List<Map<String, String>>> getSoundDevices() async {
    try {
      final r = await _dio.get('/api/Soundboard/devices');
      return (r.data as List)
          .map<Map<String, String>>(
              (e) => {'id': '${e['id']}', 'name': '${e['name'] ?? ''}'})
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Config da soundboard ({cableDeviceId, monitorDeviceId, monitorEnabled, volume}).
  Future<Map<String, dynamic>?> getSoundboardConfig() async {
    try {
      final r = await _dio.get('/api/Soundboard/config');
      return (r.data as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// Salva a config da soundboard (seleção de dispositivos + volume).
  Future<void> saveSoundboardConfig({
    String? cableDeviceId,
    String? monitorDeviceId,
    bool? monitorEnabled,
    int? volume,
  }) async {
    await _dio.post('/api/Soundboard/config', data: {
      'cableDeviceId': cableDeviceId,
      'monitorDeviceId': monitorDeviceId,
      'monitorEnabled': monitorEnabled,
      'volume': volume,
    });
  }

  /// Lista os aplicativos autorizados na allowlist do PC.
  Future<List<AllowedApp>> getApps() async {
    final response = await _dio.get('/api/apps');
    return (response.data as List)
        .map((e) => AllowedApp.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Inicia um aplicativo autorizado no PC com proteção contra repetição.
  Future<CommandJob> launchApp(
    String appId, {
    required String requestId,
    String? deviceId,
  }) async {
    final response = await _dio.post(
      '/api/apps/$appId/launch',
      data: {
        'requestId': requestId,
        'deviceId': deviceId,
      },
    );
    return CommandJob.fromJson(response.data as Map<String, dynamic>);
  }

  /// Encerra um aplicativo autorizado com confirmação obrigatória.
  Future<CommandJob> killApp(
    String appId, {
    required String requestId,
    required bool confirmed,
    int? processId,
    DateTime? startTimeUtc,
    String? deviceId,
  }) async {
    final response = await _dio.post(
      '/api/apps/$appId/kill',
      data: {
        'requestId': requestId,
        'confirmed': confirmed,
        'processId': processId,
        'startTimeUtc': startTimeUtc?.toIso8601String(),
        'deviceId': deviceId,
      },
    );
    return CommandJob.fromJson(response.data as Map<String, dynamic>);
  }

  /// Obtém histórico recente de execuções no PC.
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 50}) async {
    final response = await _dio.get(
      '/api/jobs',
      queryParameters: {
        if (deviceId != null) 'deviceId': deviceId,
        'limit': limit,
      },
    );
    return (response.data as List)
        .map((e) => CommandJob.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Limpa o histórico de execuções.
  Future<void> clearJobs({String? deviceId}) async {
    await _dio.delete(
      '/api/jobs',
      queryParameters: {
        if (deviceId != null) 'deviceId': deviceId,
      },
    );
  }

  /// Solicita uma captura manual do monitor principal no PC.
  Future<ScreenshotInfo> captureScreenshot({
    required String requestId,
    String? deviceId,
  }) async {
    final response = await _dio.post(
      '/api/screenshots/capture',
      data: {
        'requestId': requestId,
        if (deviceId != null) 'deviceId': deviceId,
      },
    );
    return ScreenshotInfo.fromJson(response.data as Map<String, dynamic>);
  }

  /// Obtém os bytes da imagem de uma captura de tela ativa.
  Future<Uint8List> getScreenshotBytes(
    String screenshotId, {
    String? deviceId,
  }) async {
    final response = await _dio.get<List<int>>(
      '/api/screenshots/$screenshotId',
      queryParameters: {
        if (deviceId != null) 'deviceId': deviceId,
      },
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data!);
  }

  /// Monta a URL completa para visualização da captura de tela.
  String getScreenshotUrl(String screenshotId, {String? deviceId}) {
    final base = _dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/screenshots/$screenshotId');
    if (deviceId != null) {
      return uri.replace(queryParameters: {'deviceId': deviceId}).toString();
    }
    return uri.toString();
  }

  /// Lista os arquivos autorizados na pasta de saída do PC ('outbound').
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async {
    final response = await _dio.get(
      '/api/transfers/outbound',
      options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
    );
    final list = response.data as List<dynamic>;
    return list.map((e) => TransferItem.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Navega de forma segura pelos subdiretórios de 'outbound' ou 'inbound'.
  Future<DirectoryBrowseResult> browseDirectory(String rootId, {String? subPath, String? deviceId}) async {
    final response = await _dio.get(
      '/api/transfers/$rootId/browse',
      queryParameters: {
        if (subPath != null && subPath.isNotEmpty) 'subPath': subPath,
      },
      options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
    );
    return DirectoryBrowseResult.fromJson(response.data as Map<String, dynamic>);
  }

  /// Baixa um arquivo localizado em subpastas de 'outbound'.
  Future<FileDownloadData> downloadNestedFile(
    String relativePath, {
    String? deviceId,
    int? offset,
    int? length,
  }) async {
    final response = await _dio.get<List<int>>(
      '/api/transfers/outbound/download',
      queryParameters: {
        'path': relativePath,
        if (offset != null) 'offset': offset,
        if (length != null) 'length': length,
      },
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          if (deviceId != null) 'X-Device-Id': deviceId,
          if (offset != null) 'Range': 'bytes=$offset-${length != null ? (offset + length - 1) : ""}',
        },
      ),
    );
    final sha256 = response.headers.value('X-Checksum-Sha256') ?? '';
    final name = relativePath.split('/').last;
    return FileDownloadData(
      fileName: name,
      bytes: Uint8List.fromList(response.data!),
      checksumSha256: sha256,
    );
  }

  /// Baixa um arquivo da pasta de saída do PC e retorna os bytes e hash SHA-256.
  Future<FileDownloadData> downloadOutboundFile(
    String fileName, {
    String? deviceId,
    int? offset,
    int? length,
  }) async {
    final response = await _dio.get<List<int>>(
      '/api/transfers/outbound/$fileName',
      queryParameters: {
        if (offset != null) 'offset': offset,
        if (length != null) 'length': length,
      },
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          if (deviceId != null) 'X-Device-Id': deviceId,
          if (offset != null) 'Range': 'bytes=$offset-${length != null ? (offset + length - 1) : ""}',
        },
      ),
    );
    final sha256 = response.headers.value('X-Checksum-Sha256') ?? '';
    return FileDownloadData(
      fileName: fileName,
      bytes: Uint8List.fromList(response.data!),
      checksumSha256: sha256,
    );
  }

  /// Pastas de destino nomeadas que o PC autorizou para receber arquivos.
  Future<List<DestinationFolder>> listDestinations() async {
    final response = await _dio.get('/api/transfers/destinations');
    return (response.data as List<dynamic>)
        .map((e) => DestinationFolder.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Faz upload de um arquivo para o PC (pasta 'inbound' ou uma pasta de destino) com SHA-256 esperado e RequestId.
  /// [conflictPolicy]: 'replace' ou 'keepBoth' quando o nome já existe; sem ele o PC responde 409.
  Future<UploadTransferResult> uploadInboundFile({
    required String fileName,
    required Uint8List bytes,
    String? expectedSha256,
    String? requestId,
    String? deviceId,
    String rootId = 'inbound',
    String? conflictPolicy,
  }) async {
    final formData = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: fileName),
      'rootId': rootId,
      if (conflictPolicy != null) 'conflictPolicy': conflictPolicy,
      if (expectedSha256 != null) 'expectedSha256': expectedSha256,
      if (requestId != null) 'requestId': requestId,
    });

    final response = await _dio.post(
      '/api/transfers/upload',
      data: formData,
      options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
    );
    final item = TransferItem.fromJson(response.data as Map<String, dynamic>);
    return UploadTransferResult(success: true, item: item);
  }

  /// Consulta o status de um upload resumível em andamento no PC (T0.1 / T0.2).
  Future<ResumableUploadStatus> getResumableUploadStatus({
    required String uploadId,
    required String fileName,
    String? rootId,
    String? deviceId,
  }) async {
    final response = await _dio.get(
      '/api/transfers/upload/status',
      queryParameters: {
        'uploadId': uploadId,
        'fileName': fileName,
        if (rootId != null) 'rootId': rootId,
      },
      options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
    );
    return ResumableUploadStatus.fromJson(response.data as Map<String, dynamic>);
  }

  /// Envia um bloco individual de arquivo para o PC (T0.1 / T0.2).
  Future<ChunkUploadResponse> uploadChunk({
    required String uploadId,
    required String fileName,
    required int offset,
    required int totalSize,
    required bool isLastChunk,
    required Uint8List chunkBytes,
    String? expectedSha256,
    String? rootId,
    String? requestId,
    String? deviceId,
  }) async {
    final formData = FormData.fromMap({
      'uploadId': uploadId,
      'fileName': fileName,
      'offset': offset,
      'totalSize': totalSize,
      'isLastChunk': isLastChunk,
      'chunk': MultipartFile.fromBytes(chunkBytes, filename: '$fileName.part'),
      if (rootId != null) 'rootId': rootId,
      if (expectedSha256 != null) 'expectedSha256': expectedSha256,
      if (requestId != null) 'requestId': requestId,
    });

    final response = await _dio.post(
      '/api/transfers/upload/chunk',
      data: formData,
      options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
    );
    return ChunkUploadResponse.fromJson(response.data as Map<String, dynamic>);
  }

  /// Envia o arquivo por blocos com início imediato: a sessão é aberta só com metadados e o SHA-256 é
  /// calculado conforme os bytes são lidos para enviar, entregue na finalização. Nada é lido antes
  /// da preparação. Contra um PC anterior (rejeita a preparação sem hash com `INVALID_METADATA`) usa o
  /// caminho compatível, que pré-calcula o hash — sinalizado por [UploadPhase.legacyPreparing].
  Future<ChunkUploadResponse> uploadStream({
    required String sessionId,
    required String deviceId,
    required String fileName,
    required int length,
    required Stream<List<int>> Function(int start, int end) openRead,
    required String rootId,
    required CancelToken cancelToken,
    int confirmedOffset = 0,
    String? conflictPolicy,
    void Function(int confirmed)? onProgress,
    void Function(UploadPhase phase)? onPhase,
  }) async {
    const route = '/api/transfers/upload/session';
    final headers = {'X-Device-Id': deviceId, 'X-Upload-Session': sessionId};
    onPhase?.call(UploadPhase.connecting);
    Response<Map<String, dynamic>> prepared;
    try {
      prepared = await _dio.post<Map<String, dynamic>>(
        route,
        data: {
          'fileName': fileName,
          'totalSize': length,
          'confirmedOffset': confirmedOffset,
          'lateDigest': true,
          'rootId': rootId,
          if (conflictPolicy != null) 'conflictPolicy': conflictPolicy,
        },
        options: Options(headers: headers),
        cancelToken: cancelToken,
      );
    } on DioException catch (error) {
      final data = error.response?.data;
      // Só a rejeição explícita de metadados indica PC anterior; 401/403, timeout, disco e integridade não.
      if (error.response?.statusCode == 400 &&
          data is Map &&
          data['code'] == 'INVALID_METADATA') {
        return _uploadStreamLegacy(
          sessionId: sessionId,
          deviceId: deviceId,
          fileName: fileName,
          length: length,
          openRead: openRead,
          rootId: rootId,
          cancelToken: cancelToken,
          confirmedOffset: confirmedOffset,
          conflictPolicy: conflictPolicy,
          onProgress: onProgress,
          onPhase: onPhase,
        );
      }
      rethrow;
    }

    var result = ChunkUploadResponse.fromJson(prepared.data!);
    if (!result.success ||
        !result.lateDigest ||
        result.bytesReceived < 0 ||
        result.bytesReceived > length ||
        (result.isComplete && result.bytesReceived != length)) {
      throw const FormatException('O PC retornou um progresso inválido.');
    }
    onProgress?.call(result.bytesReceived);
    if (result.isComplete) {
      onPhase?.call(UploadPhase.done);
      return result;
    }

    final digestOut = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestOut);
    if (result.bytesReceived > 0) {
      // Retomada: reconstrói só o hash do prefixo já confirmado, sem retransmiti-lo.
      onPhase?.call(UploadPhase.resuming);
      await for (final bytes in openRead(0, result.bytesReceived)) {
        if (cancelToken.isCancelled) throw cancelToken.cancelError!;
        hasher.add(bytes);
      }
    }

    onPhase?.call(UploadPhase.sending);
    const blockSize = 4 * 1024 * 1024;
    while (result.bytesReceived < length) {
      final start = result.bytesReceived;
      final end = start + blockSize < length ? start + blockSize : length;
      // O bloco fica em memória (4 MiB) só até o PC confirmar; o hash o consome depois do ACK.
      final block = <Uint8List>[];
      await for (final bytes in openRead(start, end)) {
        if (cancelToken.isCancelled) throw cancelToken.cancelError!;
        block.add(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
      }
      if (block.fold<int>(0, (sum, b) => sum + b.length) != end - start) {
        throw const FormatException('O arquivo compartilhado foi alterado.');
      }
      final response = await _dio.put<Map<String, dynamic>>(
        route,
        queryParameters: {'offset': start},
        data: Stream<List<int>>.fromIterable(block),
        options: Options(
          contentType: 'application/octet-stream',
          headers: {...headers, Headers.contentLengthHeader: end - start},
        ),
        cancelToken: cancelToken,
      );
      result = ChunkUploadResponse.fromJson(response.data!);
      if (!result.success ||
          result.bytesReceived != end ||
          result.isComplete ||
          result.awaitingDigest != (end == length)) {
        throw const FormatException('O PC não confirmou a gravação do bloco.');
      }
      for (final bytes in block) {
        hasher.add(bytes);
      }
      onProgress?.call(result.bytesReceived);
    }

    onPhase?.call(UploadPhase.validating);
    hasher.close();
    final finalized = await _dio.post<Map<String, dynamic>>(
      '$route/finalize',
      data: {'sha256': digestOut.value!.toString()},
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );
    result = ChunkUploadResponse.fromJson(finalized.data!);
    if (!result.success || !result.isComplete || result.bytesReceived != length) {
      throw const FormatException('O PC não confirmou a validação do arquivo.');
    }
    onPhase?.call(UploadPhase.done);
    return result;
  }

  Future<ChunkUploadResponse> _uploadStreamLegacy({
    required String sessionId,
    required String deviceId,
    required String fileName,
    required int length,
    required Stream<List<int>> Function(int start, int end) openRead,
    required String rootId,
    required CancelToken cancelToken,
    int confirmedOffset = 0,
    String? conflictPolicy,
    void Function(int confirmed)? onProgress,
    void Function(UploadPhase phase)? onPhase,
  }) async {
    onPhase?.call(UploadPhase.legacyPreparing);
    const route = '/api/transfers/upload/session';
    final headers = {'X-Device-Id': deviceId, 'X-Upload-Session': sessionId};
    final digest = await sha256.bind(() async* {
      await for (final bytes in openRead(0, length)) {
        if (cancelToken.isCancelled) throw cancelToken.cancelError!;
        yield bytes;
      }
    }()).single;
    final prepared = await _dio.post<Map<String, dynamic>>(
      route,
      data: {
        'fileName': fileName,
        'totalSize': length,
        'confirmedOffset': confirmedOffset,
        'sha256': digest.toString(),
        'rootId': rootId,
        if (conflictPolicy != null) 'conflictPolicy': conflictPolicy,
      },
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );

    var result = ChunkUploadResponse.fromJson(prepared.data!);
    const blockSize = 4 * 1024 * 1024;
    if (!result.success ||
        result.bytesReceived < 0 ||
        result.bytesReceived > length ||
        (result.isComplete && result.bytesReceived != length)) {
      throw const FormatException('O PC retornou um progresso inválido.');
    }
    onProgress?.call(result.bytesReceived);
    onPhase?.call(UploadPhase.sending);

    while (!result.isComplete) {
      final start = result.bytesReceived;
      final end = start + blockSize < length ? start + blockSize : length;
      final response = await _dio.put<Map<String, dynamic>>(
        route,
        queryParameters: {'offset': start},
        data: end == start ? null : openRead(start, end),
        options: Options(
          contentType: 'application/octet-stream',
          headers: {...headers, Headers.contentLengthHeader: end - start},
        ),
        cancelToken: cancelToken,
      );
      result = ChunkUploadResponse.fromJson(response.data!);
      if (!result.success ||
          result.bytesReceived != end ||
          result.isComplete != (end == length)) {
        throw const FormatException('O PC não confirmou a gravação do bloco.');
      }
      onProgress?.call(result.bytesReceived);
    }
    return result;
  }

  Future<void> cancelStreamUpload(String sessionId, String deviceId) async {
    await _dio.delete<void>(
      '/api/transfers/upload/session',
      options: Options(headers: {'X-Device-Id': deviceId, 'X-Upload-Session': sessionId}),
    );
  }
  /// Faz upload de um arquivo de forma resumível, dividindo em blocos (padrão 4 MiB)
  /// e verificando o progresso pré-existente antes de iniciar (T0.1/T0.2).
  Future<ChunkUploadResponse> uploadFileResumable({
    required String fileName,
    required Uint8List bytes,
    String? uploadId,
    int chunkSize = 4 * 1024 * 1024,
    void Function(int sentBytes, int totalBytes)? onProgress,
    String? expectedSha256,
    String? rootId,
    String? requestId,
    String? deviceId,
  }) async {
    final actualUploadId = uploadId ?? 'upl_${DateTime.now().millisecondsSinceEpoch}_${bytes.length}';
    final actualSha = expectedSha256 ?? sha256.convert(bytes).toString().toLowerCase();
    final totalSize = bytes.length;

    int currentOffset = 0;
    try {
      final status = await getResumableUploadStatus(
        uploadId: actualUploadId,
        fileName: fileName,
        rootId: rootId,
        deviceId: deviceId,
      );
      if (status.exists) {
        if (status.isComplete) {
          return ChunkUploadResponse(
            success: true,
            isComplete: true,
            uploadId: actualUploadId,
            fileName: fileName,
            bytesReceived: totalSize,
          );
        }
        if (status.bytesReceived > 0 && status.bytesReceived <= totalSize) {
          currentOffset = status.bytesReceived;
          onProgress?.call(currentOffset, totalSize);
        }
      }
    } catch (_) {
      // Se a consulta de status falhar, começa do início
      currentOffset = 0;
    }

    ChunkUploadResponse lastResponse = const ChunkUploadResponse(success: false);

    while (currentOffset < totalSize) {
      final end = (currentOffset + chunkSize > totalSize) ? totalSize : currentOffset + chunkSize;
      final isLast = end == totalSize;
      final chunkBytes = bytes.sublist(currentOffset, end);

      lastResponse = await uploadChunk(
        uploadId: actualUploadId,
        fileName: fileName,
        offset: currentOffset,
        totalSize: totalSize,
        isLastChunk: isLast,
        chunkBytes: chunkBytes,
        expectedSha256: isLast ? actualSha : null,
        rootId: rootId,
        requestId: requestId,
        deviceId: deviceId,
      );

      if (!lastResponse.success) {
        return lastResponse;
      }

      currentOffset = end;
      onProgress?.call(currentOffset, totalSize);
    }

    return lastResponse;
  }

  /// Consulta os serviços do Windows permitidos na allowlist de monitoramento (S3/S5).
  Future<List<WindowsServiceItem>> getServices({List<String>? names}) async {
    final Map<String, dynamic> query = {};
    if (names != null && names.isNotEmpty) {
      query['names'] = names.join(',');
    }
    final response = await _dio.get(
      '/api/services',
      queryParameters: query.isNotEmpty ? query : null,
    );
    final list = response.data as List<dynamic>;
    return list.map((e) => WindowsServiceItem.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Consulta os processos que mais consomem memória e CPU no PC (S3/S5).
  Future<TopProcessesData> getTopProcesses({int count = 5}) async {
    final response = await _dio.get(
      '/api/processes/top',
      queryParameters: {'count': count},
    );
    return TopProcessesData.fromJson(response.data as Map<String, dynamic>);
  }

  /// Realiza um ping de diagnóstico no servidor medindo o RTT (Round-Trip Time) em milissegundos (S8).
  Future<PingResult> ping() async {
    final sw = Stopwatch()..start();
    final response = await _dio.get('/api/ping');
    sw.stop();
    final latencyMs = sw.elapsedMilliseconds;
    final map = response.data is Map<String, dynamic>
        ? response.data as Map<String, dynamic>
        : <String, dynamic>{};
    return PingResult.fromJson(map, latencyMs);
  }

  /// Lista todas as rotinas e modos de ambiente configurados no PC (Onda v0.5 - M1/M2).
  Future<List<RoutineDefinitionData>> getRoutines() async {
    final response = await _dio.get('/api/routines');
    return (response.data as List)
        .map((e) => RoutineDefinitionData.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Salva ou atualiza uma rotina customizada no PC (Onda v0.5 - M2).
  Future<RoutineDefinitionData> saveRoutine(RoutineDefinitionData routine) async {
    final response = await _dio.post(
      '/api/routines',
      data: routine.toJson(),
    );
    return RoutineDefinitionData.fromJson(response.data as Map<String, dynamic>);
  }

  /// Remove uma rotina customizada do PC (Onda v0.5 - M2).
  Future<void> deleteRoutine(String id) async {
    await _dio.delete('/api/routines/$id');
  }

  /// Executa uma rotina passo a passo com confirmação obrigatória (Onda v0.5 - M1/M2).
  Future<RoutineExecutionResult> executeRoutine(
    String id, {
    bool confirmed = true,
    String? deviceId,
  }) async {
    final response = await _dio.post(
      '/api/routines/$id/execute',
      queryParameters: {'confirmed': confirmed},
      options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
    );
    return RoutineExecutionResult.fromJson(response.data as Map<String, dynamic>);
  }

  /// Obtém informações de rede física e MAC Address do PC para Wake-on-LAN (Onda v0.6 - W0).
  Future<NetworkWakeInfo> getWakeInfo() async {
    final response = await _dio.get('/api/power/wake-info');
    return NetworkWakeInfo.fromJson(response.data as Map<String, dynamic>);
  }

  /// Executa lock, sleep, shutdown, restart ou display_off. O servidor recusa sem confirmed=true.
  Future<PowerActionResult> executePowerAction({
    required String action,
    required bool confirmed,
    String? requestId,
    String? deviceId,
  }) async {
    try {
      final response = await _dio.post(
        '/api/power/action',
        data: {
          'action': action,
          'confirmed': confirmed,
          if (requestId != null) 'requestId': requestId,
          if (deviceId != null) 'deviceId': deviceId,
        },
      );
      return PowerActionResult.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return PowerActionResult.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }

  /// Consulta somente leitura da compatibilidade e estado da política ao fechar a tampa.
  Future<LidPowerPolicyStatus> getLidPolicyStatus() async {
    try {
      final response = await _dio.get('/api/power/lid-policy');
      return LidPowerPolicyStatus.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 404 || code == 405 || code == 501) {
        return const LidPowerPolicyStatus(
          lidPresent: false,
          canModify: false,
          state: 'unsupported_old_backend',
          errorCode: 'UNSUPPORTED_OLD_BACKEND',
          errorMessage:
              'Este PC está com uma versão antiga do Command que ainda não suporta política da tampa.',
        );
      }
      rethrow;
    }
  }

  /// Altera ou restaura a política de fechamento da tampa somente na tomada (AC).
  Future<LidPowerPolicyStatus> setLidPolicy({
    required bool keepAwakeOnAc,
    required bool confirmed,
    String? requestId,
  }) async {
    try {
      final response = await _dio.post(
        '/api/power/lid-policy',
        data: {
          'keepAwakeOnAc': keepAwakeOnAc,
          'confirmed': confirmed,
          if (requestId != null) 'requestId': requestId,
        },
      );
      return LidPowerPolicyStatus.fromJson(
        Map<String, dynamic>.from(response.data as Map),
      );
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return LidPowerPolicyStatus.fromJson(Map<String, dynamic>.from(data));
      }
      rethrow;
    }
  }

  /// Lista todas as permissões RBAC de dispositivos conhecidos (Onda P0).
  Future<List<DevicePermissionModel>> getSecurityDevices() async {
    final response = await _dio.get('/api/v1/security/devices');
    final data = response.data;
    if (data is List) {
      return data
          .map((e) => DevicePermissionModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  /// Define a role RBAC de um dispositivo (ex: admin, operator, viewer) (Onda P0).
  Future<DevicePermissionModel> setDeviceRole(String deviceId, String role) async {
    final response = await _dio.post(
      '/api/v1/security/devices/role',
      data: {'deviceId': deviceId, 'role': role},
    );
    return DevicePermissionModel.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  /// Obtém o log de auditoria de segurança (Onda P0).
  Future<List<SecurityAuditEntryModel>> getSecurityAudit({int limit = 100}) async {
    final response = await _dio.get(
      '/api/v1/security/audit',
      queryParameters: {'limit': limit},
    );
    final data = response.data;
    if (data is List) {
      return data
          .map((e) => SecurityAuditEntryModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  /// Exporta backup criptografado com chave derivada por PBKDF2/Argon2 e AES-GCM (Onda P1).
  Future<EncryptedBackupEnvelopeModel> exportEncryptedBackup(String passphrase) async {
    final response = await _dio.post(
      '/api/v1/backup/encrypted/export',
      data: {'passphrase': passphrase},
    );
    return EncryptedBackupEnvelopeModel.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  /// Restaura dados a partir de um envelope criptografado validado (Onda P1).
  Future<EncryptedBackupRestoreResultModel> restoreEncryptedBackup(
    EncryptedBackupEnvelopeModel envelope,
    String passphrase,
  ) async {
    final response = await _dio.post(
      '/api/v1/backup/encrypted/restore',
      data: {
        'passphrase': passphrase,
        'envelope': envelope.toJson(),
      },
    );
    return EncryptedBackupRestoreResultModel.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  /// Consulta o status de atualizações e canal do sistema (Onda P2).
  Future<UpdateStatusModel> getUpdateStatus() async {
    final response = await _dio.get('/api/v1/system/update/status');
    return UpdateStatusModel.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  /// Obtém métricas de estabilidade e integridade da bridge (Onda P2).
  Future<SystemStabilityModel> getSystemStability() async {
    final response = await _dio.get('/api/v1/system/stability');
    return SystemStabilityModel.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  Never _handleRemoteInputDioException(DioException e) {
    final statusCode = e.response?.statusCode;
    final data = e.response?.data;
    String? reason;
    String? activeDeviceId;
    if (data is Map) {
      reason = (data['error'] ?? data['reason'])?.toString();
      activeDeviceId = data['activeDeviceId']?.toString();
    }

    if (statusCode == 423) {
      throw RemoteInputLockedException(reason ?? 'Sessão do Windows bloqueada ou sem display ativo.');
    } else if (statusCode == 403) {
      throw RemoteInputForbiddenException(reason ?? 'Dispositivo sem permissão para controle remoto (ViewerOnly).');
    } else if (statusCode == 409) {
      throw RemoteInputConflictException(reason ?? 'Outro dispositivo já está controlando esta sessão.', activeDeviceId);
    } else if (statusCode == 413) {
      throw RemoteInputTextTooLargeException(reason ?? 'Texto excede o limite máximo permitido de 500 caracteres.');
    } else if (statusCode == 429) {
      throw RemoteInputRateLimitException(reason ?? 'Taxa de eventos remotos excedeu o limite seguro (rate limit).');
    }
    throw e;
  }

  /// Inicia uma sessão de controle remoto (Fase R1).
  Future<RemoteControlSessionInfo> startRemoteInputSession({String? deviceId}) async {
    try {
      final response = await _dio.post(
        '/api/v1/input/session/start',
        options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
      );
      return RemoteControlSessionInfo.fromJson(Map<String, dynamic>.from(response.data as Map));
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Finaliza a sessão ativa de controle remoto (Fase R1).
  Future<void> endRemoteInputSession({String? deviceId}) async {
    try {
      await _dio.post(
        '/api/v1/input/session/end',
        options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Obtém o estado atual da sessão de controle remoto (Fase R1).
  Future<RemoteControlSessionInfo> getRemoteInputSession({String? deviceId}) async {
    try {
      final response = await _dio.get(
        '/api/v1/input/session',
        options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
      );
      return RemoteControlSessionInfo.fromJson(Map<String, dynamic>.from(response.data as Map));
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia deslocamento relativo do cursor do mouse (dx, dy) (Fase R1).
  Future<void> sendMouseMove(double dx, double dy, {String? deviceId}) async {
    try {
      await _dio.post(
        '/api/v1/input/move',
        data: {'dx': dx, 'dy': dy},
        options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia clique ou ação de botão do mouse, opcionalmente com coordenadas normalizadas (Fase R1/R2).
  Future<void> sendMouseClick(
    String button, {
    String action = 'click',
    double? normalizedX,
    double? normalizedY,
    String? deviceId,
  }) async {
    try {
      await _dio.post(
        '/api/v1/input/click',
        data: {
          'button': button,
          'action': action,
          if (normalizedX != null) 'normalizedX': normalizedX,
          if (normalizedY != null) 'normalizedY': normalizedY,
        },
        options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia rolagem de roda do mouse (deltaX, deltaY) (Fase R1).
  Future<void> sendMouseScroll(int deltaX, int deltaY, {String? deviceId}) async {
    try {
      await _dio.post(
        '/api/v1/input/scroll',
        data: {'deltaX': deltaX, 'deltaY': deltaY},
        options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia tecla ou atalho validado contra a allowlist (Fase R1).
  Future<void> sendKeyInput(String key, {String? deviceId}) async {
    try {
      await _dio.post(
        '/api/v1/input/key',
        data: {'key': key},
        options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }

  /// Envia texto com limite máximo de 500 caracteres (Fase R1).
  Future<void> sendTextInput(String text, {String? deviceId}) async {
    try {
      await _dio.post(
        '/api/v1/input/text',
        data: {'text': text},
        options: deviceId != null ? Options(headers: {'X-Device-Id': deviceId}) : null,
      );
    } on DioException catch (e) {
      _handleRemoteInputDioException(e);
    }
  }
}

/// Etapas do envio por blocos, para a interface mostrar o que realmente está acontecendo.
enum UploadPhase {
  /// Abrindo a sessão no PC (só metadados).
  connecting,

  /// Retomada: recalculando o hash do trecho que o PC já confirmou.
  resuming,

  /// Enviando blocos; o progresso vem de bytes confirmados pelo PC.
  sending,

  /// Todos os bytes enviados; o PC está conferindo o digest antes de publicar.
  validating,

  /// PC com versão anterior: o app lê o arquivo inteiro antes de começar (mais lento).
  legacyPreparing,

  /// Concluído e confirmado pelo PC.
  done,
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
