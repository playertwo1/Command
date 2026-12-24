import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_dialog.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_logic.dart';
import 'package:command/src/stream_deck/actions/schema_action_form.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _tinyPngBase64 =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class _FakePickerClient extends CommandClient {
  final Completer<List<FieldOption>>? pending;
  List<FieldOption> appsPayload;
  bool launchCalled = false;

  _FakePickerClient({this.pending, this.appsPayload = const []})
    : super(baseUrl: 'http://localhost:4787');

  @override
  Future<List<FieldOption>> getActionOptions(String optionsSource) async {
    if (optionsSource == '/api/installed-apps') {
      if (pending != null) return pending!.future;
      return appsPayload;
    }
    return const [];
  }

  @override
  Future<List<FieldOption>> refreshInstalledApps() async => appsPayload;

  @override
  Future<CommandJob> launchApp(
    String appId, {
    required String requestId,
    String? deviceId,
  }) async {
    launchCalled = true;
    throw StateError('Should never launch on discovery/selection');
  }
}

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
    'search ranks exact app name above prefix even when labels include kind suffixes',
    () {
      final results = InstalledAppPickerLogic.search([
        const FieldOption('contained', 'Minhas Notas — Win32'),
        const FieldOption('prefix', 'Notas Pro — Win32'),
        const FieldOption('exact-win', 'Notas — Win32'),
        const FieldOption('exact-store', 'Notas — Microsoft Store'),
      ], 'nótás');
      expect(results.map((e) => e.value), [
        'exact-store',
        'exact-win',
        'prefix',
        'contained',
      ]);
    },
  );

  test(
    'empty search returns every item; groups preserve recency order, deduplicate, and skip uninstalled ids',
    () {
      final all = InstalledAppPickerLogic.search(apps, '');
      expect(all, hasLength(3));
      final groups = InstalledAppPickerLogic.groups(
        [...all, all.first],
        {'store-b'},
        ['win-z', 'missing-uninstalled', 'win-a', 'store-b', 'win-z'],
        favoritesTitle: 'Favoritos',
        recentTitle: 'Recentes',
        allTitle: 'Todos os apps',
      );
      expect(groups['Favoritos']!.map((e) => e.value), ['store-b']);
      expect(groups['Recentes']!.map((e) => e.value), ['win-z', 'win-a']);
      expect(groups.containsKey('Todos os apps'), isFalse);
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

  test(
    'ActionPicker treats installed catalog_app as privileged on remote devices',
    () {
      expect(
        ActionPicker.isPrivileged(
          DeckAction(
            type: 'catalog_app',
            parameters: {'appId': 'installed:abc123'},
          ),
        ),
        isTrue,
      );
      expect(
        ActionPicker.isPrivileged(
          DeckAction(type: 'catalog_app', parameters: {'appId': 'obsidian'}),
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'InstalledAppIcon renders native image and falls back to default icon',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                InstalledAppIcon(iconBase64: _tinyPngBase64),
                InstalledAppIcon(iconBase64: null),
                InstalledAppIcon(iconBase64: 'not-valid-base64!!!'),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.apps), findsNWidgets(2));
    },
  );

  testWidgets(
    'typing disables group bias, arrow keys + Enter pick exact/Store entry, and unfavorite + clear recents persist',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'deck.installedApps.favorites': ['contained-fav'],
      });
      final homonyms = [
        const FieldOption('contained-fav', 'Meu Bloco — Win32'),
        const FieldOption('prefix-win', 'Bloco Pro — Win32'),
        const FieldOption('exact-store', 'Bloco — Microsoft Store'),
      ];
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
                          apps: homonyms,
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

      // Empty query groups Favoritos and Todos os apps.
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('Favoritos'), findsOneWidget);
      expect(find.text('Todos os apps'), findsOneWidget);

      // Typing a query drops group headings so exact match beats contained favorite,
      // and arrow keys + Enter still work while TextField has text.
      await tester.enterText(find.byType(TextField), 'Bloco');
      await tester.pumpAndSettle();
      expect(find.text('Favoritos'), findsNothing);
      final exactY = tester.getTopLeft(find.text('Bloco — Microsoft Store')).dy;
      final favY = tester.getTopLeft(find.text('Meu Bloco — Win32')).dy;
      expect(exactY, lessThan(favY));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, 'exact-store');

      // Reopen: Store choice is in Recentes; toggle favorite OFF and clear recents.
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('Favoritos'), findsOneWidget);
      expect(find.text('Recentes'), findsOneWidget);
      await tester.tap(find.byTooltip('Remover dos favoritos').first);
      await tester.pumpAndSettle();
      expect(find.text('Favoritos'), findsNothing);
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          'deck.installedApps.favorites',
        ),
        isEmpty,
      );

      await tester.tap(find.text('Limpar recentes'));
      await tester.pumpAndSettle();
      expect(find.text('Recentes'), findsNothing);

      // Type while searching two similar items, move cursor down, and press Enter.
      await tester.enterText(find.byType(TextField), 'Bloco');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, 'prefix-win');
    },
  );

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
      expect(find.text('Todos os apps'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'semresultado');
      await tester.pumpAndSettle();
      expect(find.text('Nenhum aplicativo encontrado'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, 'store-b');

      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('Recentes'), findsOneWidget);
      expect(
        find.text('Bloco de Notas Store — Microsoft Store'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Adicionar aos favoritos').first);
      await tester.pumpAndSettle();
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          'deck.installedApps.favorites',
        ),
        contains('store-b'),
      );
      await tester.tap(find.text('Bloco de Notas — Win32'));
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

  testWidgets(
    'SchemaActionForm distinguishes loading, missing uninstalled app, legacy id, and selection without launching',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final completer = Completer<List<FieldOption>>();
      final client = _FakePickerClient(pending: completer);

      const schema = ActionSchema(
        type: 'catalog_app',
        title: 'Abrir app',
        fields: [
          ActionField(
            key: 'appId',
            label: 'Aplicativo',
            kind: 'select',
            optionsSource: '/api/installed-apps',
            required: true,
          ),
        ],
      );

      Map<String, String> current = {};
      String? suggestedLabel;
      String? suggestedIcon;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SchemaActionForm(
              schema: schema,
              initial: const {'appId': 'installed:missing-id'},
              onChanged: (v) => current = v,
              suggestLabel: (l) => suggestedLabel = l,
              suggestIcon: (i) => suggestedIcon = i,
              client: client,
            ),
          ),
        ),
      );
      await tester.pump();

      // While still loading, do not prematurely say "App não encontrado".
      expect(find.text('Carregando aplicativos...'), findsOneWidget);
      expect(find.text('App não encontrado'), findsNothing);

      // Complete load without 'installed:missing-id'.
      completer.complete([
        const FieldOption(
          'installed:win-1',
          'Bloco de Notas — Win32',
          iconBase64: _tinyPngBase64,
        ),
        const FieldOption('installed:store-1', 'Calculadora — Microsoft Store'),
      ]);
      await tester.pumpAndSettle();

      expect(find.text('App não encontrado'), findsOneWidget);
      expect(find.text('Trocar aplicativo'), findsOneWidget);

      await tester.tap(find.text('Trocar aplicativo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bloco de Notas — Win32'));
      await tester.pumpAndSettle();

      expect(current['appId'], 'installed:win-1');
      expect(suggestedLabel, 'Bloco de Notas');
      expect(suggestedIcon, _tinyPngBase64);
      expect(client.launchCalled, isFalse);

      // Legacy appId stays preserved.
      final legacyClient = _FakePickerClient(appsPayload: const []);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SchemaActionForm(
              key: const ValueKey('legacy'),
              schema: schema,
              initial: const {'appId': 'obsidian'},
              onChanged: (v) => current = v,
              client: legacyClient,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('App autorizado salvo: obsidian'), findsOneWidget);
      expect(current['appId'], 'obsidian');
    },
  );

  const installedSchema = ActionSchema(
    type: 'catalog_app',
    title: 'Abrir app',
    fields: [
      ActionField(
        key: 'appId',
        label: 'Aplicativo',
        kind: 'select',
        optionsSource: '/api/installed-apps',
      ),
    ],
  );

  Future<void> pumpForm(
    WidgetTester tester,
    CommandClient client, {
    ActionSchema schema = installedSchema,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SchemaActionForm(
            key: UniqueKey(),
            schema: schema,
            initial: const {},
            onChanged: (_) {},
            client: client,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const empty = 'O PC não encontrou nenhum aplicativo instalado.';
  const denied = 'O PC não autorizou o acesso. Pareie o celular novamente.';
  const outdated =
      'Este PC não oferece a lista de apps instalados. Confira a conexão e atualize o Command no Windows.';
  const offline = 'Não foi possível conectar ao PC.';

  testWidgets('403, 404, offline and empty catalog have distinct messages', (
    tester,
  ) async {
    for (final (status, message) in [
      (401, denied),
      (403, denied),
      (404, outdated),
      (null, offline),
      (200, empty),
    ]) {
      await pumpForm(tester, _StatusClient(status));
      for (final other in {denied, outdated, offline, empty}) {
        expect(
          find.text(other),
          other == message ? findsOneWidget : findsNothing,
          reason: '$status',
        );
      }
    }
  });

  testWidgets('PC without the installed apps schema asks for an update', (
    tester,
  ) async {
    await pumpForm(
      tester,
      _StatusClient(200),
      schema: fallbackActionCatalog.first,
    );
    expect(find.text(outdated), findsOneWidget);
  });

  testWidgets('403 on refresh inside the dialog is not an empty catalog', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final client = _StatusClient(
      200,
      apps: [
        {'value': 'installed:a', 'label': 'App A — Win32'},
      ],
    );
    await pumpForm(tester, client);
    await tester.tap(find.text('Selecionar aplicativo'));
    await tester.pumpAndSettle();
    client.status = 403;
    await tester.tap(find.byTooltip('Atualizar aplicativos'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(denied),
      ),
      findsOneWidget,
    );
    expect(find.text('Nenhum aplicativo encontrado'), findsNothing);
  });

  testWidgets('switching PC reloads the catalog and keeps favorites apart', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final client = _StatusClient(
      200,
      apps: [
        {'value': 'installed:a', 'label': 'App A — Win32'},
      ],
    );
    await pumpForm(tester, client);
    await tester.tap(find.text('Selecionar aplicativo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Adicionar aos favoritos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();

    client.setBaseUrl('http://other.invalid');
    client.apps = [
      {'value': 'installed:a', 'label': 'App A — Win32'},
      {'value': 'installed:b', 'label': 'App B — Win32'},
    ];
    await pumpForm(tester, client);
    await tester.tap(find.text('Selecionar aplicativo'));
    await tester.pumpAndSettle();
    expect(find.text('App B — Win32'), findsOneWidget);
    expect(find.text('Favoritos'), findsNothing);
  });

  testWidgets(
    'search input exposes persistent localized label and clear button announces clear-search tooltip instead of Fechar',
    (tester) async {
      final handle = tester.ensureSemantics();
      addTearDown(() => AppLanguage.choice.value = 'auto');
      AppLanguage.choice.value = 'en';
      SharedPreferences.setMockInitialValues({});

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showDialog<FieldOption>(
                      context: context,
                      builder: (_) => const InstalledAppPickerDialog(
                        apps: apps,
                        translate: tr,
                      ),
                    );
                  },
                  child: const Text('Open picker'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open picker'));
        await tester.pumpAndSettle();

        expect(find.byType(LabeledTextField), findsOneWidget);
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.decoration?.labelText, 'Search apps');

        await tester.enterText(find.byType(TextField), 'Notepad');
        await tester.pumpAndSettle();

        final editable = find.descendant(
          of: find.byType(LabeledTextField),
          matching: find.byType(EditableText),
        );
        final searchSemantics = tester.getSemantics(editable);
        expect(searchSemantics.label, contains('Search apps'));
        expect(searchSemantics.flagsCollection.isTextField, isTrue);

        // Clear button uses AccessibleIconButton with Clear search tooltip, not Close/Fechar.
        final clearButton = find.ancestor(
          of: find.byIcon(Icons.clear),
          matching: find.byType(AccessibleIconButton),
        );
        expect(clearButton, findsOneWidget);
        expect(find.byTooltip('Clear search'), findsOneWidget);
        expect(find.byTooltip('Close'), findsNothing);
        expect(find.byTooltip('Fechar'), findsNothing);
        expect(
          tester.getSemantics(clearButton).label,
          contains('Clear search'),
        );

        await tester.tap(clearButton);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller?.text,
          isEmpty,
        );
      } finally {
        handle.dispose();
      }
    },
  );
}

class _StatusClient extends CommandClient {
  int? status;
  List<Map<String, dynamic>> apps;

  _StatusClient(this.status, {this.apps = const []})
    : super(baseUrl: 'http://example.invalid');

  @override
  Future<List<FieldOption>> getActionOptions(String optionsSource) async {
    if (optionsSource != '/api/installed-apps' || status == 200) {
      return apps
          .map(
            (e) => FieldOption(
              e['value']?.toString() ?? '',
              e['label']?.toString() ?? '',
              iconBase64: e['iconBase64']?.toString(),
            ),
          )
          .toList();
    }
    final request = RequestOptions(path: optionsSource);
    throw DioException(
      requestOptions: request,
      response: status == null
          ? null
          : Response(requestOptions: request, statusCode: status),
    );
  }

  @override
  Future<List<FieldOption>> refreshInstalledApps() =>
      getActionOptions('/api/installed-apps');
}
