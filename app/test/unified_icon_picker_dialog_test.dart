import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/widgets/editor/unified_icon_picker_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _MockIconPacksClient extends Mock implements IconPacksClient {}

void main() {
  late _MockCommandClient client;
  late _MockIconPacksClient iconPacks;

  setUp(() {
    client = _MockCommandClient();
    iconPacks = _MockIconPacksClient();
    when(() => client.iconPacks).thenReturn(iconPacks);
    when(
      () => iconPacks.searchIcons(query: any(named: 'query')),
    ).thenAnswer((_) async => const []);
  });

  testWidgets(
    'renders without overflow on 800x360 landscape and 390x844 with 300dp keyboard',
    (tester) async {
      // 800x360 landscape
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: UnifiedIconPickerDialog(client: client)),
        ),
      );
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
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(body: UnifiedIconPickerDialog(client: client)),
      ),
    );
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
      final firstCompleter = Completer<List<HostIconEntry>>();
      final secondCompleter = Completer<List<HostIconEntry>>();
      var searchCalls = 0;

      when(() => iconPacks.searchIcons(query: any(named: 'query'))).thenAnswer((
        invocation,
      ) {
        final q = invocation.namedArguments[#query] as String?;
        if (q == null) return Future.value(const []);
        searchCalls++;
        return searchCalls == 1
            ? firstCompleter.future
            : secondCompleter.future;
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: UnifiedIconPickerDialog(client: client)),
        ),
      );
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

      secondCompleter.complete(const [
        HostIconEntry(
          packId: 'p1',
          packName: 'Stream',
          iconId: 'cam',
          name: 'Camera',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Camera (Stream)'), findsOneWidget);

      firstCompleter.complete(const [
        HostIconEntry(
          packId: 'p1',
          packName: 'Stream',
          iconId: 'mic',
          name: 'StaleMic',
        ),
      ]);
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
        return const [
          HostIconEntry(
            packId: 'p1',
            packName: 'Pack',
            iconId: 'i1',
            name: 'Bell',
          ),
        ];
      });
      when(
        () => iconPacks.getIconBase64('p1', 'i1'),
      ).thenAnswer((_) async => '');

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: UnifiedIconPickerDialog(client: client)),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('icon_picker_host_error')),
        findsOneWidget,
      );
      expect(find.text('Nenhum ícone de pacote encontrado.'), findsNothing);

      shouldFailSearch = false;
      final retryFinder = find.byKey(const ValueKey('icon_picker_host_retry'));
      await tester.ensureVisible(retryFinder);
      await tester.pumpAndSettle();
      await tester.tap(retryFinder);
      await tester.pumpAndSettle();

      final bellFinder = find.text('Bell (Pack)');
      await tester.ensureVisible(bellFinder);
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
}
