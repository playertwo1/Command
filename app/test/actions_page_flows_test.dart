import 'dart:async';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/home_page.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/routines/routine_builder_page.dart';
import 'package:command/src/routines/routine_shortcut_store.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> _values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }
}

class _FakeNotificationAdapter implements NotificationPlatformAdapter {
  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
    required void Function(String actionId, String? payload)
    onNotificationAction,
  }) async {}

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> show({
    required int id,
    required String channelId,
    required String channelName,
    required String channelDescription,
    required String title,
    required String body,
    bool highImportance = false,
    String? payload,
    bool ongoing = false,
    bool silent = false,
    List<NotificationActionItem> actions = const [],
  }) async {}

  @override
  Future<void> cancel(int id) async {}
}

class _FakeShortcutService extends AndroidShortcutService {
  _FakeShortcutService({this.initialUri});

  final String? initialUri;
  bool _consumed = false;

  @override
  void startListening() {}

  @override
  Future<AndroidShortcutRequest?> consumeInitialShortcut() async {
    if (_consumed) return null;
    _consumed = true;
    return parseShortcutUri(initialUri);
  }
}

class _FakeSignalRService extends SignalRService {
  final List<String> updatedUrls = [];

  @override
  Future<void> updateUrl(
    String newBaseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    updatedUrls.add(newBaseUrl);
    currentUrl.value = newBaseUrl;
    connectionStatus.value = 'Connected';
  }
}

final Uint8List _onePixelPng = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _FakeCommandClient extends CommandClient {
  _FakeCommandClient({
    super.baseUrl = 'http://192.168.1.42:4787',
    List<RoutineDefinitionData>? initialRoutines,
  }) : routinesByBaseUrl = {
         baseUrl: List<RoutineDefinitionData>.from(initialRoutines ?? const []),
       };

  final Map<String, List<RoutineDefinitionData>> routinesByBaseUrl;
  final List<String> executedRoutineIds = [];
  int captureCalls = 0;
  int getRoutinesCalls = 0;
  int listTransfersCalls = 0;
  Completer<ScreenshotInfo>? captureCompleter;
  bool shouldThrowScreenshotLocked = false;

  @override
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async => const [];

  @override
  Future<List<AllowedApp>> getApps() async => const [];

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 20}) async =>
      const [];

  @override
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async {
    listTransfersCalls++;
    return const [];
  }

  @override
  Future<TopProcessesData> getTopProcesses({int count = 5}) async =>
      const TopProcessesData(byCpu: [], byMemory: []);

  @override
  Future<PingResult> ping() async => PingResult(
    status: 'ok',
    hostName: 'TEST-PC',
    latencyMs: 8,
    serverTimeUtc: DateTime.utc(2026, 12, 18),
  );

  @override
  Future<List<RoutineDefinitionData>> getRoutines() async {
    getRoutinesCalls++;
    return List<RoutineDefinitionData>.from(
      routinesByBaseUrl[currentBaseUrl] ?? const [],
    );
  }

  @override
  Future<RoutineDefinitionData> saveRoutine(
    RoutineDefinitionData routine,
  ) async {
    final list = routinesByBaseUrl.putIfAbsent(currentBaseUrl, () => []);
    final idx = list.indexWhere((r) => r.id == routine.id);
    if (idx >= 0) {
      list[idx] = routine;
    } else {
      list.add(routine);
    }
    return routine;
  }

  @override
  Future<RoutineExecutionResult> executeRoutine(
    String id, {
    bool confirmed = true,
    String? deviceId,
  }) async {
    executedRoutineIds.add(id);
    final match = (routinesByBaseUrl[currentBaseUrl] ?? const [])
        .where((r) => r.id == id)
        .firstOrNull;
    return RoutineExecutionResult(
      routineId: id,
      routineName: match?.name ?? id,
      overallStatus: 'Completed',
    );
  }

  @override
  Future<ScreenshotInfo> captureScreenshot({
    required String requestId,
    String? deviceId,
    String? displayId,
  }) async {
    captureCalls++;
    if (captureCompleter != null) {
      return captureCompleter!.future;
    }
    if (shouldThrowScreenshotLocked) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/screenshots/capture'),
        response: Response(
          statusCode: 423,
          data: {
            'code': 'SESSION_LOCKED',
            'error': 'A área de trabalho está bloqueada (UAC).',
          },
          requestOptions: RequestOptions(path: '/api/screenshots/capture'),
        ),
      );
    }
    return ScreenshotInfo(
      id: 'sc_shortcut_1',
      requestId: requestId,
      width: 1920,
      height: 1080,
      sizeBytes: 123456,
      createdAtUtc: DateTime.utc(2026, 12, 18),
      expiresAtUtc: DateTime.utc(2026, 12, 18).add(const Duration(minutes: 10)),
    );
  }

  @override
  Future<Uint8List> getScreenshotBytes(
    String screenshotId, {
    String? deviceId,
  }) async => _onePixelPng;
}

void main() {
  const savedPcsJson =
      '[{"id":"pc1","name":"Desktop Principal","ip":"192.168.1.42","port":"4787","apiKey":"k1"},'
      '{"id":"pc2","name":"Notebook Trabalho","ip":"192.168.1.55","port":"4787","apiKey":"k2"}]';

  setUp(() async {
    await GetIt.I.reset();
    SharedPreferences.setMockInitialValues({
      'pcs': savedPcsJson,
      'pc_current': 'pc1',
    });
    PcStore.currentId = 'pc1';
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  group('Android screenshot shortcut routing', () {
    testWidgets(
      'routes capture_screen from background to Actions tab and shows loading then preview',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final completer = Completer<ScreenshotInfo>();
        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Connected';
        final client = _FakeCommandClient()..captureCompleter = completer;
        final shortcutService = _FakeShortcutService();
        final notifications = MobileNotificationService(
          adapter: _FakeNotificationAdapter(),
        );
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);

        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
        );
        addTearDown(overview.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: HomePage(
              overviewController: overview,
              signalRService: signalR,
              client: client,
              shortcutService: shortcutService,
              notificationService: notifications,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Starts on Home tab (index 0)
        final navBar = tester.widget<BottomNavigationBar>(
          find.byType(BottomNavigationBar),
        );
        expect(navBar.currentIndex, 0);

        // Emit capture_screen shortcut while running
        shortcutService.emitUri('command://shortcut/capture_screen');
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        // Switched to Actions tab (index 1) and shows loading indicator
        final updatedNavBar = tester.widget<BottomNavigationBar>(
          find.byType(BottomNavigationBar),
        );
        expect(updatedNavBar.currentIndex, 1);
        expect(find.byType(ActionsPage), findsOneWidget);
        expect(client.captureCalls, 1);
        expect(find.text('Capturando tela...'), findsOneWidget);

        // Complete capture and verify preview UI
        completer.complete(
          ScreenshotInfo(
            id: 'sc_live_1',
            requestId: 'req_1',
            width: 1920,
            height: 1080,
            sizeBytes: 98304,
            createdAtUtc: DateTime.utc(2026, 12, 18),
            expiresAtUtc: DateTime.utc(
              2026,
              12,
              18,
            ).add(const Duration(minutes: 10)),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('1920x1080'), findsOneWidget);
        expect(find.text('Visualizar'), findsOneWidget);
        expect(find.text('Compartilhar'), findsOneWidget);
      },
    );

    testWidgets(
      'routes cold-start capture_screen to Actions tab and shows error banner on failure',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Connected';
        final client = _FakeCommandClient()..shouldThrowScreenshotLocked = true;
        final shortcutService = _FakeShortcutService(
          initialUri: 'command://shortcut/capture_screen',
        );
        final notifications = MobileNotificationService(
          adapter: _FakeNotificationAdapter(),
        );
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);

        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
        );
        addTearDown(overview.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: HomePage(
              overviewController: overview,
              signalRService: signalR,
              client: client,
              shortcutService: shortcutService,
              notificationService: notifications,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final navBar = tester.widget<BottomNavigationBar>(
          find.byType(BottomNavigationBar),
        );
        expect(navBar.currentIndex, 1);
        expect(find.byType(ActionsPage), findsOneWidget);
        expect(client.captureCalls, 1);
        expect(find.textContaining('Acesso Bloqueado'), findsOneWidget);
      },
    );

    testWidgets(
      'keeps work_mode shortcut routed to Home tab with toast feedback',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Connected';
        const workRoutine = RoutineDefinitionData(
          id: 'work_1',
          name: 'Modo Trabalho',
          description: 'Abre apps de foco',
          icon: 'work',
          requiresConfirmation: false,
        );
        await RoutineShortcutStore.setBinding(
          pcId: 'pc1',
          routine: workRoutine,
        );
        final client = _FakeCommandClient(initialRoutines: const [workRoutine]);
        final shortcutService = _FakeShortcutService();
        final notifications = MobileNotificationService(
          adapter: _FakeNotificationAdapter(),
        );
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);

        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
        );
        addTearDown(overview.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: HomePage(
              overviewController: overview,
              signalRService: signalR,
              client: client,
              shortcutService: shortcutService,
              notificationService: notifications,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Navigate to Actions tab first, then fire work_mode shortcut
        await tester.tap(find.text('Ações'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
              .currentIndex,
          1,
        );

        shortcutService.emitUri('command://shortcut/work_mode');
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
              .currentIndex,
          0,
        );
        expect(client.executedRoutineIds, ['work_1']);
        expect(find.text('Rotina "Modo Trabalho" executada.'), findsOneWidget);
      },
    );
  });

  group('ActionsPage Routines card, RoutineBuilder navigation, and PIN guard', () {
    testWidgets(
      'loads routines, enforces PIN guard on execution, and refreshes list after creating/editing in RoutineBuilderPage',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Connected';
        final client = _FakeCommandClient(
          initialRoutines: const [
            RoutineDefinitionData(
              id: 'r1',
              name: 'Modo Foco',
              description: 'Abre Obsidian',
              icon: 'auto_mode',
              requiresConfirmation: false,
              steps: [
                RoutineStepData(
                  stepId: 's1',
                  actionType: 'app.launch',
                  targetId: 'obsidian',
                ),
              ],
            ),
          ],
        );

        final guard = BiometricGuardService(
          secureStorage: _InMemorySecureStorage(),
          prefsProvider: SharedPreferences.getInstance,
        );
        await guard.setPin('1234');
        await guard.setGuardEnabled(true);

        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
        );
        addTearDown(overview.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: ActionsPage(
              controller: overview,
              isFullscreen: false,
              onToggleFullscreen: () {},
              guardService: guard,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('pc_routines_card')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pc_routines_card')), findsOneWidget);
        expect(find.text('Modo Foco'), findsOneWidget);

        // 1. Tap Run -> PIN dialog appears; Cancel blocks execution
        await tester.tap(find.byKey(const Key('btn_run_routine_r1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('field_pin_verify')), findsOneWidget);

        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(client.executedRoutineIds, isEmpty);

        // 2. Tap Run -> enter valid PIN -> executes routine
        await tester.tap(find.byKey(const Key('btn_run_routine_r1')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '1234',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        expect(client.executedRoutineIds, ['r1']);
        expect(find.text('Rotina "Modo Foco" executada.'), findsOneWidget);

        // 3. Tap Edit -> opens RoutineBuilderPage pre-populated with routine
        await tester.tap(find.byKey(const Key('btn_edit_routine_r1')));
        await tester.pumpAndSettle();
        expect(find.byType(RoutineBuilderPage), findsOneWidget);
        expect(find.text('Editar Rotina'), findsOneWidget);

        // Save edited routine and return to ActionsPage
        await tester.enterText(
          find.widgetWithText(TextField, 'Nome da Rotina'),
          'Modo Foco Atualizado',
        );
        await tester.tap(find.byTooltip('Salvar rotina'));
        await tester.pumpAndSettle();

        expect(find.byType(ActionsPage), findsOneWidget);
        expect(find.text('Modo Foco Atualizado'), findsOneWidget);

        // 4. Tap Add -> opens RoutineBuilderPage for new routine -> save refreshes list
        await tester.tap(find.byKey(const Key('btn_new_routine')));
        await tester.pumpAndSettle();
        expect(find.byType(RoutineBuilderPage), findsOneWidget);
        expect(find.text('Nova Rotina'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, 'Nome da Rotina'),
          'Modo Stream',
        );
        await tester.pump();
        await tester.tap(find.byIcon(Icons.add));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Salvar rotina'));
        await tester.pumpAndSettle();

        expect(find.byType(ActionsPage), findsOneWidget);
        expect(find.text('Modo Stream'), findsOneWidget);
      },
    );

    testWidgets(
      'keeps Actions tab scrollable with disabled/empty states when no PC is connected',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        PcStore.currentId = null;

        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Disconnected';
        final overview = PcOverviewController(signalRServiceOverride: signalR);
        addTearDown(overview.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: ActionsPage(
              controller: overview,
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('pc_routines_card')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Nenhum PC conectado para carregar rotinas.'),
          findsOneWidget,
        );
        final addBtn = tester.widget<OutlinedButton>(
          find.byKey(const Key('btn_new_routine')),
        );
        expect(addBtn.onPressed, isNull);

        await tester.scrollUntilVisible(
          find.text('Capturar Tela Agora'),
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        final captureBtn = tester.widget<FilledButton>(
          find.ancestor(
            of: find.text('Capturar Tela Agora'),
            matching: find.byType(FilledButton),
          ),
        );
        expect(captureBtn.onPressed, isNull);
      },
    );
  });

  group('ActionsPage header PC switcher', () {
    testWidgets(
      'opens PC switcher modal from Actions header, switches target PC, shows confirmation, and refreshes Actions data',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Connected';
        final client = _FakeCommandClient(
          baseUrl: 'http://192.168.1.42:4787',
          initialRoutines: const [
            RoutineDefinitionData(
              id: 'r_pc1',
              name: 'Rotina Desktop',
              description: '',
              icon: 'auto_mode',
            ),
          ],
        );
        client.routinesByBaseUrl['http://192.168.1.55:4787'] = const [
          RoutineDefinitionData(
            id: 'r_pc2',
            name: 'Rotina Notebook',
            description: '',
            icon: 'auto_mode',
          ),
        ];

        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
          clientForPc: (_) => client,
        );
        addTearDown(overview.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: ActionsPage(
              controller: overview,
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('pc_routines_card')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Desktop Principal'), findsWidgets);
        expect(find.text('Rotina Desktop'), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);

        final routinesCallsBefore = client.getRoutinesCalls;
        final transfersCallsBefore = client.listTransfersCalls;

        // Tap active PC subtitle in AppBar
        await tester.tap(
          find.byKey(const ValueKey('actions_pc_switcher_button')),
        );
        await tester.pumpAndSettle();

        // Modal opens listing paired PCs
        expect(find.text('Computadores Pareados'), findsOneWidget);
        expect(find.text('Notebook Trabalho'), findsOneWidget);

        // Select second PC
        await tester.tap(find.text('Notebook Trabalho'));
        await tester.pumpAndSettle();

        expect(overview.targetPc?.id, 'pc2');
        expect(overview.targetPc?.name, 'Notebook Trabalho');
        expect(
          find.text('Alternado com sucesso para "Notebook Trabalho".'),
          findsOneWidget,
        );
        expect(find.text('Rotina Notebook'), findsOneWidget);
        expect(find.text('Rotina Desktop'), findsNothing);
        expect(client.getRoutinesCalls, greaterThan(routinesCallsBefore));
        expect(client.listTransfersCalls, greaterThan(transfersCallsBefore));
      },
    );
  });
}
