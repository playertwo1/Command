import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../command_http_transport.dart';
import '../models/screenshot_models.dart';

class ScreenshotsClient {
  final CommandHttpTransport _transport;

  ScreenshotsClient(this._transport);

  /// Solicita uma captura manual de tela no PC (monitor principal ou displayId informado).
  Future<ScreenshotInfo> captureScreenshot({
    required String requestId,
    String? deviceId,
    String? displayId,
  }) async {
    final response = await _transport.dio.post(
      '/api/screenshots/capture',
      data: {
        'requestId': requestId,
        if (deviceId != null) 'deviceId': deviceId,
        if (displayId != null && displayId.isNotEmpty) 'displayId': displayId,
      },
    );
    return ScreenshotInfo.fromJson(response.data as Map<String, dynamic>);
  }

  /// Obtém os bytes da imagem de uma captura de tela ativa.
  Future<Uint8List> getScreenshotBytes(
    String screenshotId, {
    String? deviceId,
  }) async {
    final response = await _transport.dio.get<List<int>>(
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
    final base = _transport.currentBaseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/screenshots/$screenshotId');
    if (deviceId != null) {
      return uri.replace(queryParameters: {'deviceId': deviceId}).toString();
    }
    return uri.toString();
  }
}
