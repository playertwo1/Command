import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/action_schema_models.dart';
import '../models/deck_action.dart';
import '../models/deck_profile.dart';
import '../models/security_update_models.dart';
import '../models/starter_template_models.dart';

class StreamDeckClient {
  final CommandHttpTransport _transport;

  StreamDeckClient(this._transport);

  Future<List<DeckProfile>> getProfiles() async {
    final response = await _transport.dio.get('/api/StreamDeck/profiles');
    return (response.data as List)
        .map((e) => DeckProfile.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<DeckProfile> getProfile(String id) async {
    final response = await _transport.dio.get('/api/StreamDeck/profiles/$id');
    return DeckProfile.fromJson(response.data as Map<String, dynamic>);
  }

  Future<DeckProfile> saveProfile(DeckProfile profile) async {
    final response = await _transport.dio.post(
      '/api/StreamDeck/profiles',
      data: profile.toJson(),
    );
    final payload = response.data;
    return payload is Map<String, dynamic>
        ? DeckProfile.fromJson(payload)
        : profile;
  }

  Future<void> transferDeckButton({
    required bool duplicate,
    required DeckProfile source,
    required DeckProfile target,
    required String buttonId,
    required int row,
    required int column,
  }) async {
    await _transport.dio.post(
      '/api/StreamDeck/buttons/transfer',
      data: {
        'operation': duplicate ? 'duplicate' : 'move',
        'sourceProfileId': source.id,
        'sourceRevision': source.revision,
        'targetProfileId': target.id,
        'targetRevision': target.revision,
        'buttonId': buttonId,
        'row': row,
        'column': column,
      },
    );
  }

  Future<void> deleteProfile(String id) async {
    await _transport.dio.delete('/api/StreamDeck/profiles/$id');
  }

  Future<DeckProfile> duplicateProfile(String id) async {
    final response = await _transport.dio.post(
      '/api/StreamDeck/profiles/$id/duplicate',
    );
    return DeckProfile.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<SharedProfileCode> encodeSharedProfile(String profileId) async {
    final response = await _transport.dio.post(
      '/api/streamdeck/share/encode',
      data: {'profileId': profileId},
    );
    return SharedProfileCode.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<SharedProfilePreview> previewSharedProfile(String code) async {
    final response = await _transport.dio.post(
      '/api/streamdeck/share/preview',
      data: {'code': code},
    );
    return SharedProfilePreview.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<DeckProfile> importSharedProfile(String code, {String? name}) async {
    final response = await _transport.dio.post(
      '/api/streamdeck/share/import',
      data: {
        'code': code,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      },
    );
    return DeckProfile.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<void> sendKeyEvent(
    String profileId,
    String buttonId,
    String state,
  ) async {
    await _transport.dio.post(
      '/api/StreamDeck/key',
      data: {'profileId': profileId, 'buttonId': buttonId, 'state': state},
    );
  }

  Future<List<DeckProfile>> reorderProfiles(List<String> profileIds) async {
    final response = await _transport.dio.post(
      '/api/StreamDeck/profiles/reorder',
      data: {'profileIds': profileIds},
    );
    final data = response.data;
    if (data is List) {
      return data
          .map((e) => DeckProfile.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return getProfiles();
  }

  /// Dispara uma ação tipada que não executa código arbitrário (mídia, volume, app do catálogo).
  Future<void> executeDeckAction(
    String type,
    Map<String, String> parameters,
  ) async {
    await _transport.dio.post(
      '/api/StreamDeck/execute',
      data: {'type': type, 'parameters': parameters},
    );
  }

  Future<void> pressButton(
    String profileId,
    String buttonId, {
    String gesture = 'tap',
    bool confirmed = false,
  }) async {
    await _transport.dio.post(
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
    final response = await _transport.dio.get<List<int>>(
      '/api/backup',
      options: Options(responseType: ResponseType.bytes),
    );
    return response.data ?? const [];
  }

  /// Pré-visualiza as alterações de um arquivo .command, .droiddeck ou .streamDeckProfile sem mutar perfis.
  Future<BackupRestorePreviewModel> previewBackupImport(List<int> bytes) async {
    final response = await _transport.dio.post(
      '/api/backup/preview',
      data: Uint8List.fromList(bytes),
      options: Options(contentType: 'application/octet-stream'),
    );
    return BackupRestorePreviewModel.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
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
      final response = await _transport.dio.post(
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
    final response = await _transport.dio.get('/api/templates');
    final data = response.data;
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(
          (m) => StarterTemplateSummary.fromJson(Map<String, dynamic>.from(m)),
        )
        .toList();
  }

  /// Aplica um modelo inicial criando um novo perfil populado no CommandPC.
  Future<DeckProfile> applyStarterTemplate(String templateId) async {
    final response = await _transport.dio.post(
      '/api/templates/$templateId/apply',
    );
    return DeckProfile.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  /// Catálogo dos tipos de ação (`GET /api/actions/schema`).
  Future<List<ActionSchema>> getActionSchema() async {
    final response = await _transport.dio.get('/api/actions/schema');
    return (response.data as List)
        .whereType<Map>()
        .map((e) => ActionSchema.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// Carrega opções dinâmicas declaradas em `optionsSource` para um campo de ação.
  /// Aceita apenas caminhos relativos sob `/api/` para evitar requisições externas.
  Future<List<FieldOption>> getActionOptions(String optionsSource) async {
    final trimmed = optionsSource.trim();
    if (!trimmed.startsWith('/api/') ||
        trimmed.startsWith('//') ||
        trimmed.contains('://')) {
      throw ArgumentError.value(
        optionsSource,
        'optionsSource',
        'Must be a relative /api/ path',
      );
    }
    final response = await _transport.dio.get(trimmed);
    final data = response.data;
    return (data is List ? data : const [])
        .map(FieldOption.fromJson)
        .where((o) => o.value.isNotEmpty)
        .toList();
  }

  /// Lista jogos instalados da Steam (`GET /api/steam/games`).
  Future<List<FieldOption>> getSteamGames() async {
    final response = await _transport.dio.get('/api/steam/games');
    final data = response.data;
    return (data is List ? data : const [])
        .map(FieldOption.fromJson)
        .where((o) => o.value.isNotEmpty)
        .toList();
  }

  /// Obtém a capa em base64 de um jogo da Steam (`GET /api/steam/icon/{appId}`).
  Future<String?> getSteamGameIcon(String appId) async {
    final response = await _transport.dio.get('/api/steam/icon/$appId');
    final data = response.data;
    if (data is Map) {
      final icon = data['iconBase64'];
      if (icon is String && icon.isNotEmpty) return icon;
    }
    return null;
  }

  /// Estado atual de um provedor de ação (o mesmo que vai pelo SignalR).
  Future<ActionStateData?> getActionState(String type) async {
    final response = await _transport.dio.get('/api/actions/state/$type');
    final data = response.data;
    return data is Map
        ? ActionStateData.fromJson(Map<String, dynamic>.from(data))
        : null;
  }

  Future<void> executeAction(
    DeckAction action, {
    bool confirmed = false,
  }) async {
    await _transport.dio.post(
      '/api/StreamDeck/execute',
      data: action.toJson(),
      options: confirmed
          ? Options(headers: const {'X-Confirmed': 'true'})
          : null,
    );
  }

  /// Grade física do deck persistida no PC ({rows, columns}).
  Future<Map<String, int>> getLayout() async {
    try {
      final r = await _transport.dio.get('/api/StreamDeck/layout');
      final m = (r.data as Map);
      return {
        'rows': (m['rows'] as num).toInt(),
        'columns': (m['columns'] as num).toInt(),
      };
    } catch (e) {
      _transport.logWarning('getLayout', e);
      rethrow;
    }
  }

  /// O celular reporta quantos botões cabem inteiros na tela.
  Future<void> saveLayout(int rows, int columns) async {
    await _transport.dio.post(
      '/api/StreamDeck/layout',
      data: {'rows': rows, 'columns': columns},
    );
  }

  // ---- Macro Recorder ----

  Future<void> startMacroRecording() async {
    await _transport.dio.post('/api/macro/start');
  }

  Future<MacroStatus> getMacroStatus() async {
    final response = await _transport.dio.get('/api/macro');
    return MacroStatus.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<MacroStopResult> stopMacroRecording() async {
    final response = await _transport.dio.post('/api/macro/stop');
    return MacroStopResult.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }
}

class SharedProfileCode {
  final String code;
  final String name;
  final int buttonCount;
  final bool strippedSecrets;
  final String? qrPngBase64;

  const SharedProfileCode({
    required this.code,
    required this.name,
    required this.buttonCount,
    required this.strippedSecrets,
    this.qrPngBase64,
  });

  factory SharedProfileCode.fromJson(Map<String, dynamic> json) =>
      SharedProfileCode(
        code: json['code'] as String? ?? '',
        name: json['name'] as String? ?? '',
        buttonCount: (json['buttonCount'] as num?)?.toInt() ?? 0,
        strippedSecrets: json['strippedSecrets'] == true,
        qrPngBase64: json['qrPngBase64'] as String?,
      );
}

class SharedProfilePreview {
  final String name;
  final int buttonCount;
  final int rows;
  final int columns;
  final List<String> actionTypes;
  final bool containsPrivilegedActions;

  const SharedProfilePreview({
    required this.name,
    required this.buttonCount,
    required this.rows,
    required this.columns,
    required this.actionTypes,
    required this.containsPrivilegedActions,
  });

  factory SharedProfilePreview.fromJson(Map<String, dynamic> json) =>
      SharedProfilePreview(
        name: json['name'] as String? ?? '',
        buttonCount: (json['buttonCount'] as num?)?.toInt() ?? 0,
        rows: (json['rows'] as num?)?.toInt() ?? 3,
        columns: (json['columns'] as num?)?.toInt() ?? 5,
        actionTypes: (json['actionTypes'] as List? ?? const [])
            .map((e) => '$e')
            .toList(),
        containsPrivilegedActions: json['containsPrivilegedActions'] == true,
      );
}
