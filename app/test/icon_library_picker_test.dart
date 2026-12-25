import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/buttons/button_icons.dart';
import 'package:command/src/stream_deck/buttons/icon_pack_store.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:command/src/stream_deck/widgets/editor/icon_library_picker.dart';
import 'package:command/src/stream_deck/widgets/editor/two_state_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeIconPackAdapter implements HttpClientAdapter {
  List<Map<String, dynamic>> packs = [];
  List<Map<String, dynamic>> icons = [];
  Map<String, Uint8List> assets = {};
  int listCalls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    if (path == '/api/icon-packs') {
      listCalls++;
      return ResponseBody.fromString(
        jsonEncode(packs),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    if (path == '/api/icon-packs/search') {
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
  });
}
