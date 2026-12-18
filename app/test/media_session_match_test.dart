import 'package:command/core/core.dart';
import 'package:command/src/home/media_command_error.dart';
import 'package:command/src/home/media_session_match.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

MediaSession s(String id, {bool ambiguous = false}) =>
    MediaSession(id: id, ambiguous: ambiguous, canPlayPause: true);

Map<String, MediaSession> byId(List<MediaSession> l) =>
    {for (final x in l) x.id!: x};

DioException withBody(int code, Object? data) {
  final req = RequestOptions(path: '/api/v1/Media/sessions/x/command');
  return DioException(
      requestOptions: req,
      response: Response(requestOptions: req, statusCode: code, data: data));
}

void main() {
  group('matchMediaSession', () {
    test('id idêntico ao nome do app vale', () {
      final m = matchMediaSession('chrome.exe', byId([s('chrome.exe'), s('Spotify.exe')]));
      expect(m, isA<MediaSessionFound>());
      expect((m as MediaSessionFound).session.id, 'chrome.exe');
    });

    test('abas resolvidas pelo PC (só uma tocando) não são ambíguas', () {
      final m = matchMediaSession(
          'chrome.exe',
          byId([MediaSession(id: 'chrome.exe', resolvedByPlaying: true, canPlayPause: true)]));
      expect(m, isA<MediaSessionFound>());
      expect((m as MediaSessionFound).session.resolvedByPlaying, isTrue);
    });

    test('nome parcial com uma só candidata funciona', () {
      final m = matchMediaSession('Spotify', byId([s('chrome.exe'), s('Spotify.exe')]));
      expect((m as MediaSessionFound).session.id, 'Spotify.exe');
    });

    test('nome parcial com várias candidatas é ambíguo, não a primeira', () {
      final m = matchMediaSession(
          'Music', byId([s('AppleMusic.exe'), s('YouTubeMusic.exe')]));
      expect(m, isA<MediaSessionAmbiguous>());
      expect((m as MediaSessionAmbiguous).candidates, 2);
    });

    test('duas abas do mesmo navegador (ambiguous do backend) são ambíguas', () {
      final m = matchMediaSession('chrome.exe', byId([s('chrome.exe', ambiguous: true)]));
      expect(m, isA<MediaSessionAmbiguous>());
    });

    test('player fechado ou nome vazio: nenhuma sessão', () {
      expect(matchMediaSession('Tidal', byId([s('chrome.exe')])), isA<MediaSessionNone>());
      expect(matchMediaSession(null, byId([s('chrome.exe')])), isA<MediaSessionNone>());
      expect(matchMediaSession('x', const {}), isA<MediaSessionNone>());
    });
  });

  group('describeMediaCommandError', () {
    test('cada código do backend tem texto próprio', () {
      expect(describeMediaCommandError(withBody(409, {'error': 'ambiguous'})),
          contains('mais de uma aba'));
      expect(describeMediaCommandError(withBody(404, {'error': 'not_found'})),
          contains('não está mais ativo'));
      expect(describeMediaCommandError(withBody(404, {'error': 'no_session'})),
          contains('Nenhum player'));
      expect(describeMediaCommandError(withBody(422, {'error': 'rejected'})),
          contains('não aceitou'));
      expect(describeMediaCommandError(withBody(422, {'error': 'session_gone'})),
          contains('fechado'));
      expect(describeMediaCommandError(withBody(503, {'error': 'unavailable'})),
          contains('não está respondendo'));
    });

    test('sem resposta (PC fora) e corpo desconhecido não vazam texto técnico', () {
      final req = RequestOptions(path: '/x');
      final off = describeMediaCommandError(
          DioException(requestOptions: req, type: DioExceptionType.connectionError));
      expect(off, contains('O PC não respondeu'));
      final other = describeMediaCommandError(withBody(400, null));
      expect(other, contains('Não foi possível'));
      expect(other, isNot(contains('DioException')));
      expect(describeMediaCommandError(StateError('x')), contains('Não foi possível'));
    });
  });

  test('MediaSession lê o campo ambiguous do backend e o default é false', () {
    expect(MediaSession.fromJson({'id': 'a', 'ambiguous': true}).ambiguous, isTrue);
    expect(MediaSession.fromJson({'id': 'a'}).ambiguous, isFalse);
    expect(s('a').copyWith(ambiguous: true).ambiguous, isTrue);
  });

  group('MediaControlWidget', () {
    Future<List<String>> pump(WidgetTester t, MediaSession session) async {
      final sent = <String>[];
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MediaControlWidget(session: session, onCommand: sent.add),
        ),
      ));
      for (final icon in [Icons.skip_previous, Icons.play_arrow, Icons.skip_next]) {
        await t.tap(find.byIcon(icon), warnIfMissed: false);
      }
      await t.pump(const Duration(seconds: 5));
      return sent;
    }

    testWidgets('sessão ambígua desliga todos os comandos e explica', (t) async {
      final sent = await pump(
          t,
          MediaSession(
              id: 'chrome.exe',
              ambiguous: true,
              canPlayPause: true,
              canGoNext: true,
              canGoPrevious: true));
      expect(sent, isEmpty);
      expect(find.textContaining('não as distingue'), findsOneWidget);
    });

    testWidgets('só habilita o que a fonte suporta', (t) async {
      final sent = await pump(
          t, MediaSession(id: 'AppleMusic', canPlayPause: true, canGoNext: false));
      expect(sent, ['playpause']);
    });
  });
}
