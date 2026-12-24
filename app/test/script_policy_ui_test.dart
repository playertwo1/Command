import 'package:command/core/core.dart';
import 'package:command/src/security/security_center_card.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/stream_deck/actions/action_catalog.dart';
import 'package:command/src/stream_deck/actions/action_picker.dart';
import 'package:command/src/stream_deck/actions/action_schema.dart';
import 'package:command/src/stream_deck/actions/action_type_picker_dialog.dart';
import 'package:command/src/stream_deck/actions/schema_action_form.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeScriptPolicyClient extends CommandClient {
  bool scriptsEnabled;
  int getScriptsPolicyCalls = 0;

  _FakeScriptPolicyClient({this.scriptsEnabled = false})
    : super(baseUrl: 'http://localhost:4787');

  @override
  Future<ScriptsPolicyModel> getScriptsPolicy() async {
    getScriptsPolicyCalls++;
    return ScriptsPolicyModel(enabled: scriptsEnabled);
  }

  @override
  Future<UpdateStatusModel> getUpdateStatus() async {
    return const UpdateStatusModel(
      currentVersion: '1.15.1',
      channel: 'stable',
      updateAvailable: false,
      isVelopackReady: true,
      checkedAtUtc: '2026-10-18T16:00:00Z',
    );
  }

  @override
  Future<SystemStabilityModel> getSystemStability() async {
    return const SystemStabilityModel(
      workingSetMb: 128.5,
      handleCount: 1024,
      threadCount: 32,
      bridgeUptimeSeconds: 7200.0,
      healthStatus: 'Healthy',
      timestampUtc: '2026-10-18T16:00:00Z',
    );
  }
}

const _scriptSchemaEn = ActionSchema(
  type: 'script',
  title: 'Run script',
  icon: 'code',
  category: 'System',
  description:
      'Runs a script (.ps1, .py, .bat, .cmd) on the PC when allowed in the Windows system tray.',
  fields: [
    ActionField(
      key: 'mode',
      label: 'Mode',
      kind: 'select',
      defaultValue: 'file',
      options: [
        FieldOption('file', 'Local file'),
        FieldOption('inline', 'Inline script'),
      ],
    ),
    ActionField(
      key: 'path',
      label: 'Script path',
      kind: 'text',
      hint: r'C:\Scripts\backup.ps1',
    ),
    ActionField(
      key: 'args',
      label: 'Arguments',
      kind: 'text',
      hint: '--verbose',
    ),
    ActionField(
      key: 'timeoutSec',
      label: 'Timeout (s)',
      kind: 'number',
      defaultValue: '30',
      min: 1,
      max: 300,
    ),
  ],
);

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final savedSchemas = List<ActionSchema>.from(
    ActionCatalog.instance.schemas.value,
  );

  setUp(() {
    AppLanguage.choice.value = 'en';
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Command',
      packageName: 'com.command.app',
      version: '1.15.1',
      buildNumber: '1015001',
      buildSignature: '',
    );
    ActionCatalog.instance.schemas.value = [
      _scriptSchemaEn,
      ...fallbackActionCatalog,
    ];
  });

  tearDown(() {
    AppLanguage.choice.value = 'pt';
    ActionCatalog.instance.schemas.value = List<ActionSchema>.from(
      savedSchemas,
    );
  });

  group('SecurityUpdatesClient.getScriptsPolicy', () {
    test(
      'calls GET /api/v1/security/scripts and parses enabled flag',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:4787'));
        String? requestedPath;
        bool serverEnabled = false;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requestedPath = options.path;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {'enabled': serverEnabled},
                ),
              );
            },
          ),
        );

        final client = CommandClient(
          baseUrl: 'http://localhost:4787',
          dio: dio,
        );
        final disabled = await client.getScriptsPolicy();
        expect(requestedPath, '/api/v1/security/scripts');
        expect(disabled.enabled, isFalse);

        serverEnabled = true;
        final enabled = await client.getScriptsPolicy();
        expect(enabled.enabled, isTrue);
      },
    );
  });

  group('ActionTypePickerDialog script status badge', () {
    testWidgets(
      'shows Disabled on PC badge when scriptsEnabled is false and hides when true',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            const ActionTypePickerDialog(
              schemas: [_scriptSchemaEn],
              currentType: 'none',
              scriptsEnabled: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(ActionTypePickerDialog.scriptDisabledBadgeKey),
          findsOneWidget,
        );
        expect(find.text('Disabled on PC'), findsOneWidget);

        // Portuguese locale renders Portuguese copy.
        AppLanguage.choice.value = 'pt';
        await tester.pumpWidget(
          _wrap(
            const ActionTypePickerDialog(
              key: ValueKey('picker_pt'),
              schemas: [_scriptSchemaEn],
              currentType: 'none',
              scriptsEnabled: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Desativado no PC'), findsOneWidget);

        // Enabled hides the badge completely.
        await tester.pumpWidget(
          _wrap(
            const ActionTypePickerDialog(
              schemas: [_scriptSchemaEn],
              currentType: 'none',
              scriptsEnabled: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(ActionTypePickerDialog.scriptDisabledBadgeKey),
          findsNothing,
        );
      },
    );
  });

  group('SchemaActionForm & ActionPicker script policy flow', () {
    testWidgets(
      'shows warning banner with Windows tray steps while keeping fields editable, and clears on Recheck status',
      (tester) async {
        final client = _FakeScriptPolicyClient(scriptsEnabled: false);
        DeckAction? latestAction;

        await tester.pumpWidget(
          _wrap(
            ActionPicker(
              initial: DeckAction(
                type: 'script',
                parameters: const {'mode': 'file'},
              ),
              onChanged: (a) => latestAction = a,
              remote: true,
              suggestLabel: (_) {},
              suggestIcon: (_) {},
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Both the selected action row badge and the inline StatusBanner are visible.
        expect(
          find.byKey(const Key('action_picker_script_disabled_badge')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('script_policy_disabled_banner')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Script execution is disabled on your PC. Right-click Command in the Windows system tray and turn on Allow script execution.',
          ),
          findsOneWidget,
        );
        expect(find.byType(StatusBanner), findsOneWidget);
        expect(find.text('Recheck status'), findsOneWidget);

        // Fields remain editable even while scripts are disabled on the PC.
        await tester.enterText(
          find.byKey(const ValueKey('f_path')),
          r'C:\Scripts\backup.ps1',
        );
        await tester.pump();
        expect(latestAction?.type, 'script');
        expect(latestAction?.parameters['path'], r'C:\Scripts\backup.ps1');

        // User enables scripts in the Windows tray and taps Recheck status.
        client.scriptsEnabled = true;
        await tester.tap(find.byKey(const Key('btn_recheck_script_policy')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('script_policy_disabled_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('action_picker_script_disabled_badge')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SchemaActionForm directly queries policy when initialScriptsEnabled is omitted',
      (tester) async {
        final client = _FakeScriptPolicyClient(scriptsEnabled: false);
        await tester.pumpWidget(
          _wrap(
            SchemaActionForm(
              schema: _scriptSchemaEn,
              initial: const {'mode': 'file'},
              onChanged: (_) {},
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(client.getScriptsPolicyCalls, 1);
        expect(
          find.byKey(const Key('script_policy_disabled_banner')),
          findsOneWidget,
        );
      },
    );
  });

  group('SecurityCenterCard script execution status row', () {
    testWidgets(
      'does not fetch in initState and displays read-only Script execution status after check',
      (tester) async {
        final client = _FakeScriptPolicyClient(scriptsEnabled: false);
        final guard = BiometricGuardService();

        await tester.pumpWidget(
          _wrap(SecurityCenterCard(client: client, guardService: guard)),
        );
        await tester.pumpAndSettle();

        // Guardrail: zero network calls in initState.
        ActionCatalog.instance.scriptsEnabled.value = null;
        expect(client.getScriptsPolicyCalls, 0);
        expect(
          find.byKey(SecurityCenterCard.scriptPolicyCardKey),
          findsOneWidget,
        );

        // User taps Check Updates & Stability.
        await tester.tap(find.byKey(const Key('btn_check_system_stability')));
        await tester.pumpAndSettle();

        expect(client.getScriptsPolicyCalls, 1);
        expect(
          find.byKey(SecurityCenterCard.scriptPolicyCardKey),
          findsOneWidget,
        );
        expect(find.text('Script execution on PC'), findsOneWidget);
        expect(find.text('Disabled on PC'), findsOneWidget);

        // Host enables scripts; rechecking updates to Enabled on PC.
        client.scriptsEnabled = true;
        await tester.tap(find.byKey(const Key('btn_check_system_stability')));
        await tester.pumpAndSettle();

        expect(client.getScriptsPolicyCalls, 2);
        expect(find.text('Enabled on PC'), findsOneWidget);
      },
    );
  });
}
