import 'package:command/src/stream_deck/layout/desktop_profile_flows.dart';
import 'package:command/src/stream_deck/layout/desktop_shortcuts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('desktop_shortcuts', () {
    test(
      'GuardedDeckAction blocks invocation and key consumption when ignored',
      () {
        var ignored = true;
        var invoked = 0;
        final action = GuardedDeckAction<UndoDeckIntent>(
          shouldIgnore: () => ignored,
          onInvoke: () => invoked++,
        );

        const intent = UndoDeckIntent();
        expect(action.isEnabled(intent), isFalse);
        expect(action.consumesKey(intent), isFalse);
        action.invoke(intent);
        expect(invoked, 0);

        ignored = false;
        expect(action.isEnabled(intent), isTrue);
        expect(action.consumesKey(intent), isTrue);
        action.invoke(intent);
        expect(invoked, 1);
      },
    );

    testWidgets(
      'shouldIgnoreDeckShortcut returns true while TextField is focused',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);
        late BuildContext capturedContext;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  capturedContext = context;
                  return TextField(focusNode: focusNode);
                },
              ),
            ),
          ),
        );

        expect(
          shouldIgnoreDeckShortcut(capturedContext, mounted: true),
          isFalse,
        );

        focusNode.requestFocus();
        await tester.pump();
        expect(
          shouldIgnoreDeckShortcut(capturedContext, mounted: true),
          isTrue,
        );
        expect(
          deckDesktopShortcuts[const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
          )],
          isA<UndoDeckIntent>(),
        );
      },
    );
  });

  group('desktop_profile_flows', () {
    testWidgets(
      'guardDirtyDeckDraft proceeds immediately when clean and prompts when dirty',
      (tester) async {
        var proceeded = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextButton(
                      onPressed: () => guardDirtyDeckDraft(
                        context,
                        isDirty: false,
                        proceed: () => proceeded++,
                      ),
                      child: const Text('Clean'),
                    ),
                    TextButton(
                      onPressed: () => guardDirtyDeckDraft(
                        context,
                        isDirty: true,
                        proceed: () => proceeded++,
                      ),
                      child: const Text('Dirty'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Clean'));
        await tester.pumpAndSettle();
        expect(proceeded, 1);

        await tester.tap(find.text('Dirty'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(proceeded, 1);

        await tester.tap(find.text('Continuar editando'));
        await tester.pumpAndSettle();
        expect(proceeded, 1);

        await tester.tap(find.text('Dirty'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Descartar'));
        await tester.pumpAndSettle();
        expect(proceeded, 2);
      },
    );
  });
}
