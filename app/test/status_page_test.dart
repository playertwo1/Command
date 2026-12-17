import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/pc_dashboard_card.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/remote_input/remote_input_card.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('StatusPage exibe métricas de telemetria e estado de conexão', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final signalR = SignalRService();
    signalR.connectionStatus.value = 'Connected';
    signalR.recordSystemStats(
      SystemStats(
        cpuUsage: 25.4,
        ramUsage: 60.0,
        ramTotal: 16384,
        ramAvailable: 6553.6,
        diskUsage: 42.1,
        diskTotalGb: 500.0,
        diskAvailableGb: 289.5,
        netDown: 1250.5,
        netUp: 85.0,
        gpuUsage: 18.0,
        uptimeSeconds: 7320, // 2h 2m
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StatusPage(
          isFullscreen: false,
          onToggleFullscreen: () {},
          signalRService: signalR,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Header unificado e status
    expect(find.text('Status'), findsOneWidget);
    expect(find.byKey(const ValueKey('unified_pc_header')), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);

    // Métricas de Hardware e barra rápida no Resumo
    expect(find.text('CPU'), findsOneWidget);
    expect(find.text('25.4%'), findsOneWidget);

    expect(find.text('RAM'), findsOneWidget);
    expect(find.text('60.0%'), findsOneWidget);

    expect(find.text('Disco'), findsOneWidget);
    expect(find.text('42.1%'), findsOneWidget);

    expect(find.text('GPU'), findsOneWidget);
    expect(find.text('18.0%'), findsOneWidget);

    expect(find.byType(LocalQuickCommandBar), findsOneWidget);

    // Rede e Uptime na sub-aba Telemetria
    await tester.tap(find.byKey(const ValueKey('status_subtab_telemetria')));
    await tester.pumpAndSettle();

    expect(find.text('Rede'), findsOneWidget);
    expect(find.text('1250.5 KB/s'), findsOneWidget);
    expect(find.text('85.0 KB/s'), findsOneWidget);

    expect(find.text('Tempo ligado'), findsOneWidget);
    expect(find.text('2h 2m'), findsOneWidget);
  });

  testWidgets(
    'StatusPage unifica cabeçalho, deduplica exportação e alterna entre as 4 sub-abas',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Connected';
      signalR.recordSystemStats(
        SystemStats(
          cpuUsage: 30.0,
          ramUsage: 50.0,
          ramTotal: 16384,
          ramAvailable: 8192,
          diskUsage: 40.0,
          diskTotalGb: 500,
          diskAvailableGb: 300,
          gpuUsage: 15.0,
          uptimeSeconds: 3600,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Apenas um cabeçalho unificado e nenhum PcDashboardCard duplicado
      expect(find.byKey(const ValueKey('unified_pc_header')), findsOneWidget);
      expect(find.byType(PcDashboardCard), findsNothing);

      // Apenas um botão de exportar diagnóstico (na AppBar), sem card duplicado no corpo
      expect(
        find.byKey(const ValueKey('export_health_report_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('export_diagnostics_card_button')),
        findsNothing,
      );

      // As 4 sub-abas estão visíveis
      expect(find.text('Resumo'), findsOneWidget);
      expect(find.text('Telemetria'), findsOneWidget);
      expect(find.text('Controles'), findsOneWidget);
      expect(find.text('Atividade'), findsOneWidget);

      // Resumo (padrão): métricas + barra rápida, sem cards de outras sub-abas
      expect(find.byType(LocalQuickCommandBar), findsOneWidget);
      expect(find.text('Rede'), findsNothing);
      expect(find.byType(PowerControlCard), findsNothing);
      expect(find.text('Atividade Recente'), findsNothing);

      // Telemetria
      await tester.tap(find.byKey(const ValueKey('status_subtab_telemetria')));
      await tester.pumpAndSettle();
      expect(find.text('Rede'), findsOneWidget);
      expect(find.text('Tempo ligado'), findsOneWidget);
      expect(find.byType(LocalQuickCommandBar), findsNothing);

      // Controles
      await tester.tap(find.byKey(const ValueKey('status_subtab_controles')));
      await tester.pumpAndSettle();
      expect(find.byType(PowerControlCard), findsOneWidget);
      expect(find.byType(RemoteInputCard), findsOneWidget);
      expect(
        find.byKey(const ValueKey('export_diagnostics_card_button')),
        findsNothing,
      );

      // Atividade
      await tester.tap(find.byKey(const ValueKey('status_subtab_atividade')));
      await tester.pumpAndSettle();
      expect(find.text('Atividade Recente'), findsOneWidget);
      expect(find.byKey(const ValueKey('activity-pc-filter')), findsOneWidget);
    },
  );

  testWidgets(
    'StatusPage desconectado oculta barras verdes de progresso e exibe estado offline com horário da última coleta',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService();
      signalR.connectionStatus.value = 'Disconnected';

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sem coleta prévia: sem barras de progresso vivas, exibe "--" e "Offline · Indisponível"
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('--'), findsNWidgets(4));
      expect(find.text('Offline · Indisponível'), findsNWidgets(4));

      // Registra uma coleta e continua desconectado: exibe o horário da última coleta sem barras verdes
      final collectedAt = DateTime(2026, 12, 16, 14, 32, 5);
      signalR.recordSystemStats(
        SystemStats(
          cpuUsage: 44.0,
          ramUsage: 52.0,
          ramTotal: 16384,
          ramAvailable: 7864.3,
          diskUsage: 38.0,
          diskTotalGb: 500,
          diskAvailableGb: 310,
          gpuUsage: 12.0,
        ),
        collectedAt: collectedAt,
      );
      await tester.pumpAndSettle();

      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('44.0%'), findsOneWidget);
      expect(find.text('Offline · 14:32:05'), findsNWidgets(4));
    },
  );

  testWidgets(
    'SecurityCenterCard alinha horizontalmente a 16dp das bordas na sub-aba Controles',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1830); // 412 x 915 lógico
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final signalR = SignalRService()..connectionStatus.value = 'Connected';

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: StatusPage(
            isFullscreen: false,
            onToggleFullscreen: () {},
            signalRService: signalR,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('status_subtab_controles')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byType(SecurityCenterCard),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final securityRect = tester.getRect(find.byType(SecurityCenterCard));
      expect(securityRect.left, closeTo(16.0, 0.5));
      expect(securityRect.right, closeTo(412.0 - 16.0, 0.5));
    },
  );

  testWidgets(
    'StatusPage atende acessibilidade (alvos >= 48dp, semântica) e não estoura em retrato ou paisagem compacta',
    (tester) async {
      final signalR = SignalRService()..connectionStatus.value = 'Disconnected';

      for (final size in [const Size(720, 1600), const Size(1688, 780)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: StatusPage(
              key: ValueKey(size),
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        for (final key in const [
          ValueKey('status_subtab_resumo'),
          ValueKey('status_subtab_telemetria'),
          ValueKey('status_subtab_controles'),
          ValueKey('status_subtab_atividade'),
        ]) {
          final rect = tester.getRect(find.byKey(key));
          expect(rect.height, greaterThanOrEqualTo(48.0));
          expect(rect.width, greaterThanOrEqualTo(48.0));
        }

        final reconnectRect = tester.getRect(
          find.byKey(const ValueKey('reconnect_bridge_button')),
        );
        expect(reconnectRect.height, greaterThanOrEqualTo(48.0));

        // Semântica da sub-aba selecionada
        final semantics = tester.getSemantics(
          find.byKey(const ValueKey('status_subtab_resumo')),
        );
        expect(semantics.label, contains('Resumo'));
        expect(semantics.flagsCollection.isSelected, Tristate.isTrue);
      }
    },
  );
}
