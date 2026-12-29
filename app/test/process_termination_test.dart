import 'package:command/core/core.dart';
import 'package:command/src/home/status_top_processes_card.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets(
    'StatusTopProcessesCard disables protected rows with lock icon and enables stop for regular rows',
    (tester) async {
      TopProcessItem? tapped;
      const data = TopProcessesData(
        byMemory: [
          TopProcessItem(
            pid: 4820,
            name: 'Cyberpunk2077',
            memoryMb: 4096.0,
            isProtected: false,
          ),
          TopProcessItem(
            pid: 4,
            name: 'System',
            memoryMb: 120.0,
            isProtected: true,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          StatusTopProcessesCard(
            topProcesses: data,
            loading: false,
            error: null,
            onRefresh: () {},
            onTerminateProcess: (proc) async => tapped = proc,
          ),
        ),
      );

      final protectedBtn = tester.widget<AccessibleIconButton>(
        find.byKey(const ValueKey('process_stop_4')),
      );
      expect(protectedBtn.onPressed, isNull);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);

      final normalBtn = tester.widget<AccessibleIconButton>(
        find.byKey(const ValueKey('process_stop_4820')),
      );
      expect(normalBtn.onPressed, isNotNull);

      final protectedSize = tester.getSize(
        find.byKey(const ValueKey('process_stop_4')),
      );
      final normalSize = tester.getSize(
        find.byKey(const ValueKey('process_stop_4820')),
      );
      expect(protectedSize.width, greaterThanOrEqualTo(48));
      expect(protectedSize.height, greaterThanOrEqualTo(48));
      expect(normalSize.width, greaterThanOrEqualTo(48));
      expect(normalSize.height, greaterThanOrEqualTo(48));

      await tester.tap(find.byKey(const ValueKey('process_stop_4820')));
      await tester.pumpAndSettle();
      expect(tapped?.pid, 4820);
    },
  );

  testWidgets(
    'StatusTopProcessesCard keeps 48x48dp targets without overflow at 360dp width and 1.3x text scale',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const data = TopProcessesData(
        byMemory: [
          TopProcessItem(
            pid: 4820,
            name: 'VeryLongProcessNameThatShouldEllipsizeCleanly.exe',
            memoryMb: 4096.0,
            isProtected: false,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatusTopProcessesCard(
                topProcesses: data,
                loading: false,
                error: null,
                onRefresh: () {},
                onTerminateProcess: (_) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final stopSize = tester.getSize(
        find.byKey(const ValueKey('process_stop_4820')),
      );
      expect(stopSize.width, greaterThanOrEqualTo(48));
      expect(stopSize.height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'confirmTerminateProcessAction returns graceful, force, or null on cancel',
    (tester) async {
      final guard = BiometricGuardService();
      const proc = TopProcessItem(
        pid: 4820,
        name: 'Cyberpunk2077',
        memoryMb: 4096.0,
      );
      String? chosenMode;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                chosenMode = await confirmTerminateProcessAction(
                  context: context,
                  guard: guard,
                  process: proc,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      // Test graceful selection
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Encerrar processo'), findsOneWidget);
      expect(find.text('Cyberpunk2077 (PID 4820)'), findsOneWidget);

      await tester.tap(find.text('Fechar normalmente'));
      await tester.pumpAndSettle();
      expect(chosenMode, 'graceful');

      // Test force selection
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forçar encerramento'));
      await tester.pumpAndSettle();
      expect(chosenMode, 'force');

      // Test cancel
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(chosenMode, isNull);
    },
  );
}
