import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/icon_pack_models.dart';

class IconPacksClient {
  final CommandHttpTransport _transport;

  IconPacksClient(this._transport);

  Future<List<IconPackSummary>> listPacks() async {
    final response = await _transport.dio.get('/api/icon-packs');
    final data = response.data;
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => IconPackSummary.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<IconPackDetail> getPack(String packId) async {
    final response = await _transport.dio.get(
      '/api/icon-packs/${Uri.encodeComponent(packId)}',
    );
    return IconPackDetail.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<IconPackSearchResult> searchIcons({
    String? query,
    String? packId,
  }) async {
    final response = await _transport.dio.get(
      '/api/icon-packs/search',
      queryParameters: {
        if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        if (packId != null && packId.trim().isNotEmpty) 'packId': packId.trim(),
      },
    );
    return IconPackSearchResult.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<Uint8List> getIconBytes(String packId, String iconId) async {
    final response = await _transport.dio.get<List<int>>(
      '/api/icon-packs/${Uri.encodeComponent(packId)}/icons/${Uri.encodeComponent(iconId)}',
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data ?? const <int>[]);
  }

  Future<IconPackDetail> importPack(
    Uint8List bytes, {
    required String fileName,
    String? name,
  }) async {
    final formData = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: fileName),
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
    });
    final response = await _transport.dio.post(
      '/api/icon-packs/import',
      data: formData,
      options: Options(
        receiveTimeout: const Duration(seconds: 60),
        sendTimeout: const Duration(seconds: 60),
      ),
    );
    return IconPackDetail.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<IconPackIcon> uploadPersonalIcon(
    Uint8List bytes, {
    required String fileName,
    String? name,
    List<String>? tags,
  }) async {
    final formData = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: fileName),
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      if (tags != null && tags.isNotEmpty) 'tags': tags.join(','),
    });
    final response = await _transport.dio.post(
      '/api/icon-packs/personal/icons',
      data: formData,
    );
    return IconPackIcon.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<void> deletePack(String packId) async {
    await _transport.dio.delete(
      '/api/icon-packs/${Uri.encodeComponent(packId)}',
    );
  }

  Future<void> deleteIcon(String packId, String iconId) async {
    await _transport.dio.delete(
      '/api/icon-packs/${Uri.encodeComponent(packId)}/icons/${Uri.encodeComponent(iconId)}',
    );
  }
}
