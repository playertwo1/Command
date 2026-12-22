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
    await _transport.dio.post('/api/StreamDeck/buttons/transfer', data: {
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
    await _transport.dio.delete('/api/StreamDeck/profiles/$id');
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
      String type, Map<String, String> parameters) async {
    await _transport.dio.post('/api/StreamDeck/execute', data: {
      'type': type,
      'parameters': parameters,
    });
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
    final response = await _transport.dio.get<List<int>>('/api/backup',
        options: Options(responseType: ResponseType.bytes));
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
        .map((m) => StarterTemplateSummary.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Aplica um modelo inicial criando um novo perfil populado no CommandPC.
  Future<DeckProfile> applyStarterTemplate(String templateId) async {
    final response = await _transport.dio.post('/api/templates/$templateId/apply');
    return DeckProfile.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  /// Catálogo dos tipos de ação (`GET /api/actions/schema`).
  Future<List<ActionSchemaItem>> getActionSchema() async {
    final response = await _transport.dio.get('/api/actions/schema');
    return (response.data as List)
        .map((e) => ActionSchemaItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Estado atual de um provedor de ação (o mesmo que vai pelo SignalR).
  Future<ActionStateData?> getActionState(String type) async {
    final response = await _transport.dio.get('/api/actions/state/$type');
    final data = response.data;
    return data is Map
        ? ActionStateData.fromJson(Map<String, dynamic>.from(data))
        : null;
  }

  Future<void> executeAction(DeckAction action) async {
    await _transport.dio.post(
      '/api/StreamDeck/execute',
      data: action.toJson(),
    );
  }

  /// Grade física do deck persistida no PC ({rows, columns}).
  Future<Map<String, int>?> getLayout() async {
    try {
      final r = await _transport.dio.get('/api/StreamDeck/layout');
      final m = (r.data as Map);
      return {
        'rows': (m['rows'] as num).toInt(),
        'columns': (m['columns'] as num).toInt(),
      };
    } catch (e) {
      _transport.logWarning('getLayout', e);
      return null;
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
    return MacroStatus.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  Future<MacroStopResult> stopMacroRecording() async {
    final response = await _transport.dio.post('/api/macro/stop');
    return MacroStopResult.fromJson(
        Map<String, dynamic>.from(response.data as Map));
  }
}
