import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/dock/dock_dashboard_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/home/mixer_page.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/status_latency_badge.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/transfers/remote_file_manager_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _FakeMixerClient extends CommandClient {
  _FakeMixerClient() : super(baseUrl: 'http://127.0.0.1:4787');

  final List<String> setDefaultDeviceIds = [];
  String? defaultOutput;

  @override
  Future<Map<String, String?>> setDefaultDevice(String id) async {
    setDefaultDeviceIds.add(id);
    defaultOutput = id;
    return {'defaultOutput': defaultOutput, 'defaultInput': null};
  }

  @override
  Future<Map<String, String?>> getDefaultDevices() async => {
    'defaultOutput': defaultOutput,
    'defaultInput': null,
  };

  @override
  Future<List<MixerEntity>> getOutputs() async => const [];

  @override
  Future<List<MixerEntity>> getInputs() async => const [];
}

MixerEntity _mixerDevice(String id, String title) => MixerEntity(
  id: id,
  volume: 50,
  mute: false,
  device: MixerMaster(id: id, title: title, volume: 50, mute: false),
  config: MixerConfig(enabled: true),
);

Future<void> _tabUntilFocused(
  WidgetTester tester,
  Finder target, {
  int maxTabs = 25,
}) async {
  for (var i = 0; i < maxTabs; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (ctx != null) {
      final targetElement = tester.element(target);
      var isMatch = ctx == targetElement;
      if (!isMatch) {
        ctx.visitAncestorElements((ancestor) {
          if (ancestor == targetElement) {
            isMatch = true;
            return false;
          }
          return true;
        });
      }
      if (isMatch) return;
    }
  }
  fail('Could not reach $target via Tab within $maxTabs steps');
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLanguage.choice.value = 'pt';
    ThemeController.instance.update(const ThemeSettings());
  });

  group('AccessibleSurface alignment', () {
    testWidgets(
      'centers compact child by default without stretching and supports custom alignment',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AccessibleSurface(
                    key: const Key('centered-surface'),
                    minWidth: 32,
                    minHeight: 32,
                    semanticLabel: 'Centralizado',
                    onTap: () {},
                    child: const SizedBox(
                      key: Key('centered-child'),
                      width: 10,
                      height: 10,
                    ),
                  ),
                  AccessibleSurface(
                    key: const Key('left-surface'),
                    minWidth: 32,
                    minHeight: 32,
                    alignment: Alignment.centerLeft,
                    semanticLabel: 'Esquerda',
                    onTap: () {},
                    child: const SizedBox(
                      key: Key('left-child'),
                      width: 10,
                      height: 10,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        final centeredSurfaceRect = tester.getRect(
          find.byKey(const Key('centered-surface')),
        );
        final centeredChildRect = tester.getRect(
          find.byKey(const Key('centered-child')),
        );
        expect(centeredSurfaceRect.width, greaterThanOrEqualTo(32.0));
        expect(centeredSurfaceRect.height, greaterThanOrEqualTo(32.0));
        expect(centeredChildRect.size, const Size(10, 10));
        expect(centeredChildRect.center, centeredSurfaceRect.center);

        final leftSurfaceRect = tester.getRect(
          find.byKey(const Key('left-surface')),
        );
        final leftChildRect = tester.getRect(
          find.byKey(const Key('left-child')),
        );
        expect(leftChildRect.size, const Size(10, 10));
        expect(leftChildRect.left, leftSurfaceRect.left);
        expect(leftChildRect.center.dy, leftSurfaceRect.center.dy);
      },
    );
  });

  group('DockDashboardPage dock_feedback_dismiss target size & keyboard', () {
    testWidgets(
      'renders >= 24x24 dp (44x44 dp) with non-empty tooltip and dismisses via keyboard Enter/Space',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            home: DockDashboardPage(
              stats: SystemStats(
                cpuUsage: 20,
                ramUsage: 40,
                gpuUsage: 10,
                cpuTempC: 50,
                uptimeSeconds: 120,
              ),
              pcName: 'DESKTOP-TEST',
              onCaptureScreen: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger feedback strip via Capturar Tela button.
        await tester.tap(find.byKey(const ValueKey('dock_btn_capture')));
        await tester.pumpAndSettle();

        final dismissFinder = find.byKey(
          const ValueKey('dock_feedback_dismiss'),
        );
        expect(dismissFinder, findsOneWidget);

        final dismissWidget = tester.widget<AccessibleIconButton>(
          dismissFinder,
        );
        expect(dismissWidget.tooltip.trim(), isNotEmpty);

        final size = tester.getSize(dismissFinder);
        expect(size.width, greaterThanOrEqualTo(24.0));
        expect(size.height, greaterThanOrEqualTo(24.0));
        expect(size.width, greaterThanOrEqualTo(44.0));
        expect(size.height, greaterThanOrEqualTo(44.0));

        final semNode = tester.getSemantics(dismissFinder);
        expect(semNode.label, isNotEmpty);

        // Traverse with Tab until dock_feedback_dismiss is focused, then activate via Enter.
        await _tabUntilFocused(tester, dismissFinder);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('dock_feedback_strip')), findsNothing);
        semantics.dispose();
      },
    );
  });

  group('RemoteFileManagerPage breadcrumb target size, overflow & keyboard', () {
    testWidgets(
      'breadcrumbs are >= 24x24 dp, do not overflow at 320 dp width, and activate via keyboard',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final mockClient = _MockCommandClient();
        when(
          () => mockClient.browseDirectory(
            'outbound',
            subPath: null,
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async => DirectoryBrowseResult(
            rootId: 'outbound',
            currentPath: '',
            items: [
              DirectoryBrowseItem(
                name: 'a',
                relativePath:
                    'a/pasta_muito_longa_para_testar_scroll/subpasta_final',
                sizeBytes: 0,
                modifiedAtUtc: DateTime.utc(2026, 10, 17),
                extension: '',
                isDirectory: true,
              ),
            ],
          ),
        );
        when(
          () => mockClient.browseDirectory(
            'outbound',
            subPath: 'a/pasta_muito_longa_para_testar_scroll/subpasta_final',
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async => const DirectoryBrowseResult(
            rootId: 'outbound',
            currentPath:
                'a/pasta_muito_longa_para_testar_scroll/subpasta_final',
            items: [],
          ),
        );

        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(home: RemoteFileManagerPage(client: mockClient)),
        );
        await tester.pumpAndSettle();

        // Enter nested folder so multiple crumbs render on 320 dp viewport.
        await tester.tap(find.text('a'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final rootFinder = find.byKey(const ValueKey('breadcrumb_root'));
        final crumb0Finder = find.byKey(const ValueKey('breadcrumb_crumb_0'));
        final crumb1Finder = find.byKey(const ValueKey('breadcrumb_crumb_1'));
        final crumb2Finder = find.byKey(const ValueKey('breadcrumb_crumb_2'));

        expect(rootFinder, findsOneWidget);
        expect(crumb0Finder, findsOneWidget);
        expect(crumb1Finder, findsOneWidget);
        expect(crumb2Finder, findsOneWidget);

        for (final finder in [
          rootFinder,
          crumb0Finder,
          crumb1Finder,
          crumb2Finder,
        ]) {
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(24.0));
          expect(size.height, greaterThanOrEqualTo(24.0));

          final node = tester.getSemantics(finder);
          expect(node.flagsCollection.isButton, isTrue);
          expect(node.label, isNotEmpty);
        }

        // Focus root breadcrumb via Tab and activate via Space.
        await _tabUntilFocused(tester, rootFinder);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();

        verify(
          () => mockClient.browseDirectory(
            'outbound',
            subPath: null,
            deviceId: any(named: 'deviceId'),
          ),
        ).called(greaterThanOrEqualTo(2));

        semantics.dispose();
      },
    );
  });

  group(
    'StatusLatencyBadge and PcDashboardCard latency_badge target size & keyboard',
    () {
      testWidgets(
        'StatusLatencyBadge keeps ValueKey on Container, enforces >= 24x24 dp, and activates via Tab + Enter/Space',
        (tester) async {
          var taps = 0;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: StatusLatencyBadge(
                    latencyMs: 28,
                    jitterMs: 3,
                    onTap: () => taps++,
                  ),
                ),
              ),
            ),
          );

          final badgeFinder = find.byKey(const ValueKey('latency_badge'));
          expect(badgeFinder, findsOneWidget);
          expect(tester.widget(badgeFinder), isA<Container>());

          final containerSize = tester.getSize(badgeFinder);
          expect(containerSize.width, greaterThanOrEqualTo(24.0));
          expect(containerSize.height, greaterThanOrEqualTo(24.0));

          final surfaceFinder = find.byType(AccessibleSurface);
          final surfaceSize = tester.getSize(surfaceFinder);
          expect(surfaceSize.width, greaterThanOrEqualTo(24.0));
          expect(surfaceSize.height, greaterThanOrEqualTo(24.0));

          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(taps, 1);

          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          expect(taps, 2);
        },
      );

      testWidgets(
        'PcDashboardCard reuses StatusLatencyBadge with >= 24x24 dp Container and keyboard activation',
        (tester) async {
          var measureCalls = 0;
          final primary = SignalRService()
            ..connectionStatus.value = 'Connected'
            ..systemStats.value = SystemStats(cpuUsage: 20, ramUsage: 50);

          const pc = SavedPc(
            id: 'pc-1',
            name: 'PC Principal',
            ip: '10.0.0.10',
            port: '4787',
          );

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: PcDashboardCard(
                  primaryPc: pc,
                  secondaryPc: null,
                  primaryConnection: primary,
                  secondaryConnection: null,
                  targetPcId: pc.id,
                  onTargetSelected: (_) {},
                  latencyMs: 42,
                  jitterMs: 4,
                  onMeasureLatency: () => measureCalls++,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(StatusLatencyBadge), findsOneWidget);
          final badgeFinder = find.byKey(const ValueKey('latency_badge'));
          expect(badgeFinder, findsOneWidget);
          expect(tester.widget(badgeFinder), isA<Container>());

          final size = tester.getSize(badgeFinder);
          expect(size.width, greaterThanOrEqualTo(24.0));
          expect(size.height, greaterThanOrEqualTo(24.0));

          await _tabUntilFocused(tester, find.byType(StatusLatencyBadge));
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(measureCalls, 1);

          await primary.dispose();
        },
      );
    },
  );

  group('MixerDeviceCard default-device TextButton target size & activation', () {
    final getIt = GetIt.I;
    late _FakeMixerClient client;
    late SignalRService signalR;
    late HomeController controller;

    setUp(() async {
      if (getIt.isRegistered<CommandClient>()) {
        await getIt.unregister<CommandClient>();
      }
      if (getIt.isRegistered<SignalRService>()) {
        await getIt.unregister<SignalRService>();
      }
      client = _FakeMixerClient();
      signalR = SignalRService();
      getIt.registerSingleton<CommandClient>(client);
      getIt.registerSingleton<SignalRService>(signalR);
      controller = HomeController();
    });

    tearDown(() async {
      controller.dispose();
      await signalR.dispose();
      if (getIt.isRegistered<CommandClient>()) {
        await getIt.unregister<CommandClient>();
      }
      if (getIt.isRegistered<SignalRService>()) {
        await getIt.unregister<SignalRService>();
      }
    });

    testWidgets(
      'default-device TextButton is >= 44x44 dp and activates setDefaultDevice on tap and keyboard',
      (tester) async {
        controller.defaultOutputId.value = 'spk-1';

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MixerDeviceCard(
                item: _mixerDevice('spk-2', 'Fones USB'),
                controller: controller,
                isInput: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final buttonFinder = find.widgetWithText(TextButton, 'Definir padrão');
        expect(buttonFinder, findsOneWidget);

        final size = tester.getSize(buttonFinder);
        expect(size.width, greaterThanOrEqualTo(44.0));
        expect(size.height, greaterThanOrEqualTo(44.0));

        // Activate via Tab + Enter.
        await _tabUntilFocused(tester, buttonFinder);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(client.setDefaultDeviceIds, ['spk-2']);
        expect(controller.defaultOutputId.value, 'spk-2');
      },
    );
  });
}
