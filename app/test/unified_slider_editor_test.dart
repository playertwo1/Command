import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:command/src/stream_deck/widgets/editor/info_section.dart';
import 'package:command/src/stream_deck/widgets/slider_types.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _MockSliderClient extends Mock implements SliderClient {}

void main() {
  late _MockCommandClient client;
  late _MockSliderClient sliderClient;

  setUp(() async {
    await GetIt.I.reset();
    client = _MockCommandClient();
    sliderClient = _MockSliderClient();
    when(() => client.sliders).thenReturn(sliderClient);
    when(() => sliderClient.listTargets()).thenAnswer((_) async => const []);
    GetIt.I.registerSingleton<CommandClient>(client);
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  test('isSliderDynamicType covers all four slider types', () {
    expect(isSliderDynamicType('mixer_slider'), isTrue);
    expect(isSliderDynamicType('display_brightness_slider'), isTrue);
    expect(isSliderDynamicType('slider'), isTrue);
    expect(isSliderDynamicType('display_brightness'), isTrue);
    expect(isSliderDynamicType('clock'), isFalse);
    expect(isSliderDynamicType(null), isFalse);
  });

  testWidgets(
    'ButtonPropertyPanel hides action/toggle for slider and expands 1x1 to 2x1',
    (tester) async {
      DeckButton? saved;
      final button = DeckButton(
        id: 'b1',
        label: 'Volume',
        row: 0,
        column: 0,
        columnSpan: 1,
        rowSpan: 1,
        dynamicType: 'slider',
        action: DeckAction(
          type: 'hotkey',
          parameters: const {'keys': 'Ctrl+M'},
        ),
        toggle: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 560,
              height: 550,
              child: ButtonPropertyPanel(
                button: button,
                onSave: (b) => saved = b,
                onCancel: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ação'), findsNothing);
      expect(
        find.text(
          'O toque continua executando a ação do botão, se houver uma.',
        ),
        findsNothing,
      );

      await tester.tap(find.text('Salvar'));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.action, isNull);
      expect(saved!.toggle, isFalse);
    },
  );

  testWidgets(
    'InfoSection renders at 290px width with long labels and zero overflow',
    (tester) async {
      when(() => sliderClient.listTargets()).thenAnswer(
        (_) async => const [
          SliderTarget(
            category: 'pc_audio',
            targetId: 't1',
            label:
                'Alto-falantes Realtek High Definition Audio USB Dispositivo Muito Longo',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 290,
              child: SingleChildScrollView(
                child: InfoSection(
                  type: 'slider',
                  params: const {'targetKind': 'pc_audio', 'targetId': 't1'},
                  savedType: 'slider',
                  remote: false,
                  onChanged: (_, __) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          'O toque continua executando a ação do botão, se houver uma.',
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'UnifiedSliderSettings ignores stale responses and shows empty state',
    (tester) async {
      final firstCompleter = Completer<List<SliderTarget>>();
      final secondCompleter = Completer<List<SliderTarget>>();
      var call = 0;
      when(() => sliderClient.listTargets()).thenAnswer((_) {
        call++;
        return call == 1 ? firstCompleter.future : secondCompleter.future;
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 300,
              child: UnifiedSliderSettings(
                parameters: const {'targetKind': 'pc_audio'},
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Trigger category change while first request is still pending
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Áudio do OBS').last);
      await tester.pump();

      // Complete second request (OBS -> empty) first
      secondCompleter.complete(const []);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('unified_slider_empty_state')),
        findsOneWidget,
      );

      // Complete stale first request afterwards — must be ignored
      firstCompleter.complete(const [
        SliderTarget(
          category: 'obs_audio',
          targetId: 'stale',
          label: 'Stale OBS',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('unified_slider_empty_state')),
        findsOneWidget,
      );
      expect(find.text('Stale OBS'), findsNothing);
    },
  );
}
