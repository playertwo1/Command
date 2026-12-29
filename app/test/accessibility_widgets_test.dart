import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/config/appearance_settings_page.dart';
import 'package:command/src/config/discord_settings_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/mixer_page.dart';
import 'package:command/src/home/screenshot_viewer.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/connection_chip.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _kTestPngBytes = Uint8List.fromList(const [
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

class _MockCommandClient extends Mock implements CommandClient {}

class _MockHomeController extends Mock implements HomeController {}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
      home: Scaffold(body: child),
    );
  }

  group('Shared accessible primitives & widget guidelines', () {
    testWidgets('MediaControlWidget passes tap target and labeled guidelines', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        final session = MediaSession(
          id: 'spotify',
          title: 'Track 1',
          artist: 'Artist 1',
          playbackStatus: 'Playing',
          canPlayPause: true,
          canGoNext: true,
          canGoPrevious: true,
        );

        await tester.pumpWidget(
          wrap(
            Center(
              child: MediaControlWidget(session: session, onCommand: (_) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byTooltip(tr('Faixa anterior')), findsOneWidget);
        expect(find.byTooltip(tr('Pausar')), findsOneWidget);
        expect(find.byTooltip(tr('Próxima faixa')), findsOneWidget);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      } finally {
        handle.dispose();
      }
    });

    testWidgets('VolumeControl passes tap target and labeled guidelines', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          wrap(
            Center(
              child: VolumeControl(
                label: 'Speakers',
                volume: 50,
                isMuted: false,
                onVolumeChanged: (_) {},
                onMuteToggle: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byTooltip(tr('Mutar {name}', {'name': 'Speakers'})),
          findsOneWidget,
        );
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      } finally {
        handle.dispose();
      }
    });

    testWidgets(
      'FullscreenToggleFab exposes localized tooltips and >=48dp target',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          var fullscreen = false;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: StatefulBuilder(
                builder: (context, setState) => Scaffold(
                  floatingActionButton: FullscreenToggleFab(
                    isFullscreen: fullscreen,
                    onPressed: () => setState(() => fullscreen = !fullscreen),
                  ),
                  body: const SizedBox.shrink(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byTooltip(tr('Entrar em tela cheia')), findsOneWidget);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          await tester.tap(find.byType(FullscreenToggleFab));
          await tester.pumpAndSettle();

          expect(find.byTooltip(tr('Sair de tela cheia')), findsOneWidget);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'MixerDeviceCard mute button has tooltip and >=48dp hit target',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final controller = _MockHomeController();
          when(
            () => controller.mediaSessions,
          ).thenReturn(signal<Map<String, MediaSession>>({}));
          when(
            () => controller.defaultOutputId,
          ).thenReturn(signal<String?>(null));
          when(
            () => controller.defaultInputId,
          ).thenReturn(signal<String?>(null));
          when(
            () => controller.pendingDefaultDeviceId,
          ).thenReturn(signal<String?>(null));
          when(
            () => controller.toggleMute(
              any(),
              any(),
              isInput: any(named: 'isInput'),
            ),
          ).thenAnswer((_) async {});

          final device = MixerEntity.fromJson({
            'id': 'dev-1',
            'volume': 70,
            'mute': false,
            'device': {'title': 'Headset', 'volume': 70, 'mute': false},
            'config': <String, dynamic>{},
          });

          await tester.pumpWidget(
            wrap(
              MixerDeviceCard(
                item: device,
                controller: controller,
                isInput: false,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final muteFinder = find.byTooltip(
            tr('Mutar {name}', {'name': 'Headset'}),
          );
          expect(muteFinder, findsOneWidget);
          final size = tester.getSize(muteFinder);
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'LocalQuickCommandBar submit button has tooltip and >=48dp hit target',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            wrap(
              const Padding(
                padding: EdgeInsets.all(16),
                child: LocalQuickCommandBar(targetPcName: 'Meu PC'),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final sendFinder = find.byTooltip(tr('Executar comando rápido'));
          expect(sendFinder, findsOneWidget);
          final size = tester.getSize(sendFinder);
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'AppearanceSettingsPage swatches expose Semantics, selected state, and >=48dp target',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.binding.setSurfaceSize(const Size(360, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: const AppearanceSettingsPage(),
            ),
          );
          await tester.pumpAndSettle();

          Finder swatchTooltip(String message) => find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == message,
            description: 'Tooltip("$message")',
          );

          // Scroll down to the accent color swatches section.
          await tester.scrollUntilVisible(
            swatchTooltip(tr('Do tema')),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();

          expect(swatchTooltip(tr('Do tema')), findsOneWidget);
          for (final choice in kAccentChoices) {
            final swatchFinder = swatchTooltip(choice.name);
            expect(swatchFinder, findsOneWidget);
            final size = tester.getSize(swatchFinder);
            expect(size.width, greaterThanOrEqualTo(48));
            expect(size.height, greaterThanOrEqualTo(48));
          }

          // Default theme swatch is selected initially.
          final defaultSemantics = tester.getSemantics(
            find.bySemanticsLabel(tr('Do tema')),
          );
          expect(defaultSemantics.label, tr('Do tema'));
          expect(defaultSemantics.flagsCollection.isButton, isTrue);
          expect(defaultSemantics.flagsCollection.isSelected, Tristate.isTrue);

          // Tap a named accent color and verify selected state updates.
          final blueChoice = kAccentChoices[1];
          await tester.tap(swatchTooltip(blueChoice.name));
          await tester.pumpAndSettle();

          final blueSemantics = tester.getSemantics(
            find.bySemanticsLabel(blueChoice.name),
          );
          expect(blueSemantics.label, blueChoice.name);
          expect(blueSemantics.flagsCollection.isButton, isTrue);
          expect(blueSemantics.flagsCollection.isSelected, Tristate.isTrue);

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'ConnectionChip conveys state via distinct icons, localized label, Semantics, and tap action',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final signalR = SignalRService();
          signalR.connectionStatus.value = 'Connected';
          var tapCount = 0;

          await tester.pumpWidget(
            wrap(
              Center(
                child: ConnectionChip(
                  compact: true,
                  signalRService: signalR,
                  onTap: () => tapCount++,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          Finder tooltipWith(String message) => find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == message,
            description: 'Tooltip("$message")',
          );

          expect(find.byIcon(Icons.link), findsOneWidget);
          expect(tooltipWith(tr('Conectado ao PC')), findsOneWidget);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

          final chipFinder = find.bySemanticsLabel(tr('Conectado ao PC'));
          final chipSemantics = tester.getSemantics(chipFinder);
          expect(chipSemantics.flagsCollection.isButton, isTrue);
          expect(
            chipSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );

          // Screen-reader semantic tap activates onTap.
          tester.semantics.tap(find.semantics.byLabel(tr('Conectado ao PC')));
          await tester.pumpAndSettle();
          expect(tapCount, 1);

          // Pointer tap also activates onTap.
          await tester.tap(find.byType(ConnectionChip));
          await tester.pumpAndSettle();
          expect(tapCount, 2);

          // Keyboard Tab + Enter + Space activate onTap.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(tapCount, 3);

          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          expect(tapCount, 4);

          // Reconnecting state uses Icons.sync
          signalR.connectionStatus.value = 'Reconnecting...';
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.sync), findsOneWidget);
          expect(tooltipWith(tr('Reconectando…')), findsOneWidget);

          // Error state uses Icons.link_off
          signalR.connectionStatus.value = 'Conn Error: timeout';
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.link_off), findsOneWidget);
          expect(tooltipWith(tr('Erro de conexão')), findsOneWidget);

          // Read-only branch (onTap == null) preserves non-button semantics.
          signalR.connectionStatus.value = 'Connected';
          await tester.pumpWidget(
            wrap(
              Center(
                child: ConnectionChip(compact: true, signalRService: signalR),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final readOnlySemantics = tester.getSemantics(
            find.bySemanticsLabel(tr('Conectado ao PC')),
          );
          expect(readOnlySemantics.flagsCollection.isButton, isFalse);
          expect(
            readOnlySemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isFalse,
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'ScreenshotViewerPage color swatches expose SemanticsAction.tap, isButton, isSelected, and keyboard activation',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.binding.setSurfaceSize(const Size(800, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final info = ScreenshotInfo(
            id: 'sc_a11y_1',
            requestId: 'req_a11y_1',
            width: 1920,
            height: 1080,
            sizeBytes: 1024,
            createdAtUtc: DateTime.utc(2026, 12, 21, 12, 0),
            expiresAtUtc: DateTime.utc(2026, 12, 21, 12, 10),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: ScreenshotViewerPage(
                info: info,
                imageBytes: _kTestPngBytes,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final swatchLabels = [
            tr('Ametista'),
            tr('Amarelo'),
            tr('Verde'),
            tr('Vermelho'),
          ];

          for (var i = 0; i < swatchLabels.length; i++) {
            final label = swatchLabels[i];
            final finder = find.bySemanticsLabel(label);
            expect(finder, findsOneWidget);
            final size = tester.getSize(finder);
            expect(size.width, greaterThanOrEqualTo(48));
            expect(size.height, greaterThanOrEqualTo(48));

            final node = tester.getSemantics(finder);
            expect(node.flagsCollection.isButton, isTrue);
            expect(
              node.getSemanticsData().hasAction(SemanticsAction.tap),
              isTrue,
            );
            expect(
              node.flagsCollection.isSelected,
              i == 0 ? Tristate.isTrue : Tristate.isFalse,
            );
          }

          // Semantic tap selects Amarelo.
          final amareloFinder = find.bySemanticsLabel(tr('Amarelo'));
          tester.semantics.tap(find.semantics.byLabel(tr('Amarelo')));
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(amareloFinder).flagsCollection.isSelected,
            Tristate.isTrue,
          );
          expect(
            tester
                .getSemantics(find.bySemanticsLabel(tr('Ametista')))
                .flagsCollection
                .isSelected,
            Tristate.isFalse,
          );

          // Keyboard Enter selects Verde.
          final verdeFinder = find.bySemanticsLabel(tr('Verde'));
          final verdeFocus = Focus.of(
            tester.element(
              find
                  .descendant(of: verdeFinder, matching: find.byType(InkWell))
                  .first,
            ),
          );
          verdeFocus.requestFocus();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(verdeFinder).flagsCollection.isSelected,
            Tristate.isTrue,
          );

          // Keyboard Space selects Vermelho.
          final vermelhoFinder = find.bySemanticsLabel(tr('Vermelho'));
          final vermelhoFocus = Focus.of(
            tester.element(
              find
                  .descendant(
                    of: vermelhoFinder,
                    matching: find.byType(InkWell),
                  )
                  .first,
            ),
          );
          vermelhoFocus.requestFocus();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(vermelhoFinder).flagsCollection.isSelected,
            Tristate.isTrue,
          );

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'DiscordSettingsPage redirect URI copy control exposes AccessibleSurface semantics, >=48dp height, and semantic/keyboard copy',
      (tester) async {
        final handle = tester.ensureSemantics();
        final copiedValues = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>;
              copiedValues.add('${args['text']}');
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        await GetIt.I.reset();
        addTearDown(() async => GetIt.I.reset());
        final client = _MockCommandClient();
        when(
          () =>
              client.getDiscordState(throwOnError: any(named: 'throwOnError')),
        ).thenAnswer((_) async => null);
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(SignalRService());

        try {
          await tester.binding.setSurfaceSize(const Size(600, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: const DiscordSettingsPage(),
            ),
          );
          await tester.pumpAndSettle();

          // Expand the setup guide card to reveal the redirect URI copy control.
          await tester.tap(find.text(tr('Como obter o Client ID e o Secret')));
          await tester.pumpAndSettle();

          const redirectUri = 'http://localhost:4787/discord';
          final copyLabel = tr('Copiar endereço de redirecionamento {uri}', {
            'uri': redirectUri,
          });
          final copyFinder = find.bySemanticsLabel(copyLabel);
          expect(copyFinder, findsOneWidget);

          // Uses plain Text inside AccessibleSurface, never SelectableText.
          expect(
            find.descendant(
              of: copyFinder,
              matching: find.byType(SelectableText),
            ),
            findsNothing,
          );
          expect(
            find.descendant(of: copyFinder, matching: find.text(redirectUri)),
            findsOneWidget,
          );

          // Expands full width inside IntegrationGuideCard and meets >=48dp height.
          final cardWidth = tester.getSize(find.byType(Card).first).width;
          final copySize = tester.getSize(copyFinder);
          expect(copySize.height, greaterThanOrEqualTo(48));
          expect(copySize.width, greaterThan(cardWidth - 64));

          // Semantics exposes button role and SemanticsAction.tap.
          final copySemantics = tester.getSemantics(copyFinder);
          expect(copySemantics.flagsCollection.isButton, isTrue);
          expect(
            copySemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );

          // Semantic tap copies redirectUri and shows confirmation snackbar.
          tester.semantics.tap(find.semantics.byLabel(copyLabel));
          await tester.pumpAndSettle();
          expect(copiedValues, [redirectUri]);
          expect(find.text(tr('Redirect copiado.')), findsOneWidget);

          // Keyboard Enter and Space also copy redirectUri.
          final copyFocus = Focus.of(
            tester.element(
              find
                  .descendant(of: copyFinder, matching: find.byType(InkWell))
                  .first,
            ),
          );
          copyFocus.requestFocus();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(copiedValues, [redirectUri, redirectUri]);

          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          expect(copiedValues, [redirectUri, redirectUri, redirectUri]);

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'StatusPage and PowerControlCard render without overflow on 360dp phone viewport',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Disconnected';
        final client = _MockCommandClient();
        when(() => client.getJobs(deviceId: any(named: 'deviceId'))).thenAnswer(
          (_) async => [
            CommandJob(
              id: 'job-1',
              requestId: 'req-1',
              actionType: 'app.launch',
              targetId: 'obsidian',
              status: 'failed',
              createdAtUtc: DateTime.utc(2026, 12, 16, 12, 0, 0),
              errorMessage: 'Target process failed to start',
            ),
            CommandJob(
              id: 'job-2',
              requestId: 'req-2',
              actionType: 'power.sleep',
              targetId: 'pc',
              status: 'unknown',
              createdAtUtc: DateTime.utc(2026, 12, 16, 12, 1, 0),
            ),
          ],
        );
        when(
          () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) async => []);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: StatusPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(FullscreenToggleFab), findsOneWidget);

        // Verify PowerControlCard also renders cleanly at 360dp width.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PowerControlCard(client: client),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );
  });
}
