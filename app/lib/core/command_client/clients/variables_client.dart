import '../command_http_transport.dart';
import '../models/variable_models.dart';

class VariablesClient {
  final CommandHttpTransport _transport;

  VariablesClient(this._transport);

  Future<List<UserVariableModel>> getVariables() async {
    final response = await _transport.dio.get('/api/variables');
    final data = response.data;
    final list = data is List
        ? data
        : (data is Map && data['variables'] is List
              ? data['variables'] as List
              : null);
    if (list == null) return const [];
    return list
        .whereType<Map>()
        .map((e) => UserVariableModel.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<UserVariableModel> upsertVariable({
    required String name,
    required String type,
    required String value,
    String? initialValue,
  }) async {
    final encodedName = Uri.encodeComponent(name.trim());
    final response = await _transport.dio.put(
      '/api/variables/$encodedName',
      data: {
        'name': name.trim(),
        'type': type,
        'value': value,
        if (initialValue != null) 'initialValue': initialValue,
      },
    );
    return UserVariableModel.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<void> deleteVariable(String name) async {
    final encodedName = Uri.encodeComponent(name.trim());
    await _transport.dio.delete('/api/variables/$encodedName');
  }
}
