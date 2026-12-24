import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group(
    'Workstream B: MediaSession shuffle/repeat & DesktopStreamController audio',
    () {
      test('MediaSession parses shuffle and repeat fields from JSON', () {
        final session = MediaSession.fromJson({
          'id': 'spotify.exe',
          'title': 'Track 1',
          'canPlayPause': true,
          'canShuffle': true,
          'isShuffleActive': true,
          'canRepeat': true,
          'repeatMode': 'list',
          'position': 42.5,
          'duration': 180.0,
        });

        expect(session.canShuffle, isTrue);
        expect(session.isShuffleActive, isTrue);
        expect(session.canRepeat, isTrue);
        expect(session.repeatMode, 'list');

        final updated = session.copyWith(
          isShuffleActive: false,
          repeatMode: 'track',
        );
        expect(updated.isShuffleActive, isFalse);
        expect(updated.repeatMode, 'track');
      });

      test('DesktopStreamController starts with PC audio muted by default', () {
        final controller = DesktopStreamController();
        expect(controller.audioEnabled, isFalse);
        controller.dispose();
      });
    },
  );

  group('Workstream D: DeckButton holdToPress & Share DTOs', () {
    test('DeckButton serializes and copies holdToPress and holdRepeat', () {
      final button = DeckButton.fromJson({
        'id': 'btn-ptt',
        'row': 0,
        'column': 0,
        'label': 'Push to Talk',
        'holdToPress': true,
        'holdRepeat': false,
        'action': {
          'type': 'hotkey',
          'parameters': {'keys': 'F13'},
        },
      });

      expect(button.holdToPress, isTrue);
      expect(button.holdRepeat, isFalse);

      final json = button.toJson();
      expect(json['holdToPress'], isTrue);
      expect(json['holdRepeat'], isFalse);

      final copied = button.copyWith(holdRepeat: true);
      expect(copied.holdToPress, isTrue);
      expect(copied.holdRepeat, isTrue);
    });

    test('SharedProfileCode and SharedProfilePreview parse JSON cleanly', () {
      final code = SharedProfileCode.fromJson({
        'code': 'CMD1:eJxL',
        'name': 'OBS',
        'buttonCount': 6,
        'strippedSecrets': true,
        'qrPngBase64': 'AAAA',
      });
      expect(code.code, 'CMD1:eJxL');
      expect(code.strippedSecrets, isTrue);
      expect(code.qrPngBase64, 'AAAA');

      final preview = SharedProfilePreview.fromJson({
        'name': 'OBS',
        'buttonCount': 6,
        'rows': 3,
        'columns': 5,
        'actionTypes': ['obs', 'script'],
        'containsPrivilegedActions': true,
      });
      expect(preview.name, 'OBS');
      expect(preview.containsPrivilegedActions, isTrue);
      expect(preview.actionTypes, contains('script'));
    });
  });
}
