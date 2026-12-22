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

  group('IntegrationSettingsScaffold', () {
    testWidgets(
      'renders SectionStateView loading state when loading is true',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: IntegrationSettingsScaffold(
              title: 'Discord',
              loading: true,
              children: [Text('Conteúdo')],
            ),
          ),
        );

        expect(find.text('Discord'), findsOneWidget);
        final stateView =
            tester.widget<SectionStateView>(find.byType(SectionStateView));
        expect(stateView.kind, SectionStateKind.loading);
        expect(find.text('Conteúdo'), findsNothing);
      },
    );

    testWidgets(
      'renders SectionStateView error state with retry callback when errorMessage is set',
      (tester) async {
        var retries = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: IntegrationSettingsScaffold(
              title: 'OBS',
              errorMessage: 'O PC não respondeu.',
              onRetry: () => retries++,
              children: const [Text('Conteúdo')],
            ),
          ),
        );

        final stateView =
            tester.widget<SectionStateView>(find.byType(SectionStateView));
        expect(stateView.kind, SectionStateKind.error);
        expect(find.text('O PC não respondeu.'), findsOneWidget);
        expect(find.text('Conteúdo'), findsNothing);

        await tester.tap(find.text('Tentar novamente'));
        await tester.pump();
        expect(retries, 1);
      },
    );

    testWidgets(
      'centers ListView content at maxWidth 560 when loaded',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: IntegrationSettingsScaffold(
              title: 'Tuya',
              children: [Text('Conteúdo carregado')],
            ),
          ),
        );

        expect(find.byType(SectionStateView), findsNothing);
        expect(find.text('Conteúdo carregado'), findsOneWidget);
        final constrained = tester.widget<ConstrainedBox>(
          find
              .ancestor(
                of: find.byType(ListView),
                matching: find.byType(ConstrainedBox),
              )
              .first,
        );
        expect(constrained.constraints.maxWidth, 560);
      },
    );
  });

  group('IntegrationSecretField', () {
    testWidgets(
      'wraps LabeledTextField with AccessibleIconButton visibility toggle',
      (tester) async {
        final ctrl = TextEditingController(text: 's3cr3t');
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          _wrap(
            IntegrationSecretField(
              controller: ctrl,
              labelText: 'Client Secret',
              showTooltip: 'Mostrar segredo',
              hideTooltip: 'Ocultar segredo',
            ),
          ),
        );

        expect(find.byType(LabeledTextField), findsOneWidget);
        expect(find.byType(AccessibleIconButton), findsOneWidget);

        var field = tester.widget<TextField>(find.byType(TextField));
        expect(field.obscureText, isTrue);
        var toggle = tester
            .widget<AccessibleIconButton>(find.byType(AccessibleIconButton));
        expect(toggle.tooltip, 'Mostrar segredo');
        expect(toggle.toggled, isFalse);

        await tester.tap(find.byType(AccessibleIconButton));
        await tester.pump();

        field = tester.widget<TextField>(find.byType(TextField));
        expect(field.obscureText, isFalse);
        toggle = tester
            .widget<AccessibleIconButton>(find.byType(AccessibleIconButton));
        expect(toggle.tooltip, 'Ocultar segredo');
        expect(toggle.toggled, isTrue);
      },
    );
  });
}
