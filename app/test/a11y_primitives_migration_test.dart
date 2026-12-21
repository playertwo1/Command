import 'dart:async';
import 'dart:ui' as ui;

import 'package:command/core/core.dart';
import 'package:command/src/config/notification_mirroring_settings_page.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/home/actions_page.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/home/screenshot_viewer.dart';
import 'package:command/src/power/lid_policy_section.dart';
import 'package:command/src/security/pin_guard_dialogs.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/actions/editors/action_editor.dart';
import 'package:command/src/stream_deck/actions/editors/multi_action_editor.dart';
import 'package:command/src/stream_deck/widgets/starter_templates_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeActionsClient extends CommandClient {
  _FakeActionsClient() : super(baseUrl: 'http://example.invalid');
}

class _FakeTemplatesClient extends CommandClient {
  _FakeTemplatesClient() : super(baseUrl: 'http://example.invalid');

  @override
  Future<List<StarterTemplateSummary>> getStarterTemplates() async => const [
        StarterTemplateSummary(
          id: 'media-audio',
          name: 'Mídia e Áudio',
          description: 'Controles de reprodução e volume.',
          category: 'Mídia',
          icon: 'music_note',
          rows: 3,
          columns: 4,
          buttonCount: 2,
          previewButtons: [
            StarterTemplateButtonPreview(
              label: 'Play / Pause',
              iconName: 'play',
              backgroundColor: '#2563EB',
              actionType: 'media',
            ),
            StarterTemplateButtonPreview(
              label: 'Mudo Mic',
              iconName: 'mic_off',
              backgroundColor: '#B91C1C',
              actionType: 'mixer',
            ),
          ],
        ),
      ];
}

class _FakeMirrorAdapter implements NotificationMirrorPlatformAdapter {
  _FakeMirrorAdapter({
    this.permissionGranted = false,
    this.installedApps = const [],
    this.loadGate,
  });

  bool permissionGranted;
  List<InstalledAndroidApp> installedApps;
  Completer<void>? loadGate;

  @override
  Future<bool> isPermissionGranted() async {
    if (loadGate != null && !loadGate!.isCompleted) {
      await loadGate!.future;
    }
    return permissionGranted;
  }

  @override
  Future<bool> openPermissionSettings() async => true;

  @override
  Future<List<InstalledAndroidApp>> getInstalledApps() async => installedApps;

  @override
  Future<void> syncConfig({
    required bool enabled,
    required Set<String> allowedPackages,
  }) async {}

  @override
  Future<void> syncTarget({
    required String baseUrl,
    String? controlCertificatePin,
    String? apiKey,
    required String acceptLanguage,
    String? controlCredential,
  }) async {}

  @override
  Future<void> clearTarget() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Uint8List testPngBytes;

  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const ui.Rect.fromLTWH(0, 0, 320, 180),
      ui.Paint()..color = const ui.Color(0xFF111111),
    );
    final image = await recorder.endRecording().toImage(320, 180);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    testPngBytes = png!.buffer.asUint8List();
    image.dispose();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppLanguage.choice.value = 'pt';
    await GetIt.I.reset();
  });

  tearDown(() async {
    AppLanguage.choice.value = 'pt';
    await GetIt.I.reset();
  });

  Widget wrap(Widget child, {double textScale = 1.0}) {
    return MaterialApp(
      theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
      builder: (context, widget) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: widget!,
      ),
      home: child,
    );
  }

  group('LabeledTextField textCapitalization', () {
    testWidgets('defaults to TextCapitalization.none and forwards custom value',
        (tester) async {
      await tester.pumpWidget(
        wrap(
          const Scaffold(
            body: Column(
              children: [
                LabeledTextField(
                  fieldKey: Key('default_cap'),
                  labelText: 'Default',
                ),
                LabeledTextField(
                  fieldKey: Key('upper_cap'),
                  labelText: 'Upper',
                  textCapitalization: TextCapitalization.characters,
                ),
              ],
            ),
          ),
        ),
      );

      final defaultField =
          tester.widget<TextField>(find.byKey(const Key('default_cap')));
      final upperField =
          tester.widget<TextField>(find.byKey(const Key('upper_cap')));

      expect(defaultField.textCapitalization, TextCapitalization.none);
      expect(upperField.textCapitalization, TextCapitalization.characters);
    });
  });

  group('ActionsPage PC switcher target size and keyboard activation', () {
    testWidgets(
      'actions_pc_switcher_button renders >=24x24dp via AccessibleSurface, exposes button semantics, activates via keyboard, and does not overflow at 1.3x text scale',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await PcStore.upsert(
            ip: '192.168.1.10',
            port: '4787',
            name: 'Desktop Principal',
            apiKey: 'key-1',
          );
          final signalR = SignalRService();
          final client = _FakeActionsClient();
          final overview = PcOverviewController(
            signalRServiceOverride: signalR,
            clientOverride: client,
            clientForPc: (_) => client,
          );
          addTearDown(overview.dispose);

          await tester.pumpWidget(
            wrap(
              ActionsPage(
                controller: overview,
                isFullscreen: false,
                onToggleFullscreen: () {},
              ),
              textScale: 1.3,
            ),
          );
          await tester.pumpAndSettle();

          final switcherFinder =
              find.byKey(const ValueKey('actions_pc_switcher_button'));
          expect(switcherFinder, findsOneWidget);
          expect(
            tester.widget<Widget>(switcherFinder),
            isA<AccessibleSurface>(),
          );

          final switcherSize = tester.getSize(switcherFinder);
          expect(switcherSize.width, greaterThanOrEqualTo(24.0));
          expect(switcherSize.height, greaterThanOrEqualTo(24.0));

          final semantics = tester.getSemantics(switcherFinder);
          expect(
            semantics,
            matchesSemantics(
              isButton: true,
              isEnabled: true,
              hasEnabledState: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
            ),
          );
          expect(semantics.label, contains(tr('Alternar PC ativo')));

          // Focus and activate via Enter key.
          final focusableElement = tester.element(
            find.descendant(
              of: switcherFinder,
              matching: find.byType(ConstrainedBox),
            ).first,
          );
          Focus.of(focusableElement).requestFocus();
          await tester.pump();

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();

          expect(find.text(tr('Computadores Pareados')), findsOneWidget);
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('PinRecoveryDialog accessible recovery code field', () {
    testWidgets(
      'field_recovery_code uses LabeledTextField with labelText, hintText, and characters capitalization',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            wrap(
              Scaffold(
                body: PinRecoveryDialog(
                  hasRecoveryCode: true,
                  onSubmitRecoveryCode: (_) async => true,
                  onResetGuard: () async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final fieldFinder = find.byKey(const Key('field_recovery_code'));
          expect(fieldFinder, findsOneWidget);
          expect(
            find.ancestor(
              of: fieldFinder,
              matching: find.byType(LabeledTextField),
            ),
            findsOneWidget,
          );

          final textField = tester.widget<TextField>(fieldFinder);
          expect(textField.decoration?.labelText, tr('Código de recuperação'));
          expect(textField.decoration?.hintText, 'XXXX-XXXX');
          expect(textField.textCapitalization, TextCapitalization.characters);

          expect(find.text(tr('Código de recuperação')), findsOneWidget);
          expect(
            tester
                .getSemantics(find.text(tr('Código de recuperação')))
                .label,
            contains(tr('Código de recuperação')),
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('NotificationMirroringSettingsPage accessibility primitives', () {
    testWidgets(
      'renders SectionStateView for loading and empty states, headings via AccessibleSectionHeader, and announces permission changes on resume',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announcements = <String>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          (dynamic message) async {
            if (message is Map && message['type'] == 'announce') {
              final data = message['data'];
              if (data is Map && data['message'] is String) {
                announcements.add(data['message'] as String);
              }
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          );
        });

        try {
          final loadGate = Completer<void>();
          final adapter = _FakeMirrorAdapter(
            permissionGranted: false,
            installedApps: const [],
            loadGate: loadGate,
          );
          final service = NotificationMirroringService(adapter: adapter);

          await tester.pumpWidget(
            wrap(NotificationMirroringSettingsPage(service: service)),
          );
          await tester.pump();

          // Loading state uses SectionStateView with live-region semantics.
          final loadingFinder = find.byType(SectionStateView);
          expect(loadingFinder, findsOneWidget);
          expect(
            tester.widget<SectionStateView>(loadingFinder).kind,
            SectionStateKind.loading,
          );
          expect(
            tester.getSemantics(
              find.descendant(
                of: loadingFinder,
                matching: find.byType(AccessibleStatusRegion),
              ),
            ),
            matchesSemantics(isLiveRegion: true),
          );

          // Complete initial load.
          loadGate.complete();
          await tester.pumpAndSettle();

          // Empty state uses SectionStateView(SectionStateKind.empty).
          final emptyFinder = find.byType(SectionStateView);
          expect(emptyFinder, findsOneWidget);
          expect(
            tester.widget<SectionStateView>(emptyFinder).kind,
            SectionStateKind.empty,
          );

          // Permission card is wrapped in AccessibleStatusRegion.
          final permissionCardFinder =
              find.byKey(const Key('notification_permission_card'));
          expect(permissionCardFinder, findsOneWidget);
          final permissionRegionFinder = find.ancestor(
            of: permissionCardFinder,
            matching: find.byType(AccessibleStatusRegion),
          );
          expect(permissionRegionFinder, findsOneWidget);
          expect(
            tester.getSemantics(permissionRegionFinder),
            matchesSemantics(isLiveRegion: true),
          );

          // Both section headers expose heading semantics and preserve count key.
          expect(
            find.byKey(const Key('allowed_apps_count_label')),
            findsOneWidget,
          );
          final permissionHeading = find.ancestor(
            of: find.text(tr('Acesso às notificações desativado')),
            matching: find.byType(AccessibleSectionHeader),
          );
          expect(permissionHeading, findsOneWidget);
          expect(
            tester.getSemantics(
              find.text(tr('Acesso às notificações desativado')),
            ),
            matchesSemantics(
              isHeader: true,
              label: tr('Acesso às notificações desativado'),
            ),
          );

          final allowedAppsHeading = find.ancestor(
            of: find.text(tr('Apps permitidos')),
            matching: find.byType(AccessibleSectionHeader),
          );
          expect(allowedAppsHeading, findsOneWidget);
          expect(
            tester.getSemantics(find.text(tr('Apps permitidos'))),
            matchesSemantics(
              isHeader: true,
              label: tr('Apps permitidos'),
            ),
          );

          // Simulate returning from Android settings with permission granted.
          announcements.clear();
          adapter.permissionGranted = true;
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpAndSettle();

          expect(
            find.text(tr('Acesso às notificações concedido')),
            findsOneWidget,
          );
          expect(
            announcements,
            contains(tr('Acesso às notificações concedido')),
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('Heading semantics across power, deck, and screenshot screens', () {
    testWidgets('LidPolicySection exposes AccessibleSectionHeader heading',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: LidPolicySection(
                isConnected: true,
                status: const LidPowerPolicyStatus(
                  lidPresent: true,
                  canModify: true,
                  keepAwakeOnAc: false,
                ),
                isLoading: false,
                fetchError: null,
                isProcessing: false,
                isUpdating: false,
                onRetryLoad: () {},
                onToggle: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('lid-policy-section')), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text(tr('Ao fechar a tampa')),
            matching: find.byType(AccessibleSectionHeader),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSemantics(find.text(tr('Ao fechar a tampa'))),
          matchesSemantics(
            isHeader: true,
            label: tr('Ao fechar a tampa'),
          ),
        );
      } finally {
        handle.dispose();
      }
    });

    testWidgets('StarterTemplatesDialog exposes preview heading semantics',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        GetIt.I.registerSingleton<CommandClient>(_FakeTemplatesClient());

        await tester.pumpWidget(
          wrap(const Scaffold(body: StarterTemplatesDialog())),
        );
        await tester.pumpAndSettle();

        final expectedGroupTitle = tr('Prontos para usar');
        final expectedPreviewTitle = tr('Prévia: {name} ({n} botões)', {
          'name': 'Mídia e Áudio',
          'n': 2,
        });
        for (final expectedTitle in [expectedGroupTitle, expectedPreviewTitle]) {
          expect(
            find.ancestor(
              of: find.text(expectedTitle),
              matching: find.byType(AccessibleSectionHeader),
            ),
            findsOneWidget,
          );
          expect(
            tester.getSemantics(find.text(expectedTitle)),
            matchesSemantics(
              isHeader: true,
              label: expectedTitle,
            ),
          );
        }
      } finally {
        handle.dispose();
      }
    });

    testWidgets('MultiActionEditor exposes steps heading semantics',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        GetIt.I.registerSingleton<SignalRService>(SignalRService());

        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: SingleChildScrollView(
                child: MultiActionEditor(
                  args: ActionEditorArgs(
                    initial: const {},
                    onChanged: (_) {},
                    suggestLabel: (_) {},
                    suggestIcon: (_) {},
                    remote: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final expectedTitle = tr('Passos (executados em sequência):');
        expect(
          find.ancestor(
            of: find.text(expectedTitle),
            matching: find.byType(AccessibleSectionHeader),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSemantics(find.text(expectedTitle)),
          matchesSemantics(
            isHeader: true,
            label: expectedTitle,
          ),
        );
      } finally {
        handle.dispose();
      }
    });

    testWidgets('ScreenshotViewerPage exposes toolbar heading semantics',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final info = ScreenshotInfo(
          id: 'sc_a11y',
          requestId: 'req_a11y',
          width: 1920,
          height: 1080,
          sizeBytes: 1024,
          createdAtUtc: DateTime.utc(2026, 12, 20, 10, 0),
          expiresAtUtc: DateTime.utc(2026, 12, 20, 10, 10),
        );

        await tester.pumpWidget(
          wrap(ScreenshotViewerPage(info: info, imageBytes: testPngBytes)),
        );
        await tester.pumpAndSettle();

        for (final label in [tr('Ferramentas'), tr('Cor do traço')]) {
          expect(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(AccessibleSectionHeader),
            ),
            findsOneWidget,
          );
          expect(
            tester.getSemantics(find.text(label)),
            matchesSemantics(
              isHeader: true,
              label: label,
            ),
          );
        }
        await tester.pumpWidget(const SizedBox());
      } finally {
        handle.dispose();
      }
    });
  });
}
