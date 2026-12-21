import 'package:command/core/core.dart';
import 'package:command/src/config/integration_settings_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    );

void main() {
  group('IntegrationGuideCard', () {
    testWidgets(
      'starts collapsed by default and expands to show bold numbered steps and trailing children',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            const IntegrationGuideCard(
              title: 'Como configurar',
              steps: ['Primeiro passo', 'Segundo passo'],
              trailing: [
                SizedBox(height: 8),
                Text('Observação extra'),
              ],
            ),
          ),
        );

        expect(find.byType(Card), findsOneWidget);
        expect(find.byIcon(Icons.help_outline), findsOneWidget);
        expect(find.text('Como configurar'), findsOneWidget);

        final tile = tester.widget<ExpansionTile>(find.byType(ExpansionTile));
        expect(tile.childrenPadding, const EdgeInsets.fromLTRB(16, 0, 16, 16));
        expect(tile.initiallyExpanded, isFalse);

        expect(find.text('Primeiro passo'), findsNothing);
        expect(find.text('Observação extra'), findsNothing);

        await tester.tap(find.text('Como configurar'));
        await tester.pumpAndSettle();

        expect(find.text('1. '), findsOneWidget);
        expect(find.text('Primeiro passo'), findsOneWidget);
        expect(find.text('2. '), findsOneWidget);
        expect(find.text('Segundo passo'), findsOneWidget);
        expect(find.text('Observação extra'), findsOneWidget);

        final numberText = tester.widget<Text>(find.text('1. '));
        expect(numberText.style?.fontWeight, FontWeight.bold);
      },
    );

    testWidgets(
      'renders numbered steps immediately when initiallyExpanded is true',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            const IntegrationGuideCard(
              title: 'Guia inicial',
              initiallyExpanded: true,
              steps: ['Passo único'],
            ),
          ),
        );

        expect(find.text('1. '), findsOneWidget);
        expect(find.text('Passo único'), findsOneWidget);
      },
    );
  });

  group('IntegrationStatusCard', () {
    testWidgets(
      'renders StatusBanner with the given tone, icon, padding, and status text',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            const IntegrationStatusCard(
              tone: StatusBannerTone.success,
              icon: Icons.check_circle,
              text: 'Conectado.',
            ),
          ),
        );

        final banner = tester.widget<StatusBanner>(find.byType(StatusBanner));
        expect(banner.tone, StatusBannerTone.success);
        expect(banner.icon, Icons.check_circle);
        expect(banner.iconSize, 24);
        expect(
          banner.padding,
          const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        );
        expect(find.byIcon(Icons.check_circle), findsOneWidget);
        expect(find.text('Conectado.'), findsOneWidget);
      },
    );
  });

  group('IntegrationActionRow', () {
    testWidgets(
      'renders only primary action when secondary action is omitted',
      (tester) async {
        var primaryTaps = 0;

        await tester.pumpWidget(
          _wrap(
            IntegrationActionRow(
              busy: false,
              primaryLabel: 'Conectar',
              primaryIcon: Icons.link,
              onPrimaryPressed: () => primaryTaps++,
            ),
          ),
        );

        expect(
          find.byWidgetPredicate((w) => w is OutlinedButton),
          findsNothing,
        );
        expect(
          find.byWidgetPredicate((w) => w is ElevatedButton),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.link), findsOneWidget);
        expect(find.text('Conectar'), findsOneWidget);

        await tester.tap(find.text('Conectar'));
        await tester.pump();
        expect(primaryTaps, 1);
      },
    );

    testWidgets(
      'renders secondary and primary actions with 12px gap and invokes callbacks',
      (tester) async {
        var secondaryTaps = 0;
        var primaryTaps = 0;

        await tester.pumpWidget(
          _wrap(
            IntegrationActionRow(
              busy: false,
              secondaryLabel: 'Salvar',
              secondaryIcon: Icons.save,
              onSecondaryPressed: () => secondaryTaps++,
              primaryLabel: 'Conectar',
              primaryIcon: Icons.link,
              onPrimaryPressed: () => primaryTaps++,
            ),
          ),
        );

        expect(
          find.byWidgetPredicate((w) => w is OutlinedButton),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate((w) => w is ElevatedButton),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.save), findsOneWidget);
        expect(find.byIcon(Icons.link), findsOneWidget);

        final row = tester.widget<Row>(find.byType(Row).first);
        final gap = row.children.whereType<SizedBox>().single;
        expect(gap.width, 12);

        await tester.tap(find.text('Salvar'));
        await tester.tap(find.text('Conectar'));
        await tester.pump();
        expect(secondaryTaps, 1);
        expect(primaryTaps, 1);
      },
    );

    testWidgets(
      'disables both buttons and shows 16x16 progress indicator when busy',
      (tester) async {
        var secondaryTaps = 0;
        var primaryTaps = 0;

        await tester.pumpWidget(
          _wrap(
            IntegrationActionRow(
              busy: true,
              secondaryLabel: 'Salvar',
              secondaryIcon: Icons.save,
              onSecondaryPressed: () => secondaryTaps++,
              primaryLabel: 'Conectar',
              primaryIcon: Icons.link,
              onPrimaryPressed: () => primaryTaps++,
            ),
          ),
        );

        final secondaryBtn = tester.widget<OutlinedButton>(
          find.byWidgetPredicate((w) => w is OutlinedButton),
        );
        final primaryBtn = tester.widget<ElevatedButton>(
          find.byWidgetPredicate((w) => w is ElevatedButton),
        );
        expect(secondaryBtn.onPressed, isNull);
        expect(primaryBtn.onPressed, isNull);

        expect(find.byIcon(Icons.link), findsNothing);
        final spinnerFinder = find.byType(CircularProgressIndicator);
        expect(spinnerFinder, findsOneWidget);
        final spinnerBox = tester.widget<SizedBox>(
          find
              .ancestor(of: spinnerFinder, matching: find.byType(SizedBox))
              .first,
        );
        expect(spinnerBox.width, 16);
        expect(spinnerBox.height, 16);

        await tester.tap(find.text('Salvar'));
        await tester.tap(find.text('Conectar'));
        await tester.pump();
        expect(secondaryTaps, 0);
        expect(primaryTaps, 0);
      },
    );
  });
}
