import 'package:command/core/core.dart';
import 'package:command/src/home/audio_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/layout/desktop_layout.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/deck_app_bar.dart';
import 'package:command/src/transfers/remote_file_manager_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockClient extends Mock implements CommandClient {}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLanguage.choice.value = 'pt';
    if (!GetIt.I.isRegistered<SignalRService>()) {
      GetIt.I.registerSingleton<SignalRService>(SignalRService());
    }
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  group('Item 1: Mobile AppBar action density & active root checkmark', () {
    testWidgets(
      'DeckAppBar at 360dp keeps title width >= 140dp and uses overflow menu',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var managedProfiles = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              appBar: DeckAppBar(
                title: 'Perfil Principal do Stream Deck',
                showBackButton: true,
                onBack: () {},
                editMode: false,
                hasActiveProfile: true,
                canImportBackup: true,
                onOpenConnectionTroubleshooter: () {},
                onToggleEditMode: () {},
                onManageProfiles: () => managedProfiles++,
                onOpenProfileSettings: () {},
                onOpenStarterTemplates: () {},
                onImportProfile: () {},
                onOpenSettings: () {},
              ),
              body: const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final titleSize = tester.getSize(
          find.text('Perfil Principal do Stream Deck'),
        );
        expect(titleSize.width, greaterThanOrEqualTo(140.0));
        expect(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('deck_app_bar_more_actions')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gerenciar perfis'));
        await tester.pumpAndSettle();
        expect(managedProfiles, 1);
      },
    );

    testWidgets(
      'RemoteFileManagerPage at 360dp keeps title width >= 140dp and marks active root with checkmark',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final client = _MockClient();
        when(
          () => client.browseDirectory(
            any(),
            subPath: any(named: 'subPath'),
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async => const DirectoryBrowseResult(
            rootId: 'outbound',
            currentPath: '',
            items: [],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: RemoteFileManagerPage(
              client: client,
              initialRootId: 'outbound',
              targetPcName: 'Desktop-PC',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final titleSize = tester.getSize(find.text('Gerenciador de Arquivos'));
        expect(titleSize.width, greaterThanOrEqualTo(140.0));
        expect(
          find.byKey(const ValueKey('file_manager_more_actions')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('root_switcher_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('active_root_check_outbound')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('active_root_check_inbound')),
          findsNothing,
        );
      },
    );
  });

  group('Item 2: Short landscape AudioPage layout', () {
    for (final viewport in const [Size(800, 360), Size(844, 390)]) {
      for (final textScale in const [1.0, 1.3]) {
        testWidgets(
          'AudioPage renders without overflow at ${viewport.width.toInt()}x${viewport.height.toInt()} (${textScale}x text scale)',
          (tester) async {
            tester.view.physicalSize = viewport;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            tester.platformDispatcher.textScaleFactorTestValue = textScale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );

            final client = _MockClient();
            final controller = HomeController(client: client);
            addTearDown(controller.dispose);
            controller.mediaSessions.value = {
              'spotify': MediaSession(
                id: 'spotify',
                title: 'Track Title Example',
                artist: 'Artist Example',
                playbackStatus: 'Playing',
                duration: 210,
                position: 45,
                canSeek: true,
              ),
            };
            controller.outputs.value = [
              MixerEntity.fromJson({
                'id': 'out1',
                'device': {'name': 'Headset Principal', 'isDefault': true},
                'config': <String, dynamic>{},
                'volume': 75,
                'mute': false,
              }),
            ];
            controller.inputs.value = [
              MixerEntity.fromJson({
                'id': 'in1',
                'device': {'name': 'Microfone USB', 'isDefault': true},
                'config': <String, dynamic>{},
                'volume': 80,
                'mute': false,
              }),
            ];

            await tester.pumpWidget(
              MaterialApp(
                theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
                home: AudioPage(
                  controller: controller,
                  isFullscreen: false,
                  onToggleFullscreen: () {},
                ),
              ),
            );
            await tester.pumpAndSettle();

            // Short landscape falls back to unified scrollable ListView (no VerticalDivider split)
            expect(find.byType(VerticalDivider), findsNothing);
            expect(
              tester
                  .widget<MediaControlWidget>(find.byType(MediaControlWidget))
                  .compact,
              isTrue,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('Item 4: SteamDeckDesktopLayout docked responsive top bar', () {
    for (final viewport in const [Size(1024, 768), Size(1600, 900)]) {
      testWidgets(
        'renders docked top bar without duplicate Integrations icon or overlap at ${viewport.width.toInt()}x${viewport.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final client = _MockClient();
          when(() => client.getProfiles()).thenAnswer(
            (_) async => [
              DeckProfile(
                id: 'main',
                revision: 'r1',
                name: 'Principal',
                rows: 2,
                columns: 3,
                useCustomGrid: true,
                buttons: [
                  DeckButton(id: 'b1', row: 0, column: 0, label: 'Btn 1'),
                ],
              ),
            ],
          );
          when(
            () => client.getActionSchema(),
          ).thenAnswer((_) async => const []);
          GetIt.I.registerSingleton<CommandClient>(client);

          final controller = StreamDeckController(client: client);
          addTearDown(controller.dispose);
          await controller.loadProfiles();

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: SteamDeckDesktopLayout(
                  controller: controller,
                  isFullscreen: false,
                  onToggleFullscreen: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final topBarFinder = find.byKey(
            const ValueKey('desktop_deck_top_bar'),
          );
          final topBarRect = tester.getRect(topBarFinder);
          final tileRect = tester.getRect(find.text('Btn 1'));
          expect(topBarRect.bottom, lessThanOrEqualTo(tileRect.top));
          expect(
            find.descendant(
              of: topBarFinder,
              matching: find.byIcon(Icons.extension_outlined),
            ),
            findsNothing,
          );
          expect(find.byIcon(Icons.extension_outlined), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
