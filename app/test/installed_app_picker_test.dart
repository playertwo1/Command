import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_dialog.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_logic.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const apps = [
    FieldOption('store-b', 'Bloco de Notas Store — Microsoft Store'),
    FieldOption('win-a', 'Bloco de Notas — Win32'),
    FieldOption('win-z', 'Notepad++ — Win32'),
  ];

  test(
    'search ignores accents and sorts exact, prefix, then contained names deterministically',
    () {
      final results = InstalledAppPickerLogic.search([
        const FieldOption('later', 'Meu Bloco'),
        const FieldOption('prefix', 'Bloco de Notas Pro'),
        const FieldOption('exact', 'BLO'),
        const FieldOption('other', 'bloquinho'),
      ], 'bló');
      expect(results.map((e) => e.value), [
        'exact',
        'prefix',
        'other',
        'later',
      ]);
    },
  );

  test(
    'empty search returns every item; groups deduplicate and separate favorites, recents, all',
    () {
      final all = InstalledAppPickerLogic.search(apps, '');
      expect(all, hasLength(3));
      final groups = InstalledAppPickerLogic.groups(
        [...all, all.first],
        {'store-b'},
        ['win-a', 'store-b'],
        favoritesTitle: 'Favoritos',
        recentTitle: 'Recentes',
        allTitle: 'Todos',
      );
      expect(groups['Favoritos']!.map((e) => e.value), ['store-b']);
      expect(groups['Recentes']!.map((e) => e.value), ['win-a']);
      expect(groups['Todos']!.map((e) => e.value), ['win-z']);
      expect(
        groups.values.expand((e) => e).map((e) => e.value).toSet(),
        hasLength(3),
      );
    },
  );

  test('keyboard cursor clamps and ignores empty result lists', () {
    expect(InstalledAppPickerLogic.moveCursor(0, -1, 2), 0);
    expect(InstalledAppPickerLogic.moveCursor(0, 1, 2), 1);
    expect(InstalledAppPickerLogic.moveCursor(1, 1, 2), 1);
    expect(InstalledAppPickerLogic.moveCursor(7, 1, 0), 0);
  });

  test('Deck turns APP_NOT_FOUND into an actionable message', () {
    final request = RequestOptions(path: '/api/streamdeck/press');
    final removed = DioException(
      requestOptions: request,
      response: Response(
        requestOptions: request,
        statusCode: 409,
        data: {'errorCode': 'APP_NOT_FOUND'},
      ),
    );
    expect(
      StreamDeckController.notFoundAppFeedback(removed),
      'App não encontrado. Edite o botão para escolher outro aplicativo.',
    );
    expect(
      StreamDeckController.notFoundAppFeedback(StateError('network')),
      isNull,
    );
  });

  testWidgets(
    'arrow keys and Enter select; favorites and recent selection persist after reopening',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Column(
                children: [
                  Text(selected ?? 'none'),
                  ElevatedButton(
                    onPressed: () async {
                      final result = await showDialog<FieldOption>(
                        context: context,
                        builder: (_) => InstalledAppPickerDialog(
                          apps: apps,
                          translate: (s) => s,
                        ),
                      );
                      if (result != null) {
                        setState(() => selected = result.value);
                      }
                    },
                    child: const Text('Open picker'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('Todos'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'semresultado');
      await tester.pumpAndSettle();
      expect(find.text('Nenhum aplicativo encontrado'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, 'win-a');

      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('Recentes'), findsOneWidget);
      expect(find.text('Bloco de Notas — Win32'), findsOneWidget);
      await tester.tap(find.byTooltip('Adicionar aos favoritos').first);
      await tester.pumpAndSettle();
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          'deck.installedApps.favorites',
        ),
        contains('win-a'),
      );
      await tester.tap(find.text('Bloco de Notas Store — Microsoft Store'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('Favoritos'), findsOneWidget);
      expect(find.text('Recentes'), findsOneWidget);
      await tester.tap(find.text('Limpar recentes'));
      await tester.pumpAndSettle();
      expect(find.text('Recentes'), findsNothing);
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          'deck.installedApps.recent',
        ),
        isEmpty,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Open picker'), findsOneWidget);
    },
  );
}
