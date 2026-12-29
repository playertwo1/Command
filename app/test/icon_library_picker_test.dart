import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/buttons/button_icons.dart';
import 'package:command/src/stream_deck/buttons/icon_pack_store.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:command/src/stream_deck/widgets/editor/icon_library_picker.dart';
import 'package:command/src/stream_deck/widgets/editor/icon_picker_primitives.dart';
import 'package:command/src/stream_deck/widgets/editor/two_state_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeIconPackAdapter implements HttpClientAdapter {
  List<Map<String, dynamic>> packs = [];
  List<Map<String, dynamic>> icons = [];
  Map<String, Uint8List> assets = {};
  int listCalls = 0;
  int assetCalls = 0;
  int currentInFlightAssets = 0;
  int maxInFlightAssets = 0;
  Duration? assetDelay;
  Completer<void>? listPacksGate;
  Completer<void>? searchIconsGate;
  bool listPacksStarted = false;
  bool searchIconsStarted = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    if (path == '/api/icon-packs') {
      listCalls++;
      listPacksStarted = true;
      if (listPacksGate != null) {
        await listPacksGate!.future;
      }
      return ResponseBody.fromString(
        jsonEncode(packs),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    if (path == '/api/icon-packs/search') {
      searchIconsStarted = true;
      if (searchIconsGate != null) {
        await searchIconsGate!.future;
      }
      return ResponseBody.fromString(
        jsonEncode({
          'query': options.queryParameters['q'] ?? '',
          'packId': options.queryParameters['packId'],
          'total': icons.length,
          'items': icons,
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    if (path.startsWith('/api/icon-packs/') && path.contains('/icons/')) {
      assetCalls++;
      currentInFlightAssets++;
      if (currentInFlightAssets > maxInFlightAssets) {
        maxInFlightAssets = currentInFlightAssets;
      }
      try {
        if (assetDelay != null) {
          await Future<void>.delayed(assetDelay!);
        }
        final parts = path.split('/');
        final key = '${parts[3]}/${parts[5]}';
        final bytes = assets[key];
        if (bytes != null) {
          return ResponseBody.fromBytes(
            bytes,
            200,
            headers: {
              Headers.contentTypeHeader: ['image/svg+xml'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      } finally {
        currentInFlightAssets--;
      }
    }
    return ResponseBody.fromString('{}', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  final sampleSvg = Uint8List.fromList(
    utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">'
      '<circle cx="12" cy="12" r="10" fill="#A78BFA"/>'
      '</svg>',
    ),
  );

  setUp(() {
    IconPackStore.instance.resetForTesting();
    AppLanguage.choice.value = 'pt';
  });

  tearDown(() {
    IconPackStore.instance.resetForTesting();
  });

  group('Built-in 70-icon catalog and bilingual search', () {
    test('all 70 buttonIcons are categorized with zero duplicates', () {
      expect(buttonIcons.length, 70);
      final categorized = <String>[
        for (final list in iconCategories.values) ...list,
      ];
      expect(categorized.length, 70);
      expect(categorized.toSet(), equals(buttonIcons.keys.toSet()));

      // Previously omitted icons are now present
      for (final iconKey in const [
        'videocam',
        'call_end',
        'lightbulb',
        'camera',
        'gamepad',
      ]) {
        expect(categorized, contains(iconKey));
      }
    });

    test(
      'matches Portuguese and English search queries (diacritic-insensitive)',
      () {
        expect(searchBuiltInIcons('lampada'), contains('lightbulb'));
        expect(searchBuiltInIcons('light'), contains('lightbulb'));
        expect(
          searchBuiltInIcons('camera'),
          containsAll(['camera', 'videocam']),
        );
        expect(searchBuiltInIcons('video'), contains('videocam'));
        expect(searchBuiltInIcons('encerrar chamada'), contains('call_end'));
        expect(searchBuiltInIcons('end call'), contains('call_end'));
        expect(searchBuiltInIcons('gamepad'), contains('gamepad'));
        expect(searchBuiltInIcons('controle de jogo'), contains('gamepad'));
      },
    );
  });

  group('IconLibraryPicker integration with host packs and SignalR', () {
    late _FakeIconPackAdapter adapter;
    late CommandClient client;
    late SignalRService signalR;

    setUp(() {
      adapter = _FakeIconPackAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost:4787'))
        ..httpClientAdapter = adapter;
      client = CommandClient(baseUrl: 'http://localhost:4787', dio: dio);
      signalR = SignalRService();

      adapter.packs = [
        {
          'id': 'neon_stream',
          'name': 'Neon Stream',
          'sourceFormat': 'elgato',
          'iconCount': 1,
          'isPersonal': false,
        },
      ];
      adapter.icons = [
        {
          'packId': 'neon_stream',
          'packName': 'Neon Stream',
          'iconId': 'obs_live',
          'name': 'OBS Live Badge',
          'contentType': 'image/svg+xml',
          'tags': ['streaming', 'transmissao'],
          'sizeBytes': sampleSvg.length,
          'assetUrl': '/api/icon-packs/neon_stream/icons/obs_live',
        },
      ];
      adapter.assets['neon_stream/obs_live'] = sampleSvg;
    });

    testWidgets(
      'searches built-in & host pack icons and selects pack icon as base64',
      (tester) async {
        String? selectedBuiltIn;
        String? selectedBase64;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: IconLibraryPicker(
                  selectedBuiltIn: selectedBuiltIn,
                  selectedBase64: selectedBase64,
                  client: client,
                  signalR: signalR,
                  onSelectBuiltIn: (name) => selectedBuiltIn = name,
                  onSelectBase64: (b64) => selectedBase64 = b64,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Installed pack chip appears
        expect(find.text('Neon Stream (1)'), findsOneWidget);

        // Search by tag finds the host pack icon
        await tester.enterText(
          find.byKey(const ValueKey('icon-library-search')),
          'streaming',
        );
        await tester.pumpAndSettle();

        expect(find.bySemanticsLabel('Ícone OBS Live Badge'), findsOneWidget);

        // Tapping pack icon populates base64
        await tester.tap(find.bySemanticsLabel('Ícone OBS Live Badge'));
        await tester.pumpAndSettle();

        expect(selectedBase64, equals(base64Encode(sampleSvg)));
      },
    );

    testWidgets(
      'refreshes installed packs automatically when SignalR iconPacksUpdated increments',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: IconLibraryPicker(
                  selectedBuiltIn: null,
                  client: client,
                  signalR: signalR,
                  onSelectBuiltIn: (_) {},
                  onSelectBase64: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Neon Stream (1)'), findsOneWidget);

        // Simulate pack added on web configurator and broadcast over DeckHub
        adapter.packs = [
          ...adapter.packs,
          {
            'id': 'personal',
            'name': 'Meus ícones',
            'sourceFormat': 'personal',
            'iconCount': 2,
            'isPersonal': true,
          },
        ];
        signalR.iconPacksUpdated.value = signalR.iconPacksUpdated.value + 1;
        await tester.pumpAndSettle();

        expect(find.text('Meus ícones (2)'), findsOneWidget);
      },
    );

    testWidgets(
      'ButtonPropertyPanel and TwoStateSection both expose unified search',
      (tester) async {
        final button = DeckButton(
          id: 'btn-1',
          row: 0,
          column: 0,
          label: 'Test',
          toggle: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ButtonPropertyPanel(button: button, onSave: (_) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Both primary look section and expanded TwoStateSection render IconLibraryPicker
        expect(find.byType(IconLibraryPicker), findsNWidgets(2));
        expect(find.byType(TwoStateSection), findsOneWidget);
      },
    );

    testWidgets(
      'virtualizes 400-icon pack so initial asset fetches stay bounded to visible tiles + cacheExtent',
      (tester) async {
        final adapter = _FakeIconPackAdapter();
        adapter.packs = [
          {
            'id': 'mega-pack',
            'name': 'Mega Pack',
            'sourceFormat': 'streamdeck',
            'iconCount': 400,
            'isPersonal': false,
          },
        ];
        adapter.icons = [
          for (var i = 0; i < 400; i++)
            {
              'packId': 'mega-pack',
              'packName': 'Mega Pack',
              'iconId': 'icon_$i',
              'name': 'Icon $i',
              'tags': ['tag$i'],
              'contentType': 'image/svg+xml',
              'sizeBytes': sampleSvg.length,
              'assetUrl': '/api/icon-packs/mega-pack/icons/icon_$i',
            },
        ];
        for (var i = 0; i < 400; i++) {
          adapter.assets['mega-pack/icon_$i'] = sampleSvg;
        }

        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:4787'))
          ..httpClientAdapter = adapter
          ..transformer = SyncTransformer();
        final client = CommandClient(
          baseUrl: 'http://localhost:4787',
          dio: dio,
        );
        final signalR = SignalRService();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 640,
                child: SingleChildScrollView(
                  child: IconLibraryPicker(
                    selectedBuiltIn: null,
                    onSelectBuiltIn: (_) {},
                    onSelectBase64: (_) {},
                    client: client,
                    signalR: signalR,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(IconPackStore.instance.loading.value, isFalse);
        expect(IconPackStore.instance.error.value, isNull);
        expect(adapter.assetCalls, greaterThan(0));
        expect(
          adapter.assetCalls,
          lessThan(120),
          reason:
              'Virtualized grid must only fetch visible tiles + cacheExtent instead of all 400 icons',
        );
      },
    );

    test(
      'IconPackStore caps concurrency, deduplicates in-flight keys, skips unmounted waiters, and enforces LRU eviction',
      () async {
        final adapter = _FakeIconPackAdapter();
        adapter.assetDelay = const Duration(milliseconds: 10);
        final icons = <IconPackIcon>[];
        for (var i = 0; i < 50; i++) {
          final id = 'icon_$i';
          adapter.assets['p/$id'] = Uint8List.fromList(List.filled(64, i));
          icons.add(
            IconPackIcon(
              packId: 'p',
              packName: 'Pack',
              iconId: id,
              name: 'Icon $i',
              tags: const [],
              contentType: 'image/png',
            ),
          );
        }

        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:4787'))
          ..httpClientAdapter = adapter;
        final client = CommandClient(
          baseUrl: 'http://localhost:4787',
          dio: dio,
        );

        final store = IconPackStore.instance;
        store.maxConcurrentLoads = 4;
        store.maxCacheEntries = 10;

        // Request 50 unique icons simultaneously + duplicate for icon_0 + cancelled waiter for icon_49.
        final futures = <Future<Uint8List?>>[];
        for (var i = 0; i < 49; i++) {
          futures.add(store.loadIconBytes(icons[i], client: client));
        }
        final dupFuture = store.loadIconBytes(icons[0], client: client);
        final skippedFuture = store.loadIconBytes(
          icons[49],
          client: client,
          isStillNeeded: () => false,
        );

        final results = await Future.wait(futures);
        final dupResult = await dupFuture;
        final skippedResult = await skippedFuture;

        expect(results.every((b) => b != null && b.length == 64), isTrue);
        expect(dupResult, isNotNull);
        expect(skippedResult, isNull);
        expect(
          adapter.maxInFlightAssets,
          lessThanOrEqualTo(4),
          reason:
              'In-flight asset requests must never exceed maxConcurrentLoads',
        );
        expect(
          adapter.assetCalls,
          49,
          reason:
              'Duplicate key is deduplicated and unmounted queued tile is skipped',
        );
        expect(
          store.cachedEntryCount,
          lessThanOrEqualTo(10),
          reason: 'LRU cache must evict oldest entries beyond maxCacheEntries',
        );
        expect(store.cachedBytes(icons[0]), isNull);
        expect(store.cachedBytes(icons[48]), isNotNull);
      },
    );

    test(
      'IconPackStore.refresh dispatches listPacks and searchIcons in parallel',
      () async {
        final adapter = _FakeIconPackAdapter();
        adapter.listPacksGate = Completer<void>();
        adapter.searchIconsGate = Completer<void>();

        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:4787'))
          ..httpClientAdapter = adapter;
        final client = CommandClient(
          baseUrl: 'http://localhost:4787',
          dio: dio,
        );

        final refreshFuture = IconPackStore.instance.refresh(client: client);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(adapter.listPacksStarted, isTrue);
        expect(
          adapter.searchIconsStarted,
          isTrue,
          reason: 'searchIcons must start concurrently with listPacks',
        );

        adapter.listPacksGate!.complete();
        adapter.searchIconsGate!.complete();
        await refreshFuture;
      },
    );

    testWidgets(
      'exposes selected semantics on pack icon tile and header semantics on all section titles',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          String? selectedBuiltIn;
          String? selectedBase64;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => SingleChildScrollView(
                    child: IconLibraryPicker(
                      selectedBuiltIn: selectedBuiltIn,
                      selectedBase64: selectedBase64,
                      client: client,
                      signalR: signalR,
                      onSelectBuiltIn: (name) => setState(() {
                        selectedBuiltIn = name;
                        selectedBase64 = null;
                      }),
                      onSelectBase64: (b64) => setState(() {
                        selectedBuiltIn = null;
                        selectedBase64 = b64;
                      }),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Pack name and built-in category titles in "All" view expose isHeader.
          expect(
            tester.getSemantics(find.text('Neon Stream')),
            matchesSemantics(label: 'Neon Stream', isHeader: true),
          );
          final firstCategory = tr(iconCategories.keys.first);
          final categoryHeaderFinder = find.descendant(
            of: find.byType(IconPickerSectionHeader),
            matching: find.text(firstCategory),
          );
          expect(
            tester.getSemantics(categoryHeaderFinder),
            matchesSemantics(label: firstCategory, isHeader: true),
          );

          // Pack tile is initially unselected.
          final packTileFinder = find.bySemanticsLabel('Ícone OBS Live Badge');
          expect(
            tester.getSemantics(packTileFinder),
            matchesSemantics(
              label: 'Ícone OBS Live Badge',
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

          // Tapping the pack tile selects it and updates semantics.
          await tester.tap(packTileFinder);
          await tester.pumpAndSettle();
          expect(selectedBase64, equals(base64Encode(sampleSvg)));
          expect(
            tester.getSemantics(packTileFinder),
            matchesSemantics(
              label: 'Ícone OBS Live Badge',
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

          // Search results headers also expose isHeader.
          await tester.enterText(
            find.byKey(const ValueKey('icon-library-search')),
            'obs',
          );
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(find.text('Pacotes instalados (1)')),
            matchesSemantics(label: 'Pacotes instalados (1)', isHeader: true),
          );

          await tester.enterText(
            find.byKey(const ValueKey('icon-library-search')),
            'mic',
          );
          await tester.pumpAndSettle();
          final builtInHeader = find.textContaining('Ícones embutidos (');
          expect(builtInHeader, findsOneWidget);
          expect(
            tester.getSemantics(builtInHeader),
            matchesSemantics(isHeader: true),
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
