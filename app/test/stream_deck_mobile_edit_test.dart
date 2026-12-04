import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DeckClient extends CommandClient {
  _DeckClient() : super(baseUrl: 'http://example.invalid');

  DeckProfile profile = DeckProfile(
    id: 'deck',
    revision: 'initial',
    rows: 2,
    columns: 2,
    useCustomGrid: true,
    buttons: [DeckButton(id: 'x', row: 0, column: 0, label: 'Teste')],
  );
  int moves = 0;

  @override
  Future<List<DeckProfile>> getProfiles() async => [profile];

  @override
  Future<List<Map<String, dynamic>>> getActionSchema() async => [];

  @override
  Future<void> saveLayout(int rows, int columns) async {}

  @override
  Future<void> transferDeckButton({
    required bool duplicate,
    required DeckProfile source,
    required DeckProfile target,
    required String buttonId,
    required int row,
    required int column,
  }) async {
    expect(duplicate, isFalse);
    expect(
      (source.id, target.id, source.revision, buttonId),
      ('deck', 'deck', 'initial', 'x'),
    );
    expect((row, column), (0, 1));
    moves++;
    profile = profile.copyWith(
      buttons: [DeckButton(id: 'x', row: row, column: column, label: 'Teste')],
    );
  }
}

void main() {
  testWidgets('menu e arraste do botão ficam disponíveis no modo de edição', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final client = _DeckClient();
    GetIt.I.registerSingleton<CommandClient>(client);
    GetIt.I.registerSingleton<SignalRService>(SignalRService());
    addTearDown(GetIt.I.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Teste'), findsOneWidget);
    expect(find.byTooltip('Arrastar botão'), findsNothing);

    await tester.tap(find.byTooltip('Editar botões'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Teste'));
    await tester.pumpAndSettle();
    expect(find.text('Duplicar'), findsOneWidget);
    expect(find.text('Mover'), findsOneWidget);
    Navigator.of(tester.element(find.text('Mover'))).pop();
    await tester.pumpAndSettle();

    final handle = find.byIcon(Icons.drag_indicator);
    final empty = find
        .byWidgetPredicate((widget) => widget is DragTarget)
        .first;
    final start = tester.getCenter(handle);
    final end = tester.getCenter(empty);
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text("Teste"), findsNWidgets(2));
    await gesture.moveTo(end);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(client.moves, 1);
    expect(find.text('Botão movido.'), findsOneWidget);
  });
}
