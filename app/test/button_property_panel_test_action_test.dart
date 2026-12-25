import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('Testar button is disabled when button has no primary action', (
    tester,
  ) async {
    var saved = false;
    final button = DeckButton(id: 'b1', row: 0, column: 0, label: 'Empty');

    await tester.pumpWidget(
      _wrap(
        ButtonPropertyPanel(
          button: button,
          onSave: (_) => saved = true,
          onTestAction: (_, {confirmed = false}) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final testButton = tester.widget<OutlinedButton>(
      find.byType(OutlinedButton).last,
    );
    expect(testButton.onPressed, isNull);
    expect(saved, isFalse);
  });

  testWidgets(
    'executes draft action without invoking onSave and handles 409 retry',
    (tester) async {
      var saved = false;
      final calls = <(DeckAction, bool)>[];
      final button = DeckButton(
        id: 'b2',
        row: 0,
        column: 0,
        label: 'Play',
        action: DeckAction(
          type: 'media',
          parameters: const {'command': 'play_pause'},
        ),
      );

      await tester.pumpWidget(
        _wrap(
          ButtonPropertyPanel(
            button: button,
            onSave: (_) => saved = true,
            onTestAction: (action, {confirmed = false}) async {
              calls.add((action, confirmed));
              if (!confirmed) {
                throw DioException(
                  requestOptions: RequestOptions(
                    path: '/api/StreamDeck/execute',
                  ),
                  response: Response(
                    requestOptions: RequestOptions(
                      path: '/api/StreamDeck/execute',
                    ),
                    statusCode: 409,
                    data: {'code': 'CONFIRMATION_REQUIRED'},
                  ),
                  type: DioExceptionType.badResponse,
                );
              }
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(OutlinedButton).last);
      await tester.pumpAndSettle();

      // Confirmation dialog appears on 409.
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(saved, isFalse);
      expect(calls.length, 2);
      expect(calls[0].$2, isFalse);
      expect(calls[1].$2, isTrue);
      expect(calls[1].$1.type, 'media');
    },
  );

  testWidgets('disables Testar for remote privileged actions on mobile', (
    tester,
  ) async {
    final button = DeckButton(
      id: 'b3',
      row: 0,
      column: 0,
      label: 'App',
      action: DeckAction(
        type: 'launch_app',
        parameters: const {'path': 'notepad.exe'},
      ),
    );

    await tester.pumpWidget(
      _wrap(
        ButtonPropertyPanel(
          button: button,
          onSave: (_) {},
          onTestAction: (_, {confirmed = false}) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final testButton = tester.widget<OutlinedButton>(
      find.byType(OutlinedButton).last,
    );
    expect(testButton.onPressed, isNull);
  });
}
