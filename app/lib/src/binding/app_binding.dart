import 'package:command/core/core.dart';
import '../connection/pc_connections.dart';
import '../connection/reconnection_fallback_service.dart';
import '../services/signalr_service.dart';

class AppBinding extends ApplicationBindings {
  @override
  List<Bind<Object>> bindings() => [
        Bind.lazySingleton<CommandClient>((i) => CommandClient(baseUrl: '')),
        Bind.lazySingleton<ReconnectionFallbackService>(
          (i) => ReconnectionFallbackService(),
        ),
        Bind.lazySingleton<SignalRService>(
          (i) => SignalRService(
            addressResolver: (pc) =>
                Injector.get<ReconnectionFallbackService>()
                    .resolveWorkingAddress(pc),
            onBaseUrlResolved: (baseUrl, {apiKey}) {
              final client = Injector.get<CommandClient>();
              client.setBaseUrl(baseUrl);
              if (apiKey != null) {
                client.setApiKey(apiKey);
              }
            },
          ),
        ),
        Bind.lazySingleton<PcConnections>(
            (i) => PcConnections(Injector.get<SignalRService>())),
      ];
}
