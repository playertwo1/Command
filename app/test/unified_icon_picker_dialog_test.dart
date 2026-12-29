import 'dart:async';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/buttons/button_icons.dart';
import 'package:command/src/stream_deck/widgets/editor/unified_icon_picker_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _MockIconPacksClient extends Mock implements IconPacksClient {}

class _FakeIconPacksClient extends IconPacksClient {
  _FakeIconPacksClient() : super(CommandHttpTransport(baseUrl: 'http://pc'));

  List<IconPackSummary> packs = [
    const IconPackSummary(
      id: 'pack-1',
      name: 'Stream Icons',
      author: 'Command',
      iconCount: 2,
    ),
  ];
  List<IconPackIcon> icons = [
    const IconPackIcon(
      packId: 'pack-1',
      packName: 'Stream Icons',
      iconId: 'cam',
      name: 'Camera Pro',
    ),
  ];
  final List<String> deletedPackIds = [];
  final List<String> importedFileNames = [];
  Exception? importError;

  @override
  Future<List<IconPackSummary>> listPacks() async => List.of(packs);

  @override
  Future<IconPackSearchResult> searchIcons({
    String? query,
    String? packId,
  }) async {
    final q = (query ?? '').trim().toLowerCase();
    final matched = q.isEmpty
        ? List.of(icons)
        : icons.where((e) => e.name.toLowerCase().contains(q)).toList();
    return IconPackSearchResult(
      query: query ?? '',
      packId: packId,
      total: matched.length,
      items: matched,
    );
  }

  @override
  Future<IconPackDetail> importPack(
    Uint8List bytes, {
    required String fileName,
    String? name,
  }) async {
    if (importError != null) throw importError!;
    importedFileNames.add(fileName);
    final summary = IconPackSummary(
      id: 'pack-imported',
      name: fileName,
      author: 'User',
      iconCount: 5,
    );
    packs = [...packs, summary];
    return IconPackDetail(
      id: summary.id,
      name: summary.name,
      author: summary.author,
      iconCount: summary.iconCount,
    );
  }

  @override
  Future<void> deletePack(String packId) async {
    deletedPackIds.add(packId);
    packs = packs.where((p) => p.id != packId).toList();
    icons = icons.where((i) => i.packId != packId).toList();
  }
}

class _FakeCommandClient extends CommandClient {
  _FakeCommandClient(this._iconPacks) : super(baseUrl: 'http://pc');

  final _FakeIconPacksClient _iconPacks;

  @override
  IconPacksClient get iconPacks => _iconPacks;
}

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(body: child),
);

void main() {
  late _MockCommandClient client;
  late _MockIconPacksClient iconPacks;

  setUp(() {
    client = _MockCommandClient();
    iconPacks = _MockIconPacksClient();
    when(() => client.iconPacks).thenReturn(iconPacks);
    when(() => iconPacks.listPacks()).thenAnswer((_) async => const []);
    when(
      () => iconPacks.searchIcons(query: any(named: 'query')),
    ).thenAnswer((_) async => const IconPackSearchResult());
  });

  testWidgets(
    'renders without overflow on 800x360 landscape and 390x844 with 300dp keyboard',
    (tester) async {
      // 800x360 landscape
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrap(UnifiedIconPickerDialog(client: client)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 390x844 portrait with 300dp bottom viewInsets
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              viewInsets: EdgeInsets.only(bottom: 300),
            ),
            child: Scaffold(body: UnifiedIconPickerDialog(client: client)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('clear-icon tile and built-in tiles are at least 48x48dp', (
    tester,
  ) async {
    await tester.pumpWidget(_wrap(UnifiedIconPickerDialog(client: client)));
    await tester.pumpAndSettle();

    final clearSize = tester.getSize(
      find.byKey(const ValueKey('icon_picker_clear_tile')),
    );
    expect(clearSize.width, greaterThanOrEqualTo(48));
    expect(clearSize.height, greaterThanOrEqualTo(48));

    final builtinSize = tester.getSize(
      find.byKey(const ValueKey('icon_picker_builtin_mic')),
    );
    expect(builtinSize.width, greaterThanOrEqualTo(48));
    expect(builtinSize.height, greaterThanOrEqualTo(48));
  });

  testWidgets(
    'debounces rapid search input and drops stale out-of-order responses',
    (tester) async {
      final firstCompleter = Completer<IconPackSearchResult>();
      final secondCompleter = Completer<IconPackSearchResult>();
      var searchCalls = 0;

      when(() => iconPacks.searchIcons(query: any(named: 'query'))).thenAnswer((
        invocation,
      ) {
        final q = invocation.namedArguments[#query] as String?;
        if (q == null) return Future.value(const IconPackSearchResult());
        searchCalls++;
        return searchCalls == 1
            ? firstCompleter.future
            : secondCompleter.future;
      });

      await tester.pumpWidget(_wrap(UnifiedIconPickerDialog(client: client)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'm');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), 'mi');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), 'mic');
      await tester.pump(const Duration(milliseconds: 350));

      expect(searchCalls, 1);

      await tester.enterText(find.byType(TextField), 'cam');
      await tester.pump(const Duration(milliseconds: 350));
      expect(searchCalls, 2);

      secondCompleter.complete(
        const IconPackSearchResult(
          total: 1,
          items: [
            IconPackIcon(
              packId: 'p1',
              packName: 'Stream',
              iconId: 'cam',
              name: 'Camera',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Camera (Stream)'), findsOneWidget);

      firstCompleter.complete(
        const IconPackSearchResult(
          total: 1,
          items: [
            IconPackIcon(
              packId: 'p1',
              packName: 'Stream',
              iconId: 'mic',
              name: 'StaleMic',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Camera (Stream)'), findsOneWidget);
      expect(find.text('StaleMic (Stream)'), findsNothing);
    },
  );

  testWidgets(
    'shows inline error + retry on search failure and selection error on empty base64',
    (tester) async {
      var shouldFailSearch = true;
      when(() => iconPacks.searchIcons(query: any(named: 'query'))).thenAnswer((
        _,
      ) async {
        if (shouldFailSearch) throw Exception('offline');
        return const IconPackSearchResult(
          total: 1,
          items: [
            IconPackIcon(
              packId: 'p1',
              packName: 'Pack',
              iconId: 'i1',
              name: 'Bell',
            ),
          ],
        );
      });
      when(
        () => iconPacks.getIconBytes('p1', 'i1'),
      ).thenAnswer((_) async => Uint8List(0));

      await tester.pumpWidget(_wrap(UnifiedIconPickerDialog(client: client)));
      await tester.pumpAndSettle();

      // Scroll down or filter out built-in icons so host error banner is built
      // inside ListView (70 built-in icons push the host section below the fold).
      final listScrollable = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      final errorFinder = find.byKey(const ValueKey('icon_picker_host_error'));
      await tester.scrollUntilVisible(
        errorFinder,
        200,
        scrollable: listScrollable,
      );
      expect(errorFinder, findsOneWidget);
      expect(find.text('Nenhum ícone de pacote encontrado.'), findsNothing);

      shouldFailSearch = false;
      final retryFinder = find.byKey(const ValueKey('icon_picker_host_retry'));
      await tester.ensureVisible(retryFinder);
      await tester.pumpAndSettle();
      await tester.tap(retryFinder);
      await tester.pumpAndSettle();

      final bellFinder = find.text('Bell (Pack)');
      await tester.scrollUntilVisible(
        bellFinder,
        200,
        scrollable: listScrollable,
      );
      await tester.pumpAndSettle();
      expect(bellFinder, findsOneWidget);

      await tester.tap(bellFinder);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('icon_picker_selection_error')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'renders all 70 built-in icons and filters missing category keys',
    (tester) async {
      await tester.pumpWidget(_wrap(const UnifiedIconPickerDialog()));
      await tester.pumpAndSettle();

      expect(buttonIcons.length, 70);
      expect(find.textContaining('(70)'), findsOneWidget);

      for (final iconKey in [
        'videocam',
        'call_end',
        'lightbulb',
        'camera',
        'gamepad',
      ]) {
        await tester.enterText(find.byType(TextField), iconKey);
        await tester.pump();
        expect(
          find.byIcon(buttonIconData(iconKey)),
          findsAtLeastNWidgets(1),
          reason: 'Expected built-in icon "$iconKey" to match search',
        );
      }
      // Flush pending debounce timer before widget disposal.
      await tester.pump(const Duration(milliseconds: 350));
    },
  );

  testWidgets('imports and deletes host icon packs and enforces 32 MiB limit', (
    tester,
  ) async {
    final fakePacks = _FakeIconPacksClient();
    final fakeClient = _FakeCommandClient(fakePacks);

    ({String fileName, Uint8List bytes})? nextPick = (
      fileName: 'custom.streamDeckIconPack',
      bytes: Uint8List.fromList([80, 75, 3, 4]),
    );

    await tester.pumpWidget(
      _wrap(
        UnifiedIconPickerDialog(
          client: fakeClient,
          pickPackFile: () async => nextPick,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Filter out built-in icons so host packs section is visible without scrolling.
    await tester.enterText(find.byType(TextField), 'zzzz_no_builtin');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(find.text('Stream Icons (2)'), findsOneWidget);

    // Import valid pack.
    await tester.tap(find.byIcon(Icons.upload_file));
    await tester.pumpAndSettle();
    expect(fakePacks.importedFileNames, ['custom.streamDeckIconPack']);
    expect(find.text('custom.streamDeckIconPack (5)'), findsOneWidget);

    // Delete existing pack via Chip delete icon + confirmation dialog.
    final deleteIcons = find.byIcon(Icons.delete_outline);
    expect(deleteIcons, findsWidgets);
    await tester.tap(deleteIcons.first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(fakePacks.deletedPackIds, ['pack-1']);

    // Oversized pack (> 32 MiB) is rejected client-side before upload.
    nextPick = (
      fileName: 'huge.zip',
      bytes: Uint8List(UnifiedIconPickerDialog.maxPackBytes + 1),
    );
    await tester.tap(find.byIcon(Icons.upload_file));
    await tester.pumpAndSettle();
    expect(fakePacks.importedFileNames, ['custom.streamDeckIconPack']);
    expect(find.textContaining('32 MB'), findsOneWidget);
  });

  testWidgets(
    'clear-icon tile exposes selected semantics when no icon is selected',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          _wrap(
            UnifiedIconPickerDialog(client: client, selectedIconName: null),
          ),
        );
        await tester.pumpAndSettle();

        final clearFinder = find.byKey(
          const ValueKey('icon_picker_clear_tile'),
        );
        expect(
          tester.getSemantics(clearFinder),
          matchesSemantics(
            label: 'Sem ícone',
            isButton: true,
            isSelected: true,
            hasTapAction: true,
            hasFocusAction: true,
            hasEnabledState: true,
            isEnabled: true,
            hasSelectedState: true,
            isFocusable: true,
          ),
        );

        await tester.pumpWidget(
          _wrap(
            UnifiedIconPickerDialog(client: client, selectedIconName: 'mic'),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getSemantics(clearFinder),
          matchesSemantics(
            label: 'Sem ícone',
            isButton: true,
            isSelected: false,
            hasTapAction: true,
            hasFocusAction: true,
            hasEnabledState: true,
            isEnabled: true,
            hasSelectedState: true,
            isFocusable: true,
          ),
        );
      } finally {
        handle.dispose();
      }
    },
  );
}
