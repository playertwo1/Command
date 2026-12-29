import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_fullscreen_overlays.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:command/src/dock/dock_dashboard_page.dart';
import 'package:command/src/home/local_quick_command_bar.dart';
import 'package:command/src/home/status_transfer_card.dart';
import 'package:command/src/home/thermal_color.dart';
import 'package:command/src/remote_input/trackpad_page.dart';
import 'package:command/src/security/pin_guard_dialogs.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/layout/desktop_layout.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/pairing_qr_dialog.dart';
import 'package:command/src/transfers/remote_file_manager_page.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRemoteInputClient extends CommandClient {
  _FakeRemoteInputClient({this.directoryItems = const []})
    : super(baseUrl: 'https://test.deck');

  final List<DirectoryBrowseItem> directoryItems;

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

  @override
  Future<DirectoryBrowseResult> browseDirectory(
    String rootId, {
    String? subPath,
    String? deviceId,
  }) async {
    return DirectoryBrowseResult(
      rootId: rootId,
      currentPath: subPath ?? '',
      items: directoryItems,
    );
  }

  @override
  Future<List<AllowedApp>> getApps() async => const [];

  @override
  Future<List<DeckProfile>> getProfiles() async => [
    DeckProfile(
      id: 'main',
      name: 'Principal',
      buttons: const [],
      isFolder: true,
    ),
    DeckProfile(id: 'secondary', name: 'Secundário', buttons: const []),
  ];

  // 1x1 transparent PNG base64
  static const _onePixelPngBase64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

  @override
  Future<PairingSession> createPairingSession() async {
    return PairingSession(
      sessionId: 'pair-1',
      qrPngBase64: _onePixelPngBase64,
      expiresAtUtc: DateTime.utc(2026, 1, 1, 0, 5),
      lanIp: '192.168.1.10',
      httpPort: 4787,
      httpsPort: 4788,
    );
  }

  @override
  Future<PairingSessionStatus> getPairingSessionStatus(String sessionId) async {
    return PairingSessionStatus(
      sessionId: sessionId,
      status: 'paired',
      expiresAtUtc: DateTime.utc(2026, 1, 1, 0, 5),
      deviceId: 'dev-1',
    );
  }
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

    test(
      'ensureMinContrast raises low-contrast colors while preserving compliant ones',
      () {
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
      },
    );
  });

  group('WCAG 2.2 SC 1.4.3 — Theme presets primary/onPrimary contrast', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test(
          '${preset.id} (${brightness.name}) meets >= 4.5:1 primary/onPrimary',
          () {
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
          },
        );
      }
    }

    for (final choice in kAccentChoices) {
      final accent = choice.color;
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test(
          'custom accent #${accent.toARGB32().toRadixString(16)} (${brightness.name}) meets >= 4.5:1',
          () {
            final theme = buildAppTheme(
              ThemeSettings(accent: accent),
              brightness,
            );
            final scheme = theme.colorScheme;
            expect(
              contrastRatio(scheme.onPrimary, scheme.primary),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
          },
        );
      }
    }
  });

  group('WCAG 2.2 SC 1.4.11 — outlineVariant and CardThemeData borders', () {
    for (final preset in kThemePresets) {
      test(
        '${preset.id} dark outlineVariant and card border meet >= 3.0:1',
        () {
          final theme = buildAppTheme(
            ThemeSettings(presetId: preset.id),
            Brightness.dark,
          );
          final scheme = theme.colorScheme;
          final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
          final cardBorder = cardShape.side.color;

          for (final surface in [
            preset.background,
            preset.surface,
            preset.tile,
          ]) {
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
        },
      );

      test(
        '${preset.id} light outlineVariant and card border meet >= 3.0:1',
        () {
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
        },
      );
    }
  });

  group('WCAG 2.2 — DeckTile and DeckEmptyTile contrast', () {
    for (final choice in kAccentChoices) {
      final accent = choice.color;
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
            contrastRatio(helperColor!, colors.surface),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );

          // Touch icon on trackpad surface must meet >= 3.0:1 non-text contrast.
          final touchIcon = tester.widget<Icon>(find.byIcon(Icons.touch_app));
          expect(touchIcon.color, isNotNull);
          expect(
            contrastRatio(touchIcon.color!, colors.surface),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
          );

          // Open keyboard sheet and verify hint text + character counter contrast.
          final kbToggle = find.byIcon(Icons.keyboard);
          if (kbToggle.evaluate().isNotEmpty) {
            await tester.tap(kbToggle.first);
            await tester.pumpAndSettle();
            final textFields = tester.widgetList<TextField>(
              find.byType(TextField),
            );
            for (final tf in textFields) {
              final hint = tf.decoration?.hintStyle?.color;
              if (hint != null) {
                expect(
                  contrastRatio(
                    hint,
                    tf.decoration?.fillColor ?? colors.elevated,
                  ),
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                );
              }
              final counter = tf.decoration?.counterStyle?.color;
              if (counter != null) {
                expect(
                  contrastRatio(counter, colors.surface),
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                );
              }
            }
          }
        },
      );
    }
  });

  group('WCAG 2.2 — StatusTheme across all 6 presets (light & dark)', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test(
          '${preset.id} (${brightness.name}) StatusTheme tokens meet WCAG AA',
          () {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final status = theme.extension<StatusTheme>();
            expect(status, isNotNull);

            final scheme = theme.colorScheme;
            final surfaces = brightness == Brightness.dark
                ? [preset.background, preset.surface, preset.tile]
                : [
                    scheme.surface,
                    scheme.surfaceContainerLow,
                    scheme.surfaceContainerHighest,
                  ];

            final textTokens = <String, Color>{
              'success': status!.success,
              'warning': status.warning,
              'error': status.error,
              'info': status.info,
              'accent': status.accent,
              'neutral': status.neutral,
              'mutedText': status.mutedText,
            };

            for (final surface in surfaces) {
              for (final entry in textTokens.entries) {
                final ratio = contrastRatio(entry.value, surface);
                expect(
                  ratio,
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                  reason:
                      '${preset.id} ${brightness.name} StatusTheme.${entry.key} '
                      '(${entry.value}) vs $surface had ratio ${ratio.toStringAsFixed(2)}',
                );
              }

              final borderRatio = contrastRatio(status.mutedBorder, surface);
              expect(
                borderRatio,
                greaterThanOrEqualTo(kWcagMinNonTextContrast),
                reason:
                    '${preset.id} ${brightness.name} StatusTheme.mutedBorder '
                    '(${status.mutedBorder}) vs $surface had ratio ${borderRatio.toStringAsFixed(2)}',
              );
            }
          },
        );
      }
    }

    testWidgets(
      'StatusTheme.of(context) falls back safely on bare MaterialApp',
      (tester) async {
        late StatusTheme resolved;
        late ColorScheme scheme;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                resolved = StatusTheme.of(context);
                scheme = Theme.of(context).colorScheme;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(
          contrastRatio(resolved.success, scheme.surface),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );
        expect(
          contrastRatio(resolved.mutedBorder, scheme.surface),
          greaterThanOrEqualTo(kWcagMinNonTextContrast),
        );
      },
    );
  });

  group('WCAG 2.2 — CommandColors across all 6 presets (light & dark)', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test(
          '${preset.id} (${brightness.name}) CommandColors border, muted, and status tokens meet WCAG AA',
          () {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final colors = theme.extension<CommandColors>();
            expect(colors, isNotNull);

            final scheme = theme.colorScheme;
            final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
            final cardBorder = cardShape.side.color;

            // Keep outlineVariant, cardBorderColor, and CommandColors.border aligned and opaque.
            expect(colors!.border.a, closeTo(1.0, 0.001));
            expect(colors.border, scheme.outlineVariant);
            expect(colors.border, cardBorder);

            final allSurfaces = <String, Color>{
              'canvas': colors.canvas,
              'shell': colors.shell,
              'surface': colors.surface,
              'elevated': colors.elevated,
            };

            for (final surfaceEntry in allSurfaces.entries) {
              final borderRatio = contrastRatio(
                colors.border,
                surfaceEntry.value,
              );
              expect(
                borderRatio,
                greaterThanOrEqualTo(kWcagMinNonTextContrast),
                reason:
                    '${preset.id} ${brightness.name} CommandColors.border '
                    '(${colors.border}) vs ${surfaceEntry.key} '
                    '(${surfaceEntry.value}) had ratio '
                    '${borderRatio.toStringAsFixed(2)}',
              );

              final mutedRatio = contrastRatio(
                colors.muted,
                surfaceEntry.value,
              );
              expect(
                mutedRatio,
                greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                reason:
                    '${preset.id} ${brightness.name} CommandColors.muted '
                    '(${colors.muted}) vs ${surfaceEntry.key} '
                    '(${surfaceEntry.value}) had ratio '
                    '${mutedRatio.toStringAsFixed(2)}',
              );
            }

            final statusTokens = <String, Color>{
              'success': colors.success,
              'warning': colors.warning,
              'danger': colors.danger,
              'info': colors.info,
              'neutral': colors.neutral,
            };

            for (final entry in statusTokens.entries) {
              final token = entry.value;
              for (final surfaceEntry in <String, Color>{
                'surface': colors.surface,
                'elevated': colors.elevated,
                'tintedElevated(0.15)': Color.alphaBlend(
                  token.withValues(alpha: 0.15),
                  colors.elevated,
                ),
              }.entries) {
                final ratio = contrastRatio(token, surfaceEntry.value);
                expect(
                  ratio,
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                  reason:
                      '${preset.id} ${brightness.name} CommandColors.${entry.key} '
                      '($token) vs ${surfaceEntry.key} (${surfaceEntry.value}) '
                      'had ratio ${ratio.toStringAsFixed(2)}',
                );
              }
            }
          },
        );
      }
    }

    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'CommandColors.of(context) fallback on bare MaterialApp meets WCAG AA (${brightness.name})',
        (tester) async {
          late CommandColors resolved;
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.dark
                  ? ThemeData.dark()
                  : ThemeData.light(),
              home: Builder(
                builder: (context) {
                  resolved = CommandColors.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          );

          for (final surface in [
            resolved.canvas,
            resolved.shell,
            resolved.surface,
            resolved.elevated,
          ]) {
            expect(
              contrastRatio(resolved.border, surface),
              greaterThanOrEqualTo(kWcagMinNonTextContrast),
            );
            expect(
              contrastRatio(resolved.muted, surface),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
          }

          for (final token in [
            resolved.success,
            resolved.warning,
            resolved.danger,
            resolved.info,
            resolved.neutral,
          ]) {
            expect(
              contrastRatio(token, resolved.surface),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
            expect(
              contrastRatio(token, resolved.elevated),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
            final tintedElevated = Color.alphaBlend(
              token.withValues(alpha: 0.15),
              resolved.elevated,
            );
            expect(
              contrastRatio(token, tintedElevated),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
          }
        },
      );
    }
  });

  group('CommandTheme WCAG 2.2 contrast tokens', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        test(
          '${preset.id} (${brightness.name}) CommandTheme tokens meet WCAG 2.2 AA on all surfaces',
          () {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final cmd = theme.extension<CommandTheme>()!;
            final scheme = theme.colorScheme;

            final surfaces = brightness == Brightness.light
                ? <String, Color>{
                    'surfaceContainerLowest': scheme.surfaceContainerLowest,
                    'surface': scheme.surface,
                    'surfaceContainerLow': scheme.surfaceContainerLow,
                    'surfaceContainer': scheme.surfaceContainer,
                    'surfaceContainerHigh': scheme.surfaceContainerHigh,
                    'surfaceContainerHighest': scheme.surfaceContainerHighest,
                  }
                : <String, Color>{
                    'cmd.surface': cmd.surface,
                    'cmd.elevated': cmd.elevated,
                    'scheme.surface': scheme.surface,
                    'scheme.surfaceContainer': scheme.surfaceContainer,
                    'scheme.surfaceContainerHigh': scheme.surfaceContainerHigh,
                  };

            if (brightness == Brightness.light) {
              expect(cmd.warning, const Color(0xFF8E5A00));
            }

            for (final surfaceEntry in surfaces.entries) {
              final borderRatio = contrastRatio(cmd.border, surfaceEntry.value);
              expect(
                borderRatio,
                greaterThanOrEqualTo(kWcagMinNonTextContrast),
                reason:
                    '${preset.id} ${brightness.name} CommandTheme.border '
                    '(${cmd.border}) vs ${surfaceEntry.key} (${surfaceEntry.value}) '
                    'had ratio ${borderRatio.toStringAsFixed(2)}',
              );

              for (final tokenEntry in <String, Color>{
                'muted': cmd.muted,
                'success': cmd.success,
                'warning': cmd.warning,
                'danger': cmd.danger,
              }.entries) {
                final ratio = contrastRatio(
                  tokenEntry.value,
                  surfaceEntry.value,
                );
                expect(
                  ratio,
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                  reason:
                      '${preset.id} ${brightness.name} CommandTheme.${tokenEntry.key} '
                      '(${tokenEntry.value}) vs ${surfaceEntry.key} (${surfaceEntry.value}) '
                      'had ratio ${ratio.toStringAsFixed(2)}',
                );
              }
            }
          },
        );
      }
    }

    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'CommandTheme.of(context) fallback on bare MaterialApp meets WCAG AA (${brightness.name})',
        (tester) async {
          late CommandTheme resolved;
          late ColorScheme scheme;
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.dark
                  ? ThemeData.dark()
                  : ThemeData.light(),
              home: Builder(
                builder: (context) {
                  resolved = CommandTheme.of(context);
                  scheme = Theme.of(context).colorScheme;
                  return const SizedBox.shrink();
                },
              ),
            ),
          );

          final surfaces = [
            resolved.surface,
            resolved.elevated,
            scheme.surface,
            scheme.surfaceContainerLow,
            scheme.surfaceContainerHighest,
          ];
          for (final surface in surfaces) {
            expect(
              contrastRatio(resolved.border, surface),
              greaterThanOrEqualTo(kWcagMinNonTextContrast),
            );
            for (final token in [
              resolved.muted,
              resolved.success,
              resolved.warning,
              resolved.danger,
            ]) {
              expect(
                contrastRatio(token, surface),
                greaterThanOrEqualTo(kWcagMinNormalTextContrast),
              );
            }
          }
        },
      );
    }
  });

  group(
    'WCAG 2.2 — thermalColor & StatusLatencyBadge across all 6 presets',
    () {
      for (final preset in kThemePresets) {
        for (final brightness in [Brightness.dark, Brightness.light]) {
          test(
            'thermalColor meets >= 4.5:1 in ${preset.id} (${brightness.name})',
            () {
              final theme = buildAppTheme(
                ThemeSettings(presetId: preset.id),
                brightness,
              );
              final status = theme.extension<StatusTheme>()!;
              final surface = theme.colorScheme.surface;

              for (final temp in [null, 55.0, 75.0, 90.0]) {
                final color = thermalColor(temp, status);
                expect(
                  contrastRatio(color, surface),
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                  reason:
                      '${preset.id} ${brightness.name} thermalColor($temp) '
                      'vs $surface',
                );
              }
            },
          );
        }
      }
    },
  );

  group('WCAG 2.2 — RemoteFileManagerPage light & dark contrast', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'RemoteFileManagerPage file rows & subtitle meet >= 4.5:1 (${brightness.name})',
        (tester) async {
          final theme = buildAppTheme(const ThemeSettings(), brightness);
          final surface = theme.colorScheme.surface;
          final client = _FakeRemoteInputClient(
            directoryItems: [
              DirectoryBrowseItem(
                name: 'Docs',
                relativePath: 'Docs',
                sizeBytes: 0,
                modifiedAtUtc: DateTime.utc(2026, 1, 1),
                extension: '',
                isDirectory: true,
              ),
              DirectoryBrowseItem(
                name: 'report.pdf',
                relativePath: 'report.pdf',
                sizeBytes: 4096,
                modifiedAtUtc: DateTime.utc(2026, 1, 1),
                extension: '.pdf',
                isDirectory: false,
              ),
              DirectoryBrowseItem(
                name: 'photo.png',
                relativePath: 'photo.png',
                sizeBytes: 8192,
                modifiedAtUtc: DateTime.utc(2026, 1, 1),
                extension: '.png',
                isDirectory: false,
              ),
            ],
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: RemoteFileManagerPage(
                client: client,
                targetPcName: 'Workstation',
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Ensure no Colors.white* text is painted on a light Scaffold.
          final allTexts = tester.widgetList<Text>(find.byType(Text));
          for (final t in allTexts) {
            final c = t.style?.color;
            if (c != null && brightness == Brightness.light) {
              expect(
                c == Colors.white ||
                    c == Colors.white70 ||
                    c == Colors.white60 ||
                    c == Colors.white54 ||
                    c == Colors.white38 ||
                    c == Colors.white24,
                isFalse,
                reason:
                    'Light theme RemoteFileManagerPage text "${t.data}" used white foreground $c',
              );
            }
          }

          // Check subtitle and file row title contrast against surface.
          final pcSubtitle = tester.widget<Text>(
            find.textContaining('Workstation'),
          );
          expect(
            contrastRatio(pcSubtitle.style!.color!, surface),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );

          final pdfFinder = find.text('report.pdf');
          final pdfTitle = tester.widget<Text>(pdfFinder);
          final pdfColor =
              pdfTitle.style?.color ??
              DefaultTextStyle.of(tester.element(pdfFinder)).style.color!;
          expect(
            contrastRatio(pdfColor, surface),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        },
      );
    }
  });

  group('WCAG 2.2 — StatusBanner across all 6 presets, 5 tones (light & dark)', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        testWidgets(
          '${preset.id} (${brightness.name}) StatusBanner meets >= 4.5:1 text & >= 3.0:1 icon/border',
          (tester) async {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final surface = theme.colorScheme.surface;

            for (final tone in StatusBannerTone.values) {
              late StatusBannerColors resolved;
              await tester.pumpWidget(
                MaterialApp(
                  theme: theme,
                  home: Scaffold(
                    body: Builder(
                      builder: (context) {
                        resolved = StatusBanner.resolveColors(
                          context,
                          tone: tone,
                          surfaceColor: surface,
                        );
                        return StatusBanner(
                          tone: tone,
                          icon: Icons.info_outline,
                          surfaceColor: surface,
                          trailing: TextButton(
                            onPressed: () {},
                            child: const Text('Ação'),
                          ),
                          child: const Text('Status message'),
                        );
                      },
                    ),
                  ),
                ),
              );

              final textRatio = contrastRatio(
                resolved.text,
                resolved.background,
              );
              expect(
                textRatio,
                greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                reason:
                    '${preset.id} ${brightness.name} ${tone.name}: text '
                    '${resolved.text} on ${resolved.background} had ratio '
                    '${textRatio.toStringAsFixed(2)}',
              );

              final iconRatio = contrastRatio(
                resolved.icon,
                resolved.background,
              );
              expect(
                iconRatio,
                greaterThanOrEqualTo(kWcagMinNonTextContrast),
                reason:
                    '${preset.id} ${brightness.name} ${tone.name}: icon '
                    '${resolved.icon} on ${resolved.background} had ratio '
                    '${iconRatio.toStringAsFixed(2)}',
              );

              final borderOnBg = contrastRatio(
                resolved.border,
                resolved.background,
              );
              expect(
                borderOnBg,
                greaterThanOrEqualTo(kWcagMinNonTextContrast),
                reason:
                    '${preset.id} ${brightness.name} ${tone.name}: border '
                    '${resolved.border} on bg ${resolved.background} had ratio '
                    '${borderOnBg.toStringAsFixed(2)}',
              );

              final borderOnSurface = contrastRatio(resolved.border, surface);
              expect(
                borderOnSurface,
                greaterThanOrEqualTo(kWcagMinNonTextContrast),
                reason:
                    '${preset.id} ${brightness.name} ${tone.name}: border '
                    '${resolved.border} on surface $surface had ratio '
                    '${borderOnSurface.toStringAsFixed(2)}',
              );

              // Verify rendered widgets inherit the resolved colors.
              final iconWidget = tester.widget<Icon>(
                find.byIcon(Icons.info_outline),
              );
              expect(iconWidget.color, resolved.icon);

              final textFinder = find.text('Status message');
              final inheritedColor = DefaultTextStyle.of(
                tester.element(textFinder),
              ).style.color;
              expect(inheritedColor, resolved.text);
            }
          },
        );
      }
    }
  });

  group('WCAG 2.2 SC 1.4.3 — LocalQuickCommandBar confirmation metadata', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'confirmation dialog action metadata meets >= 4.5:1 (${brightness.name})',
        (tester) async {
          final theme = buildAppTheme(const ThemeSettings(), brightness);
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const Scaffold(
                body: LocalQuickCommandBar(targetPcName: 'Test PC'),
              ),
            ),
          );

          await tester.enterText(find.byType(TextField), 'capturar tela');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();

          final metadataFinder = find.textContaining('screenshot.capture');
          expect(metadataFinder, findsOneWidget);

          final metadataText = tester.widget<Text>(metadataFinder);
          final textColor = metadataText.style?.color;
          expect(textColor, isNotNull);

          final expectedBg = theme.extension<CommandTheme>()!.elevated;
          final ratio = contrastRatio(textColor!, expectedBg);
          expect(
            ratio,
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            reason:
                'LocalQuickCommandBar confirmation metadata ($textColor) '
                'over $expectedBg had ratio ${ratio.toStringAsFixed(2)}',
          );

          // Dismiss dialog cleanly.
          await tester.tap(find.text('Cancelar'));
          await tester.pumpAndSettle();
        },
      );
    }
  });

  group('WCAG 2.2 — PairingQrDialog paired StatusBanner (light & dark)', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'paired banner text, icon, and border meet WCAG AA (${brightness.name})',
        (tester) async {
          final theme = buildAppTheme(const ThemeSettings(), brightness);
          final client = _FakeRemoteInputClient();

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: PairingQrDialog(
                  client: client,
                  pollInterval: const Duration(milliseconds: 50),
                  countdownInterval: const Duration(seconds: 30),
                  nowProvider: () => DateTime.utc(2026, 1, 1, 0, 0),
                ),
              ),
            ),
          );

          await tester.pump();
          await tester.pump(const Duration(milliseconds: 60));
          await tester.pump();

          final bannerFinder = find.byType(StatusBanner);
          expect(bannerFinder, findsOneWidget);

          final banner = tester.widget<StatusBanner>(bannerFinder);
          final resolved = StatusBanner.resolveColors(
            tester.element(bannerFinder),
            tone: banner.tone,
            surfaceColor: banner.surfaceColor,
            tintAlpha: banner.tintAlpha,
          );

          expect(
            contrastRatio(resolved.text, resolved.background),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
          expect(
            contrastRatio(resolved.icon, resolved.background),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
          );
          expect(
            contrastRatio(resolved.border, resolved.background),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
          );

          final pairedText = find.text('Dispositivo pareado com sucesso!');
          expect(pairedText, findsOneWidget);
          expect(
            DefaultTextStyle.of(tester.element(pairedText)).style.color,
            resolved.text,
          );
        },
      );
    }
  });

  group(
    'Static regression — no dark-mode pastel hex literals or raw status swatches outside core/theme',
    () {
      test(
        'lib/ outside lib/core/theme/ contains 0 forbidden pastel hex literals',
        () {
          final libDir = Directory('lib');
          expect(libDir.existsSync(), isTrue);

          final forbidden = RegExp(
            r'0x[0-9a-fA-F]{2}(34D5A0|F87171|A78BFA|F0B65F|FBBF24|10B981|F59E0B|EF4444|2E9E6B)',
            caseSensitive: false,
          );

          final violations = <String>[];
          for (final entity in libDir.listSync(recursive: true)) {
            if (entity is! File || !entity.path.endsWith('.dart')) continue;
            final normalized = entity.path.replaceAll('\\', '/');
            if (normalized.contains('lib/core/theme/')) continue;

            final lines = entity.readAsLinesSync();
            for (var i = 0; i < lines.length; i++) {
              if (forbidden.hasMatch(lines[i])) {
                violations.add('$normalized:${i + 1}: ${lines[i].trim()}');
              }
            }
          }

          expect(
            violations,
            isEmpty,
            reason:
                'Found hardcoded status/pastel hex literals outside lib/core/theme/:\n'
                '${violations.join('\n')}',
          );
        },
      );

      test(
        'lib/ outside lib/core/theme/ and color pickers contains 0 raw Material status swatches',
        () {
          final libDir = Directory('lib');
          expect(libDir.existsSync(), isTrue);

          // Bans raw Material status swatches (including .shadeN), while allowing
          // indexed user-selectable deck tile swatch palettes like Colors.red[900]!.
          final rawStatusSwatch = RegExp(
            r'\bColors\.(green|amber|orange|red|blueGrey|grey)\b(?!\[)',
          );

          final violations = <String>[];
          for (final entity in libDir.listSync(recursive: true)) {
            if (entity is! File || !entity.path.endsWith('.dart')) continue;
            final normalized = entity.path.replaceAll('\\', '/');
            if (normalized.contains('lib/core/theme/')) continue;

            final lines = entity.readAsLinesSync();
            for (var i = 0; i < lines.length; i++) {
              final line = lines[i];
              if (line.trimLeft().startsWith('//')) continue;
              if (rawStatusSwatch.hasMatch(line)) {
                violations.add('$normalized:${i + 1}: ${line.trim()}');
              }
            }
          }

          expect(
            violations,
            isEmpty,
            reason:
                'Found raw Material status swatches outside lib/core/theme/ '
                '(use StatusTheme.of(context) or StatusBanner instead):\n'
                '${violations.join('\n')}',
          );
        },
      );

      test(
        'lib/ outside lib/core/theme/ contains 0 raw primary/accent foregrounds paired with tinted primary fills',
        () {
          final libDir = Directory('lib');
          expect(libDir.existsSync(), isTrue);

          final tintedPrimaryFill = RegExp(
            r'(?:color|backgroundColor|selectedColor)\s*:\s*[^;\n]*\b(?:scheme\.primary|theme\.colorScheme\.primary|accent)\s*\.withValues\(\s*alpha\s*:\s*0\.\d+',
          );
          final rawPrimaryForeground = RegExp(
            r'(?:foregroundColor|color)\s*:\s*(?:[^;\n]*\?\s*)?(?:scheme\.primary|theme\.colorScheme\.primary|accent)\b(?!\s*\.)',
          );

          const auditedFiles = <String>[
            'lib/src/power/display_control_section.dart',
            'lib/src/power/lid_policy_section.dart',
            'lib/src/power/wake_on_lan_section.dart',
            'lib/src/remote_input/trackpad_keyboard_panel.dart',
            'lib/src/remote_input/presenter_pointer_controls.dart',
            'lib/src/home/status_top_processes_card.dart',
            'lib/src/home/status_diagnostics_export_card.dart',
          ];

          final violations = <String>[];
          for (final relPath in auditedFiles) {
            final file = File(relPath);
            expect(file.existsSync(), isTrue, reason: 'Missing $relPath');
            final lines = file.readAsLinesSync();
            for (var i = 0; i < lines.length; i++) {
              if (!tintedPrimaryFill.hasMatch(lines[i])) continue;
              final windowEnd = (i + 15).clamp(0, lines.length);
              for (var j = i + 1; j < windowEnd; j++) {
                final candidate = lines[j];
                if (candidate.contains('onTintedPrimary') ||
                    candidate.contains('ensureMinContrast') ||
                    candidate.contains('BorderSide') ||
                    candidate.contains('Border.all')) {
                  continue;
                }
                if (rawPrimaryForeground.hasMatch(candidate)) {
                  violations.add(
                    '$relPath:${j + 1} (tinted fill at L${i + 1}): ${candidate.trim()}',
                  );
                }
              }
            }
          }

          expect(
            violations,
            isEmpty,
            reason:
                'Found raw primary/accent foreground paired with tinted primary fill '
                '(use AccessibleBadge(usePrimaryToken: true) or CommandColors.onTintedPrimary):\n'
                '${violations.join('\n')}',
          );
        },
      );
    },
  );

  group('WCAG 2.2 SC 1.4.3 — AccessibleBadge & CommandColors.onTintedPrimary', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        test(
          '${preset.id} (${brightness.name}) primary & status badges >= 4.5:1 on all containers',
          () {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final scheme = theme.colorScheme;
            final status =
                theme.extension<StatusTheme>() ??
                StatusTheme.fromScheme(scheme);
            final surfaces = [
              scheme.surfaceContainerLow,
              scheme.surfaceContainer,
              scheme.surfaceContainerHigh,
              scheme.surfaceContainerHighest,
            ];

            for (final tintAlpha in const [0.14, 0.15, 0.18, 0.20, 0.25]) {
              for (final surface in surfaces) {
                final primaryBg = Color.alphaBlend(
                  scheme.primary.withValues(alpha: tintAlpha),
                  surface,
                );
                final primaryFg = CommandColors.onTintedPrimary(
                  scheme,
                  surfaceColor: surface,
                  tintAlpha: tintAlpha,
                );
                final primaryRatio = contrastRatio(primaryFg, primaryBg);
                expect(
                  primaryRatio,
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                  reason:
                      '${preset.id} ${brightness.name} alpha=$tintAlpha primaryFg '
                      'had ratio ${primaryRatio.toStringAsFixed(2)}',
                );

                for (final token in [
                  status.success,
                  status.warning,
                  status.error,
                  status.info,
                  status.neutral,
                ]) {
                  final bg = Color.alphaBlend(
                    token.withValues(alpha: tintAlpha),
                    surface,
                  );
                  final fg = StatusTheme.onTintedSurface(
                    token,
                    surface,
                    tintAlpha: tintAlpha,
                  );
                  expect(
                    contrastRatio(fg, bg),
                    greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                  );
                }
              }
            }
          },
        );
      }
    }

    for (final choice in kAccentChoices) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        test(
          'accent #${choice.color.toARGB32().toRadixString(16)} (${brightness.name}) onTintedPrimary >= 4.5:1',
          () {
            final theme = buildAppTheme(
              ThemeSettings(accent: choice.color),
              brightness,
            );
            final scheme = theme.colorScheme;
            for (final tintAlpha in const [0.14, 0.15, 0.18, 0.20, 0.25]) {
              for (final surface in [
                scheme.surfaceContainerLow,
                scheme.surfaceContainer,
                scheme.surfaceContainerHigh,
                scheme.surfaceContainerHighest,
              ]) {
                final bg = Color.alphaBlend(
                  scheme.primary.withValues(alpha: tintAlpha),
                  surface,
                );
                final fg = CommandColors.onTintedPrimary(
                  scheme,
                  surfaceColor: surface,
                  tintAlpha: tintAlpha,
                );
                expect(
                  contrastRatio(fg, bg),
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                );
              }
            }
          },
        );
      }
    }

    testWidgets(
      'AccessibleBadge renders >= 4.5:1 in Light Theme and bare MaterialApp',
      (tester) async {
        final lightTheme = buildAppTheme(
          const ThemeSettings(presetId: 'ametista'),
          Brightness.light,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: lightTheme,
            home: Scaffold(
              body: Builder(
                builder: (context) => AccessibleBadge(
                  label: 'Ativo',
                  tintColor: Theme.of(context).colorScheme.primary,
                  usePrimaryToken: true,
                  tintAlpha: 0.20,
                ),
              ),
            ),
          ),
        );
        final container = tester.widget<Container>(
          find
              .descendant(
                of: find.byType(AccessibleBadge),
                matching: find.byType(Container),
              )
              .first,
        );
        final text = tester.widget<Text>(find.text('Ativo'));
        final bg = (container.decoration! as BoxDecoration).color!;
        final fg = text.style!.color!;
        expect(
          contrastRatio(fg, bg),
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
        );

        // Bare MaterialApp without custom ThemeExtensions must also work safely.
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: AccessibleBadge(
                label: 'Fallback',
                tintColor: Color(0xFF6750A4),
                usePrimaryToken: true,
              ),
            ),
          ),
        );
        expect(find.text('Fallback'), findsOneWidget);
      },
    );
  });

  group('WCAG 2.2 — CommandColors dark-scrim tokens across all presets & accents', () {
    void verifyOnScrimTokens(CommandColors colors, String label) {
      final worstScrim = Color.alphaBlend(colors.scrim, Colors.white);
      final tokens = <String, Color>{
        'onScrimPrimary': colors.onScrimPrimary,
        'onScrimSuccess': colors.onScrimSuccess,
        'onScrimWarning': colors.onScrimWarning,
        'onScrimDanger': colors.onScrimDanger,
      };
      for (final entry in tokens.entries) {
        final token = entry.value;
        final onMedia = contrastRatio(token, colors.mediaCanvas);
        final onScrim = contrastRatio(token, worstScrim);
        final onTinted = contrastRatio(
          token,
          Color.alphaBlend(token.withValues(alpha: 0.30), colors.mediaCanvas),
        );
        expect(
          onMedia,
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          reason:
              '$label ${entry.key} vs mediaCanvas: ${onMedia.toStringAsFixed(2)}',
        );
        expect(
          onScrim,
          greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          reason:
              '$label ${entry.key} vs worstScrim: ${onScrim.toStringAsFixed(2)}',
        );
        expect(
          onTinted,
          greaterThanOrEqualTo(kWcagMinNonTextContrast),
          reason:
              '$label ${entry.key} vs tinted dark pill: ${onTinted.toStringAsFixed(2)}',
        );
      }
    }

    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test(
          '${preset.id} (${brightness.name}) onScrim* tokens meet >= 4.5:1 text & >= 3.0:1 active pill',
          () {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final colors = theme.extension<CommandColors>()!;
            verifyOnScrimTokens(colors, '${preset.id} ${brightness.name}');
          },
        );
      }
    }

    for (final choice in kAccentChoices) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test(
          'accent ${choice.ptName} (${brightness.name}) onScrim* tokens meet WCAG AA',
          () {
            final theme = buildAppTheme(
              ThemeSettings(accent: choice.color),
              brightness,
            );
            final colors = theme.extension<CommandColors>()!;
            verifyOnScrimTokens(
              colors,
              'accent ${choice.ptName} ${brightness.name}',
            );
          },
        );
      }
    }
  });

  group('WCAG 2.2 SC 1.4.3 / 1.4.11 — CommandColors dark-scrim semantic tokens', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        test(
          '${preset.id} (${brightness.name}) onScrim* tokens >= 4.5:1 over mediaCanvas, scrim, @0.2 and @0.3 fills',
          () {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final colors = theme.extension<CommandColors>()!;
            final scrimOnMedia = Color.alphaBlend(
              colors.scrim,
              colors.mediaCanvas,
            );

            final tokens = <String, Color>{
              'onScrimPrimary': colors.onScrimPrimary,
              'onScrimSuccess': colors.onScrimSuccess,
              'onScrimWarning': colors.onScrimWarning,
              'onScrimDanger': colors.onScrimDanger,
            };

            for (final entry in tokens.entries) {
              final token = entry.value;
              final onCanvas = contrastRatio(token, colors.mediaCanvas);
              expect(
                onCanvas,
                greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                reason:
                    '${preset.id} ${brightness.name} ${entry.key} on mediaCanvas '
                    'had ratio ${onCanvas.toStringAsFixed(2)}',
              );

              final onScrim = contrastRatio(token, scrimOnMedia);
              expect(
                onScrim,
                greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                reason:
                    '${preset.id} ${brightness.name} ${entry.key} on scrim '
                    'had ratio ${onScrim.toStringAsFixed(2)}',
              );

              for (final alpha in const [0.2, 0.3]) {
                final tintedBg = Color.alphaBlend(
                  token.withValues(alpha: alpha),
                  colors.mediaCanvas,
                );
                final ratio = contrastRatio(token, tintedBg);
                expect(
                  ratio,
                  greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                  reason:
                      '${preset.id} ${brightness.name} ${entry.key}@$alpha '
                      'had ratio ${ratio.toStringAsFixed(2)}',
                );
              }
            }
          },
        );
      }
    }

    for (final choice in kAccentChoices) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        test(
          'accent #${choice.color.toARGB32().toRadixString(16)} (${brightness.name}) onScrimPrimary >= 4.5:1 on black scrims',
          () {
            final theme = buildAppTheme(
              ThemeSettings(accent: choice.color),
              brightness,
            );
            final colors = theme.extension<CommandColors>()!;
            final scrimOnMedia = Color.alphaBlend(
              colors.scrim,
              colors.mediaCanvas,
            );

            expect(
              contrastRatio(colors.onScrimPrimary, colors.mediaCanvas),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
            expect(
              contrastRatio(colors.onScrimPrimary, scrimOnMedia),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
            for (final alpha in const [0.2, 0.3]) {
              final tintedBg = Color.alphaBlend(
                colors.onScrimPrimary.withValues(alpha: alpha),
                colors.mediaCanvas,
              );
              final ratio = contrastRatio(colors.onScrimPrimary, tintedBg);
              expect(
                ratio,
                greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                reason:
                    'accent #${choice.color.toARGB32().toRadixString(16)} '
                    '${brightness.name} onScrimPrimary@$alpha had ratio '
                    '${ratio.toStringAsFixed(2)}',
              );
            }
          },
        );
      }
    }

    test(
      'CommandColors.darkDefault, copyWith, lerp, and fromScheme preserve compliant dark-scrim tokens',
      () {
        const def = CommandColors.darkDefault;
        for (final token in [
          def.onScrimPrimary,
          def.onScrimSuccess,
          def.onScrimWarning,
          def.onScrimDanger,
        ]) {
          final bg = Color.alphaBlend(
            token.withValues(alpha: 0.3),
            def.mediaCanvas,
          );
          expect(
            contrastRatio(token, bg),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        }

        final lightFallback = CommandColors.fromScheme(
          const ColorScheme.light(),
        );
        final darkFallback = CommandColors.fromScheme(const ColorScheme.dark());
        for (final fallback in [lightFallback, darkFallback]) {
          for (final token in [
            fallback.onScrimPrimary,
            fallback.onScrimSuccess,
            fallback.onScrimWarning,
            fallback.onScrimDanger,
          ]) {
            final bg = Color.alphaBlend(
              token.withValues(alpha: 0.3),
              fallback.mediaCanvas,
            );
            expect(
              contrastRatio(token, bg),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
          }
        }

        final copied = def.copyWith(
          onScrimPrimary: const Color(0xFF93C5FD),
          onScrimSuccess: const Color(0xFF6EE7B7),
          onScrimWarning: const Color(0xFFFDE68A),
          onScrimDanger: const Color(0xFFFCA5A5),
        );
        expect(copied.onScrimPrimary, const Color(0xFF93C5FD));
        expect(copied.onScrimSuccess, const Color(0xFF6EE7B7));
        expect(copied.onScrimWarning, const Color(0xFFFDE68A));
        expect(copied.onScrimDanger, const Color(0xFFFCA5A5));

        final mid = def.lerp(copied, 0.5);
        expect(
          mid.onScrimPrimary,
          Color.lerp(def.onScrimPrimary, copied.onScrimPrimary, 0.5),
        );
        expect(
          mid.onScrimSuccess,
          Color.lerp(def.onScrimSuccess, copied.onScrimSuccess, 0.5),
        );
        expect(
          mid.onScrimWarning,
          Color.lerp(def.onScrimWarning, copied.onScrimWarning, 0.5),
        );
        expect(
          mid.onScrimDanger,
          Color.lerp(def.onScrimDanger, copied.onScrimDanger, 0.5),
        );
      },
    );

    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'DesktopFullScreenTopBar and StatusBanner meet WCAG AA on mediaCanvas (${brightness.name})',
        (tester) async {
          final theme = buildAppTheme(
            const ThemeSettings(presetId: 'ametista'),
            brightness,
          );
          final colors = theme.extension<CommandColors>()!;
          final streamController = DesktopStreamController();
          final viewportController = LiveScreenViewportController();
          addTearDown(streamController.dispose);
          addTearDown(viewportController.dispose);
          streamController.setStreamStateForTesting(isPlaying: true, fps: 60);

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                backgroundColor: colors.mediaCanvas,
                body: Stack(
                  children: [
                    DesktopFullScreenTopBar(
                      controller: streamController,
                      viewportController: viewportController,
                      showKeyboardPanel: true,
                      interactionMode: DesktopFullScreenInteractionMode.mouse,
                      isDragLocked: true,
                      displays: const [],
                      selectedDisplayId: null,
                      onBack: () {},
                      onToggleKeyboard: () {},
                      onCycleMode: () {},
                      onToggleDragLock: () {},
                      onSelectDisplay: (_) {},
                      onSelectPreset: (_) {},
                      onTogglePlayback: () {},
                    ),
                    const DesktopFullScreenStatusBanner(
                      message: 'Sessão bloqueada',
                      isError: true,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();

          // FPS pill text & border over scrim on mediaCanvas
          final fpsText = tester.widget<Text>(find.text('60 FPS'));
          final scrimBg = Color.alphaBlend(colors.scrim, colors.mediaCanvas);
          expect(fpsText.style?.color, colors.onScrimSuccess);
          expect(
            contrastRatio(fpsText.style!.color!, scrimBg),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );

          // Active keyboard, mode, and drag-lock toggle icons over their @0.3 tinted fills
          for (final keyName in const [
            'desktop_keyboard_toggle_button',
            'desktop_mode_toggle_button',
            'desktop_drag_lock_toggle_button',
          ]) {
            final buttonFinder = find.byKey(ValueKey(keyName));
            final avatar = tester.widget<CircleAvatar>(
              find
                  .ancestor(
                    of: buttonFinder,
                    matching: find.byType(CircleAvatar),
                  )
                  .first,
            );
            final icon = tester.widget<Icon>(
              find
                  .descendant(of: buttonFinder, matching: find.byType(Icon))
                  .first,
            );
            final effectiveBg = Color.alphaBlend(
              avatar.backgroundColor!,
              colors.mediaCanvas,
            );
            expect(
              contrastRatio(icon.color!, effectiveBg),
              greaterThanOrEqualTo(kWcagMinNonTextContrast),
              reason: '$keyName (${brightness.name}) icon contrast failed',
            );
          }

          // Error status banner text & icon over @0.2 tinted fill on mediaCanvas
          final errorBannerText = tester.widget<Text>(
            find.text('Sessão bloqueada'),
          );
          final errorBannerContainer = tester.widget<Container>(
            find
                .descendant(
                  of: find.byType(DesktopFullScreenStatusBanner),
                  matching: find.byType(Container),
                )
                .first,
          );
          final errorBg = Color.alphaBlend(
            (errorBannerContainer.decoration! as BoxDecoration).color!,
            colors.mediaCanvas,
          );
          expect(errorBannerText.style?.color, colors.onScrimDanger);
          expect(
            contrastRatio(errorBannerText.style!.color!, errorBg),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );

          // Success status banner text & icon over @0.2 tinted fill on mediaCanvas
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                backgroundColor: colors.mediaCanvas,
                body: const Stack(
                  children: [
                    DesktopFullScreenStatusBanner(
                      message: 'Conectado',
                      isError: false,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();

          final okBannerText = tester.widget<Text>(find.text('Conectado'));
          final okBannerContainer = tester.widget<Container>(
            find
                .descendant(
                  of: find.byType(DesktopFullScreenStatusBanner),
                  matching: find.byType(Container),
                )
                .first,
          );
          final okBg = Color.alphaBlend(
            (okBannerContainer.decoration! as BoxDecoration).color!,
            colors.mediaCanvas,
          );
          expect(okBannerText.style?.color, colors.onScrimSuccess);
          expect(
            contrastRatio(okBannerText.style!.color!, okBg),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        },
      );
    }
  });

  group('WCAG 2.2 SC 1.4.3 — StatusTransferCard & SteamDeckDesktopLayout regression', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        test(
          '${preset.id} (${brightness.name}) StatusTransferCard & SteamDeckDesktopLayout primary@0.2 >= 4.5:1',
          () {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final scheme = theme.colorScheme;

            // StatusTransferCard effective card surface + primary@0.2 button fill
            final cardSurface = Color.alphaBlend(
              scheme.surfaceContainerHighest.withValues(alpha: 0.3),
              scheme.surface,
            );
            final uploadBg = Color.alphaBlend(
              scheme.primary.withValues(alpha: 0.2),
              cardSurface,
            );
            final uploadFg = CommandColors.onTintedPrimary(
              scheme,
              surfaceColor: cardSurface,
              tintAlpha: 0.2,
            );
            expect(
              contrastRatio(uploadFg, uploadBg),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
              reason:
                  '${preset.id} ${brightness.name} StatusTransferCard upload button',
            );

            // SteamDeckDesktopLayout selected profile tile on surfaceContainer
            final tileBg = Color.alphaBlend(
              scheme.primary.withValues(alpha: 0.2),
              scheme.surfaceContainer,
            );
            final tileFg = CommandColors.onTintedPrimary(
              scheme,
              surfaceColor: scheme.surfaceContainer,
              tintAlpha: 0.2,
            );
            expect(
              contrastRatio(tileFg, tileBg),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
              reason:
                  '${preset.id} ${brightness.name} SteamDeckDesktopLayout selected tile',
            );
          },
        );
      }
    }

    for (final choice in kAccentChoices) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        test(
          'accent #${choice.color.toARGB32().toRadixString(16)} (${brightness.name}) StatusTransferCard & SteamDeckDesktopLayout >= 4.5:1',
          () {
            final theme = buildAppTheme(
              ThemeSettings(accent: choice.color),
              brightness,
            );
            final scheme = theme.colorScheme;

            final cardSurface = Color.alphaBlend(
              scheme.surfaceContainerHighest.withValues(alpha: 0.3),
              scheme.surface,
            );
            final uploadBg = Color.alphaBlend(
              scheme.primary.withValues(alpha: 0.2),
              cardSurface,
            );
            final uploadFg = CommandColors.onTintedPrimary(
              scheme,
              surfaceColor: cardSurface,
              tintAlpha: 0.2,
            );
            expect(
              contrastRatio(uploadFg, uploadBg),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );

            final tileBg = Color.alphaBlend(
              scheme.primary.withValues(alpha: 0.2),
              scheme.surfaceContainer,
            );
            final tileFg = CommandColors.onTintedPrimary(
              scheme,
              surfaceColor: scheme.surfaceContainer,
              tintAlpha: 0.2,
            );
            expect(
              contrastRatio(tileFg, tileBg),
              greaterThanOrEqualTo(kWcagMinNormalTextContrast),
            );
          },
        );
      }
    }

    for (final config in const [
      (presetId: 'ametista', brightness: Brightness.light),
      (presetId: 'synthwave', brightness: Brightness.dark),
    ]) {
      testWidgets(
        'StatusTransferCard upload button & spinner achieve >= 4.5:1 (${config.presetId} ${config.brightness.name})',
        (tester) async {
          final theme = buildAppTheme(
            ThemeSettings(presetId: config.presetId),
            config.brightness,
          );
          final scheme = theme.colorScheme;
          final cardSurface = Color.alphaBlend(
            scheme.surfaceContainerHighest.withValues(alpha: 0.3),
            scheme.surface,
          );

          Future<void> pumpCard({required bool uploading}) async {
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: StatusTransferCard(
                      targetPcName: 'Meu PC',
                      outboundFiles: const [],
                      loading: false,
                      error: null,
                      pendingDownloads: const {},
                      uploadingInbound: uploading,
                      onOpenRemoteFileManager: () {},
                      onRefresh: () {},
                      onDownloadFile: (_) {},
                      onPickAndSendFile: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
          }

          await pumpCard(uploading: false);
          final button = tester.widget<FilledButton>(find.byType(FilledButton));
          final bg = Color.alphaBlend(
            button.style!.backgroundColor!.resolve(const {})!,
            cardSurface,
          );
          final fg = button.style!.foregroundColor!.resolve(const {})!;
          expect(
            contrastRatio(fg, bg),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );

          await pumpCard(uploading: true);
          final spinner = tester.widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          );
          expect(spinner.color, fg);
          expect(
            contrastRatio(spinner.color!, bg),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        },
      );
    }

    for (final config in const [
      (presetId: 'ametista', brightness: Brightness.light),
      (presetId: 'synthwave', brightness: Brightness.dark),
    ]) {
      testWidgets(
        'SteamDeckDesktopLayout selected profile tile achieves >= 4.5:1 (${config.presetId} ${config.brightness.name})',
        (tester) async {
          tester.view.physicalSize = const Size(1600, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await GetIt.I.reset();
          addTearDown(GetIt.I.reset);

          final client = _FakeRemoteInputClient();
          GetIt.I.registerSingleton<CommandClient>(client);
          GetIt.I.registerSingleton<SignalRService>(
            SignalRService()..connectionStatus.value = 'Connected',
          );
          final controller = StreamDeckController(client: client);
          await controller.loadProfiles();

          final theme = buildAppTheme(
            ThemeSettings(presetId: config.presetId),
            config.brightness,
          );
          final scheme = theme.colorScheme;

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: SteamDeckDesktopLayout(
                controller: controller,
                onToggleFullscreen: () {},
                isFullscreen: false,
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Principal'));
          await tester.pumpAndSettle();

          final selectedTile = tester.widget<ListTile>(
            find.ancestor(
              of: find.text('Principal'),
              matching: find.byType(ListTile),
            ),
          );
          expect(selectedTile.selected, isTrue);
          expect(selectedTile.selectedTileColor, isNotNull);
          expect(selectedTile.selectedColor, isNotNull);

          final effectiveBg = Color.alphaBlend(
            selectedTile.selectedTileColor!,
            scheme.surfaceContainer,
          );
          expect(
            contrastRatio(selectedTile.selectedColor!, effectiveBg),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        },
      );
    }
  });

  group('WCAG 2.2 — CommandTheme.inputHint and staleIndicator across all presets', () {
    for (final preset in kThemePresets) {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        test(
          '${preset.id} (${brightness.name}) exposes opaque inputHint (>= 4.5:1) and staleIndicator (>= 3.0:1)',
          () {
            final theme = buildAppTheme(
              ThemeSettings(presetId: preset.id),
              brightness,
            );
            final cmd = theme.extension<CommandTheme>()!;
            final staleBg = Color.alphaBlend(
              cmd.surface.withValues(alpha: 0.55),
              theme.scaffoldBackgroundColor,
            );

            expect(cmd.inputHint.a, 1.0);
            expect(cmd.staleIndicator.a, 1.0);

            for (final bg in [
              cmd.elevated,
              cmd.surface,
              staleBg,
              theme.scaffoldBackgroundColor,
            ]) {
              expect(
                contrastRatio(cmd.inputHint, bg),
                greaterThanOrEqualTo(kWcagMinNormalTextContrast),
                reason:
                    '${preset.id} ${brightness.name}: inputHint ${cmd.inputHint} vs $bg',
              );
              expect(
                contrastRatio(cmd.staleIndicator, bg),
                greaterThanOrEqualTo(kWcagMinNonTextContrast),
                reason:
                    '${preset.id} ${brightness.name}: staleIndicator ${cmd.staleIndicator} vs $bg',
              );
            }
          },
        );
      }
    }

    for (final brightness in [Brightness.dark, Brightness.light]) {
      testWidgets(
        'stale DockDashboardPage tile and PIN recovery hint meet WCAG 2.2 AA (${brightness.name})',
        (tester) async {
          final theme = buildAppTheme(const ThemeSettings(), brightness);
          final cmd = theme.extension<CommandTheme>()!;
          final staleTileBg = Color.alphaBlend(
            cmd.surface.withValues(alpha: 0.55),
            theme.scaffoldBackgroundColor,
          );

          final signalR = SignalRService()
            ..connectionStatus.value = 'Disconnected'
            ..systemStats.value = SystemStats(
              cpuUsage: 42.0,
              ramUsage: 50.0,
              ramTotal: 16384,
              ramAvailable: 8192,
              diskUsage: 60.0,
              diskAvailableGb: 400,
              diskTotalGb: 1000,
            );

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: DockDashboardPage(
                signalRService: signalR,
                pcName: 'PC-Test',
                onCaptureScreen: () async {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          final cpuTileFinder = find.byKey(const ValueKey('dock_tile_cpu'));
          final progress = tester.widget<LinearProgressIndicator>(
            find.descendant(
              of: cpuTileFinder,
              matching: find.byType(LinearProgressIndicator),
            ),
          );
          expect(progress.color, cmd.staleIndicator);
          expect(
            contrastRatio(progress.color!, cmd.elevated),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
          );

          final cpuIcon = tester.widget<Icon>(
            find.descendant(
              of: cpuTileFinder,
              matching: find.byIcon(Icons.memory),
            ),
          );
          expect(cpuIcon.color, cmd.staleIndicator);
          expect(
            contrastRatio(cpuIcon.color!, staleTileBg),
            greaterThanOrEqualTo(kWcagMinNonTextContrast),
          );

          final footerText = tester.widget<Text>(
            find
                .descendant(of: cpuTileFinder, matching: find.byType(Text))
                .last,
          );
          expect(footerText.style?.color, cmd.inputHint);
          expect(
            contrastRatio(footerText.style!.color!, staleTileBg),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );

          // PIN recovery code input hint contrast
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: PinRecoveryDialog(
                  hasRecoveryCode: true,
                  onSubmitRecoveryCode: (_) async => true,
                  onResetGuard: () async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final recoveryField = tester.widget<TextField>(
            find.byKey(const Key('field_recovery_code')),
          );
          final hintColor = recoveryField.decoration?.hintStyle?.color;
          expect(hintColor, cmd.inputHint);
          expect(
            contrastRatio(hintColor!, cmd.elevated),
            greaterThanOrEqualTo(kWcagMinNormalTextContrast),
          );
        },
      );
    }
  });
}
