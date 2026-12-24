import 'package:command/core/core.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/action_type_picker_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const scriptSchema = ActionSchema(
    type: 'script',
    title: 'Executar script',
    icon: 'terminal',
    category: 'Automação',
    privileged: true,
    fields: [],
  );

  const mediaSchema = ActionSchema(
    type: 'media',
    title: 'Mídia',
    icon: 'play_arrow',
    category: 'Mídia',
    privileged: false,
    fields: [],
  );

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );
  }

  group('Script execution policy UX (Item 9)', () {
    testWidgets(
      'ActionTypePickerDialog shows Disabled on PC badge when scripts are disabled',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            const ActionTypePickerDialog(
              schemas: [mediaSchema, scriptSchema],
              currentType: 'none',
              scriptsEnabled: false,
            ),
          ),
        );

        expect(
          find.byKey(ActionTypePickerDialog.scriptDisabledBadgeKey),
          findsOneWidget,
        );
        expect(find.text('Desativado no PC'), findsOneWidget);
      },
    );

    testWidgets(
      'ActionTypePickerDialog hides Disabled on PC badge when scripts are enabled',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            const ActionTypePickerDialog(
              schemas: [mediaSchema, scriptSchema],
              currentType: 'none',
              scriptsEnabled: true,
            ),
          ),
        );

        expect(
          find.byKey(ActionTypePickerDialog.scriptDisabledBadgeKey),
          findsNothing,
        );
      },
    );

    testWidgets(
      'ActionPicker renders warning guidance banner when script action is selected and host scripts are disabled',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            ActionPicker(
              initial: DeckAction(type: 'script'),
              onChanged: (_) {},
              remote: false,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
              scriptsEnabled: false,
            ),
          ),
        );

        expect(
          find.byKey(ActionPicker.scriptDisabledBannerKey),
          findsOneWidget,
        );
        expect(
          find.textContaining('Permitir execução de scripts'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'ActionPicker hides warning guidance banner when host scripts are enabled',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            ActionPicker(
              initial: DeckAction(type: 'script'),
              onChanged: (_) {},
              remote: false,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
              scriptsEnabled: true,
            ),
          ),
        );

        expect(find.byKey(ActionPicker.scriptDisabledBannerKey), findsNothing);
      },
    );

    testWidgets(
      'SecurityCenterCard shows script policy status and tray guidance when disabled',
      (tester) async {
        await tester.pumpWidget(
          wrap(const SecurityCenterCard(scriptsEnabled: false)),
        );

        expect(
          find.byKey(SecurityCenterCard.scriptPolicyCardKey),
          findsOneWidget,
        );
        expect(find.text('Execução de scripts no PC'), findsOneWidget);
        expect(find.text('Desativado no PC'), findsOneWidget);
        expect(
          find.textContaining('Permitir execução de scripts'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'SecurityCenterCard shows enabled status when host scripts are enabled',
      (tester) async {
        await tester.pumpWidget(
          wrap(const SecurityCenterCard(scriptsEnabled: true)),
        );

        expect(
          find.byKey(SecurityCenterCard.scriptPolicyCardKey),
          findsOneWidget,
        );
        expect(find.text('Ativado no PC'), findsOneWidget);
      },
    );
  });
}
