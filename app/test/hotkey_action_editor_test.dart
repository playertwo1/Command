import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/hotkey_action_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  group('Hotkey parsing and formatting helpers', () {
    test(
      'parseAllowlistedHotkey parses canonical and aliased allowlist keys',
      () {
        final ctrlC = parseAllowlistedHotkey('ctrl+c');
        expect(ctrlC, isNotNull);
        expect(ctrlC!.modifiers, {'Ctrl'});
        expect(ctrlC.baseKey, 'C');
        expect(ctrlC.format(), 'Ctrl+C');

        final combo = parseAllowlistedHotkey('shift + control + f5');
        expect(combo, isNotNull);
        expect(combo!.format(), 'Ctrl+Shift+F5');

        final media = parseAllowlistedHotkey('play_pause');
        expect(media, isNotNull);
        expect(media!.modifiers, isEmpty);
        expect(media.baseKey, 'Media_Play_Pause');

        final winOnly = parseAllowlistedHotkey('Win');
        expect(winOnly, isNotNull);
        expect(winOnly!.modifiers, isEmpty);
        expect(winOnly.baseKey, 'Win');
      },
    );

    test('parseAllowlistedHotkey returns null for legacy SendKeys syntax', () {
      expect(parseAllowlistedHotkey('^C'), isNull);
      expect(parseAllowlistedHotkey('{F5}'), isNull);
      expect(parseAllowlistedHotkey('%{TAB}'), isNull);
      expect(parseAllowlistedHotkey(''), isNull);
    });

    test(
      'logicalKeyToAllowlistName maps standard, function, nav, and media keys',
      () {
        expect(logicalKeyToAllowlistName(LogicalKeyboardKey.keyC), 'C');
        expect(logicalKeyToAllowlistName(LogicalKeyboardKey.f5), 'F5');
        expect(logicalKeyToAllowlistName(LogicalKeyboardKey.escape), 'Esc');
        expect(logicalKeyToAllowlistName(LogicalKeyboardKey.tab), 'Tab');
        expect(
          logicalKeyToAllowlistName(LogicalKeyboardKey.mediaPlayPause),
          'Media_Play_Pause',
        );
        expect(
          logicalKeyToAllowlistName(LogicalKeyboardKey.audioVolumeMute),
          'Volume_Mute',
        );
        expect(logicalKeyToAllowlistName(LogicalKeyboardKey.numpad5), '5');
      },
    );
  });

  group('HotkeyActionEditor widget', () {
    testWidgets('captures Ctrl+C via Record button and stops recording', (
      tester,
    ) async {
      final emitted = <Map<String, String>>[];

      await tester.pumpWidget(
        _wrap(
          HotkeyActionEditor(
            args: ActionEditorArgs(
              initial: const {},
              onChanged: emitted.add,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
              remote: false,
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('hotkey_record_button')));
      await tester.pump();
      expect(find.byKey(const Key('hotkey_cancel_button')), findsOneWidget);

      // Modifier-only press must NOT commit or stop recording.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(emitted, isEmpty);
      expect(find.byKey(const Key('hotkey_cancel_button')), findsOneWidget);

      // Pressing C with Ctrl held commits Ctrl+C and exits recording.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(emitted, [
        {'keys': 'Ctrl+C'},
      ]);
      expect(find.byKey(const Key('hotkey_record_button')), findsOneWidget);
      expect(find.text('Ctrl+C'), findsOneWidget);
    });

    testWidgets('captures Ctrl+Shift+F5 via Record button', (tester) async {
      final emitted = <Map<String, String>>[];

      await tester.pumpWidget(
        _wrap(
          HotkeyActionEditor(
            args: ActionEditorArgs(
              initial: const {},
              onChanged: emitted.add,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
              remote: false,
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('hotkey_record_button')));
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(emitted, isEmpty);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.f5);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(emitted, [
        {'keys': 'Ctrl+Shift+F5'},
      ]);
    });

    testWidgets(
      'Cancel exits recording without modifying shortcut and Esc can be picked',
      (tester) async {
        final emitted = <Map<String, String>>[];

        await tester.pumpWidget(
          _wrap(
            HotkeyActionEditor(
              args: ActionEditorArgs(
                initial: const {'keys': 'Alt+Tab'},
                onChanged: emitted.add,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: false,
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('hotkey_record_button')));
        await tester.pump();
        expect(find.byKey(const Key('hotkey_cancel_button')), findsOneWidget);

        await tester.tap(find.byKey(const Key('hotkey_cancel_button')));
        await tester.pump();

        expect(emitted, isEmpty);
        expect(find.byKey(const Key('hotkey_record_button')), findsOneWidget);
        expect(find.text('Alt+Tab'), findsOneWidget);

        // Select Esc via preset/picker even without recording.
        await tester.ensureVisible(find.byKey(const Key('hotkey_preset_Esc')));
        await tester.tap(find.byKey(const Key('hotkey_preset_Esc')));
        await tester.pump();

        expect(emitted.last, {'keys': 'Esc'});
      },
    );

    testWidgets(
      'mobile mode (remote: true) supports modifier chips + picker and hides raw SendKeys',
      (tester) async {
        final emitted = <Map<String, String>>[];

        await tester.pumpWidget(
          _wrap(
            HotkeyActionEditor(
              args: ActionEditorArgs(
                initial: const {},
                onChanged: emitted.add,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: true,
              ),
            ),
          ),
        );

        // Raw SendKeys expansion must NOT be rendered on mobile.
        expect(find.byKey(const Key('hotkey_raw_expansion')), findsNothing);
        expect(find.byKey(const Key('hotkey_raw_input')), findsNothing);

        // Toggle Ctrl and Shift modifier chips.
        await tester.tap(find.byKey(const Key('hotkey_mod_Ctrl')));
        await tester.tap(find.byKey(const Key('hotkey_mod_Shift')));
        await tester.pump();
        expect(emitted, isEmpty); // Waiting for base key

        // Switch category to Function and pick F5.
        await tester.tap(find.byKey(const Key('hotkey_cat_function')));
        await tester.pump();

        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('F5').last);
        await tester.pumpAndSettle();

        expect(emitted, [
          {'keys': 'Ctrl+Shift+F5'},
        ]);

        // Toggling Shift off updates the combination immediately.
        await tester.tap(find.byKey(const Key('hotkey_mod_Shift')));
        await tester.pump();
        expect(emitted.last, {'keys': 'Ctrl+F5'});
      },
    );

    testWidgets(
      'PC mode (remote: false) preserves legacy SendKeys values (^C, {F5})',
      (tester) async {
        final emitted = <Map<String, String>>[];

        await tester.pumpWidget(
          _wrap(
            HotkeyActionEditor(
              args: ActionEditorArgs(
                initial: const {'keys': '^C'},
                onChanged: emitted.add,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: false,
              ),
            ),
          ),
        );

        // Legacy value is displayed and not overwritten on init.
        expect(emitted, isEmpty);
        expect(find.text('^C'), findsWidgets);
        expect(find.byKey(const Key('hotkey_raw_expansion')), findsOneWidget);
        expect(find.byKey(const Key('hotkey_raw_input')), findsOneWidget);

        // Editing raw input to another legacy SendKeys value preserves it verbatim.
        await tester.enterText(
          find.byKey(const Key('hotkey_raw_input')),
          '{F5}',
        );
        await tester.pump();

        expect(emitted.last, {'keys': '{F5}'});
      },
    );

    testWidgets(
      'fallbackActionCatalog and ActionPicker use HotkeyActionEditor on PC and mobile',
      (tester) async {
        final hotkeySchema = fallbackActionCatalog.firstWhere(
          (s) => s.type == 'hotkey',
        );
        expect(hotkeySchema.editor, 'hotkey');
        expect(hotkeySchema.fields.any((f) => f.key == 'keys'), isTrue);

        for (final isRemote in [false, true]) {
          await tester.pumpWidget(
            _wrap(
              ActionPicker(
                initial: isRemote
                    ? null
                    : DeckAction(
                        type: 'hotkey',
                        parameters: const {'keys': 'Ctrl+C'},
                      ),
                onChanged: (_) {},
                remote: isRemote,
                suggestLabel: (_) {},
                suggestIcon: (_) {},
              ),
            ),
          );
          await tester.pump();

          if (isRemote) {
            // Select 'hotkey' from the searchable action picker when creating a new action on mobile.
            await tester.tap(find.byKey(ActionPicker.typePickerKey).first);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Atalho de teclado').last);
            await tester.pumpAndSettle();
          }

          expect(find.byType(HotkeyActionEditor), findsOneWidget);
        }
      },
    );

    testWidgets(
      'announces recording prompt, suppresses modifier-only chatter, announces capture error assertively while keeping focus, and announces captured shortcut',
      (tester) async {
        final handle = tester.ensureSemantics();

        final announcements = <Map<String, dynamic>>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              (dynamic message) async {
                if (message is Map && message['type'] == 'announce') {
                  announcements.add(
                    Map<String, dynamic>.from(message['data'] as Map),
                  );
                }
                return null;
              },
            );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
                SystemChannels.accessibility,
                null,
              );
        });

        await tester.pumpWidget(
          _wrap(
            HotkeyActionEditor(
              args: ActionEditorArgs(
                initial: const {},
                onChanged: (_) {},
                suggestLabel: (_) {},
                suggestIcon: (_) {},
                remote: false,
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          tester.getSemantics(find.byType(AccessibleStatusRegion).first),
          matchesSemantics(isLiveRegion: true),
        );
        expect(announcements.last['message'], 'Nenhum atalho definido');
        expect(announcements.last['assertiveness'], isNull);

        // Start recording -> announces prompt politely and focuses recording node.
        await tester.tap(find.byKey(const Key('hotkey_record_button')));
        await tester.pump();
        final recordFocus = FocusManager.instance.primaryFocus;
        expect(recordFocus?.debugLabel, 'hotkey_record');
        expect(
          announcements.last['message'],
          'Pressione a combinação de teclas…',
        );
        expect(announcements.last['assertiveness'], isNull);

        final countAfterRecordStart = announcements.length;

        // Holding modifier keys must NOT emit repeated announcements.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(announcements, hasLength(countAfterRecordStart));
        expect(recordFocus!.hasFocus, isTrue);

        // Pressing an unsupported key announces _captureError assertively without losing focus.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.capsLock);
        await tester.pump();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.capsLock);
        await tester.pump();

        expect(recordFocus.hasFocus, isTrue);
        expect(find.byType(AccessibleStatusRegion), findsNWidgets(2));
        expect(
          tester.getSemantics(find.byType(AccessibleStatusRegion).last),
          matchesSemantics(isLiveRegion: true),
        );
        expect(
          announcements.last['message'],
          'Tecla não suportada para atalho.',
        );
        expect(
          announcements.last['assertiveness'],
          Assertiveness.assertive.index,
        );

        // Pressing F5 commits Ctrl+Shift+F5 and announces politely.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.f5);
        await tester.pump();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.f5);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();

        expect(announcements.last['message'], 'Ctrl+Shift+F5');
        expect(announcements.last['assertiveness'], isNull);
        handle.dispose();
      },
    );
  });
}
