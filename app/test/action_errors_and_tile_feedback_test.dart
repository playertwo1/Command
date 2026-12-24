import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDeckClient extends CommandClient {
  _FakeDeckClient({this.onPress, this.profilesPayload = const []})
    : super(baseUrl: 'http://localhost:4787');

  final Future<void> Function(
    String profileId,
    String buttonId,
    String gesture,
    bool confirmed,
  )?
  onPress;
  final List<DeckProfile> profilesPayload;
  int getProfilesCalls = 0;

  @override
  Future<void> pressButton(
    String profileId,
    String buttonId, {
    String gesture = 'tap',
    bool confirmed = false,
  }) async {
    if (onPress != null) {
      await onPress!(profileId, buttonId, gesture, confirmed);
    }
  }

  @override
  Future<List<DeckProfile>> getProfiles() async {
    getProfilesCalls++;
    return profilesPayload;
  }
}

DioException _httpError(int statusCode, Object? data) {
  final req = RequestOptions(path: '/api/StreamDeck/press');
  return DioException(
    requestOptions: req,
    response: Response(requestOptions: req, statusCode: statusCode, data: data),
    type: DioExceptionType.badResponse,
  );
}

DeckProfile _profileWith(DeckButton button) => DeckProfile(
  id: 'profile-1',
  name: 'Main',
  rows: 3,
  columns: 3,
  buttons: [button],
);

DeckButton _button(String id, {String actionType = 'obs'}) => DeckButton(
  id: id,
  label: 'Test',
  row: 0,
  column: 0,
  action: DeckAction(type: actionType),
);

void main() {
  group('StreamDeckController.executeButtonAction', () {
    test(
      'parses HTTP 400 UNKNOWN_ACTION, sets actionFailure and failedButtonId, returns false',
      () async {
        final btn = _button('btn-unknown', actionType: 'does_not_exist');
        final client = _FakeDeckClient(
          onPress: (_, __, ___, ____) async => throw _httpError(400, {
            'errorCode': 'UNKNOWN_ACTION',
            'error': 'Tipo de ação desconhecido: does_not_exist.',
          }),
        );
        final controller = StreamDeckController(
          client: client,
          failureHighlightDuration: Duration.zero,
        );
        addTearDown(controller.dispose);
        final profile = _profileWith(btn);
        controller.profiles.value = [profile];
        controller.currentProfile.value = profile;

        final ok = await controller.executeButtonAction(btn);

        expect(ok, isFalse);
        expect(
          controller.actionFailure.value,
          'Tipo de ação desconhecido: does_not_exist.',
        );
        expect(controller.failedButtonId.value, 'btn-unknown');
      },
    );

    test(
      'parses HTTP 500 ACTION_EXECUTION_FAILED, sets actionFailure and failedButtonId, returns false',
      () async {
        final btn = _button('btn-obs', actionType: 'obs');
        final client = _FakeDeckClient(
          onPress: (_, __, ___, ____) async => throw _httpError(500, {
            'errorCode': 'ACTION_EXECUTION_FAILED',
            'error': 'Não foi possível executar a ação.',
          }),
        );
        final controller = StreamDeckController(
          client: client,
          failureHighlightDuration: Duration.zero,
        );
        addTearDown(controller.dispose);
        final profile = _profileWith(btn);
        controller.profiles.value = [profile];
        controller.currentProfile.value = profile;

        final ok = await controller.executeButtonAction(btn);

        expect(ok, isFalse);
        expect(
          controller.actionFailure.value,
          'Não foi possível executar a ação.',
        );
        expect(controller.failedButtonId.value, 'btn-obs');
      },
    );

    test('preserves APP_NOT_FOUND feedback and marks failed button', () async {
      final btn = _button('btn-app', actionType: 'catalog_app');
      final client = _FakeDeckClient(
        onPress: (_, __, ___, ____) async => throw _httpError(409, {
          'errorCode': 'APP_NOT_FOUND',
          'error': 'custom',
        }),
      );
      final controller = StreamDeckController(
        client: client,
        failureHighlightDuration: Duration.zero,
      );
      addTearDown(controller.dispose);
      final profile = _profileWith(btn);
      controller.profiles.value = [profile];
      controller.currentProfile.value = profile;

      final ok = await controller.executeButtonAction(btn);

      expect(ok, isFalse);
      expect(
        controller.actionFailure.value,
        'App não encontrado. Edite o botão para escolher outro aplicativo.',
      );
      expect(controller.failedButtonId.value, 'btn-app');
    });

    test(
      'preserves HTTP 404 profile reload and returns true without actionFailure',
      () async {
        final btn = _button('btn-stale');
        final client = _FakeDeckClient(
          onPress: (_, __, ___, ____) async => throw _httpError(404, null),
          profilesPayload: const [],
        );
        final controller = StreamDeckController(
          client: client,
          failureHighlightDuration: Duration.zero,
        );
        addTearDown(controller.dispose);
        final profile = _profileWith(btn);
        controller.profiles.value = [profile];
        controller.currentProfile.value = profile;

        final ok = await controller.executeButtonAction(btn);

        expect(ok, isTrue);
        expect(controller.actionFailure.value, isNull);
        expect(controller.failedButtonId.value, isNull);
        expect(client.getProfilesCalls, 1);
      },
    );

    test(
      'preserves offline fallback (actionFailure null) on network error',
      () async {
        final btn = _button('btn-offline');
        final client = _FakeDeckClient(
          onPress: (_, __, ___, ____) async => throw DioException(
            requestOptions: RequestOptions(path: '/api/StreamDeck/press'),
            type: DioExceptionType.connectionTimeout,
          ),
        );
        final controller = StreamDeckController(
          client: client,
          failureHighlightDuration: Duration.zero,
        );
        addTearDown(controller.dispose);
        final profile = _profileWith(btn);
        controller.profiles.value = [profile];
        controller.currentProfile.value = profile;

        final ok = await controller.executeButtonAction(btn);

        expect(ok, isFalse);
        expect(controller.actionFailure.value, isNull);
        expect(controller.failedButtonId.value, 'btn-offline');
      },
    );

    test('auto-clears failedButtonId after highlight duration', () async {
      final btn = _button('btn-flash');
      final client = _FakeDeckClient(
        onPress: (_, __, ___, ____) async => throw _httpError(500, {
          'errorCode': 'ACTION_EXECUTION_FAILED',
          'error': 'Falha',
        }),
      );
      final controller = StreamDeckController(
        client: client,
        failureHighlightDuration: const Duration(milliseconds: 30),
      );
      addTearDown(controller.dispose);
      final profile = _profileWith(btn);
      controller.profiles.value = [profile];
      controller.currentProfile.value = profile;

      final ok = await controller.executeButtonAction(btn);
      expect(ok, isFalse);
      expect(controller.failedButtonId.value, 'btn-flash');

      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(controller.failedButtonId.value, isNull);
    });
  });

  group('DeckTile visual feedback', () {
    Widget wrapTile(Widget tile, {DeckTileStyle style = DeckTileStyle.solid}) {
      final scheme = ColorScheme.fromSeed(
        seedColor: Colors.blue,
        brightness: Brightness.dark,
      );
      return MaterialApp(
        theme: ThemeData.from(
          colorScheme: scheme,
        ).copyWith(extensions: [DeckTheme.fromScheme(scheme, style: style)]),
        home: Scaffold(
          body: Center(child: SizedBox(width: 110, height: 110, child: tile)),
        ),
      );
    }

    testWidgets('shows pressed highlight on tap down and clears on tap up', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        wrapTile(
          DeckTile(
            onTap: () => tapped = true,
            haptic: 'off',
            child: const Text('OBS'),
          ),
        ),
      );

      expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('OBS')),
      );
      await tester.pump();
      expect(find.byKey(DeckTile.pressedOverlayKey), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
      expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);
    });

    testWidgets('resets pressed highlight on tap cancel', (tester) async {
      await tester.pumpWidget(
        wrapTile(
          DeckTile(onTap: () {}, haptic: 'off', child: const Text('CancelMe')),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('CancelMe')),
      );
      await tester.pump();
      expect(find.byKey(DeckTile.pressedOverlayKey), findsOneWidget);

      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);
    });

    testWidgets('resets pressed highlight when parent scrollable scrolls', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(
                    width: 120,
                    height: 120,
                    child: DeckTile(
                      onTap: () {},
                      haptic: 'off',
                      child: const Text('ScrollTile'),
                    ),
                  ),
                  const SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('ScrollTile')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(DeckTile.pressedOverlayKey), findsOneWidget);

      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(DeckTile.pressedOverlayKey), findsNothing);
    });

    testWidgets(
      'renders error indicator when failed is true across all tile styles',
      (tester) async {
        for (final style in DeckTileStyle.values) {
          await tester.pumpWidget(
            wrapTile(
              DeckTile(
                failed: true,
                onTap: () {},
                haptic: 'off',
                child: Text(style.name),
              ),
              style: style,
            ),
          );
          await tester.pump();

          expect(
            find.byKey(DeckTile.errorIndicatorKey),
            findsOneWidget,
            reason: 'Expected error indicator for style ${style.name}',
          );
          expect(
            find.byIcon(Icons.error_outline),
            findsOneWidget,
            reason: 'Expected error icon for style ${style.name}',
          );
        }
      },
    );
  });
}
