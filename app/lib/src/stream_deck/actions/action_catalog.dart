import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';

/// Tipos de ação que o PC conectado aceita. Carregado uma vez por sessão do PC;
/// enquanto não chega (ou se o PC é antigo), vale o catálogo embutido.
class ActionCatalog {
  ActionCatalog._();
  static final instance = ActionCatalog._();

  final schemas = signal<List<ActionSchema>>(fallbackActionCatalog);
  final scriptsEnabled = signal<bool?>(null);
  Future<void>? _loading;

  /// Idioma em que o catálogo foi buscado: o PC manda os textos traduzidos.
  String? _language;
  String? _host;

  /// Busca o catálogo no PC. Chamadas repetidas reaproveitam a primeira; trocar o
  /// idioma do app busca de novo.
  Future<void> load({bool force = false}) {
    final language = AppLanguage.current.value;
    String? host;
    try {
      host = Injector.get<CommandClient>().currentBaseUrl;
    } catch (_) {
      // Sem cliente registrado: o _fetch cai no catálogo embutido.
    }
    if (force || language != _language || host != _host) _loading = null;
    _language = language;
    _host = host;
    return _loading ??= _fetch();
  }

  Future<void> _fetch() async {
    try {
      final raw = await Injector.get<CommandClient>().getActionSchema();
      final list = raw.where((s) => s.type.isNotEmpty).toList();
      if (list.isEmpty) return;
      schemas.value = list;

      // Estados ao vivo dos provedores (timers etc.) passam a ser ouvidos.
      final signalR = Injector.get<SignalRService>();
      final client = Injector.get<CommandClient>();
      unawaited(
        client
            .getScriptsPolicy()
            .then<void>((policy) {
              scriptsEnabled.value = policy.enabled;
            })
            .catchError((_) {}),
      );
      for (final s in list) {
        if (s.stateEvent == null) continue;
        signalR.listenState(s.stateEvent!);
        // O PC manda o estado ao conectar, antes de o handler existir: busca uma vez.
        if (signalR.stateOf(s.stateEvent!).isEmpty) {
          unawaited(
            client
                .getActionState(s.type)
                .then((state) {
                  if (state != null) signalR.seedState(s.stateEvent!, state);
                })
                .catchError((_) {}),
          );
        }
      }
    } catch (_) {
      // PC sem /api/actions/schema (anterior à 1.8): fica o catálogo embutido.
      _loading = null;
    }
  }

  ActionSchema? find(String? type) {
    if (type == null) return null;
    final t = type.toLowerCase();
    for (final s in schemas.value) {
      if (s.type.toLowerCase() == t) return s;
    }
    // Apelidos antigos gravados em perfis.
    if (t == 'launchapp') return find('launch_app');
    return null;
  }
}
