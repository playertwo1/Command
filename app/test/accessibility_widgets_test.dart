import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/config/appearance_settings_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/mixer_page.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/connection_chip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    testWidgets('MediaControlWidget passes tap target and labeled guidelines',
        (tester) async {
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
              child: MediaControlWidget(
                session: session,
                onCommand: (_) {},
              ),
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

    testWidgets('VolumeControl passes tap target and labeled guidelines',
        (tester) async {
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

        expect(find.byTooltip(tr('Mutar {name}', {'name': 'Speakers'})),
            findsOneWidget);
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
    });

    testWidgets('MixerDeviceCard mute button has tooltip and >=48dp hit target',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final controller = _MockHomeController();
        when(() => controller.mediaSessions)
            .thenReturn(signal<Map<String, MediaSession>>({}));
        when(() => controller.defaultOutputId).thenReturn(signal<String?>(null));
        when(() => controller.defaultInputId).thenReturn(signal<String?>(null));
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
          'device': {
            'title': 'Headset',
            'volume': 70,
            'mute': false,
          },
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

        final muteFinder =
            find.byTooltip(tr('Mutar {name}', {'name': 'Headset'}));
        expect(muteFinder, findsOneWidget);
        final size = tester.getSize(muteFinder);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      } finally {
        handle.dispose();
      }
    });

    testWidgets(
        'LocalQuickCommandBar submit button has tooltip and >=48dp hit target',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          wrap(
            const Padding(
              padding: EdgeInsets.all(16),
              child: LocalQuickCommandBar(
                targetPcName: 'Meu PC',
              ),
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
    });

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
        final defaultSemantics =
            tester.getSemantics(find.bySemanticsLabel(tr('Do tema')));
        expect(defaultSemantics.label, tr('Do tema'));
        expect(defaultSemantics.flagsCollection.isButton, isTrue);
        expect(defaultSemantics.flagsCollection.isSelected, Tristate.isTrue);

        // Tap a named accent color and verify selected state updates.
        final blueChoice = kAccentChoices[1];
        await tester.tap(swatchTooltip(blueChoice.name));
        await tester.pumpAndSettle();

        final blueSemantics =
            tester.getSemantics(find.bySemanticsLabel(blueChoice.name));
        expect(blueSemantics.label, blueChoice.name);
        expect(blueSemantics.flagsCollection.isButton, isTrue);
        expect(blueSemantics.flagsCollection.isSelected, Tristate.isTrue);

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      } finally {
        handle.dispose();
      }
    });

    testWidgets(
        'ConnectionChip conveys state via distinct icons, localized label, Semantics, and tap action',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final signalR = SignalRService();
        signalR.connectionStatus.value = 'Connected';
        var tapped = false;

        await tester.pumpWidget(
          wrap(
            Center(
              child: ConnectionChip(
                compact: true,
                signalRService: signalR,
                onTap: () => tapped = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.link), findsOneWidget);
        expect(find.byTooltip(tr('Conectado ao PC')), findsOneWidget);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

        await tester.tap(find.byType(ConnectionChip));
        await tester.pumpAndSettle();
        expect(tapped, isTrue);

        // Reconnecting state uses Icons.sync
        signalR.connectionStatus.value = 'Reconnecting...';
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.sync), findsOneWidget);
        expect(find.byTooltip(tr('Reconectando…')), findsOneWidget);

        // Error state uses Icons.link_off
        signalR.connectionStatus.value = 'Conn Error: timeout';
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.link_off), findsOneWidget);
        expect(find.byTooltip(tr('Erro de conexão')), findsOneWidget);
      } finally {
        handle.dispose();
      }
    });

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
      when(() => client.listOutboundTransfers(deviceId: any(named: 'deviceId')))
          .thenAnswer((_) async => []);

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
              child: PowerControlCard(
                client: client,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
