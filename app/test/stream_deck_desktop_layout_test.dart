import 'dart:async';
import 'dart:convert';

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
        find.text(
          'QR expirado. Clique em Atualizar QR para gerar um novo código.',
        ),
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
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<
        dynamic
      >(SystemChannels.accessibility, (dynamic message) async {
        if (message is Map && message['type'] == 'announce') {
          announcements.add(Map<String, dynamic>.from(message['data'] as Map));
        }
        return null;
      });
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
                Expanded(child: PairingQrDialog(client: client)),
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
      expect(announcements.last['message'], 'Gerando código QR de pareamento…');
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
      expect(announcements.last['message'], 'Dispositivo pareado com sucesso!');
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

        final compactDesktop = viewport.width < 1200;
        final expectedLeftWidth = compactDesktop ? 210.0 : 250.0;
        final expectedRightWidth = compactDesktop ? 290.0 : 350.0;

        // Single Integrações button, only in the left sidebar.
        expect(find.byIcon(Icons.extension_outlined), findsOneWidget);
        expect(find.text('Integrações'), findsOneWidget);
        final integrationsRect = tester.getRect(
          find.byIcon(Icons.extension_outlined),
        );
        expect(integrationsRect.right, lessThanOrEqualTo(expectedLeftWidth));

        // Top bar sits inside the center pane and above the scrollable grid.
        final topBarFinder = find.byKey(const ValueKey('desktop-top-bar'));
        expect(topBarFinder, findsOneWidget);
        final topBarRect = tester.getRect(topBarFinder);
        expect(topBarRect.left, closeTo(expectedLeftWidth, 0.5));
        expect(
          topBarRect.right,
          closeTo(viewport.width - expectedRightWidth, 0.5),
        );

        final gridScrollRect = tester.getRect(
          find.byType(SingleChildScrollView),
        );
        expect(topBarRect.bottom, lessThanOrEqualTo(gridScrollRect.top + 0.5));

        final captionFinder = find.textContaining('Grade do celular:');
        expect(captionFinder, findsOneWidget);
        final captionRect = tester.getRect(captionFinder);
        expect(topBarRect.bottom, lessThanOrEqualTo(captionRect.top));

        // Compact ConnectionChip when center pane inner width < 600dp.
        final chip = tester.widget<ConnectionChip>(find.byType(ConnectionChip));
        final centerInnerWidth =
            viewport.width - expectedLeftWidth - expectedRightWidth - 32;
        final expectCompact = centerInnerWidth < 600;
        expect(chip.compact, expectCompact);
        expect(
          find.text(expectCompact ? 'Online' : 'Conectado ao PC'),
          findsOneWidget,
        );

        // All toolbar controls stay within the top bar bounds without clipping.
        final toolbarControls = <Finder>[
          find.byType(ConnectionChip),
          find.byKey(const ValueKey('deck-undo-button')),
          find.byKey(const ValueKey('deck-redo-button')),
          find.byKey(const ValueKey('deck-triggers-button')),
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
      final topBarRect = tester.getRect(
        find.byKey(const ValueKey('desktop-top-bar')),
      );
      final gridScrollRect = tester.getRect(find.byType(SingleChildScrollView));
      final captionRect = tester.getRect(
        find.textContaining('Grade do celular: 5 × 8'),
      );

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
      final topBarRect = tester.getRect(
        find.byKey(const ValueKey('desktop-top-bar')),
      );
      final emptyTextFinder = find.text('Nenhum perfil selecionado');
      expect(emptyTextFinder, findsOneWidget);
      final emptyTextRect = tester.getRect(emptyTextFinder);

      expect(topBarRect.bottom, lessThanOrEqualTo(emptyTextRect.top));
      final centerPaneCenterX = (topBarRect.left + topBarRect.right) / 2;
      expect(emptyTextRect.center.dx, closeTo(centerPaneCenterX, 1.0));
    },
  );

  group('StreamDeckController undo/redo history', () {
    test(
      'undoes and redoes button edits, moves, clears, and profile deletions with revision safety',
      () async {
        final client = _FakeDeckCommandClient(
          initialProfiles: [
            DeckProfile(
              id: 'p1',
              revision: 'rev-1',
              name: 'Principal',
              buttons: [
                DeckButton(id: 'b1', row: 0, column: 0, label: 'Alpha'),
                DeckButton(id: 'b2', row: 0, column: 1, label: 'Beta'),
              ],
            ),
            DeckProfile(
              id: 'p2',
              revision: 'rev-10',
              name: 'Secundário',
              buttons: [
                DeckButton(id: 'b3', row: 0, column: 0, label: 'Gamma'),
              ],
            ),
          ],
        );
        final controller = StreamDeckController(client: client);
        await controller.loadProfiles();
        controller.switchProfile('p1');

        expect(controller.canUndo.value, isFalse);
        expect(controller.canRedo.value, isFalse);

        // 1. Edit button
        final editErr = await controller.updateButton(
          DeckButton(id: 'b1', row: 0, column: 0, label: 'Alpha Edited'),
        );
        expect(editErr, isNull);
        expect(controller.canUndo.value, isTrue);
        expect(controller.canRedo.value, isFalse);
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b1')
              .label,
          'Alpha Edited',
        );

        // 2. Move button (swaps b1 and b2)
        final b1Edited = controller.currentProfile.value!.buttons.firstWhere(
          (b) => b.id == 'b1',
        );
        await controller.moveButton(b1Edited, 0, 1);
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b1')
              .column,
          1,
        );
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b2')
              .column,
          0,
        );

        // 3. Clear button at (0, 1)
        await controller.updateButton(
          DeckButton(id: '', row: 0, column: 1, label: '', backgroundColor: ''),
        );
        expect(controller.currentProfile.value!.buttons, hasLength(1));

        // 4. Delete secondary profile
        final delErr = await controller.deleteProfile('p2');
        expect(delErr, isNull);
        expect(controller.profiles.value.map((p) => p.id), ['p1']);

        // Undo 4: restores deleted profile with null revision
        expect(await controller.undo(), isTrue);
        expect(client.savedRevisions.last, isNull);
        expect(controller.profiles.value.map((p) => p.id), contains('p2'));
        expect(controller.canRedo.value, isTrue);

        // Undo 3: restores cleared button
        expect(await controller.undo(), isTrue);
        expect(controller.currentProfile.value!.id, 'p1');
        expect(controller.currentProfile.value!.buttons, hasLength(2));
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b1')
              .column,
          1,
        );

        // Undo 2: reverts move
        expect(await controller.undo(), isTrue);
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b1')
              .column,
          0,
        );
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b2')
              .column,
          1,
        );

        // Undo 1: reverts label edit
        expect(await controller.undo(), isTrue);
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b1')
              .label,
          'Alpha',
        );
        expect(controller.canUndo.value, isFalse);
        expect(controller.canRedo.value, isTrue);

        // Redo 1 -> 2 -> 3 -> 4
        expect(await controller.redo(), isTrue);
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b1')
              .label,
          'Alpha Edited',
        );
        expect(await controller.redo(), isTrue);
        expect(
          controller.currentProfile.value!.buttons
              .firstWhere((b) => b.id == 'b1')
              .column,
          1,
        );
        expect(await controller.redo(), isTrue);
        expect(controller.currentProfile.value!.buttons, hasLength(1));
        expect(await controller.redo(), isTrue);
        expect(controller.profiles.value.map((p) => p.id), ['p1']);
        expect(controller.canRedo.value, isFalse);

        // Undo once, then make a new mutation -> clears redo stack
        expect(await controller.undo(), isTrue);
        expect(controller.canRedo.value, isTrue);
        controller.switchProfile('p1');
        await controller.updateButton(
          DeckButton(id: 'b_new', row: 1, column: 0, label: 'New'),
        );
        expect(controller.canRedo.value, isFalse);
      },
    );

    test(
      'bounds history to maxHistoryEntries and clears history on 409 conflict',
      () async {
        final client = _FakeDeckCommandClient(
          initialProfiles: [
            DeckProfile(
              id: 'p1',
              revision: 'rev-1',
              name: 'Principal',
              buttons: [DeckButton(id: 'b1', row: 0, column: 0, label: 'L0')],
            ),
          ],
        );
        final controller = StreamDeckController(client: client);
        await controller.loadProfiles();
        controller.switchProfile('p1');

        for (var i = 1; i <= StreamDeckController.maxHistoryEntries + 5; i++) {
          await controller.updateButton(
            DeckButton(id: 'b1', row: 0, column: 0, label: 'L$i'),
          );
        }

        var undoCount = 0;
        while (await controller.undo()) {
          undoCount++;
        }
        expect(undoCount, StreamDeckController.maxHistoryEntries);

        // Re-apply one step and simulate a 409 conflict on the server
        expect(await controller.redo(), isTrue);
        expect(controller.canUndo.value, isTrue);
        client.forceConflictOnNextSave = true;

        expect(await controller.undo(), isFalse);
        expect(controller.canUndo.value, isFalse);
        expect(controller.canRedo.value, isFalse);
      },
    );
  });

  group('SteamDeckDesktopLayout shortcuts, clipboard, and toolbar undo/redo', () {
    Future<({StreamDeckController controller, _FakeDeckCommandClient client})>
    pumpDesktopEditor(
      WidgetTester tester, {
      List<DeckProfile>? profiles,
    }) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Ahem test font is wider than real UI fonts; scale down for 350px sidebar.
      tester.platformDispatcher.textScaleFactorTestValue = 0.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final client = _FakeDeckCommandClient(
        initialProfiles:
            profiles ??
            [
              DeckProfile(
                id: 'main',
                revision: 'rev-1',
                name: 'Principal',
                buttons: [
                  DeckButton(
                    id: 'btn-1',
                    row: 0,
                    column: 0,
                    label: 'Mutar',
                    backgroundColor: '#FF0000',
                  ),
                ],
              ),
              DeckProfile(
                id: 'secondary',
                revision: 'rev-2',
                name: 'Secundário',
                buttons: const [],
              ),
            ],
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
      return (controller: controller, client: client);
    }

    Future<void> sendCtrlKey(
      WidgetTester tester,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'supports Ctrl+C, Ctrl+V, Ctrl+X, Delete, Ctrl+Z, Ctrl+Y and toolbar undo/redo buttons',
      (tester) async {
        final env = await pumpDesktopEditor(tester);
        final controller = env.controller;

        final undoBtn = find.byKey(const ValueKey('deck-undo-button'));
        final redoBtn = find.byKey(const ValueKey('deck-redo-button'));
        expect(tester.widget<IconButton>(undoBtn).onPressed, isNull);
        expect(tester.widget<IconButton>(redoBtn).onPressed, isNull);

        // Select button at (0, 0) and copy with Ctrl+C
        await tester.tap(find.text('Mutar'));
        await tester.pumpAndSettle();
        await sendCtrlKey(tester, LogicalKeyboardKey.keyC);
        expect(find.text('Botão copiado.'), findsOneWidget);

        // Select empty slot at (0, 1) and paste with Ctrl+V
        await tester.tap(
          find.byWidgetPredicate(
            (w) =>
                w is AccessibleSurface &&
                w.tooltip == 'Espaço vazio linha 1, coluna 2',
          ),
        );
        await tester.pumpAndSettle();
        await sendCtrlKey(tester, LogicalKeyboardKey.keyV);

        final afterPaste = controller.currentProfile.value!.buttons;
        expect(afterPaste, hasLength(2));
        final pasted = afterPaste.firstWhere(
          (b) => b.row == 0 && b.column == 1,
        );
        expect(pasted.label, 'Mutar');
        expect(pasted.id, isNot('btn-1'));
        expect(pasted.id, isNotEmpty);
        expect(tester.widget<IconButton>(undoBtn).onPressed, isNotNull);

        // Undo paste via toolbar button
        await tester.tap(undoBtn);
        await tester.pumpAndSettle();
        expect(controller.currentProfile.value!.buttons, hasLength(1));
        expect(tester.widget<IconButton>(redoBtn).onPressed, isNotNull);

        // Redo paste via toolbar button
        await tester.tap(redoBtn);
        await tester.pumpAndSettle();
        expect(controller.currentProfile.value!.buttons, hasLength(2));

        // Select the pasted button at (0, 1) and cut with Ctrl+X
        await tester.tap(find.text('Mutar').at(1));
        await tester.pumpAndSettle();
        await sendCtrlKey(tester, LogicalKeyboardKey.keyX);
        expect(controller.currentProfile.value!.buttons, hasLength(1));

        // Paste cut button into empty slot (0, 2) with Ctrl+V
        await tester.tap(
          find.byWidgetPredicate(
            (w) =>
                w is AccessibleSurface &&
                w.tooltip == 'Espaço vazio linha 1, coluna 3',
          ),
        );
        await tester.pumpAndSettle();
        await sendCtrlKey(tester, LogicalKeyboardKey.keyV);
        expect(
          controller.currentProfile.value!.buttons.any(
            (b) => b.row == 0 && b.column == 2 && b.label == 'Mutar',
          ),
          isTrue,
        );

        // Delete selected button at (0, 2) with Delete key
        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await tester.pumpAndSettle();
        expect(controller.currentProfile.value!.buttons, hasLength(1));

        // Undo Delete via Ctrl+Z, then redo via Ctrl+Y
        await sendCtrlKey(tester, LogicalKeyboardKey.keyZ);
        expect(controller.currentProfile.value!.buttons, hasLength(2));
        await sendCtrlKey(tester, LogicalKeyboardKey.keyY);
        expect(controller.currentProfile.value!.buttons, hasLength(1));
      },
    );

    testWidgets(
      'ignores deck shortcuts while a TextField in ButtonPropertyPanel has focus',
      (tester) async {
        final env = await pumpDesktopEditor(tester);
        final controller = env.controller;

        // Select button at (0, 0)
        await tester.tap(find.text('Mutar'));
        await tester.pumpAndSettle();

        // Focus the label TextField in ButtonPropertyPanel
        final labelField = find.byType(TextField).first;
        await tester.tap(labelField);
        await tester.pumpAndSettle();

        // Press Delete, Backspace, Ctrl+X, Ctrl+C while TextField is focused
        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pumpAndSettle();
        await sendCtrlKey(tester, LogicalKeyboardKey.keyX);
        await sendCtrlKey(tester, LogicalKeyboardKey.keyC);

        // Button must NOT have been deleted, cut, or copied to deck clipboard
        expect(controller.currentProfile.value!.buttons, hasLength(1));
        expect(controller.canUndo.value, isFalse);
        expect(find.text('Botão copiado.'), findsNothing);
        expect(find.text('Botão recortado.'), findsNothing);
        expect(find.text('Botão removido.'), findsNothing);
      },
    );

    testWidgets(
      'profile delete dialog reflects undoable flow and SnackBar Undo restores deleted profile',
      (tester) async {
        final env = await pumpDesktopEditor(tester);
        final controller = env.controller;

        // Open options menu for Secundário profile
        final menuButtons = find.byTooltip('Opções do perfil');
        expect(menuButtons, findsNWidgets(2));
        await tester.tap(menuButtons.at(1));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Excluir perfil'));
        await tester.pumpAndSettle();

        expect(
          find.text('Excluir "Secundário"? Você poderá desfazer esta ação.'),
          findsOneWidget,
        );
        expect(find.textContaining('Não dá para desfazer'), findsNothing);

        // Confirm delete
        await tester.tap(find.text('Excluir'));
        await tester.pumpAndSettle();

        expect(controller.profiles.value.map((p) => p.id), ['main']);
        expect(find.text('Perfil "Secundário" excluído.'), findsOneWidget);

        // Tap SnackBar Undo action to restore profile
        await tester.tap(find.widgetWithText(SnackBarAction, 'Desfazer'));
        await tester.pumpAndSettle();

        expect(
          controller.profiles.value.map((p) => p.id),
          containsAll(['main', 'secondary']),
        );
      },
    );

    testWidgets(
      'shows inline error banner on failed undo, redo, drag move, create, and rename, and warning banner on 409 conflict',
      (tester) async {
        final env = await pumpDesktopEditor(tester);
        final controller = env.controller;
        final client = env.client;

        // Make one valid edit so undo stack is populated
        await controller.updateProfileFull(
          controller.currentProfile.value!.copyWith(name: 'Principal v2'),
        );
        await tester.pumpAndSettle();
        expect(controller.canUndo.value, isTrue);

        // 1. Failed undo (500 error) -> red error banner below top bar
        client.nextSaveError = DioException(
          requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
            statusCode: 500,
            data: {'error': 'Erro interno ao salvar'},
          ),
        );
        await sendCtrlKey(tester, LogicalKeyboardKey.keyZ);
        await tester.pumpAndSettle();

        final bannerFinder = find.byKey(
          const Key('desktop_editor_failure_banner'),
        );
        expect(bannerFinder, findsOneWidget);
        expect(
          tester.widget<StatusBanner>(bannerFinder).tone,
          StatusBannerTone.error,
        );
        expect(
          find.byKey(const Key('desktop_editor_conflict_reload')),
          findsNothing,
        );

        // Dismiss clears banner
        await tester.tap(
          find.byKey(const Key('desktop_editor_failure_dismiss')),
        );
        await tester.pumpAndSettle();
        expect(bannerFinder, findsNothing);

        // Perform valid undo so redo stack is populated
        await sendCtrlKey(tester, LogicalKeyboardKey.keyZ);
        await tester.pumpAndSettle();
        expect(controller.canRedo.value, isTrue);

        // 2. Failed redo with 409 conflict -> amber warning banner with Recarregar & cleared history
        client.forceConflictOnNextSave = true;
        await sendCtrlKey(tester, LogicalKeyboardKey.keyY);
        await tester.pumpAndSettle();

        expect(bannerFinder, findsOneWidget);
        expect(
          tester.widget<StatusBanner>(bannerFinder).tone,
          StatusBannerTone.warning,
        );
        expect(
          find.byKey(const Key('desktop_editor_conflict_reload')),
          findsOneWidget,
        );
        expect(controller.canUndo.value, isFalse);
        expect(controller.canRedo.value, isFalse);

        // Tapping Recarregar reloads profiles and clears banner
        await tester.tap(
          find.byKey(const Key('desktop_editor_conflict_reload')),
        );
        await tester.pumpAndSettle();
        expect(bannerFinder, findsNothing);

        // 3. Failed drag-to-move shows error banner
        client.nextSaveError = DioException(
          requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
            statusCode: 500,
            data: {'error': 'Falha ao mover'},
          ),
        );
        final sourceCenter = tester.getCenter(find.text('Mutar'));
        final targetCenter = tester.getCenter(
          find.byWidgetPredicate(
            (w) =>
                w is AccessibleSurface &&
                w.tooltip == 'Espaço vazio linha 1, coluna 2',
          ),
        );
        final gesture = await tester.startGesture(sourceCenter);
        await tester.pump(const Duration(milliseconds: 50));
        await gesture.moveTo(targetCenter);
        await tester.pump(const Duration(milliseconds: 50));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(bannerFinder, findsOneWidget);

        // Switching profile clears banner
        controller.switchProfile('secondary');
        await tester.pumpAndSettle();
        expect(bannerFinder, findsNothing);
        controller.switchProfile('main');
        await tester.pumpAndSettle();

        // 4. Failed profile creation shows error banner
        client.nextSaveError = DioException(
          requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
            statusCode: 500,
            data: {'error': 'Falha ao criar perfil'},
          ),
        );
        await tester.tap(find.text(tr('Novo perfil')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Novo Teste');
        await tester.tap(find.text(tr('Criar')));
        await tester.pumpAndSettle();
        expect(bannerFinder, findsOneWidget);

        // 5. Failed profile rename shows error banner, then successful edit clears it
        await tester.tap(
          find.byKey(const Key('desktop_editor_failure_dismiss')),
        );
        await tester.pumpAndSettle();
        client.nextSaveError = DioException(
          requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
            statusCode: 500,
            data: {'error': 'Falha ao renomear'},
          ),
        );
        await controller.updateProfileFull(
          controller.currentProfile.value!.copyWith(name: 'Renomeado'),
        );
        await tester.pumpAndSettle();
        expect(bannerFinder, findsOneWidget);

        // Subsequent successful edit clears prior failure banner
        await controller.updateProfileFull(
          controller.currentProfile.value!.copyWith(name: 'Renomeado OK'),
        );
        await tester.pumpAndSettle();
        expect(bannerFinder, findsNothing);
      },
    );
  });
}

class _FakeDeckCommandClient extends CommandClient {
  final List<DeckProfile> _store;
  final List<String?> savedRevisions = [];
  bool forceConflictOnNextSave = false;
  Exception? nextSaveError;
  int _revSeq = 100;

  _FakeDeckCommandClient({required List<DeckProfile> initialProfiles})
    : _store = List<DeckProfile>.from(initialProfiles),
      super(baseUrl: 'http://localhost:4787');

  @override
  Future<List<DeckProfile>> getProfiles() async =>
      List<DeckProfile>.from(_store);

  @override
  Future<DeckProfile> saveProfile(DeckProfile profile) async {
    savedRevisions.add(profile.revision);
    if (nextSaveError != null) {
      final err = nextSaveError!;
      nextSaveError = null;
      throw err;
    }
    final idx = _store.indexWhere((p) => p.id == profile.id);
    final existing = idx >= 0 ? _store[idx] : null;
    if (forceConflictOnNextSave || existing?.revision != profile.revision) {
      forceConflictOnNextSave = false;
      throw DioException(
        requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
        response: Response(
          requestOptions: RequestOptions(path: '/api/StreamDeck/profiles'),
          statusCode: 409,
          data: {'error': 'Conflito de revisão'},
        ),
      );
    }
    _revSeq++;
    final json =
        jsonDecode(jsonEncode(profile.toJson())) as Map<String, dynamic>;
    json['revision'] = 'rev-$_revSeq';
    final saved = DeckProfile.fromJson(json);
    if (idx >= 0) {
      _store[idx] = saved;
    } else {
      _store.add(saved);
    }
    return saved;
  }

  @override
  Future<void> deleteProfile(String id) async {
    _store.removeWhere((p) => p.id == id);
  }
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
    DeckProfile(id: 'main', name: 'Principal', buttons: const []),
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
