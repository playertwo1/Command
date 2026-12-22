import 'package:command/core/core.dart';
import '../connection/pc_client_config.dart';
import '../connection/pc_connections.dart';
import '../connection/pc_reachability_controller.dart';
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
        Bind.lazySingleton<PcReachabilityController>((i) {
          final connections = Injector.get<PcConnections>();
          final controller = PcReachabilityController(
            connections: connections,
            fallbackService: Injector.get<ReconnectionFallbackService>(),
          );
          connections.addLifecycleListener(
            onSuspend: controller.suspend,
            onResume: controller.resume,
          );
          return controller;
        }),
      ];
}
