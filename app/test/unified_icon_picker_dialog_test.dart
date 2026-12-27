import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/buttons/button_icons.dart';
import 'package:command/src/stream_deck/widgets/editor/unified_icon_picker_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
    final filtered = q.isEmpty
        ? List.of(icons)
        : icons.where((e) => e.name.toLowerCase().contains(q)).toList();
    return IconPackSearchResult(
      query: query ?? '',
      packId: packId,
      total: filtered.length,
      items: filtered,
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
      name: name ?? fileName,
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
    },
  );

  testWidgets('imports and deletes host icon packs and enforces 32 MiB limit', (
    tester,
  ) async {
    final fakePacks = _FakeIconPacksClient();
    final client = _FakeCommandClient(fakePacks);

    ({String fileName, Uint8List bytes})? nextPick = (
      fileName: 'custom.streamDeckIconPack',
      bytes: Uint8List.fromList([80, 75, 3, 4]),
    );

    await tester.pumpWidget(
      _wrap(
        UnifiedIconPickerDialog(
          client: client,
          pickPackFile: () async => nextPick,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Filter out built-in icons so host packs section is visible without scrolling.
    await tester.enterText(find.byType(TextField), 'zzzz_no_builtin');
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
}
