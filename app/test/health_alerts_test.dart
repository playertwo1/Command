import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:command/src/services/health_alert_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/config/health_alert_settings_page.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLanguage.choice.value = 'pt';
  });

  group('HealthAlertService Unit Tests', () {
    test('dispara alerta crítico de CPU quando usage >= threshold', () {
      final service = HealthAlertService();
      service.clearAll();

      final stats = SystemStats(
        cpuUsage: 95.0,
        ramUsage: 40.0,
        diskUsage: 50.0,
      );

      service.evaluate(stats);

      expect(service.activeAlerts.length, 1);
      final alert = service.activeAlerts.first;
      expect(alert.id, 'cpu');
      expect(alert.severity, AlertSeverity.critical);
      expect(alert.title, contains('CPU'));
    });

    test('limpa alerta de CPU quando métrica retorna ao normal', () {
      final service = HealthAlertService();
      service.clearAll();

      final highCpu = SystemStats(
        cpuUsage: 95.0,
        ramUsage: 40.0,
        diskUsage: 50.0,
      );
      service.evaluate(highCpu);
      expect(service.activeAlerts.length, 1);

      final normalCpu = SystemStats(
        cpuUsage: 35.0,
        ramUsage: 40.0,
        diskUsage: 50.0,
      );
      service.evaluate(normalCpu);
      expect(service.activeAlerts.isEmpty, isTrue);
    });

    test('cooldown previne múltiplos alertas duplicados dentro da janela', () {
      final service = HealthAlertService();
      service.clearAll();
      service.thresholds.cooldownSeconds = 60;

      final stats = SystemStats(
        cpuUsage: 92.0,
        ramUsage: 92.0,
        diskUsage: 50.0,
      );

      service.evaluate(stats);
      expect(service.activeAlerts.length, 2); // CPU e RAM

      // Avaliação imediata subsequente não duplica
      service.evaluate(stats);
      expect(service.activeAlerts.length, 2);
    });

    test('dismissAlert remove alerta da lista ativa', () {
      final service = HealthAlertService();
      service.clearAll();

      final stats = SystemStats(
        cpuUsage: 95.0,
        ramUsage: 40.0,
        diskUsage: 50.0,
      );

      service.evaluate(stats);
      expect(service.activeAlerts.length, 1);

      service.dismissAlert('cpu');
      expect(service.activeAlerts.isEmpty, isTrue);

      // Avaliação subsequente dentro do cooldown não reativa
      service.evaluate(stats);
      expect(service.activeAlerts.isEmpty, isTrue);
    });

    test('detecta superaquecimento e bateria fraca no PC', () {
      final service = HealthAlertService();
      service.clearAll();

      final stats = SystemStats(
        cpuUsage: 10.0,
        ramUsage: 20.0,
        diskUsage: 30.0,
        cpuTempC: 89.0,
        hasBattery: true,
        isCharging: false,
        batteryPercent: 10,
      );

      service.evaluate(stats);

      expect(service.activeAlerts.length, 2);
      expect(
        service.activeAlerts.any(
          (a) => a.id == 'temp' && a.severity == AlertSeverity.critical,
        ),
        isTrue,
      );
      expect(
        service.activeAlerts.any(
          (a) => a.id == 'battery' && a.severity == AlertSeverity.warning,
        ),
        isTrue,
      );
    });
  });

  group('HealthAlertSettingsPage Widget Tests', () {
    testWidgets(
      'renderiza sliders de configuração e confirma restaurar padrões',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final service = HealthAlertService()
          ..thresholds = HealthThresholds(cpuPercent: 75, ramPercent: 80);

        await tester.pumpWidget(
          MaterialApp(home: HealthAlertSettingsPage(service: service)),
        );

        expect(find.text('Limiares de Alerta'), findsOneWidget);
        expect(find.text('Uso de CPU'), findsOneWidget);
        expect(find.text('Uso de Memória RAM'), findsOneWidget);
        expect(find.text('Temperatura Máxima (CPU/GPU)'), findsOneWidget);
        expect(find.text('Uso de Armazenamento'), findsOneWidget);
        expect(find.text('Bateria Restante Baixa'), findsOneWidget);
        expect(find.text('Tempo de Cooldown'), findsOneWidget);
        expect(find.text('Salvar Limiares'), findsOneWidget);

        // Toca em Restaurar Padrões -> pede confirmação antes de redefinir
        await tester.tap(find.byIcon(Icons.restart_alt));
        await tester.pumpAndSettle();

        expect(find.text('Restaurar valores padrão?'), findsOneWidget);
        expect(find.text('75%'), findsOneWidget);

        await tester.tap(find.text('Restaurar'));
        await tester.pumpAndSettle();

        expect(find.text('90%'), findsNWidgets(2)); // CPU e RAM defaults
        expect(
          find.text(
            'Valores padrão restaurados. Toque em Salvar Limiares para aplicar.',
          ),
          findsOneWidget,
        );

        // Se já está nos valores padrão, não abre diálogo destrutivo
        await tester.tap(find.byIcon(Icons.restart_alt));
        await tester.pumpAndSettle();
        expect(find.text('Restaurar valores padrão?'), findsNothing);
        expect(
          find.text('Os limiares já estão nos valores padrão.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'não sofre overflow em viewport compacto 320x640 com TextScaler 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final service = HealthAlertService();
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: HealthAlertSettingsPage(service: service),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.text('Temperatura Máxima (CPU/GPU)'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Temperatura Máxima (CPU/GPU)'), findsOneWidget);
      },
    );

    testWidgets('traduz todos os 6 rótulos de slider em inglês', (
      tester,
    ) async {
      AppLanguage.choice.value = 'en';
      addTearDown(() => AppLanguage.choice.value = 'pt');

      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = HealthAlertService();
      await tester.pumpWidget(
        MaterialApp(home: HealthAlertSettingsPage(service: service)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Alert Thresholds'), findsOneWidget);
      expect(find.text('CPU Usage'), findsOneWidget);
      expect(find.text('RAM Memory Usage'), findsOneWidget);
      expect(find.text('Maximum Temperature (CPU/GPU)'), findsOneWidget);
      expect(find.text('Storage Usage'), findsOneWidget);
      expect(find.text('Low Battery Remaining'), findsOneWidget);
      expect(find.text('Cooldown Time'), findsOneWidget);
      expect(find.text('Save Thresholds'), findsOneWidget);
    });

    testWidgets(
      'PopScope protege alterações não salvas e permite fechar após salvar',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final service = HealthAlertService();

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            HealthAlertSettingsPage(service: service),
                      ),
                    );
                  },
                  child: const Text('Abrir'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir'));
        await tester.pumpAndSettle();
        expect(find.text('Limiares de Alerta'), findsOneWidget);

        // Modifica o primeiro slider (CPU) para tornar o formulário sujo
        final cpuSlider = find.byType(Slider).first;
        await tester.drag(cpuSlider, const Offset(-80, 0));
        await tester.pumpAndSettle();

        // Tenta voltar -> abre diálogo de descarte
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Descartar as alterações?'), findsOneWidget);

        // Continuar editando mantém a tela aberta
        await tester.tap(find.text('Continuar editando'));
        await tester.pumpAndSettle();
        expect(find.text('Limiares de Alerta'), findsOneWidget);

        // Tenta voltar novamente e escolhe Descartar -> fecha a tela
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Descartar'));
        await tester.pumpAndSettle();
        expect(find.text('Abrir'), findsOneWidget);

        // Reabre, edita e salva -> fecha sem diálogo de descarte
        await tester.tap(find.text('Abrir'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(Slider).first, const Offset(-80, 0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Salvar Limiares'));
        await tester.pumpAndSettle();
        expect(find.text('Abrir'), findsOneWidget);
        expect(find.text('Descartar as alterações?'), findsNothing);
      },
    );
  });
}
