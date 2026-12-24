import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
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
  Future<List<DeckProfile>> Function()? onGetProfiles;

  @override
  Future<List<DeckProfile>> getProfiles() async =>
      onGetProfiles != null ? await onGetProfiles!() : [profile];

  List<ActionSchema> schema = [];
  DeckProfile? saved;
  final List<({String profileId, String buttonId, String gesture})> presses =
      [];

  @override
  Future<List<ActionSchema>> getActionSchema() async => schema;

  @override
  Future<void> pressButton(
    String profileId,
    String buttonId, {
    String gesture = 'tap',
    bool confirmed = false,
  }) async {
    presses.add((profileId: profileId, buttonId: buttonId, gesture: gesture));
  }

  @override
  Future<List<FieldOption>> getActionOptions(String optionsSource) async =>
      optionsSource == '/api/installed-apps'
      ? const [FieldOption('installed:fake', 'Editor Fictício — Win32')]
      : const [];

  @override
  Future<DeckProfile> saveProfile(DeckProfile next) async => saved = next;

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

  testWidgets('celular escolhe um app do PC, salva e reabre o editor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A fonte de teste é bem mais larga que a real; sem isto o rodapé do painel estoura.
    tester.platformDispatcher.textScaleFactorTestValue = 0.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({});
    final client = _DeckClient()
      ..schema = const [
        ActionSchema(
          type: 'catalog_app',
          title: 'Abrir app',
          category: 'Sistema',
          fields: [
            ActionField(
              key: 'appId',
              label: 'Aplicativo',
              kind: 'select',
              optionsSource: '/api/installed-apps',
            ),
          ],
        ),
      ];
    GetIt.I.registerSingleton<CommandClient>(client);
    GetIt.I.registerSingleton<SignalRService>(SignalRService());
    addTearDown(GetIt.I.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
      ),
    );
    await tester.pumpAndSettle();
    await ActionCatalog.instance.load(force: true);
    await tester.tap(find.byTooltip('Editar botões'));
    await tester.pumpAndSettle();

    Future<void> openEditor(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Editar botão'));
      await tester.pumpAndSettle();
    }

    await openEditor('Teste');
    await tester.tap(find.text('Nenhuma').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir app').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Selecionar aplicativo'));
    await tester.tap(find.text('Selecionar aplicativo'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.byType(TextField),
      ),
      'ficticio',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editor Fictício — Win32'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();

    final button = client.saved!.buttons.single;
    expect(button.action!.type, 'catalog_app');
    expect(button.action!.parameters, {'appId': 'installed:fake'});

    client.profile = client.saved!;
    await openEditor(button.label!);
    expect(find.text('Editor Fictício — Win32'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
  });

  testWidgets(
    'botão com doubleTapAction aciona via Shift+Enter, CustomSemanticsAction e menu de toque único sem atrasar botões simples',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final semantics = tester.ensureSemantics();
      final client = _DeckClient()
        ..profile = DeckProfile(
          id: 'deck',
          revision: 'initial',
          rows: 2,
          columns: 2,
          useCustomGrid: true,
          buttons: [
            DeckButton(
              id: 'b-double',
              row: 0,
              column: 0,
              label: 'Mídia',
              action: DeckAction(
                type: 'media',
                parameters: {'command': 'playpause'},
              ),
              doubleTapAction: DeckAction(
                type: 'media',
                parameters: {'command': 'next'},
              ),
            ),
            DeckButton(
              id: 'b-single',
              row: 0,
              column: 1,
              label: 'Simples',
              action: DeckAction(
                type: 'media',
                parameters: {'command': 'previous'},
              ),
            ),
          ],
        );
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(SignalRService());
      addTearDown(GetIt.I.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      final doubleSurface = find.ancestor(
        of: find.text('Mídia'),
        matching: find.byType(AccessibleSurface),
      );
      final singleSurface = find.ancestor(
        of: find.text('Simples'),
        matching: find.byType(AccessibleSurface),
      );
      expect(doubleSurface, findsOneWidget);
      expect(singleSurface, findsOneWidget);

      // Button without doubleTapAction must NOT register GestureDetector.onDoubleTap.
      final singleDetector = tester.widget<GestureDetector>(
        find.descendant(
          of: singleSurface,
          matching: find.byType(GestureDetector),
        ),
      );
      expect(singleDetector.onDoubleTap, isNull);

      // Button with doubleTapAction registers onDoubleTap inside AccessibleSurface (no outer wrapper).
      final doubleDetector = tester.widget<GestureDetector>(
        find.descendant(
          of: doubleSurface,
          matching: find.byType(GestureDetector),
        ),
      );
      expect(doubleDetector.onDoubleTap, isNotNull);

      // 1) Shift+Enter on focused tile runs doubleTapAction.
      final doubleFocus = Focus.of(
        tester.element(
          find
              .descendant(
                of: doubleSurface,
                matching: find.byType(GestureDetector),
              )
              .first,
        ),
      );
      doubleFocus.requestFocus();
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(client.presses, hasLength(1));
      expect(client.presses.last.buttonId, 'b-double');
      expect(client.presses.last.gesture, 'doubleTap');

      // 2) Semantic CustomSemanticsAction runs doubleTapAction.
      final semNode = tester.getSemantics(doubleSurface);
      final customIds = semNode.getSemanticsData().customSemanticsActionIds;
      expect(customIds, isNotNull);
      final doubleTapActionId = customIds!.firstWhere(
        (id) =>
            CustomSemanticsAction.getAction(id)?.label ==
            'Executar ação de toque duplo',
      );
      semNode.owner!.performAction(
        semNode.id,
        SemanticsAction.customAction,
        doubleTapActionId,
      );
      await tester.pumpAndSettle();
      expect(client.presses, hasLength(2));
      expect(client.presses.last.gesture, 'doubleTap');

      // 3) Single-pointer context menu via long press exposes doubleTapAction item.
      await tester.longPress(find.text('Mídia'));
      await tester.pumpAndSettle();
      final menuItem = find.byKey(
        const ValueKey('button_menu_double_tap_action'),
      );
      expect(menuItem, findsOneWidget);
      await tester.tap(menuItem);
      await tester.pumpAndSettle();
      expect(client.presses, hasLength(3));
      expect(client.presses.last.gesture, 'doubleTap');

      semantics.dispose();
    },
  );

  testWidgets(
    'cold start pendente exibe spinner dentro do Scaffold sem piscar estado vazio',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final completer = Completer<List<DeckProfile>>();
      final client = _DeckClient()..onGetProfiles = () => completer.future;
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(SignalRService());
      addTearDown(GetIt.I.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );

      // Frame inicial (antes mesmo do _loadCache concluir): loading ativo, sem estado vazio.
      expect(find.byType(Scaffold), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(FullscreenFab), findsOneWidget);
      expect(find.byKey(const ValueKey('deck_skeleton_grid')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Nenhum perfil encontrado'), findsNothing);

      // Após resolver o cache vazio, enquanto getProfiles() segue pendente.
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('deck_skeleton_grid')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Nenhum perfil encontrado'), findsNothing);
      final editButtonWhileLoading = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.edit),
          matching: find.byType(IconButton),
        ),
      );
      expect(editButtonWhileLoading.onPressed, isNull);

      // Ao concluir o carregamento, o deck aparece e o botão de edição é habilitado.
      completer.complete([client.profile]);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('deck_skeleton_grid')), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Teste'), findsOneWidget);
      final editButtonLoaded = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.edit),
          matching: find.byType(IconButton),
        ),
      );
      expect(editButtonLoaded.onPressed, isNotNull);
    },
  );

  testWidgets(
    'estado sem perfis renderiza dentro do Scaffold com ações ativas e recuperação',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      var returnEmpty = true;
      final client = _DeckClient()
        ..onGetProfiles = () async => returnEmpty
            ? const []
            : [
                DeckProfile(
                  id: 'deck',
                  revision: 'initial',
                  rows: 2,
                  columns: 2,
                  useCustomGrid: true,
                  buttons: [
                    DeckButton(id: 'x', row: 0, column: 0, label: 'Recuperado'),
                  ],
                ),
              ];
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(SignalRService());
      addTearDown(GetIt.I.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Scaffold), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(FullscreenFab), findsOneWidget);
      expect(find.byIcon(Icons.grid_off), findsOneWidget);
      expect(find.text('Nenhum perfil encontrado'), findsOneWidget);
      expect(find.text('Atualizar'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Ações de recuperação permanecem acessíveis no AppBar.
      expect(find.byTooltip('Gerenciar perfis'), findsOneWidget);
      expect(find.byTooltip('Perfil'), findsOneWidget);
      expect(find.byTooltip('Configurações'), findsOneWidget);

      // Edição de botões fica desabilitada sem perfil ativo (sem banner inerte).
      final editButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.edit),
          matching: find.byType(IconButton),
        ),
      );
      expect(editButton.onPressed, isNull);
      await tester.tap(find.byTooltip('Editar botões'));
      await tester.pump();
      expect(
        find.text('Modo de edição: toque num botão para editar'),
        findsNothing,
      );

      // Botão Atualizar recarrega e exibe o perfil recuperado.
      returnEmpty = false;
      await tester.tap(find.text('Atualizar'));
      await tester.pumpAndSettle();
      expect(find.text('Nenhum perfil encontrado'), findsNothing);
      expect(find.text('Recuperado'), findsOneWidget);
    },
  );

  testWidgets(
    'modo deckOnly em tela cheia mantém FullscreenFab visível no loading e no estado vazio',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final completer = Completer<List<DeckProfile>>();
      final client = _DeckClient()..onGetProfiles = () => completer.future;
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(SignalRService());
      addTearDown(GetIt.I.reset);

      var isFullscreen = true;
      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/config': (_) =>
                const Scaffold(body: Text('Tela de Configurações')),
          },
          home: StatefulBuilder(
            builder: (context, setState) => StreamDeckPage(
              isFullscreen: isFullscreen,
              onToggleFullscreen: () =>
                  setState(() => isFullscreen = !isFullscreen),
            ),
          ),
        ),
      );
      await tester.pump();

      // Durante loading em tela cheia: sem AppBar, mas FullscreenFab acessível.
      expect(find.byKey(const ValueKey('deck_skeleton_grid')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(AppBar), findsNothing);
      expect(find.byTooltip('Sair de tela cheia'), findsOneWidget);

      // Tocar no FullscreenFab revela o AppBar durante o loading.
      await tester.tap(find.byTooltip('Sair de tela cheia'));
      await tester.pump();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byTooltip('Configurações'), findsOneWidget);

      // Volta para tela cheia antes de resolver como lista vazia.
      await tester.tap(find.byTooltip('Entrar em tela cheia'));
      await tester.pump();
      expect(find.byType(AppBar), findsNothing);

      completer.complete(const []);
      await tester.pumpAndSettle();

      // Estado vazio em tela cheia: FullscreenFab continua visível e destrava o menu.
      expect(find.text('Nenhum perfil encontrado'), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      expect(find.byTooltip('Sair de tela cheia'), findsOneWidget);

      await tester.tap(find.byTooltip('Sair de tela cheia'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);

      await tester.tap(find.byTooltip('Configurações'));
      await tester.pumpAndSettle();
      expect(find.text('Tela de Configurações'), findsOneWidget);
    },
  );

  testWidgets(
    'preserva dica de deck vazio com perfil sem botões e banner de erro offline sem cache',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final emptyButtonsProfile = DeckProfile(
        id: 'empty-deck',
        revision: 'r1',
        rows: 2,
        columns: 2,
        useCustomGrid: true,
        buttons: const [],
      );
      final client = _DeckClient()
        ..onGetProfiles = () async => [emptyButtonsProfile];
      GetIt.I.registerSingleton<CommandClient>(client);
      GetIt.I.registerSingleton<SignalRService>(SignalRService());
      addTearDown(GetIt.I.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Seu deck está vazio'), findsOneWidget);
      expect(find.text('Nenhum perfil encontrado'), findsNothing);

      // Agora testa erro de rede sem perfis em cache em uma nova instância.
      client.onGetProfiles = () async => throw Exception('offline');
      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(
            key: const ValueKey('error-case'),
            isFullscreen: false,
            onToggleFullscreen: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Scaffold), findsOneWidget);
      expect(find.byType(FullscreenFab), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('deck_error_banner')),
          matching: find.byIcon(Icons.wifi_off),
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.refresh), findsOneWidget);
      expect(find.text('Nenhum perfil encontrado'), findsNothing);
    },
  );
}
