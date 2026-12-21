import 'dart:async';
import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/connection_troubleshooter_sheet.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ControllableDeckClient extends CommandClient {
  _ControllableDeckClient() : super(baseUrl: 'http://example.invalid');

  Completer<List<DeckProfile>>? pendingProfiles;
  List<DeckProfile> profilesToReturn = const [];
  Exception? errorToThrow;
  int getProfilesCalls = 0;
  final List<DeckProfile> savedProfiles = [];

  @override
  Future<List<DeckProfile>> getProfiles() async {
    getProfilesCalls++;
    final pending = pendingProfiles;
    if (pending != null) {
      return pending.future;
    }
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    return profilesToReturn;
  }

  @override
  Future<List<Map<String, dynamic>>> getActionSchema() async => const [];

  @override
  Future<void> saveLayout(int rows, int columns) async {}

  @override
  Future<DeckProfile> saveProfile(DeckProfile profile) async {
    savedProfiles.add(profile);
    profilesToReturn = [...profilesToReturn, profile];
    return profile;
  }
}

void main() {
  Future<void> setUpHarness({
    required _ControllableDeckClient client,
    SignalRService? signalR,
    Map<String, Object> prefs = const {},
  }) async {
    AppLanguage.choice.value = 'pt';
    SharedPreferences.setMockInitialValues(prefs);
    await GetIt.I.reset();
    GetIt.I.registerSingleton<CommandClient>(client);
    GetIt.I.registerSingleton<SignalRService>(signalR ?? SignalRService());
  }

  tearDown(() async {
    AppLanguage.choice.value = 'auto';
    await GetIt.I.reset();
  });

  testWidgets(
    'uncached load keeps AppBar mounted and shows skeleton grid instead of empty state',
    (tester) async {
      final client = _ControllableDeckClient()
        ..pendingProfiles = Completer<List<DeckProfile>>();
      await setUpHarness(client: client);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byKey(const ValueKey('deck_skeleton_grid')), findsOneWidget);
      expect(find.text('Nenhum perfil encontrado'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      client.pendingProfiles!.complete([
        DeckProfile(id: 'p1', name: 'Principal', rows: 3, columns: 4),
      ]);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('deck_skeleton_grid')), findsNothing);
      expect(find.text('Principal'), findsOneWidget);
    },
  );

  testWidgets(
    'zero-profile state keeps AppBar accessible and offers template, import, create, and refresh',
    (tester) async {
      final client = _ControllableDeckClient()..profilesToReturn = const [];
      await setUpHarness(client: client);

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/config': (_) => const Scaffold(body: Text('Config Screen')),
          },
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(PcMenuButton), findsOneWidget);
      expect(find.byTooltip('Gerenciar perfis'), findsOneWidget);
      expect(find.byTooltip('Configurações'), findsOneWidget);

      expect(
        find.byKey(const ValueKey('deck_zero_profiles_card')),
        findsOneWidget,
      );
      expect(find.text('Nenhum perfil encontrado'), findsOneWidget);
      expect(find.text('Escolher modelo'), findsOneWidget);
      expect(find.text('Importar perfil'), findsOneWidget);
      expect(find.text('Criar perfil'), findsOneWidget);
      expect(find.text('Atualizar'), findsOneWidget);

      final beforeRefresh = client.getProfilesCalls;
      await tester.tap(find.text('Atualizar'));
      await tester.pumpAndSettle();
      expect(client.getProfilesCalls, greaterThan(beforeRefresh));

      await tester.tap(find.text('Criar perfil'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Live');
      await tester.tap(find.text('Criar'));
      await tester.pumpAndSettle();

      expect(client.savedProfiles, hasLength(1));
      expect(client.savedProfiles.single.name, 'Live');
      expect(find.text('Live'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('deck_zero_profiles_card')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'error banner clears FullscreenFab and wires Diagnosticar and Atualizar',
    (tester) async {
      final cached = DeckProfile(
        id: 'cached',
        name: 'Default',
        rows: 4,
        columns: 4,
        buttons: [DeckButton(id: 'b1', row: 0, column: 0, label: 'OBS Mic')],
      );
      final client = _ControllableDeckClient()
        ..errorToThrow = Exception('timeout');
      await setUpHarness(
        client: client,
        prefs: {
          PcStore.scoped('deck_cache'): jsonEncode([cached.toJson()]),
        },
      );

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      final bannerFinder = find.byKey(const ValueKey('deck_error_banner'));
      final fabFinder = find.byType(FullscreenFab);
      final refreshFinder = find.text('Atualizar');
      final troubleshootFinder = find.text('Diagnosticar');

      expect(bannerFinder, findsOneWidget);
      expect(fabFinder, findsOneWidget);
      expect(refreshFinder, findsOneWidget);
      expect(troubleshootFinder, findsOneWidget);

      final bannerRect = tester.getRect(bannerFinder);
      final fabRect = tester.getRect(fabFinder);
      final refreshRect = tester.getRect(refreshFinder);
      final troubleshootRect = tester.getRect(troubleshootFinder);

      expect(bannerRect.overlaps(fabRect), isFalse);
      expect(bannerRect.bottom, lessThanOrEqualTo(fabRect.top));
      expect(refreshRect.overlaps(fabRect), isFalse);
      expect(troubleshootRect.overlaps(fabRect), isFalse);

      final beforeRefresh = client.getProfilesCalls;
      await tester.tap(refreshFinder);
      await tester.pumpAndSettle();
      expect(client.getProfilesCalls, greaterThan(beforeRefresh));

      await tester.tap(troubleshootFinder);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(ConnectionTroubleshooterSheet), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
    },
  );

  testWidgets(
    'toolbar connection indicator uses localized tooltip and opens ConnectionTroubleshooterSheet',
    (tester) async {
      final signalR = SignalRService();
      signalR.currentUrl.value = 'https://192.168.1.55:5000';
      signalR.connectionStatus.value = 'Conn Error: socket closed';
      final client = _ControllableDeckClient()
        ..profilesToReturn = [
          DeckProfile(id: 'p1', name: 'Default', rows: 3, columns: 4),
        ];
      await setUpHarness(client: client, signalR: signalR);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      final buttonFinder = find.byKey(
        const ValueKey('deck_connection_status_button'),
      );
      expect(buttonFinder, findsOneWidget);
      expect(find.byTooltip('Erro de conexão'), findsOneWidget);
      expect(find.byTooltip('Conn Error: socket closed'), findsNothing);

      signalR.connectionStatus.value = 'Connected';
      await tester.pump();
      expect(find.byTooltip('Conectado ao PC'), findsOneWidget);

      await tester.tap(buttonFinder);
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(ConnectionTroubleshooterSheet), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('https://192.168.1.55:5000'), findsNothing);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
    },
  );
}
