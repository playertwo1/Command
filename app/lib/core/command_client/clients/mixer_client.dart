import '../command_http_transport.dart';
import '../models/audio_target.dart';
import '../models/mixer_data.dart';
import '../models/mixer_entity.dart';
import '../models/mixer_master.dart';
import '../models/mixer_mute_result.dart';

class MixerClient {
  final CommandHttpTransport _transport;

  MixerClient(this._transport);

  Future<List<MixerEntity>> getOutputs() async {
    final response = await _transport.dio.get('/api/v1/Mixer/out');
    return (response.data as List)
        .map((e) => MixerEntity.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<MixerEntity> getOutput(String id) async {
    final response = await _transport.dio.get('/api/v1/Mixer/out/$id');
    return MixerEntity.fromJson(response.data as Map<String, dynamic>);
  }

  Future<MixerMaster> setOutput(String id, MixerData data) async {
    final response = await _transport.dio.put(
      '/api/v1/Mixer/out/$id',
      data: data.toJson(),
    );
    return MixerMaster.fromJson(response.data as Map<String, dynamic>);
  }

  Future<List<MixerEntity>> getInputs() async {
    final response = await _transport.dio.get('/api/v1/Mixer/in');
    return (response.data as List)
        .map((e) => MixerEntity.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<MixerEntity> getInput(String id) async {
    final response = await _transport.dio.get('/api/v1/Mixer/in/$id');
    return MixerEntity.fromJson(response.data as Map<String, dynamic>);
  }

  Future<MixerMaster> setInput(String id, MixerData data) async {
    final response = await _transport.dio.put(
      '/api/v1/Mixer/in/$id',
      data: data.toJson(),
    );
    return MixerMaster.fromJson(response.data as Map<String, dynamic>);
  }

  Future<Map<String, String?>> getDefaultDevices() async {
    final response = await _transport.dio.get('/api/v1/Mixer/default');
    final data = response.data is Map ? response.data as Map : const {};
    return {
      'defaultOutput': data['defaultOutput'] as String?,
      'defaultInput': data['defaultInput'] as String?,
    };
  }

  Future<Map<String, String?>> setDefaultDevice(String id) async {
    final response = await _transport.dio.put('/api/v1/Mixer/default/$id');
    final data = response.data is Map ? response.data as Map : const {};
    return {
      'defaultOutput': data['defaultOutput'] as String?,
      'defaultInput': data['defaultInput'] as String?,
    };
  }

  Future<void> setAppOutputDevice(int pid, String? deviceId) async {
    await _transport.dio.put(
      '/api/v1/Mixer/app/$pid/output',
      data: {'deviceId': deviceId},
    );
  }

  Future<MuteResult> mute(AudioTarget target) async {
    final response = await _transport.dio.post(
      '/api/Software/mute',
      data: target.toJson(),
    );
    return MuteResult.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  Future<MuteResult> toggleMute(AudioTarget target) async {
    final response = await _transport.dio.post(
      '/api/Software/toggle-mute',
      data: target.toJson(),
    );
    return MuteResult.fromJson(Map<String, dynamic>.from(response.data as Map));
  }

  /// Estado de mute atual de um processo (null se não houver sessão de áudio).
  Future<bool?> getMuteState(String process) async {
    final response = await _transport.dio.get(
      '/api/Software/mute-state/$process',
    );
    final data = response.data;
    if (data is Map && data['muted'] is bool) return data['muted'] as bool;
    return null;
  }
}
