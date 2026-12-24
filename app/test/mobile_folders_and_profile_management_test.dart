import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/layout/grid_placement.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:command/src/stream_deck/widgets/profile_manager_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDeckClient extends CommandClient {
  _FakeDeckClient(this.profiles) : super(baseUrl: 'http://example.invalid');

  List<DeckProfile> profiles;
  List<ActionSchema> schema = [];
  final List<DeckProfile> savedProfiles = [];
  final List<String> deletedProfileIds = [];
  final List<List<String>> reorderCalls = [];
  Completer<void>? reorderGate;

  @override
  Future<List<DeckProfile>> getProfiles() async => List.of(profiles);

  @override
  Future<List<ActionSchema>> getActionSchema() async => schema;

  @override
  Future<List<FieldOption>> getActionOptions(String optionsSource) async =>
      const [];

  @override
  Future<List<FieldOption>> getSystemApps() async => const [];

  @override
  Future<void> saveLayout(int rows, int columns) async {}

  @override
  Future<DeckProfile> saveProfile(DeckProfile profile) async {
    savedProfiles.add(profile);
    final saved = DeckProfile(
      id: profile.id,
      revision: 'rev_${savedProfiles.length}',
      name: profile.name,
      rows: profile.rows,
      columns: profile.columns,
      useCustomGrid: profile.useCustomGrid,
      backgroundColor: profile.backgroundColor,
      backgroundColorEnd: profile.backgroundColorEnd,
      backgroundImageBase64: profile.backgroundImageBase64,
      gap: profile.gap,
      margin: profile.margin,
      isDefault: profile.isDefault,
      isFolder: profile.isFolder,
      buttons: profile.buttons,
      autoSwitchApps: profile.autoSwitchApps,
    );
    final idx = profiles.indexWhere((p) => p.id == profile.id);
    if (idx >= 0) {
      profiles[idx] = saved;
    } else {
      profiles.add(saved);
    }
    return saved;
  }

  @override
  Future<void> deleteProfile(String id) async {
    deletedProfileIds.add(id);
    profiles.removeWhere((p) => p.id == id);
  }

  @override
  Future<List<DeckProfile>> reorderProfiles(List<String> profileIds) async {
    reorderCalls.add(List.of(profileIds));
    if (reorderGate != null) {
      await reorderGate!.future;
    }
    final byId = {for (final p in profiles) p.id: p};
    profiles = [for (final id in profileIds) byId[id]!];
    return List.of(profiles);
  }
}

void _setupServices(_FakeDeckClient client) {
  SharedPreferences.setMockInitialValues({});
  GetIt.I.registerSingleton<CommandClient>(client);
  GetIt.I.registerSingleton<SignalRService>(SignalRService());
}

void main() {
  group('DeckProfile isFolder serialization', () {
    test('legacy JSON without isFolder defaults to false', () {
      final legacy = DeckProfile.fromJson({
        'id': 'legacy-1',
        'name': 'Main',
        'rows': 3,
        'columns': 4,
        'buttons': [],
      });
      expect(legacy.isFolder, isFalse);
      expect(legacy.toJson()['isFolder'], isFalse);
    });

    test('isFolder true round-trips through JSON and copyWith', () {
      final folder = DeckProfile.fromJson({
        'id': 'folder-1',
        'name': 'Media',
        'isFolder': true,
        'rows': 3,
        'columns': 4,
        'buttons': [],
      });
      expect(folder.isFolder, isTrue);
      expect(folder.toJson()['isFolder'], isTrue);
      expect(folder.copyWith(isFolder: false).isFolder, isFalse);
    });
  });

  group('canSwapButtons footprint validation', () {
    DeckButton btn(String id, int r, int c, {int rs = 1, int cs = 1}) =>
        DeckButton(id: id, row: r, column: c, rowSpan: rs, columnSpan: cs);

    test('allows compatible 1x1 and multi-span swaps', () {
      final a = btn('a', 0, 0, cs: 2);
      final b = btn('b', 1, 0);
      expect(
        canSwapButtons(
          buttons: [a, b],
          dragged: a,
          target: b,
          maxRows: 3,
          maxColumns: 3,
        ),
        isTrue,
      );
    });

    test(
      'rejects self swap, out-of-bounds, self-overlap, and neighbor collision',
      () {
        final wide = btn('wide', 0, 0, cs: 2);
        final rightEdge = btn('edge', 0, 2);
        expect(
          canSwapButtons(
            buttons: [wide, rightEdge],
            dragged: wide,
            target: rightEdge,
            maxRows: 3,
            maxColumns: 3,
          ),
          isFalse,
        );

        // Self-overlap: 1x1 at (0,0) swapped with 2x1 at (0,1)
        final small = btn('s', 0, 0);
        final adjacentWide = btn('w', 0, 1, cs: 2);
        expect(
          canSwapButtons(
            buttons: [small, adjacentWide],
            dragged: small,
            target: adjacentWide,
            maxRows: 3,
            maxColumns: 4,
          ),
          isFalse,
        );

        // Neighbor collision: wide (2x1) at (0,0) swapped with (1,0) when blocker is at (1,1)
        final target = btn('t', 1, 0);
        final blocker = btn('blk', 1, 1);
        expect(
          canSwapButtons(
            buttons: [wide, target, blocker],
            dragged: wide,
            target: target,
            maxRows: 3,
            maxColumns: 3,
          ),
          isFalse,
        );

        // Self swap
        expect(
          canSwapButtons(
            buttons: [small],
            dragged: small,
            target: small,
            maxRows: 3,
            maxColumns: 3,
          ),
          isFalse,
        );
      },
    );
  });

  testWidgets(
    'mobile ButtonEditorDialog populates open_profile dropdown excluding active profile',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 0.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final client =
          _FakeDeckClient([
              DeckProfile(
                id: 'main',
                revision: 'r1',
                name: 'Principal',
                rows: 2,
                columns: 2,
                useCustomGrid: true,
                buttons: [
                  DeckButton(id: 'b1', row: 0, column: 0, label: 'Abrir'),
                ],
              ),
              DeckProfile(
                id: 'media',
                revision: 'r2',
                name: 'Mídia',
                isFolder: true,
                rows: 2,
                columns: 2,
                useCustomGrid: true,
              ),
              DeckProfile(
                id: 'games',
                revision: 'r3',
                name: 'Jogos',
                rows: 2,
                columns: 2,
                useCustomGrid: true,
              ),
            ])
            ..schema = const [
              ActionSchema(
                type: 'open_profile',
                title: 'Abrir pasta',
                category: 'Deck',
                editor: 'open_profile',
                fields: [],
              ),
            ];
      _setupServices(client);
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
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Editar botão'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Nenhuma').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir pasta').last);
      await tester.pumpAndSettle();

      // Open the target profile/folder dropdown
      await tester.tap(find.text('Abrir pasta/perfil'));
      await tester.pumpAndSettle();

      // Active profile 'Principal' is excluded; 'Mídia' and 'Jogos' are present.
      expect(find.text('Mídia'), findsWidgets);
      expect(find.text('Jogos'), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(DropdownMenuItem<String>),
          matching: find.text('Principal'),
        ),
        findsNothing,
      );

      await tester.tap(find.text('Mídia').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salvar'));
      await tester.pumpAndSettle();

      final saved = client.savedProfiles.last;
      expect(saved.buttons.single.action?.type, 'open_profile');
      expect(saved.buttons.single.action?.parameters, {'profileId': 'media'});
    },
  );

  testWidgets(
    'folders are excluded from top-level PageView swiping but open via open_profile and profile manager',
    (tester) async {
      final client = _FakeDeckClient([
        DeckProfile(
          id: 'main',
          revision: 'r1',
          name: 'Principal',
          rows: 2,
          columns: 2,
          useCustomGrid: true,
          buttons: [
            DeckButton(
              id: 'open_media',
              row: 0,
              column: 0,
              label: 'Ir Mídia',
              action: DeckAction(
                type: 'open_profile',
                parameters: {'profileId': 'media'},
              ),
            ),
          ],
        ),
        DeckProfile(
          id: 'media',
          revision: 'r2',
          name: 'Mídia',
          isFolder: true,
          rows: 2,
          columns: 2,
          useCustomGrid: true,
          buttons: [DeckButton(id: 'play', row: 0, column: 0, label: 'Play')],
        ),
        DeckProfile(
          id: 'games',
          revision: 'r3',
          name: 'Jogos',
          rows: 2,
          columns: 2,
          useCustomGrid: true,
          buttons: [DeckButton(id: 'steam', row: 0, column: 0, label: 'Steam')],
        ),
      ]);
      _setupServices(client);
      addTearDown(GetIt.I.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      // Starts on 'Principal'; swiping left goes directly to 'Jogos' (skips 'Mídia' folder)
      expect(find.text('Principal'), findsOneWidget);
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Jogos'), findsOneWidget);
      expect(find.text('Steam'), findsOneWidget);

      // Swipe back to 'Principal' and tap open_profile folder button
      await tester.drag(find.byType(PageView), const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Principal'), findsOneWidget);

      await tester.tap(find.text('Ir Mídia'));
      await tester.pumpAndSettle();
      expect(find.text('Mídia'), findsOneWidget);
      expect(find.text('Play'), findsOneWidget);
      expect(find.byTooltip('Voltar'), findsOneWidget);

      // Tap back in AppBar returns to 'Principal'
      await tester.tap(find.byTooltip('Voltar'));
      await tester.pumpAndSettle();
      expect(find.text('Principal'), findsOneWidget);
    },
  );

  testWidgets(
    'mobile profile manager creates folders, deletes with confirmation, protects last profile, and reorders',
    (tester) async {
      final client = _FakeDeckClient([
        DeckProfile(
          id: 'p1',
          revision: 'r1',
          name: 'Principal',
          rows: 2,
          columns: 2,
          useCustomGrid: true,
        ),
        DeckProfile(
          id: 'p2',
          revision: 'r2',
          name: 'Jogos',
          rows: 2,
          columns: 2,
          useCustomGrid: true,
        ),
        DeckProfile(
          id: 'f1',
          revision: 'r3',
          name: 'Mídia',
          isFolder: true,
          rows: 2,
          columns: 2,
          useCustomGrid: true,
        ),
      ]);
      _setupServices(client);
      addTearDown(GetIt.I.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      // Open profile manager sheet
      await tester.tap(find.byTooltip('Gerenciar perfis'));
      await tester.pumpAndSettle();
      expect(find.text('Perfis e pastas'), findsOneWidget);
      expect(find.text('Perfis principais'), findsOneWidget);
      expect(find.text('Pastas'), findsOneWidget);

      // Create a new folder
      await tester.tap(find.text('Novo perfil'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Stream');
      await tester.tap(find.text('Criar como pasta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Criar'));
      await tester.pumpAndSettle();

      expect(client.savedProfiles.last.name, 'Stream');
      expect(client.savedProfiles.last.isFolder, isTrue);
      expect(find.text('Stream'), findsOneWidget);

      // Reorder top-level profiles via ReorderableListView callback
      final reorderable = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      reorderable.onReorderItem?.call(1, 0);
      await tester.pumpAndSettle();
      expect(client.reorderCalls.last.take(2).toList(), ['p2', 'p1']);

      // Delete 'Jogos' (now first top-level) with confirmation
      final jogosTile = find.ancestor(
        of: find.text('Jogos'),
        matching: find.byType(ListTile),
      );
      await tester.tap(
        find.descendant(
          of: jogosTile,
          matching: find.byIcon(Icons.delete_outline),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Excluir perfil?'), findsOneWidget);
      await tester.tap(find.text('Excluir'));
      await tester.pumpAndSettle();

      expect(client.deletedProfileIds, contains('p2'));

      // Now only 1 top-level profile ('Principal') remains -> its delete button is disabled
      // and reorder controls are hidden.
      expect(find.byIcon(Icons.arrow_upward), findsNothing);
      expect(find.byIcon(Icons.arrow_downward), findsNothing);
      final principalTile = find.ancestor(
        of: find.text('Principal').last,
        matching: find.byType(ListTile),
      );
      final deleteBtn = tester.widget<IconButton>(
        find.descendant(of: principalTile, matching: find.byType(IconButton)),
      );
      expect(deleteBtn.onPressed, isNull);
    },
  );

  testWidgets(
    'mobile profile manager exposes accessible reorder buttons, drag handle semantics, loading guard, and heading semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final client = _FakeDeckClient([
          DeckProfile(
            id: 'p1',
            revision: 'r1',
            name: 'Principal',
            rows: 2,
            columns: 2,
            useCustomGrid: true,
          ),
          DeckProfile(
            id: 'p2',
            revision: 'r2',
            name: 'Jogos',
            rows: 2,
            columns: 2,
            useCustomGrid: true,
          ),
          DeckProfile(
            id: 'p3',
            revision: 'r3',
            name: 'Trabalho',
            rows: 2,
            columns: 2,
            useCustomGrid: true,
          ),
          DeckProfile(
            id: 'f1',
            revision: 'r4',
            name: 'Mídia',
            isFolder: true,
            rows: 2,
            columns: 2,
            useCustomGrid: true,
          ),
        ]);
        _setupServices(client);
        addTearDown(GetIt.I.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: StreamDeckPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Gerenciar perfis'));
        await tester.pumpAndSettle();

        // Sheet title and section headings expose isHeader and headingLevel semantics
        final sheetHeaderNode = tester.getSemantics(
          find.text('Perfis e pastas'),
        );
        expect(
          sheetHeaderNode,
          matchesSemantics(label: 'Perfis e pastas', isHeader: true),
        );
        expect(sheetHeaderNode.getSemanticsData().headingLevel, 2);

        final mainProfilesHeaderNode = tester.getSemantics(
          find.text('Perfis principais'),
        );
        expect(
          mainProfilesHeaderNode,
          matchesSemantics(label: 'Perfis principais', isHeader: true),
        );
        expect(mainProfilesHeaderNode.getSemanticsData().headingLevel, 3);

        final foldersHeaderNode = tester.getSemantics(find.text('Pastas'));
        expect(
          foldersHeaderNode,
          matchesSemantics(label: 'Pastas', isHeader: true),
        );
        expect(foldersHeaderNode.getSemanticsData().headingLevel, 3);

        // Drag handles expose profile-specific tooltip and semantic labels and are enabled
        for (final name in ['Principal', 'Jogos', 'Trabalho']) {
          final expectedDragLabel = 'Arrastar $name para reordenar';
          expect(find.byTooltip(expectedDragLabel), findsOneWidget);
          expect(
            find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.label == expectedDragLabel,
            ),
            findsOneWidget,
          );
          expect(
            tester.getSemantics(find.byTooltip(expectedDragLabel)).label,
            contains(expectedDragLabel),
          );
        }
        for (final listener in tester.widgetList<ReorderableDragStartListener>(
          find.byType(ReorderableDragStartListener),
        )) {
          expect(listener.enabled, isTrue);
        }

        // Boundary disabled states: first cannot move up, last cannot move down
        AccessibleIconButton findMoveButton(String tooltip) =>
            tester.widget<AccessibleIconButton>(
              find.byWidgetPredicate(
                (w) => w is AccessibleIconButton && w.tooltip == tooltip,
              ),
            );

        expect(findMoveButton('Mover Principal para cima').onPressed, isNull);
        expect(
          findMoveButton('Mover Principal para baixo').onPressed,
          isNotNull,
        );
        expect(findMoveButton('Mover Jogos para cima').onPressed, isNotNull);
        expect(findMoveButton('Mover Jogos para baixo').onPressed, isNotNull);
        expect(findMoveButton('Mover Trabalho para cima').onPressed, isNotNull);
        expect(findMoveButton('Mover Trabalho para baixo').onPressed, isNull);

        // Move 'Principal' down -> [p2, p1, p3, f1]
        await tester.tap(find.byTooltip('Mover Principal para baixo'));
        await tester.pumpAndSettle();
        expect(client.reorderCalls.last, ['p2', 'p1', 'p3', 'f1']);

        // Move 'Trabalho' up -> [p2, p3, p1, f1]
        await tester.tap(find.byTooltip('Mover Trabalho para cima'));
        await tester.pumpAndSettle();
        expect(client.reorderCalls.last, ['p2', 'p3', 'p1', 'f1']);

        // While a reorder request is in flight (isLoading == true), move buttons and drag handles are disabled
        client.reorderGate = Completer<void>();
        await tester.tap(find.byTooltip('Mover Jogos para baixo'));
        await tester.pump();

        for (final btn in tester.widgetList<AccessibleIconButton>(
          find.descendant(
            of: find.byType(ReorderableListView),
            matching: find.byType(AccessibleIconButton),
          ),
        )) {
          expect(btn.onPressed, isNull);
        }
        for (final listener in tester.widgetList<ReorderableDragStartListener>(
          find.byType(ReorderableDragStartListener),
        )) {
          expect(listener.enabled, isFalse);
        }

        client.reorderGate!.complete();
        client.reorderGate = null;
        await tester.pumpAndSettle();

        expect(client.reorderCalls.last, ['p3', 'p2', 'p1', 'f1']);
        expect(
          findMoveButton('Mover Trabalho para baixo').onPressed,
          isNotNull,
        );
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'mobile edit mode swaps occupied tiles of compatible size and rejects incompatible spans',
    (tester) async {
      final client = _FakeDeckClient([
        DeckProfile(
          id: 'deck',
          revision: 'r1',
          name: 'Deck',
          rows: 2,
          columns: 3,
          useCustomGrid: true,
          buttons: [
            DeckButton(id: 'a', row: 0, column: 0, label: 'BtnA'),
            DeckButton(id: 'b', row: 0, column: 1, label: 'BtnB'),
            DeckButton(
              id: 'wide',
              row: 1,
              column: 0,
              columnSpan: 2,
              label: 'Wide',
            ),
            DeckButton(id: 'edge', row: 1, column: 2, label: 'Edge'),
          ],
        ),
      ]);
      _setupServices(client);
      addTearDown(GetIt.I.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: StreamDeckPage(isFullscreen: false, onToggleFullscreen: () {}),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Editar botões'));
      await tester.pumpAndSettle();

      // 1. Incompatible swap: drag 'Wide' (2x1 at 1,0) over 'Edge' (1x1 at 1,2) in 3-col grid
      final wideHandle = find.descendant(
        of: find
            .ancestor(of: find.text('Wide'), matching: find.byType(Stack))
            .first,
        matching: find.byIcon(Icons.drag_indicator),
      );
      final edgeCenter = tester.getCenter(find.text('Edge'));
      final badDrag = await tester.startGesture(tester.getCenter(wideHandle));
      await tester.pump(const Duration(milliseconds: 600));
      await badDrag.moveTo(edgeCenter);
      await tester.pump();
      expect(find.byKey(const ValueKey('swap_reject_edge')), findsOneWidget);
      await badDrag.up();
      await tester.pumpAndSettle();
      expect(client.savedProfiles, isEmpty);

      // 2. Compatible swap: drag 'BtnA' (1x1 at 0,0) onto 'BtnB' (1x1 at 0,1)
      final aHandle = find.descendant(
        of: find
            .ancestor(of: find.text('BtnA'), matching: find.byType(Stack))
            .first,
        matching: find.byIcon(Icons.drag_indicator),
      );
      final bCenter = tester.getCenter(find.text('BtnB'));
      final goodDrag = await tester.startGesture(tester.getCenter(aHandle));
      await tester.pump(const Duration(milliseconds: 600));
      await goodDrag.moveTo(bCenter);
      await tester.pump();
      expect(find.byKey(const ValueKey('swap_accept_b')), findsOneWidget);
      await goodDrag.up();
      await tester.pumpAndSettle();

      expect(client.savedProfiles, hasLength(1));
      final swappedButtons = client.savedProfiles.single.buttons;
      final newA = swappedButtons.firstWhere((b) => b.id == 'a');
      final newB = swappedButtons.firstWhere((b) => b.id == 'b');
      expect((newA.row, newA.column), (0, 1));
      expect((newB.row, newB.column), (0, 0));
      expect(find.text('Botões trocados.'), findsOneWidget);
    },
  );

  testWidgets(
    'ProfileManagerSheet provides keyboard move-up/down buttons, boundary/loading disablement, and heading semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final client = _FakeDeckClient([
          DeckProfile(
            id: 'p1',
            revision: 'r1',
            name: 'Primeiro',
            rows: 2,
            columns: 2,
          ),
          DeckProfile(
            id: 'p2',
            revision: 'r2',
            name: 'Segundo',
            rows: 2,
            columns: 2,
          ),
          DeckProfile(
            id: 'f1',
            revision: 'r3',
            name: 'Pasta Extra',
            isFolder: true,
            rows: 2,
            columns: 2,
          ),
        ]);
        _setupServices(client);
        addTearDown(GetIt.I.reset);

        final controller = StreamDeckController(client: client);
        addTearDown(controller.dispose);
        await controller.loadProfiles();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProfileManagerSheet(
                controller: controller,
                onSelectProfile: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Headings expose header semantics via AccessibleSectionHeader.
        expect(
          tester
              .getSemantics(find.text('Perfis e pastas'))
              .flagsCollection
              .isHeader,
          isTrue,
        );
        expect(
          tester
              .getSemantics(find.text('Perfis principais'))
              .flagsCollection
              .isHeader,
          isTrue,
        );
        expect(
          tester.getSemantics(find.text('Pastas')).flagsCollection.isHeader,
          isTrue,
        );

        // Boundary states: p1 move-up disabled, p1 move-down enabled; p2 move-up enabled, p2 move-down disabled.
        final p1Up = tester.widget<AccessibleIconButton>(
          find.byKey(const ValueKey('move_up_p1')),
        );
        final p1Down = tester.widget<AccessibleIconButton>(
          find.byKey(const ValueKey('move_down_p1')),
        );
        final p2Up = tester.widget<AccessibleIconButton>(
          find.byKey(const ValueKey('move_up_p2')),
        );
        final p2Down = tester.widget<AccessibleIconButton>(
          find.byKey(const ValueKey('move_down_p2')),
        );
        expect(p1Up.onPressed, isNull);
        expect(p1Down.onPressed, isNotNull);
        expect(p2Up.onPressed, isNotNull);
        expect(p2Down.onPressed, isNull);

        // Loading state disables all move controls.
        controller.isLoading.value = true;
        await tester.pump();
        expect(
          tester
              .widget<AccessibleIconButton>(
                find.byKey(const ValueKey('move_down_p1')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<AccessibleIconButton>(
                find.byKey(const ValueKey('move_up_p2')),
              )
              .onPressed,
          isNull,
        );
        controller.isLoading.value = false;
        await tester.pump();

        // Tapping move-down on p1 reorders top-level profiles while keeping folders at the end.
        await tester.tap(find.byKey(const ValueKey('move_down_p1')));
        await tester.pumpAndSettle();
        expect(client.reorderCalls, [
          ['p2', 'p1', 'f1'],
        ]);
      } finally {
        semantics.dispose();
      }
    },
  );
}
