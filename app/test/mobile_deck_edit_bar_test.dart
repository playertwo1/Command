import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_page.dart';
import 'package:command/src/stream_deck/widgets/deck_state_overlays.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  late _MockCommandClient client;
  late SignalRService signalR;

  setUpAll(() {
    registerFallbackValue(
      DeckProfile(id: 'p1', name: 'Main', buttons: const []),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GetIt.I.reset();
    client = _MockCommandClient();
    signalR = SignalRService();
    GetIt.I.registerSingleton<CommandClient>(client);
    GetIt.I.registerSingleton<SignalRService>(signalR);
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  testWidgets('DeckEditModeBanner renders Undo/Redo and clipboard pill', (
    tester,
  ) async {
    var undoCalls = 0;
    var redoCalls = 0;
    var clearCalls = 0;

    final clip = DeckButton(
      id: 'b1',
      label: 'Mutar Mic',
      row: 0,
      column: 0,
      action: DeckAction(type: 'none'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: DeckEditModeBanner(
            savingDrag: false,
            canUndo: true,
            canRedo: false,
            onUndo: () => undoCalls++,
            onRedo: () => redoCalls++,
            clipboardButton: clip,
            onClearClipboard: () => clearCalls++,
          ),
        ),
      ),
    );

    final undoBtn = tester.widget<IconButton>(
      find.byKey(const ValueKey('deck_edit_undo_button')),
    );
    final redoBtn = tester.widget<IconButton>(
      find.byKey(const ValueKey('deck_edit_redo_button')),
    );
    expect(undoBtn.onPressed, isNotNull);
    expect(redoBtn.onPressed, isNull);
    expect(
      find.byKey(const ValueKey('deck_edit_clipboard_chip')),
      findsOneWidget,
    );
    expect(find.textContaining('Mutar Mic'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('deck_edit_undo_button')));
    await tester.tap(find.byKey(const ValueKey('deck_edit_clipboard_clear')));
    expect(undoCalls, 1);
    expect(redoCalls, 0);
    expect(clearCalls, 1);
  });

  test(
    'StreamDeckController.transferButton records history for undo',
    () async {
      final beforeBtn = DeckButton(
        id: 'b1',
        label: 'Play',
        row: 0,
        column: 0,
        action: DeckAction(type: 'none'),
      );
      final afterBtn = beforeBtn.copyWith(row: 1, column: 2);
      final initialProfile = DeckProfile(
        id: 'p1',
        name: 'Main',
        revision: 'rev-1',
        buttons: [beforeBtn],
      );
      final movedProfile = DeckProfile(
        id: 'p1',
        name: 'Main',
        revision: 'rev-2',
        buttons: [afterBtn],
      );

      var fetchCount = 0;
      when(() => client.getProfiles()).thenAnswer((_) async {
        fetchCount++;
        return fetchCount == 1 ? [initialProfile] : [movedProfile];
      });
      when(
        () => client.transferDeckButton(
          duplicate: false,
          source: initialProfile,
          target: initialProfile,
          buttonId: 'b1',
          row: 1,
          column: 2,
        ),
      ).thenAnswer((_) async {});
      when(() => client.saveProfile(any())).thenAnswer((invocation) async {
        final saved = invocation.positionalArguments.first as DeckProfile;
        return saved;
      });

      final controller = StreamDeckController();
      await controller.loadProfiles();
      expect(controller.canUndo.value, isFalse);

      await controller.transferButton(
        duplicate: false,
        source: initialProfile,
        target: initialProfile,
        buttonId: 'b1',
        row: 1,
        column: 2,
      );
      expect(controller.canUndo.value, isTrue);

      final undone = await controller.undo();
      expect(undone, isTrue);
      expect(controller.currentProfile.value?.buttons.single.row, 0);
      expect(controller.currentProfile.value?.buttons.single.column, 0);
      controller.dispose();
    },
  );

  testWidgets('Mobile edit mode copy -> empty slot paste sheet calls paste', (
    tester,
  ) async {
    final btn = DeckButton(
      id: 'b1',
      label: 'Mutar Mic',
      row: 0,
      column: 0,
      action: DeckAction(type: 'none'),
    );
    final profile = DeckProfile(
      id: 'p1',
      name: 'Main',
      revision: 'rev-1',
      rows: 2,
      columns: 2,
      useCustomGrid: true,
      buttons: [btn],
    );

    when(() => client.getProfiles()).thenAnswer((_) async => [profile]);
    when(() => client.saveLayout(any(), any())).thenAnswer((_) async {});
    when(() => client.saveProfile(any())).thenAnswer((invocation) async {
      return invocation.positionalArguments.first as DeckProfile;
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: StreamDeckPage(onToggleFullscreen: () {}, isFullscreen: false),
      ),
    );
    await tester.pumpAndSettle();

    // Enter edit mode
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('deck_edit_mode_banner')), findsOneWidget);

    // Tap existing button to open menu and select Copiar
    await tester.tap(find.text('Mutar Mic'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('button_menu_copy_action')));
    await tester.pumpAndSettle();

    // Clipboard chip should now appear in banner
    expect(
      find.byKey(const ValueKey('deck_edit_clipboard_chip')),
      findsOneWidget,
    );

    // Tap an empty tile -> opens Paste / New Button sheet
    final emptyTiles = find.byType(DeckEmptyTile);
    expect(emptyTiles, findsWidgets);
    await tester.tap(emptyTiles.first);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('empty_slot_paste_action')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('empty_slot_new_action')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('empty_slot_paste_action')));
    await tester.pumpAndSettle();

    verify(() => client.saveProfile(any())).called(1);
  });
}
