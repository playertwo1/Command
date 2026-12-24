import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/layout/desktop_layout.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDeckClient extends CommandClient {
  _FakeDeckClient(this.profile) : super(baseUrl: 'http://example.invalid');

  DeckProfile profile;
  int saveCalls = 0;

  @override
  Future<List<DeckProfile>> getProfiles() async => [profile];

  @override
  Future<List<Map<String, dynamic>>> getActionSchema() async => const [];

  @override
  Future<DeckProfile> saveProfile(DeckProfile next) async {
    saveCalls++;
    profile = next;
    return next;
  }

  @override
  Future<void> saveLayout(int rows, int columns) async {}
}

void main() {
  testWidgets(
    'nudge buttons disable at grid edges and respect columnSpan and rowSpan',
    (tester) async {
      final moves = <(int, int)>[];

      Widget buildPanel(DeckButton button, {int rows = 3, int cols = 5}) {
        return MaterialApp(
          home: Scaffold(
            body: ButtonPropertyPanel(
              key: ButtonPropertyPanel.stateKeyFor(button),
              button: button,
              gridRows: rows,
              gridColumns: cols,
              onMove: (r, c) async => moves.add((r, c)),
              onSave: (_) {},
            ),
          ),
        );
      }

      IconButton nudge(String key) =>
          tester.widget<IconButton>(find.byKey(ValueKey(key)));

      // 1x1 at top-left (0, 0) in 3x5 grid
      await tester.pumpWidget(
        buildPanel(DeckButton(id: 'b1', row: 0, column: 0, label: 'A')),
      );
      expect(nudge('nudge-up').onPressed, isNull);
      expect(nudge('nudge-left').onPressed, isNull);
      expect(nudge('nudge-down').onPressed, isNotNull);
      expect(nudge('nudge-right').onPressed, isNotNull);

      // 1x1 at bottom-right (2, 4) in 3x5 grid
      await tester.pumpWidget(
        buildPanel(DeckButton(id: 'b1', row: 2, column: 4, label: 'A')),
      );
      expect(nudge('nudge-up').onPressed, isNotNull);
      expect(nudge('nudge-left').onPressed, isNotNull);
      expect(nudge('nudge-down').onPressed, isNull);
      expect(nudge('nudge-right').onPressed, isNull);

      // 2x1 (columnSpan: 2, rowSpan: 1) at (0, 3) in 3x5 grid -> right edge
      await tester.pumpWidget(
        buildPanel(
          DeckButton(
            id: 'b2',
            row: 0,
            column: 3,
            columnSpan: 2,
            rowSpan: 1,
            label: 'Wide',
          ),
        ),
      );
      expect(nudge('nudge-up').onPressed, isNull);
      expect(nudge('nudge-down').onPressed, isNotNull);
      expect(nudge('nudge-left').onPressed, isNotNull);
      expect(nudge('nudge-right').onPressed, isNull);

      // 1x2 (columnSpan: 1, rowSpan: 2) at (1, 0) in 3x5 grid -> bottom edge
      await tester.pumpWidget(
        buildPanel(
          DeckButton(
            id: 'b3',
            row: 1,
            column: 0,
            columnSpan: 1,
            rowSpan: 2,
            label: 'Tall',
          ),
        ),
      );
      expect(nudge('nudge-up').onPressed, isNotNull);
      expect(nudge('nudge-down').onPressed, isNull);
      expect(nudge('nudge-left').onPressed, isNull);
      expect(nudge('nudge-right').onPressed, isNotNull);

      // 2x2 at (1, 3) in 3x5 grid -> bottom-right edge
      await tester.pumpWidget(
        buildPanel(
          DeckButton(
            id: 'b4',
            row: 1,
            column: 3,
            columnSpan: 2,
            rowSpan: 2,
            label: 'Big',
          ),
        ),
      );
      expect(nudge('nudge-up').onPressed, isNotNull);
      expect(nudge('nudge-left').onPressed, isNotNull);
      expect(nudge('nudge-down').onPressed, isNull);
      expect(nudge('nudge-right').onPressed, isNull);

      // New unsaved button (id: '') hides position controls
      await tester.pumpWidget(
        buildPanel(DeckButton(id: '', row: 0, column: 0, label: '')),
      );
      expect(find.byKey(const ValueKey('nudge-right')), findsNothing);
      expect(find.text('Posição na grade'), findsNothing);
    },
  );

  testWidgets(
    'keyboard activation of nudge and coordinate controls moves button and announces position',
    (tester) async {
      final announcements = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (
            message,
          ) async {
            if (message is Map && message['type'] == 'announce') {
              final data = message['data'];
              if (data is Map && data['message'] is String) {
                announcements.add(data['message'] as String);
              }
            }
            return null;
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              null,
            ),
      );

      final moves = <(int, int)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ButtonPropertyPanel(
              button: DeckButton(id: 'k1', row: 0, column: 0, label: 'Keys'),
              gridRows: 3,
              gridColumns: 4,
              onMove: (r, c) async => moves.add((r, c)),
              onSave: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Focus nudge-right and activate via Enter key
      final rightFinder = find.byKey(const ValueKey('nudge-right'));
      final rightNode = FocusScope.of(tester.element(rightFinder))
          .traversalDescendants
          .firstWhere(
            (n) =>
                n.context != null &&
                find
                    .descendant(
                      of: rightFinder,
                      matching: find.byElementPredicate((e) => e == n.context),
                    )
                    .evaluate()
                    .isNotEmpty,
          );
      rightNode.requestFocus();
      await tester.pump();
      expect(rightNode.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(moves, [(0, 1)]);
      expect(announcements, contains('Botão movido para linha 1, coluna 2.'));
      // Focus stays on the nudge-right button since it is still enabled
      expect(rightNode.hasFocus, isTrue);

      // Focus row dropdown and change row via keyboard (Enter -> ArrowDown -> Enter)
      final rowDropdownFinder = find.ancestor(
        of: find.text('Linha'),
        matching: find.byType(DropdownButtonFormField<int>),
      );
      final rowNode = FocusScope.of(tester.element(rowDropdownFinder))
          .traversalDescendants
          .firstWhere(
            (n) =>
                n.context != null &&
                find
                    .descendant(
                      of: rowDropdownFinder,
                      matching: find.byElementPredicate((e) => e == n.context),
                    )
                    .evaluate()
                    .isNotEmpty,
          );
      rowNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(moves, [(0, 1), (1, 1)]);
      expect(announcements, contains('Botão movido para linha 2, coluna 2.'));
    },
  );

  testWidgets(
    'desktop layout swaps occupied slots and keeps selected button synced',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Ahem test font is wider than real UI fonts; scale down for 350px sidebar.
      tester.platformDispatcher.textScaleFactorTestValue = 0.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final announcements = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (
            message,
          ) async {
            if (message is Map && message['type'] == 'announce') {
              final data = message['data'];
              if (data is Map && data['message'] is String) {
                announcements.add(data['message'] as String);
              }
            }
            return null;
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              null,
            ),
      );

      SharedPreferences.setMockInitialValues({});
      final client = _FakeDeckClient(
        DeckProfile(
          id: 'p1',
          name: 'Principal',
          rows: 2,
          columns: 3,
          buttons: [
            DeckButton(id: 'a', row: 0, column: 0, label: 'Botão A'),
            DeckButton(id: 'b', row: 0, column: 1, label: 'Botão B'),
          ],
        ),
      );
      final signalR = SignalRService();
      signalR.deckLayout.value = {'rows': 2, 'columns': 3};
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      addTearDown(GetIt.I.reset);

      final controller = StreamDeckController();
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

      // Select Botão A at (0, 0)
      await tester.tap(find.text('Botão A'));
      await tester.pumpAndSettle();

      // Nudge right onto occupied slot (0, 1) -> swaps Botão A and Botão B
      await tester.tap(find.byKey(const ValueKey('nudge-right')));
      await tester.pumpAndSettle();

      final buttonsAfterSwap = controller.currentProfile.value!.buttons;
      final buttonA = buttonsAfterSwap.firstWhere((b) => b.id == 'a');
      final buttonB = buttonsAfterSwap.firstWhere((b) => b.id == 'b');
      expect((buttonA.row, buttonA.column), (0, 1));
      expect((buttonB.row, buttonB.column), (0, 0));
      expect(announcements, contains('Botão movido para linha 1, coluna 2.'));

      // Selected button tracks (0, 1), so nudging right again moves Botão A to (0, 2)
      await tester.tap(find.byKey(const ValueKey('nudge-right')));
      await tester.pumpAndSettle();

      final buttonAAfterSecondMove = controller.currentProfile.value!.buttons
          .firstWhere((b) => b.id == 'a');
      expect(
        (buttonAAfterSecondMove.row, buttonAAfterSecondMove.column),
        (0, 2),
      );
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('nudge-right')))
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'mobile edit mode moves and swaps buttons via ButtonEditorDialog without dragging',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 0.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      SharedPreferences.setMockInitialValues({});
      final client = _FakeDeckClient(
        DeckProfile(
          id: 'deck',
          revision: 'r1',
          rows: 2,
          columns: 2,
          useCustomGrid: true,
          buttons: [
            DeckButton(id: 'a', row: 0, column: 0, label: 'Primeiro'),
            DeckButton(id: 'b', row: 0, column: 1, label: 'Segundo'),
          ],
        ),
      );
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(SignalRService());
      addTearDown(GetIt.I.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      // Enter edit mode and open ButtonEditorDialog for 'Primeiro'
      await tester.tap(find.byTooltip('Editar botões'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Primeiro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Editar botão'));
      await tester.pumpAndSettle();

      // Tap nudge right -> swaps Primeiro (0,0) with Segundo (0,1)
      await tester.tap(find.byKey(const ValueKey('nudge-right')));
      await tester.pumpAndSettle();

      var a = client.profile.buttons.firstWhere((b) => b.id == 'a');
      var b = client.profile.buttons.firstWhere((b) => b.id == 'b');
      expect((a.row, a.column), (0, 1));
      expect((b.row, b.column), (0, 0));

      // Tap nudge down -> moves Primeiro from (0,1) to (1,1)
      await tester.tap(find.byKey(const ValueKey('nudge-down')));
      await tester.pumpAndSettle();

      a = client.profile.buttons.firstWhere((b) => b.id == 'a');
      expect((a.row, a.column), (1, 1));
      // At bottom-right (1,1) of 2x2 grid, both right and down are disabled
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('nudge-right')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('nudge-down')))
            .onPressed,
        isNull,
      );
    },
  );
}
