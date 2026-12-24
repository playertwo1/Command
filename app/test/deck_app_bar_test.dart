import 'package:command/core/core.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/deck_app_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final twoPcs = [
    const SavedPc(
      id: 'pc-1',
      name: 'PC Escritório',
      ip: '192.168.1.10',
      port: '5000',
    ),
    const SavedPc(
      id: 'pc-2',
      name: 'Notebook Sala',
      ip: '192.168.1.20',
      port: '5000',
    ),
  ];

  Future<void> setUpDeps({required List<SavedPc> pcs}) async {
    AppLanguage.choice.value = 'pt';
    SharedPreferences.setMockInitialValues({});
    SavedPc? firstSaved;
    for (final pc in pcs) {
      final saved = await PcStore.upsert(
        ip: pc.ip,
        port: pc.port,
        name: pc.name,
      );
      firstSaved ??= saved;
    }
    if (firstSaved != null) {
      await PcStore.select(firstSaved);
    }
    await GetIt.I.reset();
    final signalR = SignalRService()..connectionStatus.value = 'Connected';
    GetIt.I.registerSingleton<SignalRService>(signalR);
  }

  tearDown(() async {
    AppLanguage.choice.value = 'auto';
    await GetIt.I.reset();
  });

  Widget buildHarness({
    String title = 'Pasta de Produção com Nome Muito Longo',
    bool showBackButton = true,
    bool editMode = false,
    bool hasActiveProfile = true,
    bool canImportBackup = true,
    VoidCallback? onManageProfiles,
    VoidCallback? onOpenProfileSettings,
    VoidCallback? onOpenStarterTemplates,
    VoidCallback? onImportProfile,
    VoidCallback? onOpenSettings,
    VoidCallback? onToggleEditMode,
  }) {
    return MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        appBar: DeckAppBar(
          title: title,
          showBackButton: showBackButton,
          onBack: () {},
          editMode: editMode,
          hasActiveProfile: hasActiveProfile,
          canImportBackup: canImportBackup,
          onOpenConnectionTroubleshooter: () {},
          onToggleEditMode: onToggleEditMode ?? () {},
          onManageProfiles: onManageProfiles ?? () {},
          onOpenProfileSettings: onOpenProfileSettings ?? () {},
          onOpenStarterTemplates: onOpenStarterTemplates ?? () {},
          onImportProfile: onImportProfile ?? () {},
          onOpenSettings: onOpenSettings ?? () {},
        ),
        body: const SizedBox.shrink(),
      ),
    );
  }

  for (final width in [320.0, 360.0, 390.0]) {
    testWidgets(
      'compact width ${width.toInt()}dp shows at most 3 trailing actions, truncates title, and exposes overflow actions',
      (tester) async {
        await setUpDeps(pcs: twoPcs);

        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var manageCalls = 0;
        var profileSettingsCalls = 0;
        var templatesCalls = 0;
        var importCalls = 0;
        var settingsCalls = 0;

        await tester.pumpWidget(
          buildHarness(
            onManageProfiles: () => manageCalls++,
            onOpenProfileSettings: () => profileSettingsCalls++,
            onOpenStarterTemplates: () => templatesCalls++,
            onImportProfile: () => importCalls++,
            onOpenSettings: () => settingsCalls++,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final appBar = tester.widget<AppBar>(find.byType(AppBar));
        expect(appBar.actions, isNotNull);
        expect(appBar.actions!.length, lessThanOrEqualTo(3));
        expect(
          tester
              .widget<DeckAppBar>(find.byType(DeckAppBar))
              .preferredSize
              .height,
          kToolbarHeight,
        );

        // Primary controls visible inline
        expect(
          find.byKey(const ValueKey('deck_connection_status_button')),
          findsOneWidget,
        );
        expect(find.byTooltip('Editar botões'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
          findsOneWidget,
        );
        expect(find.byTooltip('Mais ações'), findsOneWidget);

        // Secondary controls folded out of the toolbar
        expect(find.byType(PcMenuButton), findsNothing);
        expect(find.byTooltip('Gerenciar perfis'), findsNothing);
        expect(find.byTooltip('Perfil'), findsNothing);
        expect(find.byTooltip('Configurações'), findsNothing);

        // Title uses single-line ellipsis and keeps >= 140dp on 360dp+ phones
        final titleText = tester.widget<Text>(
          find.text('Pasta de Produção com Nome Muito Longo'),
        );
        expect(titleText.maxLines, 1);
        expect(titleText.overflow, TextOverflow.ellipsis);
        if (width >= 360) {
          final titleWidth = tester
              .getSize(find.text('Pasta de Produção com Nome Muito Longo'))
              .width;
          expect(titleWidth, greaterThanOrEqualTo(140));
        }

        // Open overflow menu and verify every secondary item
        await tester.tap(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Gerenciar perfis'), findsOneWidget);
        expect(find.text('Configurar perfil'), findsOneWidget);
        expect(find.text('Modelos prontos'), findsOneWidget);
        expect(find.text('Importar perfil'), findsOneWidget);
        expect(find.text('Trocar de PC'), findsOneWidget);
        expect(find.text('Configurações'), findsOneWidget);

        await tester.tap(find.text('Gerenciar perfis'));
        await tester.pumpAndSettle();
        expect(manageCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Configurar perfil'));
        await tester.pumpAndSettle();
        expect(profileSettingsCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Modelos prontos'));
        await tester.pumpAndSettle();
        expect(templatesCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Importar perfil'));
        await tester.pumpAndSettle();
        expect(importCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Configurações'));
        await tester.pumpAndSettle();
        expect(settingsCalls, 1);

        // Tapping Trocar de PC opens the PC switcher sheet with both PCs
        await tester.tap(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Trocar de PC'));
        await tester.pumpAndSettle();

        expect(find.text('PC Escritório'), findsOneWidget);
        expect(find.text('Notebook Sala'), findsOneWidget);
        expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
      },
    );
  }

  testWidgets(
    'compact overflow omits conditional items when inactive, disallowed, or single PC',
    (tester) async {
      await setUpDeps(pcs: [twoPcs.first]);

      tester.view.physicalSize = const Size(360, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        buildHarness(hasActiveProfile: false, canImportBackup: false),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('deck_app_bar_more_actions')));
      await tester.pumpAndSettle();

      expect(find.text('Gerenciar perfis'), findsOneWidget);
      expect(find.text('Modelos prontos'), findsOneWidget);
      expect(find.text('Configurações'), findsOneWidget);
      expect(find.text('Configurar perfil'), findsNothing);
      expect(find.text('Importar perfil'), findsNothing);
      expect(find.text('Trocar de PC'), findsNothing);
    },
  );

  for (final width in [600.0, 800.0]) {
    testWidgets(
      'expanded width ${width.toInt()}dp preserves full horizontal action row',
      (tester) async {
        await setUpDeps(pcs: twoPcs);

        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(buildHarness());
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('deck_connection_status_button')),
          findsOneWidget,
        );
        expect(find.byType(PcMenuButton), findsOneWidget);
        expect(find.byTooltip('Editar botões'), findsOneWidget);
        expect(find.byTooltip('Gerenciar perfis'), findsOneWidget);
        expect(find.byTooltip('Perfil'), findsOneWidget);
        expect(find.byTooltip('Configurações'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
          findsNothing,
        );
      },
    );
  }
}
