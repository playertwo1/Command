import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/home_page.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/routines/pc_routines_card.dart';
import 'package:command/src/routines/routine_builder_page.dart';
import 'package:command/src/routines/routine_shortcut_store.dart';
import 'package:command/src/services/android_background_bridge.dart';
import 'package:command/src/services/android_shortcut_service.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/mobile_notification_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> _values = {};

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

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    return _values[key];
  }
}

class _FakeRoutinesCommandClient extends CommandClient {
  _FakeRoutinesCommandClient(List<RoutineDefinitionData> initialRoutines)
    : _routines = List<RoutineDefinitionData>.from(initialRoutines),
      super(baseUrl: 'http://127.0.0.1:4787');

  final List<RoutineDefinitionData> _routines;
  final List<String> executedRoutineIds = [];
  final List<String> deletedRoutineIds = [];
  int saveCalls = 0;

  @override
  Future<List<RoutineDefinitionData>> getRoutines() async =>
      List<RoutineDefinitionData>.from(_routines);

  @override
  Future<RoutineDefinitionData> saveRoutine(
    RoutineDefinitionData routine,
  ) async {
    saveCalls++;
    final index = _routines.indexWhere((r) => r.id == routine.id);
    if (index >= 0) {
      _routines[index] = routine;
    } else {
      _routines.add(routine);
    }
    return routine;
  }

  @override
  Future<void> deleteRoutine(String id) async {
    deletedRoutineIds.add(id);
    _routines.removeWhere((r) => r.id == id);
  }

  @override
  Future<RoutineExecutionResult> executeRoutine(
    String id, {
    bool confirmed = true,
    String? deviceId,
  }) async {
    executedRoutineIds.add(id);
    final found = _routines.firstWhere(
      (r) => r.id == id,
      orElse: () => RoutineDefinitionData(id: id, name: id, description: ''),
    );
    return RoutineExecutionResult(
      routineId: found.id,
      routineName: found.name,
      overallStatus: 'succeeded',
    );
  }

  @override
  Future<List<AllowedApp>> getApps() async => const [
    AllowedApp(
      id: 'obsidian',
      name: 'Obsidian',
      description: 'Notes',
      icon: 'menu_book',
      isRunning: false,
      canKill: true,
    ),
    AllowedApp(
      id: 'orbit',
      name: 'Orbit PJ',
      description: 'Dev',
      icon: 'terminal',
      isRunning: false,
      canKill: true,
    ),
  ];

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 20}) async =>
      const [];

  @override
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) async =>
      const [];

  @override
  Future<TopProcessesData> getTopProcesses({int count = 5}) async =>
      const TopProcessesData(byMemory: [], byCpu: []);

  @override
  Future<PingResult> ping() async => PingResult(
    status: 'ok',
    hostName: 'Desktop-Casa',
    latencyMs: 6,
    serverTimeUtc: DateTime.utc(2026, 12, 18),
  );
}

class _FakeSignalRService extends SignalRService {
  @override
  Future<void> updateUrl(
    String newBaseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    currentUrl.value = newBaseUrl;
    connectionStatus.value = 'Connected';
  }
}

List<RoutineDefinitionData> _defaultPresetsPlusCustom() => const [
  RoutineDefinitionData(
    id: 'preset_study_vault',
    name: 'Modo Estudo & Vault',
    description: 'Abre o Obsidian e registra o estado visual da tela principal',
    icon: 'menu_book',
    isPreset: true,
    requiresConfirmation: true,
    steps: [
      RoutineStepData(
        stepId: 's1',
        actionType: 'app.launch',
        targetId: 'obsidian',
        delayMs: 300,
      ),
      RoutineStepData(
        stepId: 's2',
        actionType: 'screenshot.capture',
        targetId: 'primary',
      ),
    ],
  ),
  RoutineDefinitionData(
    id: 'preset_dev_orbit',
    name: 'Modo Dev Orbit',
    description: 'Inicia o projeto Orbit PJ e abre o Obsidian',
    icon: 'terminal',
    isPreset: true,
    requiresConfirmation: true,
    steps: [
      RoutineStepData(
        stepId: 's3',
        actionType: 'app.launch',
        targetId: 'orbit',
        delayMs: 300,
      ),
      RoutineStepData(
        stepId: 's4',
        actionType: 'app.launch',
        targetId: 'obsidian',
      ),
    ],
  ),
  RoutineDefinitionData(
    id: 'preset_focus_cleanup',
    name: 'Limpeza de Foco',
    description: 'Encerra aplicativos de teste e captura o monitor principal',
    icon: 'cleaning_services',
    isPreset: true,
    requiresConfirmation: true,
    steps: [
      RoutineStepData(
        stepId: 's5',
        actionType: 'app.kill',
        targetId: 'test_notepad',
        delayMs: 200,
      ),
      RoutineStepData(
        stepId: 's6',
        actionType: 'screenshot.capture',
        targetId: 'primary',
      ),
    ],
  ),
  RoutineDefinitionData(
    id: 'custom_night',
    name: 'Modo Noite',
    description: 'Pausa mídia e bloqueia sessão',
    icon: 'auto_mode',
    isPreset: false,
    requiresConfirmation: true,
    steps: [
      RoutineStepData(
        stepId: 's7',
        actionType: 'media.control',
        targetId: 'play_pause',
      ),
    ],
  ),
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'pcs':
          '[{"id":"pc1","name":"Desktop-Casa","ip":"192.168.1.10","port":"4787","apiKey":"k1"},{"id":"pc2","name":"Notebook-Lab","ip":"192.168.1.20","port":"4787","apiKey":"k2"}]',
      'pc_current': 'pc1',
    });
    PcStore.currentId = 'pc1';
  });

  group('RoutineShortcutStore & BackgroundActionExecutor guardrails', () {
    test('persists bound routine per paired PC independently', () async {
      final presets = _defaultPresetsPlusCustom();
      await RoutineShortcutStore.setBinding(pcId: 'pc1', routine: presets[1]);
      await RoutineShortcutStore.setBinding(pcId: 'pc2', routine: presets[0]);

      final b1 = await RoutineShortcutStore.getBinding(pcId: 'pc1');
      final b2 = await RoutineShortcutStore.getBinding(pcId: 'pc2');

      expect(b1?.routineId, 'preset_dev_orbit');
      expect(b1?.routineName, 'Modo Dev Orbit');
      expect(b2?.routineId, 'preset_study_vault');
      expect(b2?.routineName, 'Modo Estudo & Vault');

      await RoutineShortcutStore.clearBinding(pcId: 'pc1');
      expect(await RoutineShortcutStore.getBinding(pcId: 'pc1'), isNull);
      expect(
        (await RoutineShortcutStore.getBinding(pcId: 'pc2'))?.routineId,
        'preset_study_vault',
      );
    });

    test('selectWorkModeRoutine never guesses fallback presets', () {
      final presets = _defaultPresetsPlusCustom();
      expect(BackgroundActionExecutor.selectWorkModeRoutine(presets), isNull);
      expect(
        BackgroundActionExecutor.selectWorkModeRoutine(
          presets,
          preferredId: '',
        ),
        isNull,
      );
      expect(
        BackgroundActionExecutor.selectWorkModeRoutine(
          presets,
          preferredId: 'non_existent',
        ),
        isNull,
      );
      expect(
        BackgroundActionExecutor.selectWorkModeRoutine(
          presets,
          preferredId: 'preset_dev_orbit',
        )?.id,
        'preset_dev_orbit',
      );
    });

    test(
      'BackgroundActionExecutor refuses to execute routine when PIN guard is active',
      () async {
        final client = _FakeRoutinesCommandClient(const [
          RoutineDefinitionData(
            id: 'custom_fast',
            name: 'Rápida',
            description: '',
            requiresConfirmation: false,
          ),
        ]);
        final executor = BackgroundActionExecutor(
          loadCurrentPc: () async => const SavedPc(
            id: 'pc1',
            name: 'Desktop-Casa',
            ip: '192.168.1.10',
            port: '4787',
          ),
          clientFactory: (_) => client,
          loadBoundRoutineId: (_) async => 'custom_fast',
          isPinGuardEnabled: () async => true,
          notificationService: MobileNotificationService(),
        );

        final result = await executor.execute('work_mode');
        expect(result.ok, isFalse);
        expect(result.requiresForeground, isTrue);
        expect(result.routineId, 'custom_fast');
        expect(client.executedRoutineIds, isEmpty);
      },
    );
  });

  group('PcRoutinesCard & ActionsPage integration', () {
    testWidgets(
      'displays default presets and custom routines, supports binding, creating, editing, and deleting custom routines',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = _FakeRoutinesCommandClient(_defaultPresetsPlusCustom());
        final guard = BiometricGuardService(
          secureStorage: _InMemorySecureStorage(),
        );
        await guard.load();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: PcRoutinesCard(
                  client: client,
                  targetPc: const SavedPc(
                    id: 'pc1',
                    name: 'Desktop-Casa',
                    ip: '192.168.1.10',
                    port: '4787',
                  ),
                  guardService: guard,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Lists the 3 default presets + custom routine
        expect(find.text('Rotinas do PC'), findsOneWidget);
        expect(find.text('Modo Estudo & Vault'), findsOneWidget);
        expect(find.text('Modo Dev Orbit'), findsOneWidget);
        expect(find.text('Limpeza de Foco'), findsOneWidget);
        expect(find.text('Modo Noite'), findsOneWidget);
        expect(find.text('2 passos · Preset'), findsNWidgets(3));
        expect(find.text('1 passo · Personalizada'), findsOneWidget);

        // Presets must not expose delete button; custom routine does
        expect(
          find.byKey(const Key('btn_delete_routine_preset_dev_orbit')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('btn_delete_routine_custom_night')),
          findsOneWidget,
        );

        // Bind Modo Dev Orbit to Android Shortcut
        await tester.tap(
          find.byKey(const Key('btn_bind_routine_preset_dev_orbit')),
        );
        await tester.pumpAndSettle();

        expect(find.text('2 passos · Atalho Android'), findsOneWidget);
        expect(
          await RoutineShortcutStore.getBoundRoutineId(pcId: 'pc1'),
          'preset_dev_orbit',
        );

        // Tap Nova Rotina -> opens RoutineBuilderPage, saves, and refreshes
        await tester.tap(find.byKey(const Key('btn_new_routine')));
        await tester.pumpAndSettle();
        expect(find.byType(RoutineBuilderPage), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, 'Nome da Rotina'),
          'Rotina Streaming',
        );
        await tester.tap(find.text('Adicionar Passo'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.check));
        await tester.pumpAndSettle();

        expect(client.saveCalls, 1);
        expect(find.text('Rotina Streaming'), findsOneWidget);

        // Delete custom routine Modo Noite
        await tester.tap(
          find.byKey(const Key('btn_delete_routine_custom_night')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excluir'));
        await tester.pumpAndSettle();

        expect(client.deletedRoutineIds, ['custom_night']);
        expect(find.text('Modo Noite'), findsNothing);
      },
    );

    testWidgets(
      'enforces confirmation sheet and 4-digit PIN before running a routine',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = _FakeRoutinesCommandClient(_defaultPresetsPlusCustom());
        final guard = BiometricGuardService(
          secureStorage: _InMemorySecureStorage(),
        );
        await guard.load();
        await guard.setPin('1234');
        await guard.setGuardEnabled(true);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: PcRoutinesCard(
                  client: client,
                  targetPc: const SavedPc(
                    id: 'pc1',
                    name: 'Desktop-Casa',
                    ip: '192.168.1.10',
                    port: '4787',
                  ),
                  guardService: guard,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('PIN de 4 dígitos exigido antes de executar rotinas.'),
          findsOneWidget,
        );

        // 1. Tap Executar -> confirmation sheet appears -> confirm -> PIN dialog appears
        await tester.tap(
          find.byKey(const Key('btn_run_routine_preset_dev_orbit')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Confirmar execução'), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_routine_confirm_execute')));
        await tester.pumpAndSettle();
        expect(find.text('Guardião de Segurança'), findsOneWidget);

        // Wrong PIN must not execute
        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '9999',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();
        expect(find.text('PIN incorreto. Tente novamente.'), findsOneWidget);
        expect(client.executedRoutineIds, isEmpty);

        // Cancel PIN dialog aborts execution
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(client.executedRoutineIds, isEmpty);

        // 2. Run again with correct PIN -> executes routine
        await tester.tap(
          find.byKey(const Key('btn_run_routine_preset_dev_orbit')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('btn_routine_confirm_execute')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '1234',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        expect(client.executedRoutineIds, ['preset_dev_orbit']);
      },
    );
  });

  group('HomePage OS shortcut routing (unbound vs bound + PIN)', () {
    testWidgets(
      'unbound work_mode shortcut opens Actions tab instead of running preset_dev_orbit',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Connected';
        final client = _FakeRoutinesCommandClient(_defaultPresetsPlusCustom());
        final shortcutService = AndroidShortcutService();
        final guard = BiometricGuardService(
          secureStorage: _InMemorySecureStorage(),
        );
        await guard.load();

        if (GetIt.I.isRegistered<CommandClient>()) {
          await GetIt.I.unregister<CommandClient>();
        }
        if (GetIt.I.isRegistered<SignalRService>()) {
          await GetIt.I.unregister<SignalRService>();
        }
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        addTearDown(() async {
          if (GetIt.I.isRegistered<CommandClient>()) {
            await GetIt.I.unregister<CommandClient>();
          }
          if (GetIt.I.isRegistered<SignalRService>()) {
            await GetIt.I.unregister<SignalRService>();
          }
        });

        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
          clientForPc: (_) => client,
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
              guardService: guard,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger unbound work_mode shortcut
        shortcutService.emitUri('command://shortcut/work_mode');
        await tester.pumpAndSettle();

        // Must NOT execute preset_dev_orbit; must switch to ActionsPage with prompt
        expect(client.executedRoutineIds, isEmpty);
        expect(find.byType(ActionsPage), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const Key('routines_binding_prompt_banner')),
          300,
          scrollable: find
              .descendant(
                of: find.byType(ActionsPage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(
          find.byKey(const Key('routines_binding_prompt_banner')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'bound work_mode shortcut with PIN active opens confirmation and PIN dialog before executing',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final presets = _defaultPresetsPlusCustom();
        await RoutineShortcutStore.setBinding(pcId: 'pc1', routine: presets[1]);

        final signalR = _FakeSignalRService()
          ..connectionStatus.value = 'Connected';
        final client = _FakeRoutinesCommandClient(presets);
        final shortcutService = AndroidShortcutService();
        final guard = BiometricGuardService(
          secureStorage: _InMemorySecureStorage(),
        );
        await guard.load();
        await guard.setPin('4321');
        await guard.setGuardEnabled(true);

        if (GetIt.I.isRegistered<CommandClient>()) {
          await GetIt.I.unregister<CommandClient>();
        }
        if (GetIt.I.isRegistered<SignalRService>()) {
          await GetIt.I.unregister<SignalRService>();
        }
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        addTearDown(() async {
          if (GetIt.I.isRegistered<CommandClient>()) {
            await GetIt.I.unregister<CommandClient>();
          }
          if (GetIt.I.isRegistered<SignalRService>()) {
            await GetIt.I.unregister<SignalRService>();
          }
        });

        final overview = PcOverviewController(
          signalRServiceOverride: signalR,
          clientOverride: client,
          clientForPc: (_) => client,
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
              guardService: guard,
            ),
          ),
        );
        await tester.pumpAndSettle();

        shortcutService.emitUri('command://shortcut/work_mode');
        await tester.pumpAndSettle();

        expect(find.text('Confirmar execução'), findsOneWidget);
        expect(find.text('Modo Dev Orbit'), findsOneWidget);
        expect(client.executedRoutineIds, isEmpty);

        await tester.tap(find.byKey(const Key('btn_routine_confirm_execute')));
        await tester.pumpAndSettle();

        expect(find.text('Guardião de Segurança'), findsOneWidget);
        expect(client.executedRoutineIds, isEmpty);

        await tester.enterText(
          find.byKey(const Key('field_pin_verify')),
          '4321',
        );
        await tester.tap(find.text('Autorizar'));
        await tester.pumpAndSettle();

        expect(client.executedRoutineIds, ['preset_dev_orbit']);
      },
    );

    testWidgets(
      'PcRoutinesCard exposes isLiveRegion and announces offline, loading, error, and empty states with appropriate assertiveness without stealing focus',
      (tester) async {
        final handle = tester.ensureSemantics();

        final announcements = <Map<String, dynamic>>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              (dynamic message) async {
                if (message is Map && message['type'] == 'announce') {
                  announcements.add(
                    Map<String, dynamic>.from(message['data'] as Map),
                  );
                }
                return null;
              },
            );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
                SystemChannels.accessibility,
                null,
              );
        });

        final guard = BiometricGuardService(
          secureStorage: _InMemorySecureStorage(),
        );
        await guard.load();
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        // 1. Offline state (client == null) -> assertive.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: Column(
                children: [
                  TextButton(
                    focusNode: focusNode,
                    onPressed: () {},
                    child: const Text('Keep Focus'),
                  ),
                  PcRoutinesCard(client: null, guardService: guard),
                ],
              ),
            ),
          ),
        );
        focusNode.requestFocus();
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);
        expect(
          tester.getSemantics(find.byType(AccessibleStatusRegion)),
          matchesSemantics(isLiveRegion: true),
        );
        expect(
          announcements.last['message'],
          'Nenhum PC conectado para carregar rotinas.',
        );
        expect(
          announcements.last['assertiveness'],
          Assertiveness.assertive.index,
        );

        // 2. Loading (polite) -> Error (assertive).
        final errorCompleter = Completer<List<RoutineDefinitionData>>();
        final controllableClient = _ControllableRoutinesClient(
          () => errorCompleter.future,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: Column(
                children: [
                  TextButton(
                    focusNode: focusNode,
                    onPressed: () {},
                    child: const Text('Keep Focus'),
                  ),
                  PcRoutinesCard(
                    client: controllableClient,
                    guardService: guard,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);
        expect(announcements.last['message'], 'Carregando rotinas…');
        expect(announcements.last['assertiveness'], isNull);

        errorCompleter.completeError(Exception('boom'));
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isTrue);
        expect(
          tester.getSemantics(find.byType(AccessibleStatusRegion)),
          matchesSemantics(isLiveRegion: true),
        );
        expect(
          announcements.last['assertiveness'],
          Assertiveness.assertive.index,
        );

        // 3. Empty state -> polite.
        final emptyClient = _ControllableRoutinesClient(() async => const []);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: Column(
                children: [
                  TextButton(
                    focusNode: focusNode,
                    onPressed: () {},
                    child: const Text('Keep Focus'),
                  ),
                  PcRoutinesCard(client: emptyClient, guardService: guard),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isTrue);
        expect(
          tester.getSemantics(find.byType(AccessibleStatusRegion)),
          matchesSemantics(isLiveRegion: true),
        );
        expect(
          announcements.last['message'],
          'Nenhuma rotina configurada no PC ainda. Crie a primeira com "Nova Rotina".',
        );
        expect(announcements.last['assertiveness'], isNull);
        handle.dispose();
      },
    );
  });
}

class _ControllableRoutinesClient extends CommandClient {
  _ControllableRoutinesClient(this._loader)
    : super(baseUrl: 'http://127.0.0.1:4787');

  final Future<List<RoutineDefinitionData>> Function() _loader;

  @override
  Future<List<RoutineDefinitionData>> getRoutines() => _loader();
}
