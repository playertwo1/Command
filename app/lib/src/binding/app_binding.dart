import 'package:command/core/core.dart';
import '../connection/pc_client_config.dart';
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
            onPcResolved: (pc) {
              configureCommandClientForPc(Injector.get<CommandClient>(), pc);
            },
          ),
        ),
        Bind.lazySingleton<PcConnections>(
            (i) => PcConnections(Injector.get<SignalRService>())),
      ];
}
