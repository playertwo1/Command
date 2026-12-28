import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDeckClient extends CommandClient {
  _FakeDeckClient() : super(baseUrl: 'http://127.0.0.1:4787');

  DeckProfile? lastSaved;

  @override
  Future<DeckProfile> saveProfile(DeckProfile profile) async {
    lastSaved = profile;
    return profile;
  }
}

void main() {
  group('DeckProfile first-class pages', () {
    test('effectivePages migrates flat buttons when pages is null', () {
      final btn = DeckButton(id: 'b1', row: 0, column: 0, label: 'Play');
      final profile = DeckProfile(id: 'p1', name: 'Main', buttons: [btn]);

      expect(profile.effectivePages.length, 1);
      expect(profile.effectivePages.first.id, 'page-1');
      expect(profile.effectivePages.first.buttons.single.id, 'b1');
      expect(profile.allButtons.single.id, 'b1');
    });

    test('JSON round-trip preserves pages and buttons', () {
      final profile = DeckProfile(
        id: 'p2',
        name: 'Studio',
        pages: [
          DeckPage(
            id: 'pg-1',
            name: 'Main',
            buttons: [
              DeckButton(id: 'b1', row: 0, column: 0, label: 'Scene 1'),
            ],
          ),
          DeckPage(
            id: 'pg-2',
            name: 'Audio',
            buttons: [DeckButton(id: 'b2', row: 0, column: 1, label: 'Mute')],
          ),
        ],
      );

      final parsed = DeckProfile.fromJson(
        Map<String, dynamic>.from(
          profile.toJson()
            ..['pages'] = profile.pages!
                .map(
                  (pg) => {
                    'id': pg.id,
                    'name': pg.name,
                    'buttons': pg.buttons.map((b) => b.toJson()).toList(),
                  },
                )
                .toList(),
        ),
      );

      expect(parsed.pages?.length, 2);
      expect(parsed.effectivePages[1].name, 'Audio');
      expect(parsed.allButtons.map((b) => b.id).toList(), ['b1', 'b2']);
    });

    test('controller supports page navigation and CRUD', () async {
      final client = _FakeDeckClient();
      final controller = StreamDeckController(client: client);
      final initial = DeckProfile(
        id: 'p-crud',
        name: 'Deck',
        pages: [const DeckPage(id: 'page-1', name: 'Page 1')],
      );
      controller.profiles.value = [initial];
      controller.currentProfile.value = initial;

      // Cannot delete last remaining page
      final err = await controller.deletePage('page-1');
      expect(err, isNotNull);

      // Add page
      await controller.addPage(name: 'Audio');
      expect(controller.currentProfile.value!.effectivePages.length, 2);
      expect(controller.currentPageIndex.value, 1);
      expect(controller.activePage!.name, 'Audio');

      // Navigate
      controller.prevPage();
      expect(controller.currentPageIndex.value, 0);
      controller.nextPage();
      expect(controller.currentPageIndex.value, 1);
      controller.goToPage('1');
      expect(controller.currentPageIndex.value, 0);
      controller.goToPage(
        controller.currentProfile.value!.effectivePages[1].id,
      );
      expect(controller.currentPageIndex.value, 1);

      // Rename page
      final secondId = controller.currentProfile.value!.effectivePages[1].id;
      await controller.renamePage(secondId, 'Mixer');
      expect(controller.currentProfile.value!.effectivePages[1].name, 'Mixer');

      // Reorder page
      await controller.reorderPage(1, 0);
      expect(controller.currentProfile.value!.effectivePages[0].name, 'Mixer');
      expect(controller.currentPageIndex.value, 0);

      // Delete page
      await controller.deletePage(secondId);
      expect(controller.currentProfile.value!.effectivePages.length, 1);
      expect(controller.currentProfile.value!.effectivePages[0].name, 'Page 1');
    });
  });
}
