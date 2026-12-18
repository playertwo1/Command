import 'package:command/core/core.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/home/pc_overview_controller_owner_mixin.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _TestOverviewHost extends StatefulWidget {
  const _TestOverviewHost({
    this.controller,
    this.signalRService,
    this.client,
    this.autoInitialize = true,
    this.onStateCreated,
    this.onExternalAttached,
  });

  final PcOverviewController? controller;
  final SignalRService? signalRService;
  final CommandClient? client;
  final bool autoInitialize;
  final void Function(_TestOverviewHostState state)? onStateCreated;
  final void Function(PcOverviewController controller)? onExternalAttached;

  @override
  State<_TestOverviewHost> createState() => _TestOverviewHostState();
}

class _TestOverviewHostState extends State<_TestOverviewHost>
    with PcOverviewControllerOwnerMixin<_TestOverviewHost> {
  @override
  PcOverviewController? get externalOverviewController => widget.controller;

  @override
  SignalRService? get overviewSignalRService => widget.signalRService;

  @override
  CommandClient? get overviewClient => widget.client;

  @override
  bool get autoInitializeOwnedController => widget.autoInitialize;

  @override
  void onExternalOverviewControllerAttached(PcOverviewController controller) {
    widget.onExternalAttached?.call(controller);
  }

  @override
  void initState() {
    super.initState();
    widget.onStateCreated?.call(this);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'creates and disposes an owned PcOverviewController when none is injected',
    (tester) async {
      final signalR = SignalRService();
      final client = _MockCommandClient();
      when(() => client.getJobs()).thenAnswer((_) async => const []);
      when(
        () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
      ).thenAnswer((_) async => const []);
      when(() => client.getTopProcesses()).thenAnswer(
        (_) async => const TopProcessesData(byMemory: [], byCpu: []),
      );

      late _TestOverviewHostState hostState;
      PcOverviewController? attachedExternal;

      await tester.pumpWidget(
        MaterialApp(
          home: _TestOverviewHost(
            signalRService: signalR,
            client: client,
            onStateCreated: (state) => hostState = state,
            onExternalAttached: (controller) => attachedExternal = controller,
          ),
        ),
      );
      await tester.pump();

      final owned = hostState.overviewController;
      expect(hostState.ownsOverviewController, isTrue);
      expect(attachedExternal, isNull);
      expect(owned.signalRServiceOverride, same(signalR));
      expect(owned.clientOverride, same(client));

      await tester.pumpWidget(const SizedBox.shrink());

      expect(() => owned.addListener(() {}), throwsFlutterError);
    },
  );

  testWidgets(
    'uses injected external controller without disposing it and invokes attach hook',
    (tester) async {
      final external = PcOverviewController(
        signalRServiceOverride: SignalRService(),
      );
      addTearDown(external.dispose);

      late _TestOverviewHostState hostState;
      PcOverviewController? attachedExternal;

      await tester.pumpWidget(
        MaterialApp(
          home: _TestOverviewHost(
            controller: external,
            onStateCreated: (state) => hostState = state,
            onExternalAttached: (controller) => attachedExternal = controller,
          ),
        ),
      );

      expect(hostState.ownsOverviewController, isFalse);
      expect(hostState.overviewController, same(external));
      expect(attachedExternal, same(external));

      await tester.pumpWidget(const SizedBox.shrink());

      void noop() {}
      expect(() => external.addListener(noop), returnsNormally);
      external.removeListener(noop);
    },
  );

  testWidgets(
    'defers owned controller initialization when autoInitializeOwnedController is false',
    (tester) async {
      final signalR = SignalRService();
      final client = _MockCommandClient();
      when(() => client.getJobs()).thenAnswer((_) async => const []);
      when(
        () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
      ).thenAnswer((_) async => const []);
      when(() => client.getTopProcesses()).thenAnswer(
        (_) async => const TopProcessesData(byMemory: [], byCpu: []),
      );

      late _TestOverviewHostState hostState;

      await tester.pumpWidget(
        MaterialApp(
          home: _TestOverviewHost(
            signalRService: signalR,
            client: client,
            autoInitialize: false,
            onStateCreated: (state) => hostState = state,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(hostState.ownsOverviewController, isTrue);
      verifyNever(() => client.getJobs());
      verifyNever(
        () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
      );

      await hostState.overviewController.initialize();
      verify(
        () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
      ).called(1);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
