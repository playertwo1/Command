import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/widgets/button_transfer_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

DeckProfile _profile(String id, List<DeckButton> buttons, {int rows = 2, int columns = 2}) =>
    DeckProfile(
      id: id, revision: 'r-$id', name: 'Perfil $id', rows: rows, columns: columns,
      useCustomGrid: true, buttons: buttons,
    );

Future<void> _open(
  WidgetTester tester, {
  required List<DeckProfile> profiles,
  required Future<String?> Function(DeckProfile, int, int) submit,
  bool duplicate = true,
}) async {
  final source = profiles.first;
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<bool>(
            context: context,
            builder: (_) => ButtonTransferDialog(
              source: source, button: source.buttons.first, profiles: profiles,
              duplicate: duplicate, pcName: 'PC da sala', rows: 2, columns: 2, submit: submit,
            ),
          ),
          child: const Text('abrir'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
}

void main() {
  final a = _profile('a', [DeckButton(id: 'x', row: 0, column: 0, label: 'Mudo')]);
  final full = _profile('full', [
    for (var r = 0; r < 2; r++)
      for (var c = 0; c < 2; c++) DeckButton(id: 'f$r$c', row: r, column: c),
  ]);
  final free = _profile('free', const []);

  testWidgets('mostra PC, perfil e botão antes de confirmar; confirmar só com posição', (tester) async {
    await _open(tester, profiles: [a, free], submit: (_, __, ___) async => null);

    expect(find.text('PC da sala'), findsOneWidget);
    expect(find.text('Mudo'), findsOneWidget);
    expect(find.text('Duplicar botão'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
  });

  testWidgets('destino sem posição livre fica indisponível', (tester) async {
    await _open(tester, profiles: [a, full], submit: (_, __, ___) async => null);

    await tester.tap(find.byType(DropdownButtonFormField<DeckProfile>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Perfil full').last);
    await tester.pumpAndSettle();

    expect(find.text('Nenhuma posição disponível neste perfil.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
  });

  testWidgets('erro do servidor não vira sucesso e preserva a seleção, sem reenviar', (tester) async {
    var calls = 0;
    await _open(tester, profiles: [a, free], submit: (target, row, column) async {
      calls++;
      expect((target.id, row, column), ('a', 0, 1));
      return 'O Deck mudou em outra edição.';
    });

    await tester.tap(find.byType(DropdownButtonFormField<(int, int)>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Linha 1, coluna 2').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('O Deck mudou em outra edição.'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget); // não fechou: sem falso sucesso
    expect(find.text('Linha 1, coluna 2'), findsOneWidget); // seleção mantida
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(find.text('Fechar'), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets('sucesso fecha o diálogo com true; mover no mesmo lugar não é oferecido', (tester) async {
    await _open(tester, profiles: [a], duplicate: false, submit: (_, __, ___) async => null);

    await tester.tap(find.byType(DropdownButtonFormField<(int, int)>));
    await tester.pumpAndSettle();
    expect(find.text('Linha 1, coluna 1'), findsNothing); // posição atual do botão
    await tester.tap(find.text('Linha 2, coluna 2').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
  });

  test('revisão do perfil sobrevive ao JSON e ao copyWith', () {
    final profile = DeckProfile.fromJson({'id': 'p', 'revision': 'abc'});
    expect(profile.revision, 'abc');
    expect(profile.copyWith(name: 'novo').revision, 'abc');
    expect(profile.toJson()['revision'], 'abc');
  });
}
