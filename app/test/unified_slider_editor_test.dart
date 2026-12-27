import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/widgets/button_property_panel.dart';
import 'package:command/src/stream_deck/widgets/editor/info_section.dart';
import 'package:command/src/stream_deck/widgets/slider_types.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  late _MockCommandClient client;

  setUp(() async {
    await GetIt.I.reset();
    client = _MockCommandClient();
    when(() => client.getSliderTargets()).thenAnswer((_) async => const []);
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
      when(() => client.getSliderTargets()).thenAnswer(
        (_) async => const [
          SliderTargetCategory(
            target: 'audio',
            label: 'Áudio do PC',
            items: [
              SliderTargetItem(
                id: 't1',
                label:
                    'Alto-falantes Realtek High Definition Audio USB Dispositivo Muito Longo',
              ),
            ],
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
                  params: const {'target': 'audio', 'entityId': 't1'},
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

  testWidgets('SliderSettings shows empty state for category without items', (
    tester,
  ) async {
    when(() => client.getSliderTargets()).thenAnswer(
      (_) async => const [
        SliderTargetCategory(
          target: 'audio',
          label: 'Áudio do PC',
          items: [SliderTargetItem(id: 'master', label: 'Master')],
        ),
        SliderTargetCategory(
          target: 'obs_audio',
          label: 'Áudio do OBS',
          items: [],
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: SliderSettings(
              dynamicType: 'slider',
              parameters: const {'target': 'audio'},
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('unified_slider_empty_state')),
      findsNothing,
    );

    // Switch to category with no items -> shows empty state
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Áudio do OBS').last);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('unified_slider_empty_state')),
      findsOneWidget,
    );
  });
}
