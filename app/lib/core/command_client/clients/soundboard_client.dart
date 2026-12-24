import '../command_http_transport.dart';
import '../models/sound_result.dart';
import '../models/soundboard_models.dart';

class SoundboardClient {
  final CommandHttpTransport _transport;

  SoundboardClient(this._transport);

  /// Busca sons no MyInstants (proxiado pelo backend).
  Future<List<SoundResult>> searchSounds(String query) async {
    try {
      final r = await _transport.dio.get(
        '/api/Soundboard/search',
        queryParameters: {'q': query},
      );
      return (r.data as List)
          .map((e) => SoundResult.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (e) {
      _transport.logWarning('searchSounds', e);
      return [];
    }
  }

  /// Sons em alta no MyInstants.
  Future<List<SoundResult>> getTrendingSounds() async {
    try {
      final r = await _transport.dio.get('/api/Soundboard/trending');
      return (r.data as List)
          .map((e) => SoundResult.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (e) {
      _transport.logWarning('getTrendingSounds', e);
      return [];
    }
  }

  /// Toca um som no PC (sai pelo dispositivo configurado — cabo/monitor).
  Future<void> playSound(String id, String url, String title) async {
    await _transport.dio.post(
      '/api/Soundboard/play',
      data: {'id': id, 'url': url, 'title': title},
    );
  }

  /// Para tudo que estiver tocando na soundboard.
  Future<void> stopSounds() async {
    await _transport.dio.post('/api/Soundboard/stop');
  }

  /// Dispositivos de saída de áudio disponíveis.
  Future<List<SoundDevice>> getSoundDevices({bool throwOnError = false}) async {
    try {
      final r = await _transport.dio.get('/api/Soundboard/devices');
      return (r.data as List)
          .map((e) => SoundDevice.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      _transport.logWarning('getSoundDevices', e);
      if (throwOnError) rethrow;
      return [];
    }
  }

  /// Config da soundboard.
  Future<SoundboardConfig?> getSoundboardConfig({
    bool throwOnError = false,
  }) async {
    try {
      final r = await _transport.dio.get('/api/Soundboard/config');
      return SoundboardConfig.fromJson(
        Map<String, dynamic>.from(r.data as Map),
      );
    } catch (e) {
      _transport.logWarning('getSoundboardConfig', e);
      if (throwOnError) rethrow;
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
    await _transport.dio.post(
      '/api/Soundboard/config',
      data: {
        'cableDeviceId': cableDeviceId,
        'monitorDeviceId': monitorDeviceId,
        'monitorEnabled': monitorEnabled,
        'volume': volume,
      },
    );
  }
}
