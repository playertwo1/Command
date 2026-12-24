import 'package:command/core/core.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/thermal_color.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/transfers/remote_file_manager_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CommandColors ThemeExtension & Presets', () {
    testWidgets(
      'CommandColors.of falls back safely in bare MaterialApp (Light & Dark)',
      (tester) async {
        late CommandColors lightResolved;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: Builder(
              builder: (context) {
                lightResolved = CommandColors.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(lightResolved.canvas.computeLuminance(), greaterThan(0.5));
        expect(lightResolved.foreground.computeLuminance(), lessThan(0.3));
        expect(
          contrastRatio(lightResolved.success, lightResolved.elevated),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );
        expect(
          contrastRatio(lightResolved.warning, lightResolved.elevated),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );
        expect(
          contrastRatio(lightResolved.danger, lightResolved.elevated),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );

        late CommandColors darkResolved;
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('dark_bare_app'),
            theme: ThemeData.dark(),
            home: Builder(
              builder: (context) {
                darkResolved = CommandColors.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(darkResolved.canvas.computeLuminance(), lessThan(0.2));
        expect(
          contrastRatio(darkResolved.success, darkResolved.elevated),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );
        expect(
          contrastRatio(darkResolved.warning, darkResolved.elevated),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );
        expect(
          contrastRatio(darkResolved.danger, darkResolved.elevated),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );
      },
    );

    test(
      'buildAppTheme registers CommandColors and DeckTheme for all 6 presets and Light Mode',
      () {
        for (final preset in kThemePresets) {
          final darkTheme = buildAppTheme(
            ThemeSettings(presetId: preset.id),
            Brightness.dark,
          );
          final colors = darkTheme.extension<CommandColors>();
          final deck = darkTheme.extension<DeckTheme>();

          expect(
            colors,
            isNotNull,
            reason: 'Dark preset ${preset.id} must register CommandColors',
          );
          expect(
            deck,
            isNotNull,
            reason: 'Dark preset ${preset.id} must register DeckTheme',
          );
          expect(colors!.canvas, preset.background);
          expect(colors.shell, preset.surface);
          expect(colors.surface, preset.tile);

          if (preset.id == 'ametista') {
            expect(colors.canvas, const Color(0xFF050408));
            expect(colors.shell, const Color(0xFF13101B));
            expect(colors.surface, const Color(0xFF1E1829));
            expect(colors.elevated, const Color(0xFF271E35));
            expect(colors.border, darkTheme.colorScheme.outlineVariant);
            expect(
              contrastRatio(colors.border, colors.elevated),
              greaterThanOrEqualTo(kWcagMinNonTextContrast),
            );
            expect(colors.foreground, const Color(0xFFF7F4FC));
            expect(colors.muted, const Color(0xFFA99FB8));
            expect(colors.success, const Color(0xFF34D5A0));
            expect(colors.warning, const Color(0xFFF0B65F));
            expect(colors.danger, const Color(0xFFF87171));
          }

          if (preset.id == 'oled') {
            expect(colors.canvas, const Color(0xFF000000));
            expect(colors.surface, const Color(0xFF000000));
          }

          final lightTheme = buildAppTheme(
            ThemeSettings(presetId: preset.id),
            Brightness.light,
          );
          final lightColors = lightTheme.extension<CommandColors>();
          expect(
            lightColors,
            isNotNull,
            reason: 'Light preset ${preset.id} must register CommandColors',
          );
          expect(lightColors!.canvas.computeLuminance(), greaterThan(0.5));
          expect(lightColors.surface.computeLuminance(), greaterThan(0.5));
          expect(lightColors.foreground.computeLuminance(), lessThan(0.3));
        }
      },
    );

    test(
      'buildAppTheme works across all 11 accent choices in Light and Dark modes',
      () {
        for (final accent in kAccentChoices) {
          final settings = ThemeSettings(
            presetId: 'ametista',
            accent: accent.color,
          );
          final darkTheme = buildAppTheme(settings, Brightness.dark);
          final lightTheme = buildAppTheme(settings, Brightness.light);

          expect(darkTheme.extension<CommandColors>(), isNotNull);
          expect(lightTheme.extension<CommandColors>(), isNotNull);
        }
      },
    );

    test('copyWith and lerp preserve and interpolate CommandColors tokens', () {
      const dark = CommandColors.darkDefault;
      final light = CommandColors.fromScheme(ThemeData.light().colorScheme);

      final overridden = dark.copyWith(canvas: const Color(0xFF112233));
      expect(overridden.canvas, const Color(0xFF112233));
      expect(overridden.surface, dark.surface);

      expect(dark.lerp(null, 0.5).canvas, dark.canvas);
      expect(dark.lerp(light, 0.0).canvas, dark.canvas);
      expect(dark.lerp(light, 1.0).canvas, light.canvas);
      final mid = dark.lerp(light, 0.5);
      expect(mid.canvas, Color.lerp(dark.canvas, light.canvas, 0.5));
      expect(mid.success, Color.lerp(dark.success, light.success, 0.5));
    });

    test(
      'thermalColor uses darkDefault by default and respects Light Mode CommandColors',
      () {
        expect(thermalColor(50), CommandColors.darkDefault.success);
        expect(thermalColor(75), CommandColors.darkDefault.warning);
        expect(thermalColor(90), CommandColors.darkDefault.danger);
        expect(thermalColor(null), CommandColors.darkDefault.neutral);

        final light = CommandColors.fromScheme(ThemeData.light().colorScheme);
        expect(thermalColor(50, light), light.success);
        expect(thermalColor(75, light), light.warning);
        expect(thermalColor(90, light), light.danger);
        expect(thermalColor(null, light), light.neutral);
      },
    );
  });

  group('Multi-theme widget rendering (Light, Dark Ametista, OLED)', () {
    final themes = <String, ThemeData>{
      'Light': buildAppTheme(
        const ThemeSettings(presetId: 'ametista'),
        Brightness.light,
      ),
      'Dark Ametista': buildAppTheme(
        const ThemeSettings(presetId: 'ametista'),
        Brightness.dark,
      ),
      'OLED': buildAppTheme(
        const ThemeSettings(presetId: 'oled'),
        Brightness.dark,
      ),
    };

    for (final entry in themes.entries) {
      final modeName = entry.key;
      final theme = entry.value;
      final expectedColors = theme.extension<CommandColors>()!;

      testWidgets(
        'RemoteFileManagerPage uses themed canvas & shell in $modeName',
        (tester) async {
          final mockClient = _MockCommandClient();
          when(
            () => mockClient.browseDirectory(
              'outbound',
              subPath: null,
              deviceId: any(named: 'deviceId'),
            ),
          ).thenAnswer(
            (_) async => DirectoryBrowseResult(
              rootId: 'outbound',
              currentPath: '',
              items: [
                DirectoryBrowseItem(
                  name: 'relatorios',
                  relativePath: 'relatorios',
                  sizeBytes: 0,
                  modifiedAtUtc: DateTime.utc(2026, 10, 17, 12, 0),
                  extension: '',
                  isDirectory: true,
                ),
              ],
            ),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: RemoteFileManagerPage(client: mockClient),
            ),
          );
          await tester.pumpAndSettle();

          final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
          expect(
            scaffold.backgroundColor ?? theme.scaffoldBackgroundColor,
            expectedColors.canvas,
          );

          final appBar = tester.widget<AppBar>(find.byType(AppBar).first);
          expect(
            appBar.backgroundColor ?? theme.appBarTheme.backgroundColor,
            expectedColors.canvas,
          );
        },
      );

      testWidgets(
        'SecurityCenterCard uses themed surface without heavy drop shadow in $modeName',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const Scaffold(
                body: SingleChildScrollView(child: SecurityCenterCard()),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final cardContainer = tester.widget<Container>(
            find
                .descendant(
                  of: find.byType(SecurityCenterCard),
                  matching: find.byType(Container),
                )
                .first,
          );
          final decoration = cardContainer.decoration as BoxDecoration;
          expect(decoration.color, expectedColors.surface);
          expect(decoration.boxShadow, isNull);
        },
      );

      testWidgets(
        'PowerControlCard & LocalQuickCommandBar render cleanly in $modeName',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      LocalQuickCommandBar(targetPcName: 'DESKTOP-TEST'),
                      SizedBox(height: 12),
                      PowerControlCard(targetPcName: 'DESKTOP-TEST'),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(LocalQuickCommandBar), findsOneWidget);
          expect(find.byType(PowerControlCard), findsOneWidget);

          // Verify LocalQuickCommandBar root container has no heavy drop shadow and uses themed surface.
          final barContainer = tester.widget<Container>(
            find
                .descendant(
                  of: find.byType(LocalQuickCommandBar),
                  matching: find.byType(Container),
                )
                .first,
          );
          final barDecoration = barContainer.decoration as BoxDecoration;
          expect(barDecoration.color, expectedColors.surface);
          expect(barDecoration.boxShadow, isNull);
        },
      );
    }
  });
}
