import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/routines/routine_builder_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/widgets/info_deck_button.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

class _FakeRoutineSaveClient extends CommandClient {
  _FakeRoutineSaveClient({required this.saveCompleter})
    : super(baseUrl: 'http://127.0.0.1:4787');

  final Completer<RoutineDefinitionData> saveCompleter;

  @override
  Future<List<AllowedApp>> getApps() async => const [
    AllowedApp(
      id: 'code',
      name: 'VS Code',
      description: 'Editor',
      icon: 'code',
      canKill: true,
      isRunning: false,
    ),
  ];

  @override
  Future<RoutineDefinitionData> saveRoutine(
    RoutineDefinitionData routine,
  ) async {
    return saveCompleter.future;
  }
}

/// Collects every [SemanticsNode] in [root] subtree.
List<SemanticsNode> _collectSemanticsNodes(SemanticsNode root) {
  final nodes = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    nodes.add(node);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(root);
  return nodes;
}

/// Returns true if [widget] is wrapped in an excluding [ExcludeSemantics]
/// ancestor inside [tester]'s widget tree.
bool _isExcludedFromSemantics(WidgetTester tester, Finder finder) {
  final excludeAncestors = find.ancestor(
    of: finder,
    matching: find.byWidgetPredicate(
      (w) => w is ExcludeSemantics && w.excluding,
    ),
  );
  return excludeAncestors.evaluate().isNotEmpty;
}

void main() {
  setUp(() {
    AppLanguage.choice.value = 'pt';
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  group('AccessibleProgressIndicator atom', () {
    testWidgets('default constructor exposes localized semanticsLabel', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Center(
                child: AccessibleProgressIndicator(
                  semanticsLabel: 'Carregando dados',
                  strokeWidth: 2,
                ),
              ),
            ),
          ),
        );

        final spinnerFinder = find.byType(CircularProgressIndicator);
        expect(spinnerFinder, findsOneWidget);
        expect(_isExcludedFromSemantics(tester, spinnerFinder), isFalse);

        final node = tester.getSemantics(spinnerFinder);
        expect(node.label, 'Carregando dados');
      } finally {
        handle.dispose();
      }
    });

    testWidgets('decorative constructor wraps spinner in ExcludeSemantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  AccessibleProgressIndicator.decorative(
                    size: 16,
                    strokeWidth: 2,
                  ),
                  Text('Sincronizando'),
                ],
              ),
            ),
          ),
        );

        final spinnerFinder = find.byType(CircularProgressIndicator);
        expect(spinnerFinder, findsOneWidget);
        expect(_isExcludedFromSemantics(tester, spinnerFinder), isTrue);
        expect(find.bySemanticsLabel('Sincronizando'), findsOneWidget);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('asserts on empty or whitespace-only semanticsLabel', (
      tester,
    ) async {
      expect(
        () => AccessibleProgressIndicator(semanticsLabel: ''),
        throwsAssertionError,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AccessibleProgressIndicator(semanticsLabel: '   '),
          ),
        ),
      );
      expect(tester.takeException(), isA<AssertionError>());
    });
  });

  group('Widget semantics for migrated spinners', () {
    testWidgets(
      'SectionStateView loading excludes decorative spinner and exposes status text',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: const Scaffold(
                body: SectionStateView(
                  kind: SectionStateKind.loading,
                  title: 'Carregando rotinas…',
                  message: 'Aguarde um momento.',
                ),
              ),
            ),
          );

          final spinnerFinder = find.byType(CircularProgressIndicator);
          expect(spinnerFinder, findsOneWidget);
          expect(_isExcludedFromSemantics(tester, spinnerFinder), isTrue);

          final rootNode = tester.getSemantics(find.byType(SectionStateView));
          expect(rootNode, matchesSemantics(isLiveRegion: true));
          final combinedLabels = _collectSemanticsNodes(
            rootNode,
          ).map((n) => n.label).where((l) => l.isNotEmpty).join('\n');
          expect(combinedLabels, contains('Carregando rotinas…'));
          expect(combinedLabels, contains('Aguarde um momento.'));
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'runWithBlockingProgress excludes decorative spinner and exposes dialog message',
      (tester) async {
        final handle = tester.ensureSemantics();
        final completer = Completer<void>();
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () {
                      runWithBlockingProgress<void>(
                        context,
                        message: 'Importando backup...',
                        action: () => completer.future,
                      );
                    },
                    child: const Text('Start'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Start'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          final spinnerFinder = find.byType(CircularProgressIndicator);
          expect(spinnerFinder, findsOneWidget);
          expect(_isExcludedFromSemantics(tester, spinnerFinder), isTrue);

          final dialogNode = tester.getSemantics(find.byType(AlertDialog));
          final dialogLabels = _collectSemanticsNodes(
            dialogNode,
          ).map((n) => n.label).where((l) => l.isNotEmpty).join('\n');
          expect(dialogLabels, contains('Importando backup...'));

          completer.complete();
          await tester.pumpAndSettle();
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'RoutineBuilderPage preserves localized accessible name on save button while _isSaving is true',
      (tester) async {
        final handle = tester.ensureSemantics();
        final saveCompleter = Completer<RoutineDefinitionData>();
        final client = _FakeRoutineSaveClient(saveCompleter: saveCompleter);
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: RoutineBuilderPage(
                client: client,
                initialRoutine: const RoutineDefinitionData(
                  id: 'r_test',
                  name: 'Modo Trabalho',
                  description: 'Abre editor',
                  icon: 'work',
                  isPreset: false,
                  requiresConfirmation: false,
                  steps: [
                    RoutineStepData(
                      stepId: 's1',
                      actionType: 'app.launch',
                      targetId: 'code',
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final saveButtonFinder = find.widgetWithText(
            ElevatedButton,
            tr('Salvar Rotina'),
          );
          expect(saveButtonFinder, findsOneWidget);

          await tester.ensureVisible(saveButtonFinder);
          await tester.pumpAndSettle();
          await tester.tap(saveButtonFinder);
          await tester.pump();

          // While saving, both spinners (AppBar + bottom save button) are decorative
          // and the bottom ElevatedButton retains a localized accessible name.
          final savingButtonFinder = find.widgetWithText(
            ElevatedButton,
            tr('Salvando…'),
          );
          expect(savingButtonFinder, findsOneWidget);

          final buttonSemantics = tester.getSemantics(savingButtonFinder);
          expect(buttonSemantics.label, contains(tr('Salvando…')));

          final spinners = find.byType(CircularProgressIndicator);
          expect(spinners, findsNWidgets(2));
          for (var i = 0; i < 2; i++) {
            expect(_isExcludedFromSemantics(tester, spinners.at(i)), isTrue);
          }

          saveCompleter.complete(
            const RoutineDefinitionData(
              id: 'r_test',
              name: 'Modo Trabalho',
              description: 'Abre editor',
              icon: 'work',
              isPreset: false,
              requiresConfirmation: false,
              steps: [],
            ),
          );
          await tester.pumpAndSettle();
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'InfoDeckButton exposes localized semanticsLabel when value data is null, with and without label',
      (tester) async {
        final handle = tester.ensureSemantics();
        GetIt.I.registerSingleton<SignalRService>(SignalRService());
        try {
          final unlabeledButton = DeckButton(
            id: 'info-unlabeled',
            row: 0,
            column: 0,
            dynamicType: 'weather',
          );
          final labeledButton = DeckButton(
            id: 'info-labeled',
            row: 0,
            column: 1,
            label: 'Clima',
            dynamicType: 'weather',
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: Row(
                  children: [
                    SizedBox(
                      width: 120,
                      height: 120,
                      child: InfoDeckButton(
                        key: const ValueKey('unlabeled_info_btn'),
                        button: unlabeledButton,
                        onTap: () {},
                        onLongPress: () {},
                      ),
                    ),
                    SizedBox(
                      width: 120,
                      height: 120,
                      child: InfoDeckButton(
                        key: const ValueKey('labeled_info_btn'),
                        button: labeledButton,
                        onTap: () {},
                        onLongPress: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();

          final unlabeledSpinner = find.descendant(
            of: find.byKey(const ValueKey('unlabeled_info_btn')),
            matching: find.byType(CircularProgressIndicator),
          );
          final labeledSpinner = find.descendant(
            of: find.byKey(const ValueKey('labeled_info_btn')),
            matching: find.byType(CircularProgressIndicator),
          );
          expect(unlabeledSpinner, findsOneWidget);
          expect(labeledSpinner, findsOneWidget);

          expect(
            tester.getSemantics(unlabeledSpinner).label,
            tr('Carregando...'),
          );
          expect(
            tester.getSemantics(labeledSpinner).label,
            '${tr('Carregando...')}\nClima',
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
