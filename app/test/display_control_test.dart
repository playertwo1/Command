import 'dart:async';
import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/power/power_control_card.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/buttons/button_look.dart';
import 'package:command/src/stream_deck/buttons/windows_button.dart';
import 'package:command/src/stream_deck/widgets/display_brightness_slider_deck_button.dart';
import 'package:command/src/stream_deck/widgets/editor/info_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BrightnessWrite {
  final String monitorId;
  final int brightness;
  const _BrightnessWrite(this.monitorId, this.brightness);

  @override
  bool operator ==(Object other) =>
      other is _BrightnessWrite &&
      other.monitorId == monitorId &&
      other.brightness == brightness;

  @override
  int get hashCode => Object.hash(monitorId, brightness);
}

class _FakeDisplayCommandClient extends CommandClient {
  DisplayControlState displayState;
  Completer<DisplayControlState>? pendingDisplayState;
  final List<_BrightnessWrite> brightnessWrites = [];
  final List<_BrightnessWrite> contrastWrites = [];
  final List<(String monitorId, String? inputSource, int? inputCode)>
  inputWrites = [];
  final List<String> modeWrites = [];
  int closeCount = 0;

  _FakeDisplayCommandClient({
    required this.displayState,
    this.pendingDisplayState,
  }) : super(baseUrl: 'http://localhost:4787');

  @override
  void close({bool force = false}) {
    closeCount += 1;
    super.close(force: force);
  }

  @override
  Future<LidPowerPolicyStatus> getLidPolicyStatus() async =>
      const LidPowerPolicyStatus(
        lidPresent: false,
        canModify: false,
        state: 'unsupported_no_lid',
      );

  @override
  Future<DisplayControlState> getDisplayState() async {
    if (pendingDisplayState != null) {
      return pendingDisplayState!.future;
    }
    return displayState;
  }

  @override
  Future<DisplayControlResult> setDisplayBrightness({
    required String monitorId,
    required int brightness,
    String? requestId,
  }) async {
    brightnessWrites.add(_BrightnessWrite(monitorId, brightness));
    final updatedDisplays = displayState.displays.map((d) {
      if (monitorId == 'all' && d.supportsBrightness) {
        return d.copyWith(brightness: brightness);
      }
      if (d.monitorId == monitorId && d.supportsBrightness) {
        return d.copyWith(brightness: brightness);
      }
      return d;
    }).toList();
    displayState = displayState.copyWith(displays: updatedDisplays);
    return DisplayControlResult(
      success: true,
      status: 'simulated',
      displayState: displayState,
    );
  }

  @override
  Future<DisplayControlResult> setDisplayMode({
    required String mode,
    String? requestId,
  }) async {
    modeWrites.add(mode);
    displayState = displayState.copyWith(projectionMode: mode);
    return DisplayControlResult(
      success: true,
      status: 'simulated',
      displayState: displayState,
    );
  }

  @override
  Future<DisplayControlResult> setDisplayContrast({
    required String monitorId,
    required int contrast,
    String? requestId,
  }) async {
    contrastWrites.add(_BrightnessWrite(monitorId, contrast));
    final updatedDisplays = displayState.displays.map((d) {
      if (d.monitorId == monitorId && d.supportsContrast) {
        return d.copyWith(contrast: contrast);
      }
      return d;
    }).toList();
    displayState = displayState.copyWith(displays: updatedDisplays);
    return DisplayControlResult(
      success: true,
      status: 'simulated',
      displayState: displayState,
    );
  }

  @override
  Future<DisplayControlResult> setDisplayInputSource({
    required String monitorId,
    String? inputSource,
    int? inputCode,
    String? requestId,
  }) async {
    inputWrites.add((monitorId, inputSource, inputCode));
    final updatedDisplays = displayState.displays.map((d) {
      if (d.monitorId == monitorId && d.supportsInputSource) {
        return d.copyWith(inputSource: inputSource);
      }
      return d;
    }).toList();
    displayState = displayState.copyWith(displays: updatedDisplays);
    return DisplayControlResult(
      success: true,
      status: 'simulated',
      displayState: displayState,
    );
  }
}

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  final getIt = GetIt.I;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'pc_current': 'pc-1'});
    PcStore.currentId = null;
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    if (getIt.isRegistered<SignalRService>()) {
      await getIt.unregister<SignalRService>();
    }
  });

  tearDown(() async {
    PcStore.currentId = null;
    if (getIt.isRegistered<CommandClient>()) {
      await getIt.unregister<CommandClient>();
    }
    if (getIt.isRegistered<SignalRService>()) {
      await getIt.unregister<SignalRService>();
    }
  });

  test('DisplayClient maps 404 to unsupportedOldBackend', () async {
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost:4787'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException(
              requestOptions: options,
              response: Response(requestOptions: options, statusCode: 404),
              type: DioExceptionType.badResponse,
            ),
          );
        },
      ),
    );
    final client = CommandClient(baseUrl: 'http://localhost:4787', dio: dio);
    final state = await client.getDisplayState();
    expect(state.isOldBackend, isTrue);
    expect(state.canModify, isFalse);
  });

  testWidgets(
    'PowerControlCard shows loading state while fetching display state',
    (tester) async {
      final completer = Completer<DisplayControlState>();
      final client = _FakeDisplayCommandClient(
        displayState: const DisplayControlState(),
        pendingDisplayState: completer,
      );

      await tester.pumpWidget(_wrap(PowerControlCard(client: client)));
      await tester.pump();

      expect(
        find.byKey(const ValueKey('display-control-section')),
        findsOneWidget,
      );
      expect(find.text('Consultando monitores conectados...'), findsOneWidget);

      completer.complete(const DisplayControlState(projectionMode: 'extend'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('PowerControlCard shows update hint when connected to old host', (
    tester,
  ) async {
    final client = _FakeDisplayCommandClient(
      displayState: DisplayControlState.unsupportedOldBackend,
    );

    await tester.pumpWidget(_wrap(PowerControlCard(client: client)));
    await tester.pumpAndSettle();

    expect(find.textContaining('versão antiga do Command'), findsOneWidget);
    expect(find.byKey(const ValueKey('display-mode-extend')), findsNothing);
  });

  testWidgets(
    'PowerControlCard renders brightness sliders, unsupported hardware hint, and 4 projection modes',
    (tester) async {
      final client = _FakeDisplayCommandClient(
        displayState: const DisplayControlState(
          projectionMode: 'extend',
          displays: [
            DisplayMonitorState(
              monitorId: 'wmi:laptop',
              friendlyName: 'Tela integrada',
              isPrimary: true,
              isInternal: true,
              controlMethod: 'wmi',
              supportsBrightness: true,
              brightness: 70,
            ),
            DisplayMonitorState(
              monitorId: 'display:tv',
              friendlyName: 'TV Sala',
              controlMethod: 'unsupported',
              supportsBrightness: false,
              unsupportedReason: 'Monitor sem suporte DDC/CI.',
            ),
          ],
        ),
      );

      await tester.pumpWidget(_wrap(PowerControlCard(client: client)));
      await tester.pumpAndSettle();

      // Four projection mode buttons present and active badge matches
      expect(
        find.byKey(const ValueKey('display-mode-internal')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('display-mode-clone')), findsOneWidget);
      expect(find.byKey(const ValueKey('display-mode-extend')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('display-mode-external')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('display-active-mode-badge')),
        findsOneWidget,
      );

      // Supported slider enabled, unsupported slider disabled with explanation
      final wmiSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('display-slider-wmi:laptop')),
      );
      expect(wmiSlider.onChanged, isNotNull);
      expect(wmiSlider.value, 70);

      final tvSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('display-slider-display:tv')),
      );
      expect(tvSlider.onChanged, isNull);
      expect(find.text('Monitor sem suporte DDC/CI.'), findsOneWidget);

      // Tap external projection mode
      await tester.ensureVisible(
        find.byKey(const ValueKey('display-mode-external')),
      );
      await tester.tap(find.byKey(const ValueKey('display-mode-external')));
      await tester.pumpAndSettle();
      expect(client.modeWrites, ['external']);
    },
  );

  testWidgets('DisplayBrightnessSliderSettings selects monitor or all', (
    tester,
  ) async {
    final client = _FakeDisplayCommandClient(
      displayState: const DisplayControlState(
        displays: [
          DisplayMonitorState(
            monitorId: 'wmi:laptop',
            friendlyName: 'Tela integrada',
            controlMethod: 'wmi',
            supportsBrightness: true,
            brightness: 65,
          ),
        ],
      ),
    );
    getIt.registerSingleton<CommandClient>(client);

    final published = <Map<String, String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DisplayBrightnessSliderSettings(
            parameters: const {},
            onChanged: published.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tela integrada').last);
    await tester.pumpAndSettle();

    expect(published.last, {'monitorId': 'wmi:laptop'});
  });

  testWidgets(
    'DisplayBrightnessSliderDeckButton debounces drag and syncs SignalR updates',
    (tester) async {
      final client = _FakeDisplayCommandClient(
        displayState: const DisplayControlState(
          displays: [
            DisplayMonitorState(
              monitorId: 'ddcci:DISPLAY2',
              friendlyName: 'Dell U2720Q',
              controlMethod: 'ddcci',
              supportsBrightness: true,
              brightness: 50,
            ),
          ],
        ),
      );
      final signalR = SignalRService();
      getIt.registerSingleton<CommandClient>(client);
      getIt.registerSingleton<SignalRService>(signalR);

      final button = DeckButton(
        id: 'btn-bright',
        row: 0,
        column: 0,
        label: 'Brilho Mesa',
        dynamicType: 'display_brightness_slider',
        dynamicParameters: const {'monitorId': 'ddcci:DISPLAY2'},
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                height: 120,
                child: DisplayBrightnessSliderDeckButton(
                  button: button,
                  onTap: () {},
                  onLongPress: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('50%'), findsOneWidget);

      await tester.drag(find.byType(Slider), const Offset(1000, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();

      expect(client.brightnessWrites, [
        const _BrightnessWrite('ddcci:DISPLAY2', 100),
      ]);
      expect(find.text('100%'), findsOneWidget);

      // SignalR update reflects live brightness
      signalR.displayState.value = const DisplayControlState(
        displays: [
          DisplayMonitorState(
            monitorId: 'ddcci:DISPLAY2',
            friendlyName: 'Dell U2720Q',
            controlMethod: 'ddcci',
            supportsBrightness: true,
            brightness: 30,
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text('30%'), findsOneWidget);
    },
  );

  testWidgets(
    'WindowsButtonRenderer highlights active setDisplayMode via SignalR',
    (tester) async {
      final signalR = SignalRService();
      signalR.displayState.value = const DisplayControlState(
        projectionMode: 'external',
      );
      getIt.registerSingleton<SignalRService>(signalR);

      final button = DeckButton(
        id: 'btn-tv',
        row: 0,
        column: 0,
        action: DeckAction(
          type: 'windows',
          parameters: const {
            'operation': 'setDisplayMode',
            'displayMode': 'external',
          },
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 120,
              height: 120,
              child: Watch(
                (_) => const WindowsButtonRenderer().build(
                  ButtonLook(button: button, onTap: () {}, onLongPress: () {}),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Segunda tela'), findsOneWidget);
      expect(find.byIcon(Icons.tv), findsOneWidget);
      final tile = tester.widget<DeckTile>(find.byType(DeckTile));
      expect(tile.active, isTrue);
    },
  );

  testWidgets(
    'PowerControlCard syncs live SignalR displayState and omits WMI/DDC-CI badges',
    (tester) async {
      final signalR = SignalRService();
      getIt.registerSingleton<SignalRService>(signalR);

      final client = _FakeDisplayCommandClient(
        displayState: const DisplayControlState(
          projectionMode: 'extend',
          displays: [
            DisplayMonitorState(
              monitorId: 'wmi:laptop',
              friendlyName: 'Tela integrada',
              isInternal: true,
              controlMethod: 'wmi',
              supportsBrightness: true,
              brightness: 40,
            ),
            DisplayMonitorState(
              monitorId: 'ddcci:ext',
              friendlyName: 'Monitor Externo',
              controlMethod: 'ddcci',
              supportsBrightness: false,
            ),
          ],
        ),
      );

      await tester.pumpWidget(_wrap(PowerControlCard(client: client)));
      await tester.pumpAndSettle();

      expect(find.text('WMI'), findsNothing);
      expect(find.text('DDC/CI'), findsNothing);
      expect(find.textContaining('DDC/CI'), findsNothing);

      // Broadcast live update from SignalR
      signalR.displayState.value = const DisplayControlState(
        projectionMode: 'clone',
        displays: [
          DisplayMonitorState(
            monitorId: 'wmi:laptop',
            friendlyName: 'Tela integrada',
            isInternal: true,
            controlMethod: 'wmi',
            supportsBrightness: true,
            brightness: 85,
          ),
        ],
      );
      await tester.pumpAndSettle();

      final slider = tester.widget<Slider>(
        find.byKey(const ValueKey('display-slider-wmi:laptop')),
      );
      expect(slider.value, 85);
      expect(find.text('Duplicar'), findsWidgets);
    },
  );

  testWidgets(
    'PowerControlCard reverts slider on failure/throw and keeps controls on refresh error',
    (tester) async {
      var failRefresh = false;
      var throwOnBrightness = false;
      var failResultOnBrightness = true;

      final client = _FailingDisplayCommandClient(
        displayState: const DisplayControlState(
          projectionMode: 'extend',
          displays: [
            DisplayMonitorState(
              monitorId: 'wmi:laptop',
              friendlyName: 'Tela integrada',
              controlMethod: 'wmi',
              supportsBrightness: true,
              brightness: 50,
            ),
          ],
        ),
        shouldFailRefresh: () => failRefresh,
        shouldThrowOnBrightness: () => throwOnBrightness,
        shouldFailBrightnessResult: () => failResultOnBrightness,
      );

      await tester.pumpWidget(_wrap(PowerControlCard(client: client)));
      await tester.pumpAndSettle();

      // 1) Drag slider when server returns success: false -> reverts to 50
      final sliderFinder = find.byKey(
        const ValueKey('display-slider-wmi:laptop'),
      );
      await tester.ensureVisible(sliderFinder);
      await tester.pumpAndSettle();
      await tester.drag(sliderFinder, const Offset(200, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(sliderFinder).value, 50);

      // 2) Drag slider when client throws -> reverts to 50
      failResultOnBrightness = false;
      throwOnBrightness = true;
      await tester.ensureVisible(sliderFinder);
      await tester.pumpAndSettle();
      await tester.drag(sliderFinder, const Offset(200, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(sliderFinder).value, 50);

      // 3) Manual refresh failure keeps existing slider visible + shows inline retry
      failRefresh = true;
      await tester.tap(find.byKey(const ValueKey('display-refresh-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('display-inline-error')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('display-slider-wmi:laptop')),
        findsOneWidget,
      );

      // 4) Retry succeeds and clears inline error
      failRefresh = false;
      await tester.tap(
        find.byKey(const ValueKey('display-inline-retry-button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('display-inline-error')), findsNothing);
    },
  );

  testWidgets(
    'DisplayBrightnessSliderDeckButton closes owned client on signature change and dispose',
    (tester) async {
      const savedPc = SavedPc(
        id: 'pc-owned',
        name: 'Mesa',
        ip: '192.168.1.50',
        port: '4787',
      );
      SharedPreferences.setMockInitialValues({
        'pcs': jsonEncode([savedPc.toJson()]),
        'pc_current': 'pc-owned',
      });
      PcStore.currentId = 'pc-owned';

      final createdClients = <_FakeDisplayCommandClient>[];
      CommandClient factory(SavedPc pc) {
        final client = _FakeDisplayCommandClient(
          displayState: const DisplayControlState(
            displays: [
              DisplayMonitorState(
                monitorId: 'ddcci:DISPLAY1',
                friendlyName: 'Monitor 1',
                controlMethod: 'ddcci',
                supportsBrightness: true,
                brightness: 45,
              ),
              DisplayMonitorState(
                monitorId: 'ddcci:DISPLAY2',
                friendlyName: 'Monitor 2',
                controlMethod: 'ddcci',
                supportsBrightness: true,
                brightness: 70,
              ),
            ],
          ),
        );
        createdClients.add(client);
        return client;
      }

      Widget buildTile(String monitorId) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            height: 120,
            child: DisplayBrightnessSliderDeckButton(
              button: DeckButton(
                id: 'btn-bright-owned',
                row: 0,
                column: 0,
                label: 'Brilho',
                dynamicType: 'display_brightness_slider',
                dynamicParameters: {'monitorId': monitorId},
              ),
              onTap: () {},
              onLongPress: () {},
              clientFactory: factory,
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildTile('ddcci:DISPLAY1'));
      await tester.pumpAndSettle();
      expect(createdClients, hasLength(1));
      expect(createdClients.first.closeCount, 0);
      expect(find.text('45%'), findsOneWidget);

      // Changing signature disposes the previous owned client and creates a new one
      await tester.pumpWidget(buildTile('ddcci:DISPLAY2'));
      await tester.pumpAndSettle();
      expect(createdClients, hasLength(2));
      expect(createdClients[0].closeCount, 1);
      expect(createdClients[1].closeCount, 0);
      expect(find.text('70%'), findsOneWidget);

      // Unmounting closes the active owned client
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(createdClients[1].closeCount, 1);
    },
  );

  testWidgets(
    'PowerControlCard renders DDC/CI contrast slider and input chips only for supported monitors and respects read-only mode',
    (tester) async {
      final client = _FakeDisplayCommandClient(
        displayState: const DisplayControlState(
          projectionMode: 'extend',
          canModify: true,
          displays: [
            DisplayMonitorState(
              monitorId: 'wmi:laptop',
              friendlyName: 'Tela integrada',
              isPrimary: true,
              isInternal: true,
              controlMethod: 'wmi',
              supportsBrightness: true,
              brightness: 70,
              supportsContrast: false,
              supportsInputSource: false,
            ),
            DisplayMonitorState(
              monitorId: 'ddcci:DISPLAY2',
              friendlyName: 'Dell U2720Q',
              controlMethod: 'ddcci',
              supportsBrightness: true,
              brightness: 60,
              supportsContrast: true,
              contrast: 50,
              supportsInputSource: true,
              inputSource: 'hdmi1',
              availableInputs: [
                DisplayInputSourceOption(
                  code: 0x11,
                  name: 'hdmi1',
                  label: 'HDMI-1',
                ),
                DisplayInputSourceOption(
                  code: 0x0F,
                  name: 'dp1',
                  label: 'DisplayPort-1',
                ),
              ],
            ),
          ],
        ),
      );

      await tester.pumpWidget(_wrap(PowerControlCard(client: client)));
      await tester.pumpAndSettle();

      // Internal WMI monitor does NOT show contrast or input controls
      expect(
        find.byKey(const ValueKey('display-contrast-slider-wmi:laptop')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('display-input-wmi:laptop-hdmi1')),
        findsNothing,
      );

      // External DDC/CI monitor shows contrast slider and input chips
      final contrastFinder = find.byKey(
        const ValueKey('display-contrast-slider-ddcci:DISPLAY2'),
      );
      expect(contrastFinder, findsOneWidget);
      final dp1ChipFinder = find.byKey(
        const ValueKey('display-input-ddcci:DISPLAY2-dp1'),
      );
      expect(dp1ChipFinder, findsOneWidget);

      // Tap DisplayPort-1 chip
      await tester.ensureVisible(dp1ChipFinder);
      await tester.tap(dp1ChipFinder);
      await tester.pumpAndSettle();
      expect(client.inputWrites, [('ddcci:DISPLAY2', 'dp1', 0x0F)]);

      // Drag contrast slider
      await tester.ensureVisible(contrastFinder);
      await tester.drag(contrastFinder, const Offset(300, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(client.contrastWrites, isNotEmpty);
      expect(client.contrastWrites.last.monitorId, 'ddcci:DISPLAY2');

      // Read-only mode disables contrast slider and input chips
      final readOnlyClient = _FakeDisplayCommandClient(
        displayState: client.displayState.copyWith(canModify: false),
      );
      await tester.pumpWidget(_wrap(PowerControlCard(client: readOnlyClient)));
      await tester.pumpAndSettle();

      final roContrastSlider = tester.widget<Slider>(contrastFinder);
      expect(roContrastSlider.onChanged, isNull);
      final roDp1Chip = tester.widget<ChoiceChip>(dp1ChipFinder);
      expect(roDp1Chip.onSelected, isNull);
    },
  );
}

class _FailingDisplayCommandClient extends _FakeDisplayCommandClient {
  _FailingDisplayCommandClient({
    required super.displayState,
    required this.shouldFailRefresh,
    required this.shouldThrowOnBrightness,
    required this.shouldFailBrightnessResult,
  });

  final bool Function() shouldFailRefresh;
  final bool Function() shouldThrowOnBrightness;
  final bool Function() shouldFailBrightnessResult;

  @override
  Future<DisplayControlState> getDisplayState() async {
    if (shouldFailRefresh()) {
      throw Exception('timeout');
    }
    return super.getDisplayState();
  }

  @override
  Future<DisplayControlResult> setDisplayBrightness({
    required String monitorId,
    required int brightness,
    String? requestId,
  }) async {
    if (shouldThrowOnBrightness()) {
      throw Exception('network error');
    }
    if (shouldFailBrightnessResult()) {
      return const DisplayControlResult(
        success: false,
        status: 'error',
        errorMessage: 'Falha simulada',
      );
    }
    return super.setDisplayBrightness(
      monitorId: monitorId,
      brightness: brightness,
      requestId: requestId,
    );
  }
}
