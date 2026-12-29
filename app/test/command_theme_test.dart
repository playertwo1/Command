import 'package:command/core/core.dart';
import 'package:command/src/dock/dock_dashboard_page.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/status_page.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/remote_input/remote_input_card.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:command/src/security/encrypted_backup_sheet.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _FakeSignalRService extends SignalRService {
  @override
  Future<void> updateUrl(
    String newUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {}
}

ThemeData _lightTheme() =>
    buildAppTheme(const ThemeSettings(mode: ThemeMode.light), Brightness.light);

ThemeData _oledDarkTheme() => buildAppTheme(
  const ThemeSettings(presetId: 'oled', mode: ThemeMode.dark),
  Brightness.dark,
);

ThemeData _ambarDarkTheme() => buildAppTheme(
  const ThemeSettings(presetId: 'ambar', mode: ThemeMode.dark),
  Brightness.dark,
);

Widget _wrapWithTheme(ThemeData theme, Widget child) {
  return MaterialApp(
    theme: theme,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await BiometricGuardService.instance.load();
  });

  group('CommandTheme & buildAppTheme contracts', () {
    test('buildAppTheme registers CommandTheme for dark and light modes', () {
      final darkTheme = buildAppTheme(const ThemeSettings(), Brightness.dark);
      final lightTheme = _lightTheme();

      final darkCmd = darkTheme.extension<CommandTheme>();
      final lightCmd = lightTheme.extension<CommandTheme>();

      expect(darkCmd, isNotNull);
      expect(lightCmd, isNotNull);

      // Ametista dark tokens match DESIGN.md with contrast-guarded borders
      expect(darkCmd!.surface, const Color(0xFF1E1829));
      expect(darkCmd.elevated, const Color(0xFF271E35));
      expect(
        contrastRatio(darkCmd.border, darkCmd.elevated),
        greaterThanOrEqualTo(kWcagMinNonTextContrast),
      );
      expect(darkTheme.cardTheme.color, const Color(0xFF1E1829));

      // Light mode uses bright card surfaces and distinct borders
      expect(lightCmd!.surface.computeLuminance(), greaterThan(0.8));
      expect(
        lightTheme.scaffoldBackgroundColor.computeLuminance(),
        greaterThan(0.8),
      );
      expect(lightTheme.cardTheme.color, lightCmd.surface);
    });

    test(
      'OLED and Ambar dark presets expose distinct CommandTheme surfaces',
      () {
        final oled = _oledDarkTheme().extension<CommandTheme>()!;
        final ambar = _ambarDarkTheme().extension<CommandTheme>()!;

        expect(oled.surface, presetById('oled').tile);
        expect(oled.elevated, presetById('oled').elevated);
        expect(
          contrastRatio(oled.border, oled.elevated),
          greaterThanOrEqualTo(kWcagMinNonTextContrast),
        );

        expect(ambar.surface, presetById('ambar').tile);
        expect(ambar.elevated, presetById('ambar').elevated);
        expect(
          contrastRatio(ambar.border, ambar.elevated),
          greaterThanOrEqualTo(kWcagMinNonTextContrast),
        );
        expect(oled.surface, isNot(equals(ambar.surface)));
        expect(oled.border, isNot(equals(ambar.border)));
      },
    );

    test(
      'bundled Roboto Flex and JetBrains Mono typography tokens are configured',
      () {
        final darkTheme = buildAppTheme(const ThemeSettings(), Brightness.dark);
        final lightTheme = _lightTheme();

        expect(darkTheme.textTheme.bodyMedium?.fontFamily, kUiFontFamily);
        expect(lightTheme.textTheme.bodyMedium?.fontFamily, kUiFontFamily);

        for (final theme in [darkTheme, lightTheme]) {
          final cmd = theme.extension<CommandTheme>()!;
          expect(cmd.telemetryStyle.fontFamily, kTelemetryFontFamily);
          expect(
            cmd.telemetryStyle.fontFeatures,
            contains(const FontFeature.tabularFigures()),
          );
        }
      },
    );

    test('CommandTheme copyWith and lerp preserve and interpolate values', () {
      final a = _oledDarkTheme().extension<CommandTheme>()!;
      final b = _lightTheme().extension<CommandTheme>()!;

      final copied = a.copyWith(
        surface: const Color(0xFF123456),
        inputHint: const Color(0xFFABCDEF),
        staleIndicator: const Color(0xFF778899),
      );
      expect(copied.surface, const Color(0xFF123456));
      expect(copied.elevated, a.elevated);
      expect(copied.inputHint, const Color(0xFFABCDEF));
      expect(copied.staleIndicator, const Color(0xFF778899));

      final mid = a.lerp(b, 0.5);
      expect(mid.surface, Color.lerp(a.surface, b.surface, 0.5));
      expect(mid.border, Color.lerp(a.border, b.border, 0.5));
      expect(mid.inputHint, Color.lerp(a.inputHint, b.inputHint, 0.5));
      expect(
        mid.staleIndicator,
        Color.lerp(a.staleIndicator, b.staleIndicator, 0.5),
      );
      expect(a.lerp(null, 0.5), same(a));
    });

    testWidgets(
      'CommandTheme.of(context) falls back safely in plain MaterialApp',
      (tester) async {
        CommandTheme? resolved;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) {
                resolved = CommandTheme.of(ctx);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(resolved, isNotNull);
        expect(resolved!.inputHint.a, 1.0);
        expect(resolved!.staleIndicator.a, 1.0);
        expect(
          contrastRatio(resolved!.inputHint, resolved!.elevated),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );
        expect(
          contrastRatio(resolved!.staleIndicator, resolved!.elevated),
          greaterThanOrEqualTo(kWcagMinNonTextContrast),
        );
        expect(resolved!.telemetryStyle.fontFamily, kTelemetryFontFamily);
        expect(
          resolved!.telemetryStyle.fontFeatures,
          contains(const FontFeature.tabularFigures()),
        );
      },
    );
  });

  group(
    'Migrated widgets adapt to ThemeMode.light, OLED, and Ambar presets',
    () {
      final themes = <(String, ThemeData)>[
        ('Light', _lightTheme()),
        ('OLED Dark', _oledDarkTheme()),
        ('Ambar Dark', _ambarDarkTheme()),
      ];

      for (final (label, theme) in themes) {
        final expectedCmd = theme.extension<CommandTheme>()!;

        testWidgets('PowerControlCard follows $label theme', (tester) async {
          await tester.pumpWidget(
            _wrapWithTheme(theme, const PowerControlCard()),
          );
          final card = tester.widget<Card>(find.byType(Card).first);
          expect(card.color, expectedCmd.surface);
        });

        testWidgets('SecurityCenterCard follows $label theme', (tester) async {
          await tester.pumpWidget(
            _wrapWithTheme(theme, const SecurityCenterCard()),
          );
          final container = tester.widget<Container>(
            find
                .descendant(
                  of: find.byType(SecurityCenterCard),
                  matching: find.byType(Container),
                )
                .first,
          );
          final decoration = container.decoration as BoxDecoration;
          expect(decoration.color, expectedCmd.surface);
        });

        testWidgets('EncryptedBackupSheet follows $label theme', (
          tester,
        ) async {
          final client = _MockCommandClient();
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(body: EncryptedBackupSheet(client: client)),
            ),
          );
          final container = tester.widget<Container>(
            find
                .descendant(
                  of: find.byType(EncryptedBackupSheet),
                  matching: find.byType(Container),
                )
                .first,
          );
          final decoration = container.decoration as BoxDecoration;
          expect(decoration.color, expectedCmd.surface);
        });

        testWidgets('RemoteInputCard follows $label theme', (tester) async {
          await tester.pumpWidget(
            _wrapWithTheme(theme, const RemoteInputCard()),
          );
          final card = tester.widget<Card>(find.byType(Card).first);
          expect(card.color, expectedCmd.surface);
        });

        testWidgets('TrackpadPage follows $label theme', (tester) async {
          await tester.pumpWidget(
            MaterialApp(theme: theme, home: const TrackpadPage()),
          );
          final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
          expect(scaffold.backgroundColor, theme.scaffoldBackgroundColor);
        });

        testWidgets('DockDashboardPage follows $label theme', (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: DockDashboardPage(
                stats: SystemStats(
                  cpuUsage: 42.5,
                  ramUsage: 61.0,
                  ramTotal: 16384,
                  ramAvailable: 6390,
                  diskUsage: 55.0,
                  diskAvailableGb: 450,
                  diskTotalGb: 1000,
                ),
                pcName: 'Workstation-01',
                onCaptureScreen: () async {},
              ),
            ),
          );
          final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
          expect(scaffold.backgroundColor, theme.scaffoldBackgroundColor);
        });

        testWidgets('LocalQuickCommandBar follows $label theme', (
          tester,
        ) async {
          await tester.pumpWidget(
            _wrapWithTheme(
              theme,
              LocalQuickCommandBar(
                targetPcName: 'Workstation-01',
                onTriggerAction: (_) async {},
              ),
            ),
          );
          final container = tester.widget<Container>(
            find
                .descendant(
                  of: find.byType(LocalQuickCommandBar),
                  matching: find.byType(Container),
                )
                .first,
          );
          final decoration = container.decoration as BoxDecoration;
          expect(decoration.color, expectedCmd.surface);
        });

        testWidgets('BiometricGuardService PIN dialog follows $label theme', (
          tester,
        ) async {
          final guard = BiometricGuardService();
          await guard.setPin('1234');
          await guard.setGuardEnabled(true);
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () {
                      guard.confirmCriticalAction(
                        ctx,
                        actionTitle: 'Desligar PC',
                      );
                    },
                    child: const Text('Trigger'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Trigger'));
          await tester.pumpAndSettle();

          final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
          expect(dialog.backgroundColor, expectedCmd.surface);

          await tester.tap(find.text('Cancelar'));
          await tester.pumpAndSettle();
        });
      }
    },
  );

  group('StatusPage telemetry typography & surfaces', () {
    testWidgets(
      'StatusPage renders tabular JetBrains Mono telemetry and themed cards',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1400));
        final signalR = _FakeSignalRService();
        signalR.connectionStatus.value = 'Connected';
        signalR.systemStats.value = SystemStats(
          cpuUsage: 37.5,
          ramUsage: 64.2,
          ramTotal: 16384,
          ramAvailable: 5865,
          diskUsage: 48.0,
          diskAvailableGb: 520,
          diskTotalGb: 1000,
          gpuUsage: 22.0,
        );

        final client = _MockCommandClient();
        when(
          () => client.getJobs(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) async => []);
        when(
          () => client.listOutboundTransfers(deviceId: any(named: 'deviceId')),
        ).thenAnswer((_) async => []);
        when(() => client.getTopProcesses()).thenAnswer(
          (_) async => const TopProcessesData(
            byMemory: [
              TopProcessItem(
                pid: 4242,
                name: 'chrome.exe',
                memoryMb: 812.4,
                cpuPercent: 4.2,
              ),
            ],
            byCpu: [
              TopProcessItem(
                pid: 4242,
                name: 'chrome.exe',
                memoryMb: 812.4,
                cpuPercent: 4.2,
              ),
            ],
          ),
        );
        when(() => client.ping()).thenAnswer(
          (_) async => PingResult(
            status: 'ok',
            hostName: 'Workstation-01',
            serverTimeUtc: DateTime.utc(2026, 12, 16, 18),
            latencyMs: 18,
          ),
        );

        final lightTheme = _lightTheme();
        final lightCmd = lightTheme.extension<CommandTheme>()!;

        await tester.pumpWidget(
          MaterialApp(
            theme: lightTheme,
            home: StatusPage(
              isFullscreen: false,
              onToggleFullscreen: () {},
              signalRService: signalR,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Metric value uses JetBrains Mono with tabular figures
        final cpuValueWidget = tester.widget<Text>(find.text('37.5%'));
        expect(cpuValueWidget.style?.fontFamily, kTelemetryFontFamily);
        expect(
          cpuValueWidget.style?.fontFeatures,
          contains(const FontFeature.tabularFigures()),
        );

        // MetricCard on StatusPage uses CommandTheme.surface in light mode
        final cpuCard = tester.widget<Card>(
          find
              .ancestor(of: find.text('37.5%'), matching: find.byType(Card))
              .first,
        );
        expect(cpuCard.color, lightCmd.surface);
      },
    );
  });
}
