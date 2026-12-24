import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/layout/desktop_layout.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:command/src/stream_deck/widgets/connection_chip.dart';
import 'package:command/src/stream_deck/widgets/pairing_qr_dialog.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GetIt.I.reset();
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  testWidgets('selection changes reset unsaved panel state', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _PanelHarness()));

    await tester.enterText(find.byType(TextField).first, 'Rascunho A');
    await tester.tap(find.byKey(const ValueKey('select-0-1')));
    await tester.pumpAndSettle();
    expect(_labelText(tester), 'Botão B');

    await tester.tap(find.byKey(const ValueKey('select-0-2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Rascunho novo');
    await tester.tap(find.byKey(const ValueKey('select-0-3')));
    await tester.pumpAndSettle();
    expect(_labelText(tester), isEmpty);
  });

  testWidgets(
    'desktop toolbar opens PairingQrDialog and transitions to paired on poll',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final client = _FakePairingCommandClient(
        statusScript: ['pending', 'paired'],
      );
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(
        SignalRService()..connectionStatus.value = 'Connected',
      );
      final controller = StreamDeckController(client: client);
      await controller.loadProfiles();

      await tester.pumpWidget(
        MaterialApp(
          home: SteamDeckDesktopLayout(
            controller: controller,
            onToggleFullscreen: () {},
            isFullscreen: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pairButton = find.byKey(const ValueKey('pair-device-qr-button'));
      expect(pairButton, findsOneWidget);
      expect(find.text('Parear dispositivo (QR)'), findsOneWidget);

      await tester.tap(pairButton);
      await tester.pump();
      await tester.pump();

      expect(client.createCalls, 1);
      expect(find.byType(Image), findsOneWidget);
      expect(find.textContaining('192.168.1.42:4788'), findsOneWidget);
      expect(find.textContaining('Expira em'), findsOneWidget);

      // First poll (2s): still pending
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(client.statusCalls, 1);
      expect(find.text('Dispositivo pareado com sucesso!'), findsNothing);

      // Second poll (2s): transitions to paired and stops polling
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(client.statusCalls, 2);
      expect(find.text('Dispositivo pareado com sucesso!'), findsOneWidget);

      // Polling stopped once paired
      await tester.pump(const Duration(seconds: 6));
      expect(client.statusCalls, 2);

      // Refresh QR button stays enabled for pairing another device
      final refreshButton = find.widgetWithText(OutlinedButton, 'Atualizar QR');
      expect(tester.widget<OutlinedButton>(refreshButton).onPressed, isNotNull);

      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'PairingQrDialog transitions to expired, refreshes QR, and stops polling on close',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final client = _FakePairingCommandClient(
        statusScript: ['expired', 'pending', 'pending'],
      );
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(
        SignalRService()..connectionStatus.value = 'Connected',
      );
      final controller = StreamDeckController(client: client);
      await controller.loadProfiles();

      await tester.pumpWidget(
        MaterialApp(
          home: SteamDeckDesktopLayout(
            controller: controller,
            onToggleFullscreen: () {},
            isFullscreen: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('pair-device-qr-button')));
      await tester.pump();
      await tester.pump();
      expect(client.createCalls, 1);

      // Poll returns expired
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(
        find.text('QR expirado. Clique em Atualizar QR para gerar um novo código.'),
        findsOneWidget,
      );

      // Refresh QR starts a new pending session
      await tester.tap(find.text('Atualizar QR'));
      await tester.pump();
      await tester.pump();
      expect(client.createCalls, 2);
      expect(find.textContaining('Expira em'), findsOneWidget);

      // Close dialog and verify polling stops completely
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      final pollsBeforeWait = client.statusCalls;
      await tester.pump(const Duration(seconds: 6));
      expect(client.statusCalls, pollsBeforeWait);
    },
  );

  testWidgets(
    'PairingQrDialog announces loading, single pending ready, paired, expired, and error without countdown chatter or focus loss',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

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

      final createCompleter = Completer<PairingSession>();
      final client = _FakePairingCommandClient(
        statusScript: ['pending', 'pending', 'paired'],
        firstCreateCompleter: createCompleter,
      );
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextButton(
                  focusNode: focusNode,
                  onPressed: () {},
                  child: const Text('Keep Focus'),
                ),
                Expanded(
                  child: PairingQrDialog(client: client),
                ),
              ],
            ),
          ),
        ),
      );

      focusNode.requestFocus();
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);

      // Loading state announces politely and exposes isLiveRegion.
      expect(
        tester.getSemantics(find.byType(AccessibleStatusRegion)),
        matchesSemantics(isLiveRegion: true),
      );
      expect(announcements, hasLength(1));
      expect(
        announcements.last['message'],
        'Gerando código QR de pareamento…',
      );
      expect(announcements.last['assertiveness'], isNull);

      // Resolve into pending state.
      createCompleter.complete(
        PairingSession(
          sessionId: 'session-1',
          qrPngBase64: _tinyPngBase64,
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(minutes: 2)),
          lanIp: '192.168.1.42',
          httpPort: 4787,
          httpsPort: 4788,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(focusNode.hasFocus, isTrue);
      expect(
        tester.getSemantics(find.byType(AccessibleStatusRegion)),
        matchesSemantics(isLiveRegion: true),
      );
      expect(announcements, hasLength(2));
      expect(
        announcements.last['message'],
        'Código QR de pareamento pronto para leitura.',
      );
      expect(announcements.last['assertiveness'], isNull);

      // Advance 5 seconds of 1s countdown ticks: must NOT emit extra announcements.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(announcements, hasLength(2));
      expect(focusNode.hasFocus, isTrue);

      // Next poll transitions to paired (polite).
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(announcements, hasLength(3));
      expect(
        announcements.last['message'],
        'Dispositivo pareado com sucesso!',
      );
      expect(announcements.last['assertiveness'], isNull);
      expect(focusNode.hasFocus, isTrue);

      // Test expired (assertive) and error (assertive) states.
      announcements.clear();
      final errorClient = _FakePairingCommandClient(
        statusScript: ['expired'],
        failCreate: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PairingQrDialog(
              key: const ValueKey('error_qr_dialog'),
              client: errorClient,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        tester.getSemantics(find.byType(AccessibleStatusRegion)),
        matchesSemantics(isLiveRegion: true),
      );
      expect(
        announcements.last['message'],
        'Não foi possível gerar o QR de pareamento.',
      );
      expect(
        announcements.last['assertiveness'],
        Assertiveness.assertive.index,
      );

      announcements.clear();
      final expiredClient = _FakePairingCommandClient(
        statusScript: ['expired'],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PairingQrDialog(
              key: const ValueKey('expired_qr_dialog'),
              client: expiredClient,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(
        announcements.last['message'],
        'QR expirado. Clique em Atualizar QR para gerar um novo código.',
      );
      expect(
        announcements.last['assertiveness'],
        Assertiveness.assertive.index,
      );
      handle.dispose();
    },
  );

  for (final viewport in const [
    Size(1024, 768),
    Size(1280, 800),
    Size(1600, 900),
  ]) {
    testWidgets(
      'docked responsive top bar fits without overflow or grid overlap at ${viewport.width.toInt()}x${viewport.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final client = _FakePairingCommandClient(statusScript: ['pending']);
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(
          SignalRService()..connectionStatus.value = 'Connected',
        );
        final controller = StreamDeckController(client: client);
        await controller.loadProfiles();

        var fullscreenToggles = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: SteamDeckDesktopLayout(
              controller: controller,
              onToggleFullscreen: () => fullscreenToggles++,
              isFullscreen: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        // Single Integrações button, only in the left sidebar.
        expect(find.byIcon(Icons.extension_outlined), findsOneWidget);
        expect(find.text('Integrações'), findsOneWidget);
        final integrationsRect =
            tester.getRect(find.byIcon(Icons.extension_outlined));
        expect(integrationsRect.right, lessThanOrEqualTo(250));

        // Top bar sits inside the center pane and above the scrollable grid.
        final topBarFinder = find.byKey(const ValueKey('desktop-top-bar'));
        expect(topBarFinder, findsOneWidget);
        final topBarRect = tester.getRect(topBarFinder);
        expect(topBarRect.left, closeTo(250, 0.5));
        expect(topBarRect.right, closeTo(viewport.width - 350, 0.5));

        final gridScrollRect =
            tester.getRect(find.byType(SingleChildScrollView));
        expect(topBarRect.bottom, lessThanOrEqualTo(gridScrollRect.top + 0.5));

        final captionFinder = find.textContaining('Grade do celular:');
        expect(captionFinder, findsOneWidget);
        final captionRect = tester.getRect(captionFinder);
        expect(topBarRect.bottom, lessThanOrEqualTo(captionRect.top));

        // Compact ConnectionChip when center pane inner width < 600dp.
        final chip = tester.widget<ConnectionChip>(find.byType(ConnectionChip));
        final expectCompact = (viewport.width - 600 - 32) < 600;
        expect(chip.compact, expectCompact);
        expect(
          find.text(expectCompact ? 'Online' : 'Conectado ao PC'),
          findsOneWidget,
        );

        // All toolbar controls stay within the top bar bounds without clipping.
        final toolbarControls = <Finder>[
          find.byType(ConnectionChip),
          find.byKey(const ValueKey('send-to-phone-button')),
          find.byKey(const ValueKey('pair-device-qr-button')),
          find.byTooltip('Aparência'),
          find.byTooltip('Perfil (nome e troca automática)'),
          find.byTooltip('Tela cheia'),
        ];
        for (final control in toolbarControls) {
          expect(control, findsOneWidget);
          final rect = tester.getRect(control);
          expect(rect.left, greaterThanOrEqualTo(topBarRect.left - 0.5));
          expect(rect.right, lessThanOrEqualTo(topBarRect.right + 0.5));
          expect(rect.top, greaterThanOrEqualTo(topBarRect.top - 0.5));
          expect(rect.bottom, lessThanOrEqualTo(topBarRect.bottom + 0.5));
        }

        // Toolbar actions remain tappable.
        await tester.tap(find.byTooltip('Tela cheia'));
        await tester.pump();
        expect(fullscreenToggles, 1);

        await tester.tap(find.byKey(const ValueKey('pair-device-qr-button')));
        await tester.pump();
        await tester.pump();
        expect(client.createCalls, 1);
        await tester.tap(find.text('Fechar'));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'tall deck grid scrolls below docked top bar without overlapping at 1024x768',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final client = _FakePairingCommandClient(statusScript: ['pending']);
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(
        SignalRService()
          ..connectionStatus.value = 'Connected'
          ..deckLayout.value = {'columns': 5, 'rows': 8},
      );
      final controller = StreamDeckController(client: client);
      await controller.loadProfiles();

      await tester.pumpWidget(
        MaterialApp(
          home: SteamDeckDesktopLayout(
            controller: controller,
            onToggleFullscreen: () {},
            isFullscreen: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final topBarRect =
          tester.getRect(find.byKey(const ValueKey('desktop-top-bar')));
      final gridScrollRect =
          tester.getRect(find.byType(SingleChildScrollView));
      final captionRect =
          tester.getRect(find.textContaining('Grade do celular: 5 × 8'));

      expect(topBarRect.bottom, lessThanOrEqualTo(gridScrollRect.top + 0.5));
      expect(topBarRect.bottom, lessThanOrEqualTo(captionRect.top));
    },
  );

  testWidgets(
    'empty profile state stays centered below docked top bar when currentProfile is null',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final client = _FakePairingCommandClient(statusScript: ['pending']);
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(
        SignalRService()..connectionStatus.value = 'Connected',
      );
      final controller = StreamDeckController(client: client);

      await tester.pumpWidget(
        MaterialApp(
          home: SteamDeckDesktopLayout(
            controller: controller,
            onToggleFullscreen: () {},
            isFullscreen: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final topBarRect =
          tester.getRect(find.byKey(const ValueKey('desktop-top-bar')));
      final emptyTextFinder = find.text('Nenhum perfil selecionado');
      expect(emptyTextFinder, findsOneWidget);
      final emptyTextRect = tester.getRect(emptyTextFinder);

      expect(topBarRect.bottom, lessThanOrEqualTo(emptyTextRect.top));
      final centerPaneCenterX = (topBarRect.left + topBarRect.right) / 2;
      expect(emptyTextRect.center.dx, closeTo(centerPaneCenterX, 1.0));
    },
  );
}

class _FakePairingCommandClient extends CommandClient {
  final List<String> statusScript;
  final Completer<PairingSession>? firstCreateCompleter;
  final bool failCreate;
  int createCalls = 0;
  int statusCalls = 0;

  _FakePairingCommandClient({
    required this.statusScript,
    this.firstCreateCompleter,
    this.failCreate = false,
  }) : super(baseUrl: 'http://localhost:4787');

  @override
  Future<List<DeckProfile>> getProfiles() async => [
        DeckProfile(
          id: 'main',
          name: 'Principal',
          buttons: const [],
        ),
      ];

  @override
  Future<PairingSession> createPairingSession() async {
    createCalls++;
    if (failCreate) {
      throw Exception('network error');
    }
    if (createCalls == 1 && firstCreateCompleter != null) {
      return firstCreateCompleter!.future;
    }
    return PairingSession(
      sessionId: 'session-$createCalls',
      qrPngBase64: _tinyPngBase64,
      expiresAtUtc: DateTime.now().toUtc().add(const Duration(minutes: 2)),
      lanIp: '192.168.1.42',
      httpPort: 4787,
      httpsPort: 4788,
    );
  }

  @override
  Future<PairingSessionStatus> getPairingSessionStatus(String sessionId) async {
    final idx = statusCalls < statusScript.length
        ? statusCalls
        : statusScript.length - 1;
    statusCalls++;
    final status = statusScript[idx];
    return PairingSessionStatus(
      sessionId: sessionId,
      status: status,
      expiresAtUtc: DateTime.now().toUtc().add(const Duration(minutes: 2)),
      deviceId: status == 'paired' ? 'dev-1' : null,
      pairedAtUtc: status == 'paired' ? DateTime.now().toUtc() : null,
    );
  }
}

String _labelText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField).first).controller!.text;

class _PanelHarness extends StatefulWidget {
  const _PanelHarness();

  @override
  State<_PanelHarness> createState() => _PanelHarnessState();
}

class _PanelHarnessState extends State<_PanelHarness> {
  final _buttons = [
    DeckButton(id: 'a', row: 0, column: 0, label: 'Botão A'),
    DeckButton(id: 'b', row: 0, column: 1, label: 'Botão B'),
    DeckButton(id: '', row: 0, column: 2, label: ''),
    DeckButton(id: '', row: 0, column: 3, label: ''),
  ];
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final button = _buttons[_selected];
    return Scaffold(
      body: Column(
        children: [
          Wrap(
            children: [
              for (var i = 0; i < _buttons.length; i++)
                TextButton(
                  key: ValueKey('select-0-$i'),
                  onPressed: () => setState(() => _selected = i),
                  child: Text('Selecionar $i'),
                ),
            ],
          ),
          Expanded(
            child: ButtonPropertyPanel(
              key: ButtonPropertyPanel.stateKeyFor(button),
              button: button,
              onSave: (_) {},
            ),
          ),
        ],
      ),
    );
  }
}
