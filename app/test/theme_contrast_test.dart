import 'package:command/core/core.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRemoteInputClient extends CommandClient {
  _FakeRemoteInputClient() : super(baseUrl: 'https://test.deck');

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    return RemoteControlSessionInfo(
      sessionId: 'sess-test',
      deviceId: deviceId ?? 'dev-test',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('WCAG 2.2 contrast utility', () {
    test('computes exact black/white and identical color contrast ratios', () {
      expect(contrastRatio(Colors.black, Colors.white), closeTo(21.0, 0.01));
      expect(contrastRatio(Colors.white, Colors.black), closeTo(21.0, 0.01));
      expect(contrastRatio(Colors.black, Colors.black), closeTo(1.0, 0.001));
      expect(
        contrastRatio(const Color(0xFFA78BFA), const Color(0xFFA78BFA)),
        closeTo(1.0, 0.001),
      );
    });

    test('alpha-blends translucent foregrounds over background', () {
      const bg = Color(0xFF13101B);
      final lowAlpha = Colors.white.withValues(alpha: 0.30);
      expect(contrastRatio(lowAlpha, bg), lessThan(kWcagMinNormalTextContrast));
      expect(meetsNormalTextContrast(lowAlpha, bg), isFalse);
      expect(meetsLargeTextContrast(lowAlpha, bg), isFalse);
      expect(meetsNonTextContrast(lowAlpha, bg), isFalse);
    });

    test('bestForegroundColor crosses over near 0.179 relative luminance', () {
      // Luminance ~0.168 -> white has higher contrast (4.82 vs 4.36)
      expect(bestForegroundColor(const Color(0xFFAB47BC)), Colors.white);
      // Luminance ~0.229 -> black has higher contrast (5.58 vs 3.76)
      expect(bestForegroundColor(const Color(0xFFEC407A)), Colors.black);
      // Luminance ~0.336 (Ametista) -> black (7.72 vs 2.72)
      expect(bestForegroundColor(const Color(0xFFA78BFA)), Colors.black);
      // Luminance ~0.535 (Amber) -> black (11.70 vs 1.79)
      expect(bestForegroundColor(const Color(0xFFFFB300)), Colors.black);
    });

    test('ensureMinContrast raises low-contrast colors while preserving compliant ones', () {
      const darkSurface = Color(0xFF1E1829);
      const ametistaOutline = Color(0xFF352B45);
      final raised = ensureMinContrast(
        ametistaOutline,
        darkSurface,
        minRatio: kWcagMinNonTextContrast,
      );
      expect(
        contrastRatio(raised, darkSurface),
        greaterThanOrEqualTo(kWcagMinNonTextContrast),
      );

      // Already compliant color is returned unchanged.
      const highContrast = Color(0xFFE0E0E0);
      expect(
        ensureMinContrast(
          highContrast,
          darkSurface,
          minRatio: kWcagMinNonTextContrast,
        ),
        highContrast,
      );
    });
  });

  group('WCAG 2.2 SC 1.4.3 — Theme presets primary/onPrimary contrast', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test('${preset.id} (${brightness.name}) meets >= 4.5:1 primary/onPrimary', () {
          final theme = buildAppTheme(
            ThemeSettings(presetId: preset.id),
            brightness,
          );
          final scheme = theme.colorScheme;
          final ratio = contrastRatio(scheme.onPrimary, scheme.primary);
          expect(
            ratio,
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            reason:
                '${preset.id} ${brightness.name}: onPrimary ${scheme.onPrimary} '
                'on primary ${scheme.primary} had ratio ${ratio.toStringAsFixed(2)}',
          );

          if (brightness == Brightness.light) {
            final primaryOnSurface = contrastRatio(
              scheme.primary,
              scheme.surface,
            );
            expect(
              primaryOnSurface,
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
              reason:
                  '${preset.id} light: primary ${scheme.primary} on surface '
                  '${scheme.surface} had ratio ${primaryOnSurface.toStringAsFixed(2)}',
            );
          }
        });
      }
    }

    for (final accent in kAccentChoices) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test('custom accent #${accent.toARGB32().toRadixString(16)} (${brightness.name}) meets >= 4.5:1', () {
          final theme = buildAppTheme(
            ThemeSettings(accent: accent),
            brightness,
          );
          final scheme = theme.colorScheme;
          expect(
            contrastRatio(scheme.onPrimary, scheme.primary),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        });
      }
    }
  });

  group('WCAG 2.2 SC 1.4.11 — outlineVariant and CardThemeData borders', () {
    for (final preset in kThemePresets) {
      test('${preset.id} dark outlineVariant and card border meet >= 3.0:1', () {
        final theme = buildAppTheme(
          ThemeSettings(presetId: preset.id),
          Brightness.dark,
        );
        final scheme = theme.colorScheme;
        final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
        final cardBorder = cardShape.side.color;

        for (final surface in [preset.background, preset.surface, preset.tile]) {
          expect(
            contrastRatio(scheme.outlineVariant, surface),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
            reason: '${preset.id} dark outlineVariant vs $surface',
          );
          expect(
            contrastRatio(cardBorder, surface),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
            reason: '${preset.id} dark cardBorder vs $surface',
          );
        }
      });

      test('${preset.id} light outlineVariant and card border meet >= 3.0:1', () {
        final theme = buildAppTheme(
          ThemeSettings(presetId: preset.id),
          Brightness.light,
        );
        final scheme = theme.colorScheme;
        final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
        final cardBorder = cardShape.side.color;

        for (final surface in [
          scheme.surface,
          scheme.surfaceContainerLow,
          scheme.surfaceContainerHighest,
        ]) {
          expect(
            contrastRatio(scheme.outlineVariant, surface),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
            reason: '${preset.id} light outlineVariant vs $surface',
          );
          expect(
            contrastRatio(cardBorder, surface),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
            reason: '${preset.id} light cardBorder vs $surface',
          );
        }
      });
    }
  });

  group('WCAG 2.2 — DeckTile and DeckEmptyTile contrast', () {
    for (final accent in kAccentChoices) {
      final hex = accent.toARGB32().toRadixString(16).toUpperCase();

      testWidgets('DeckTile solid mode with #$hex meets >= 4.5:1 foreground', (
        tester,
      ) async {
        late Color resolvedFg;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              const ThemeSettings(tileStyle: DeckTileStyle.solid),
              Brightness.dark,
            ),
            home: Scaffold(
              body: DeckTile(
                color: accent,
                child: Builder(
                  builder: (context) {
                    resolvedFg = DeckTile.foregroundOf(context);
                    return const Text('Tile');
                  },
                ),
              ),
            ),
          ),
        );

        expect(
          contrastRatio(resolvedFg, accent),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          reason: 'Solid DeckTile #$hex fg=$resolvedFg',
        );
      });

      testWidgets(
        'DeckTile custom-chrome mode with #$hex meets >= 4.5:1 foreground',
        (tester) async {
          late Color resolvedFg;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: Scaffold(
                body: DeckTile(
                  color: accent,
                  radius: 12,
                  child: Builder(
                    builder: (context) {
                      resolvedFg = DeckTile.foregroundOf(context);
                      return const Text('Tile');
                    },
                  ),
                ),
              ),
            ),
          );

          expect(
            contrastRatio(resolvedFg, accent),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            reason: 'Custom-chrome DeckTile #$hex fg=$resolvedFg',
          );
        },
      );
    }

    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        testWidgets(
          'DeckEmptyTile + icon in ${preset.id} (${brightness.name}) meets >= 3.0:1',
          (tester) async {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final deck = theme.extension<DeckTheme>()!;

            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: const Scaffold(
                  body: SizedBox(width: 80, height: 80, child: DeckEmptyTile()),
                ),
              ),
            );

            final icon = tester.widget<Icon>(find.byIcon(Icons.add));
            expect(icon.color, isNotNull);
            expect(
              contrastRatio(icon.color!, deck.emptyTileColor),
              greaterThanOrEqualTo(kWcagMinNonTextContrast),
              reason:
                  '${preset.id} ${brightness.name} DeckEmptyTile icon '
                  '${icon.color} vs emptyTileColor ${deck.emptyTileColor}',
            );
          },
        );
      }
    }
  });

  group('WCAG 2.2 SC 1.4.3 — LocalQuickCommandBar and TrackpadPage helper text', () {
    for (final brightness in [Brightness.dark, Brightness.light]) {
      testWidgets(
        'LocalQuickCommandBar hint text meets >= 4.5:1 (${brightness.name})',
        (tester) async {
          final theme = buildAppTheme(const ThemeSettings(), brightness);
          final colors = theme.extension<CommandColors>()!;

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const Scaffold(
                body: LocalQuickCommandBar(targetPcName: 'Test PC'),
              ),
            ),
          );

          final textField = tester.widget<TextField>(find.byType(TextField));
          final hintColor = textField.decoration?.hintStyle?.color;
          expect(hintColor, isNotNull);
          expect(
            contrastRatio(hintColor!, colors.surface),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        },
      );

      testWidgets(
        'TrackpadPage gesture helper text meets >= 4.5:1 (${brightness.name})',
        (tester) async {
          final theme = buildAppTheme(const ThemeSettings(), brightness);
          final colors = theme.extension<CommandColors>()!;
          final client = _FakeRemoteInputClient();

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: TrackpadPage(client: client),
            ),
          );
          await tester.pump();

          final helperFinder = find.textContaining('Arraste: mover');
          expect(helperFinder, findsOneWidget);
          final helperText = tester.widget<Text>(helperFinder);
          final helperColor = helperText.style?.color;
          expect(helperColor, isNotNull);
          expect(
            contrastRatio(helperColor!, colors.shell),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        },
      );
    }
  });
}
