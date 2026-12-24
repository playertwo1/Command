import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/icon_pack_models.dart';

class IconPacksClient {
  final CommandHttpTransport _transport;

  IconPacksClient(this._transport);

  Future<List<IconPackSummary>> listPacks() async {
    final res = await _transport.dio.get('/api/icon-packs');
    final data = res.data;
    final raw = data is Map ? data['packs'] : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => IconPackSummary.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<HostIconEntry>> searchIcons({
    String? query,
    String? packId,
    int limit = 200,
  }) async {
    final res = await _transport.dio.get(
      '/api/icon-packs/search',
      queryParameters: {
        if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        if (packId != null && packId.trim().isNotEmpty) 'packId': packId.trim(),
        'limit': limit,
      },
    );
    final data = res.data;
    final raw = data is Map ? data['icons'] : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => HostIconEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<String?> getIconBase64(String packId, String iconId) async {
    final res = await _transport.dio.get(
      '/api/icon-packs/${Uri.encodeComponent(packId)}/icons/${Uri.encodeComponent(iconId)}',
    );
    final data = res.data;
    if (data is Map && data['base64'] is String) {
      return data['base64'] as String;
    }
    return null;
  }

  Future<IconPackSummary> importPackBytes(
    Uint8List bytes, {
    required String fileName,
  }) async {
    final formData = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: fileName),
    });
    final res = await _transport.dio.post(
      '/api/icon-packs/import',
      data: formData,
    );
    return IconPackSummary.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<void> deletePack(String packId) async {
    await _transport.dio.delete(
      '/api/icon-packs/${Uri.encodeComponent(packId)}',
    );
  }
}
