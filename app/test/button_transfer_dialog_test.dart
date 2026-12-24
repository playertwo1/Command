import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/widgets/button_transfer_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

DeckProfile _profile(
  String id,
  List<DeckButton> buttons, {
  int rows = 2,
  int columns = 2,
  bool useCustomGrid = true,
}) => DeckProfile(
  id: id,
  revision: 'r-$id',
  name: 'Perfil $id',
  rows: rows,
  columns: columns,
  useCustomGrid: useCustomGrid,
  buttons: buttons,
);

Future<void> _open(
  WidgetTester tester, {
  required List<DeckProfile> profiles,
  required Future<String?> Function(DeckProfile, int, int) submit,
  bool duplicate = true,
  int? rows = 2,
  int? columns = 2,
  String pcName = 'PC da sala',
  Future<ButtonTransferLoadResult> Function()? load,
  bool Function()? isPcChanged,
  bool settle = true,
}) async {
  final source = profiles.first;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<bool>(
              context: context,
              builder: (_) => ButtonTransferDialog(
                source: source,
                button: source.buttons.first,
                profiles: profiles,
                duplicate: duplicate,
                pcName: pcName,
                rows: rows,
                columns: columns,
                load: load,
                isPcChanged: isPcChanged,
                submit: submit,
              ),
            ),
            child: const Text('abrir'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('abrir'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
}

void main() {
  final a = _profile('a', [
    DeckButton(id: 'x', row: 0, column: 0, label: 'Mudo'),
  ]);
  final full = _profile('full', [
    for (var r = 0; r < 2; r++)
      for (var c = 0; c < 2; c++) DeckButton(id: 'f$r$c', row: r, column: c),
  ]);
  final free = _profile('free', const []);

  testWidgets(
    'mostra PC, perfil e botão antes de confirmar; confirmar só com posição',
    (tester) async {
      await _open(
        tester,
        profiles: [a, free],
        submit: (_, __, ___) async => null,
      );

      expect(find.text('PC da sala'), findsOneWidget);
      expect(find.text('Mudo'), findsOneWidget);
      expect(find.text('Duplicar botão'), findsOneWidget);
      expect(
        find.byType(LabeledDropdownFormField<DeckProfile>),
        findsOneWidget,
      );
      expect(find.byType(LabeledDropdownFormField<(int, int)>), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    },
  );

  testWidgets('destino sem posição livre fica indisponível', (tester) async {
    await _open(
      tester,
      profiles: [a, full],
      submit: (_, __, ___) async => null,
    );

    await tester.tap(find.byType(DropdownButtonFormField<DeckProfile>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Perfil full').last);
    await tester.pumpAndSettle();

    expect(
      find.text('Nenhuma posição disponível neste perfil.'),
      findsOneWidget,
    );
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets(
    'erro do servidor usa StatusBanner acessível, mantém controles editáveis e permite tentar novamente',
    (tester) async {
      var calls = 0;
      await _open(
        tester,
        profiles: [a, free],
        submit: (target, row, column) async {
          calls++;
          if (calls == 1) {
            expect((target.id, row, column), ('a', 0, 1));
            return 'O Deck mudou em outra edição.';
          }
          expect((target.id, row, column), ('a', 1, 0));
          return null;
        },
      );

      await tester.tap(find.byType(DropdownButtonFormField<(int, int)>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Linha 1, coluna 2').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(find.text('O Deck mudou em outra edição.'), findsOneWidget);
      expect(
        find.byType(AlertDialog),
        findsOneWidget,
      ); // não fechou: sem falso sucesso
      expect(find.text('Linha 1, coluna 2'), findsOneWidget); // seleção mantida

      // Erro renderizado em StatusBanner dentro de AccessibleStatusRegion assertiva.
      final statusRegion = tester.widget<AccessibleStatusRegion>(
        find.ancestor(
          of: find.byType(StatusBanner),
          matching: find.byType(AccessibleStatusRegion),
        ),
      );
      expect(statusRegion.assertiveness, Assertiveness.assertive);
      expect(statusRegion.announcement, 'O Deck mudou em outra edição.');
      final banner = tester.widget<StatusBanner>(find.byType(StatusBanner));
      expect(banner.tone, StatusBannerTone.error);

      // Controles permanecem habilitados para recuperação.
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      expect(find.text('Cancelar'), findsOneWidget);
      expect(calls, 1);

      // Alterar a posição limpa o erro e permite reenviar com sucesso.
      await tester.tap(find.byType(DropdownButtonFormField<(int, int)>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Linha 2, coluna 1').last);
      await tester.pumpAndSettle();

      expect(find.byType(StatusBanner), findsNothing);
      expect(find.text('O Deck mudou em outra edição.'), findsNothing);

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(calls, 2);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'exibe estado de carregamento inicial e tolera fechar antes de concluir',
    (tester) async {
      final completer = Completer<ButtonTransferLoadResult>();
      final standard = _profile('std', [
        DeckButton(id: 'x', row: 0, column: 0, label: 'Mudo'),
      ], useCustomGrid: false);

      await _open(
        tester,
        profiles: [standard],
        rows: null,
        columns: null,
        pcName: '',
        load: () => completer.future,
        submit: (_, __, ___) async => null,
        settle: false,
      );

      final stateView = tester.widget<SectionStateView>(
        find.byType(SectionStateView),
      );
      expect(stateView.kind, SectionStateKind.loading);
      expect(find.text('Carregando grade do PC…'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );

      // Fechar o diálogo antes do carregamento terminar não deve lançar erro de setState.
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      completer.complete(
        const ButtonTransferLoadResult(
          pcName: 'PC da sala',
          rows: 2,
          columns: 2,
        ),
      );
      await tester.pump();
    },
  );

  testWidgets(
    'falha ao carregar grade em perfil padrão mostra erro com tentar novamente',
    (tester) async {
      var attempts = 0;
      final standard = _profile('std', [
        DeckButton(id: 'x', row: 0, column: 0, label: 'Mudo'),
      ], useCustomGrid: false);

      await _open(
        tester,
        profiles: [standard],
        rows: null,
        columns: null,
        pcName: '',
        load: () async {
          attempts++;
          if (attempts == 1) {
            throw Exception('network error');
          }
          return const ButtonTransferLoadResult(
            pcName: 'PC da sala',
            rows: 2,
            columns: 2,
          );
        },
        submit: (_, __, ___) async => null,
      );

      final stateView = tester.widget<SectionStateView>(
        find.byType(SectionStateView),
      );
      expect(stateView.kind, SectionStateKind.error);
      expect(
        find.text('Não foi possível carregar a grade do PC.'),
        findsOneWidget,
      );
      expect(
        find.text('Nenhuma posição disponível neste perfil.'),
        findsNothing,
      );
      expect(find.text('Tentar novamente'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );

      await tester.tap(find.text('Tentar novamente'));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.byType(SectionStateView), findsNothing);
      expect(find.text('PC da sala'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<(int, int)>), findsOneWidget);
    },
  );

  testWidgets(
    'perfil com grade personalizada permite transferir mesmo se getLayout falhar',
    (tester) async {
      var submitted = false;
      await _open(
        tester,
        profiles: [a],
        rows: null,
        columns: null,
        pcName: '',
        load: () async => const ButtonTransferLoadResult(
          pcName: 'PC da sala',
          layoutError: 'Não foi possível carregar a grade do PC.',
        ),
        submit: (target, row, column) async {
          submitted = true;
          expect((target.id, row, column), ('a', 0, 1));
          return null;
        },
      );

      expect(find.byType(SectionStateView), findsNothing);
      await tester.tap(find.byType(DropdownButtonFormField<(int, int)>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Linha 1, coluna 2').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(submitted, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets('troca de PC trava os controles e mantém apenas Fechar', (
    tester,
  ) async {
    var pcChanged = false;
    var calls = 0;

    await _open(
      tester,
      profiles: [a, free],
      isPcChanged: () => pcChanged,
      submit: (_, __, ___) async {
        calls++;
        pcChanged = true;
        return 'O PC ativo mudou. Abra a edição novamente.';
      },
    );

    await tester.tap(find.byType(DropdownButtonFormField<(int, int)>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Linha 1, coluna 2').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(
      find.text('O PC ativo mudou. Abra a edição novamente.'),
      findsOneWidget,
    );
    expect(find.byType(StatusBanner), findsOneWidget);
    expect(find.text('Fechar'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(
      tester
          .widget<LabeledDropdownFormField<DeckProfile>>(
            find.byType(LabeledDropdownFormField<DeckProfile>),
          )
          .onChanged,
      isNull,
    );
    expect(
      tester
          .widget<LabeledDropdownFormField<(int, int)>>(
            find.byType(LabeledDropdownFormField<(int, int)>),
          )
          .onChanged,
      isNull,
    );
  });

  testWidgets(
    'perfil padrão (useCustomGrid == false) usa linhas e colunas carregadas do PC',
    (tester) async {
      final standard = _profile(
        'std',
        [DeckButton(id: 'x', row: 0, column: 0, label: 'Mudo')],
        rows: 1,
        columns: 1,
        useCustomGrid: false,
      );
      (int, int)? chosen;

      await _open(
        tester,
        profiles: [standard],
        rows: null,
        columns: null,
        pcName: '',
        load: () async => const ButtonTransferLoadResult(
          pcName: 'PC da sala',
          rows: 2,
          columns: 3,
        ),
        submit: (target, row, column) async {
          chosen = (row, column);
          return null;
        },
      );

      await tester.tap(find.byType(DropdownButtonFormField<(int, int)>));
      await tester.pumpAndSettle();
      expect(find.text('Linha 2, coluna 3'), findsWidgets);
      await tester.tap(find.text('Linha 2, coluna 3').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(chosen, (1, 2));
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'sucesso fecha o diálogo com true; mover no mesmo lugar não é oferecido',
    (tester) async {
      await _open(
        tester,
        profiles: [a],
        duplicate: false,
        submit: (_, __, ___) async => null,
      );

      await tester.tap(find.byType(DropdownButtonFormField<(int, int)>));
      await tester.pumpAndSettle();
      expect(
        find.text('Linha 1, coluna 1'),
        findsNothing,
      ); // posição atual do botão
      await tester.tap(find.text('Linha 2, coluna 2').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  test(
    'StreamDeckClient.getLayout propaga erros em vez de retornar null',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionTimeout,
              ),
            );
          },
        ),
      );
      final client = CommandClient(baseUrl: 'http://localhost', dio: dio);
      await expectLater(client.getLayout(), throwsA(isA<DioException>()));
    },
  );

  test('revisão do perfil sobrevive ao JSON e ao copyWith', () {
    final profile = DeckProfile.fromJson({'id': 'p', 'revision': 'abc'});
    expect(profile.revision, 'abc');
    expect(profile.copyWith(name: 'novo').revision, 'abc');
    expect(profile.toJson()['revision'], 'abc');
  });
}
