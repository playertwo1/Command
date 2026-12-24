import 'dart:typed_data';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/home/status_screenshot_card.dart';
import 'package:command/src/remote_input/trackpad_header_widgets.dart';
import 'package:command/src/remote_input/trackpad_session_coordinator.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

const _display1 = DisplayInfo(
  id: 'DISPLAY1',
  index: 1,
  name: 'Monitor 1',
  isPrimary: true,
  x: 0,
  y: 0,
  width: 1920,
  height: 1080,
);

const _display2 = DisplayInfo(
  id: 'DISPLAY2',
  index: 2,
  name: 'Monitor 2',
  isPrimary: false,
  x: 1920,
  y: 0,
  width: 2560,
  height: 1440,
);

class _FakeMultiMonitorClient extends CommandClient {
  _FakeMultiMonitorClient() : super(baseUrl: 'https://test.deck');

  List<DisplayInfo> displaysToReturn = const [_display1, _display2];
  int getDisplaysCalls = 0;
  final List<Map<String, dynamic>> clickCalls = [];
  final List<String?> screenshotDisplayIds = [];

  @override
  Future<List<DisplayInfo>> getDisplays({String? deviceId}) async {
    getDisplaysCalls++;
    return displaysToReturn;
  }

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    return RemoteControlSessionInfo(
      sessionId: 'sess-mm',
      deviceId: deviceId ?? 'dev-mm',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {}

  @override
  Future<void> sendMouseClick(
    String button, {
    String action = 'click',
    double? normalizedX,
    double? normalizedY,
    String? deviceId,
    String? displayId,
  }) async {
    clickCalls.add({
      'button': button,
      'action': action,
      'normalizedX': normalizedX,
      'normalizedY': normalizedY,
      'deviceId': deviceId,
      'displayId': displayId,
    });
  }

  @override
  Future<ScreenshotInfo> captureScreenshot({
    required String requestId,
    String? deviceId,
    String? displayId,
  }) async {
    screenshotDisplayIds.add(displayId);
    return ScreenshotInfo(
      id: 'sc_mm_1',
      requestId: requestId,
      width: displayId == 'DISPLAY2' ? 2560 : 1920,
      height: displayId == 'DISPLAY2' ? 1440 : 1080,
      sizeBytes: 1024,
      createdAtUtc: DateTime.utc(2026, 12, 19),
      expiresAtUtc: DateTime.utc(2026, 12, 19, 0, 10),
    );
  }

  @override
  Future<Uint8List> getScreenshotBytes(
    String screenshotId, {
    String? deviceId,
  }) async => Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);

  @override
  Future<List<AllowedApp>> getApps() async => [];

  @override
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 50}) async =>
      [];
}

class _TrackingStreamController extends DesktopStreamController {
  final List<Map<String, dynamic>> startCalls = [];
  bool fakePlaying = false;

  @override
  bool get isPlaying => fakePlaying;

  @override
  Future<void> start({
    required String baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
    String? displayId,
    http.Client? clientOverride,
  }) async {
    if (displayId != null) {
      setDisplayId(displayId);
    }
    fakePlaying = true;
    startCalls.add({
      'baseUrl': baseUrl,
      'displayId': displayId ?? this.displayId,
    });
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    fakePlaying = false;
    await super.stop();
  }
}

void main() {
  group('DisplayInfo model & API clients', () {
    test('DisplayInfo parses JSON and formats labels', () {
      final d = DisplayInfo.fromJson({
        'id': 'DISPLAY2',
        'index': 2,
        'name': 'Monitor 2',
        'isPrimary': false,
        'x': -1920,
        'y': 0,
        'width': 2560,
        'height': 1440,
      });

      expect(d.id, 'DISPLAY2');
      expect(d.index, 2);
      expect(d.name, 'Monitor 2');
      expect(d.isPrimary, isFalse);
      expect(d.x, -1920);
      expect(d.y, 0);
      expect(d.width, 2560);
      expect(d.height, 1440);
      expect(d.shortLabel, '2');
      expect(d.resolutionLabel, '2560x1440');
      expect(d.toJson()['id'], 'DISPLAY2');
    });

    test(
      'DisplayInfo.resolveActive handles empty, match, missing, primary, and first fallbacks',
      () {
        const nonPrimaryA = DisplayInfo(
          id: 'DISPLAY_A',
          index: 1,
          name: 'Monitor A',
          isPrimary: false,
          width: 1920,
          height: 1080,
        );
        const nonPrimaryB = DisplayInfo(
          id: 'DISPLAY_B',
          index: 2,
          name: 'Monitor B',
          isPrimary: false,
          width: 1280,
          height: 720,
        );

        expect(DisplayInfo.resolveActive(const [], 'DISPLAY1'), isNull);
        expect(DisplayInfo.resolveActive(const [], null), isNull);

        expect(
          DisplayInfo.resolveActive(const [
            _display1,
            _display2,
          ], 'DISPLAY2')?.id,
          'DISPLAY2',
        );
        expect(
          DisplayInfo.resolveActive(const [
            _display2,
            _display1,
          ], 'MISSING')?.id,
          'DISPLAY1',
        );
        expect(
          DisplayInfo.resolveActive(const [_display2, _display1], '')?.id,
          'DISPLAY1',
        );
        expect(
          DisplayInfo.resolveActive(const [_display2, _display1], null)?.id,
          'DISPLAY1',
        );
        expect(
          DisplayInfo.resolveActive(const [
            nonPrimaryA,
            nonPrimaryB,
          ], 'MISSING')?.id,
          'DISPLAY_A',
        );
      },
    );

    test('DisplayInfo.menuLabel formats primary and secondary displays', () {
      expect(
        _display1.menuLabel(primaryLabel: 'Principal'),
        'Monitor 1 (Principal) · 1920x1080',
      );
      expect(
        _display2.menuLabel(primaryLabel: 'Principal'),
        'Monitor 2 · 2560x1440',
      );
      expect(
        _display1.menuLabel(primaryLabel: 'Primary'),
        'Monitor 1 (Primary) · 1920x1080',
      );
    });

    test(
      'StreamClient.getDisplays calls GET /api/v1/stream/displays',
      () async {
        final dio = Dio();
        RequestOptions? lastRequest;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              lastRequest = options;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: [
                    {
                      'id': 'DISPLAY1',
                      'index': 1,
                      'name': 'Monitor 1',
                      'isPrimary': true,
                      'x': 0,
                      'y': 0,
                      'width': 1920,
                      'height': 1080,
                    },
                    {
                      'id': 'DISPLAY2',
                      'index': 2,
                      'name': 'Monitor 2',
                      'isPrimary': false,
                      'x': 1920,
                      'y': 0,
                      'width': 2560,
                      'height': 1440,
                    },
                  ],
                ),
              );
            },
          ),
        );

        final client = CommandClient(baseUrl: 'https://test.deck', dio: dio);
        final displays = await client.getDisplays();

        expect(lastRequest?.method, 'GET');
        expect(lastRequest?.path, '/api/v1/stream/displays');
        expect(displays, hasLength(2));
        expect(displays[0].id, 'DISPLAY1');
        expect(displays[0].isPrimary, isTrue);
        expect(displays[1].id, 'DISPLAY2');
        expect(displays[1].width, 2560);
      },
    );

    test(
      'RemoteInputClient.sendMouseClick includes displayId only when set',
      () async {
        final dio = Dio();
        final bodies = <Map<String, dynamic>>[];
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              bodies.add(Map<String, dynamic>.from(options.data as Map));
              handler.resolve(
                Response(requestOptions: options, statusCode: 200, data: {}),
              );
            },
          ),
        );

        final client = CommandClient(baseUrl: 'https://test.deck', dio: dio);
        await client.sendMouseClick(
          'left',
          normalizedX: 0.5,
          normalizedY: 0.25,
          displayId: 'DISPLAY2',
        );
        await client.sendMouseClick(
          'left',
          normalizedX: 0.5,
          normalizedY: 0.25,
        );

        expect(bodies[0]['displayId'], 'DISPLAY2');
        expect(bodies[1].containsKey('displayId'), isFalse);
      },
    );

    test(
      'ScreenshotsClient.captureScreenshot includes displayId only when set',
      () async {
        final dio = Dio();
        final bodies = <Map<String, dynamic>>[];
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              bodies.add(Map<String, dynamic>.from(options.data as Map));
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'id': 'sc-1',
                    'requestId': 'req-1',
                    'width': 2560,
                    'height': 1440,
                    'sizeBytes': 512,
                    'createdAtUtc': '2026-12-19T00:00:00Z',
                    'expiresAtUtc': '2026-12-19T00:10:00Z',
                  },
                ),
              );
            },
          ),
        );

        final client = CommandClient(baseUrl: 'https://test.deck', dio: dio);
        await client.captureScreenshot(
          requestId: 'req-1',
          displayId: 'DISPLAY2',
        );
        await client.captureScreenshot(requestId: 'req-2');

        expect(bodies[0]['displayId'], 'DISPLAY2');
        expect(bodies[1].containsKey('displayId'), isFalse);
      },
    );
  });

  group('DesktopStreamController display state', () {
    test('tracks displays, defaults to primary, and falls back on removal', () {
      final controller = DesktopStreamController();
      addTearDown(controller.dispose);

      expect(controller.displays, isEmpty);
      expect(controller.displayId, isNull);
      expect(controller.activeDisplay, isNull);

      controller.setDisplays(const [_display1, _display2]);
      expect(controller.displays, hasLength(2));
      expect(controller.activeDisplay?.id, 'DISPLAY1');

      controller.setDisplayId('DISPLAY2');
      expect(controller.displayId, 'DISPLAY2');
      expect(controller.activeDisplay?.id, 'DISPLAY2');

      // Disconnected display falls back to primary
      controller.setDisplays(const [_display1]);
      expect(controller.displayId, 'DISPLAY1');
      expect(controller.activeDisplay?.id, 'DISPLAY1');
    });
  });

  group('TrackpadSessionCoordinator multi-monitor flow', () {
    test(
      'loads displays, switches active display, restarts stream and tags clicks',
      () async {
        final client = _FakeMultiMonitorClient();
        final streamController = _TrackingStreamController();
        addTearDown(streamController.dispose);

        const pc = SavedPc(
          id: 'pc-1',
          name: 'Studio PC',
          ip: '192.168.1.10',
          port: '4787',
          apiKey: 'secret',
        );

        final coordinator = TrackpadSessionCoordinator(
          client: client,
          initialPc: pc,
          streamController: streamController,
          clientForPc: (_) => client,
        );
        addTearDown(coordinator.dispose);

        await coordinator.startSession();
        await coordinator.loadDisplays();
        expect(coordinator.displays, hasLength(2));
        expect(coordinator.selectedDisplayId, 'DISPLAY1');
        expect(streamController.startCalls, isNotEmpty);

        coordinator.selectDisplay(_display2.id);
        expect(coordinator.selectedDisplayId, 'DISPLAY2');
        expect(streamController.startCalls.last['displayId'], 'DISPLAY2');

        await coordinator.sendDirectMouseClick(
          'left',
          normalizedX: 0.4,
          normalizedY: 0.6,
        );
        expect(client.clickCalls.last['displayId'], 'DISPLAY2');
        expect(client.clickCalls.last['normalizedX'], 0.4);
        expect(client.clickCalls.last['normalizedY'], 0.6);
      },
    );
  });

  group('PcOverviewController multi-monitor flow', () {
    test(
      'fetches displays and passes selected displayId to captureScreenshot',
      () async {
        final client = _FakeMultiMonitorClient();
        final controller = PcOverviewController(clientOverride: client);
        addTearDown(controller.dispose);

        await controller.fetchDisplays();
        expect(controller.displays, hasLength(2));
        expect(controller.selectedDisplayId, 'DISPLAY1');

        controller.selectDisplay(_display2.id);
        expect(controller.selectedDisplayId, 'DISPLAY2');
        expect(controller.streamController.displayId, 'DISPLAY2');

        await controller.captureScreenshot();
        expect(client.screenshotDisplayIds, contains('DISPLAY2'));
      },
    );
  });

  group('Monitor switcher UI widgets', () {
    Widget wrap(Widget child) => MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: child),
    );

    testWidgets(
      'TrackpadAppBar hides selector on single monitor and shows on multi-monitor',
      (tester) async {
        DisplayInfo? selected;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              appBar: TrackpadAppBar(
                streamEnabled: false,
                directTouchMode: false,
                streamPreset: StreamQualityPreset.medium,
                activePc: null,
                availablePcs: const [],
                displays: const [_display1],
                selectedDisplayId: 'DISPLAY1',
                status: RemoteInputStatus.connected,
                onSelectPreset: (_) {},
                onToggleStream: () {},
                onToggleInputMode: () {},
                onSelectPc: (_) {},
                onSelectDisplay: (d) => selected = d,
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('display-selector-button')), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              appBar: TrackpadAppBar(
                streamEnabled: false,
                directTouchMode: false,
                streamPreset: StreamQualityPreset.medium,
                activePc: null,
                availablePcs: const [],
                displays: const [_display1, _display2],
                selectedDisplayId: 'DISPLAY1',
                status: RemoteInputStatus.connected,
                onSelectPreset: (_) {},
                onToggleStream: () {},
                onToggleInputMode: () {},
                onSelectPc: (_) {},
                onSelectDisplay: (d) => selected = d,
              ),
            ),
          ),
        );

        expect(
          find.byKey(const Key('display-selector-button')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('display-selector-button')));
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('Monitor 2').last);
        await tester.pumpAndSettle();

        expect(selected?.id, 'DISPLAY2');
      },
    );

    testWidgets(
      'DesktopLiveStreamViewer hides selector on single monitor and shows on multi-monitor',
      (tester) async {
        final streamController = _TrackingStreamController();
        addTearDown(streamController.dispose);
        DisplayInfo? selected;

        await tester.pumpWidget(
          wrap(
            DesktopLiveStreamViewer(
              controller: streamController,
              baseUrl: 'https://test.deck',
              displays: const [_display1],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (d) => selected = d,
            ),
          ),
        );

        expect(
          find.byKey(const Key('live-stream-display-selector')),
          findsNothing,
        );

        await tester.pumpWidget(
          wrap(
            DesktopLiveStreamViewer(
              controller: streamController,
              baseUrl: 'https://test.deck',
              displays: const [_display1, _display2],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (d) => selected = d,
            ),
          ),
        );

        expect(
          find.byKey(const Key('live-stream-display-selector')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('live-stream-display-selector')));
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('Monitor 2').last);
        await tester.pumpAndSettle();

        expect(selected?.id, 'DISPLAY2');
      },
    );

    testWidgets(
      'StatusScreenshotCard hides selector on single monitor and shows on multi-monitor',
      (tester) async {
        DisplayInfo? selected;

        await tester.pumpWidget(
          wrap(
            StatusScreenshotCard(
              lastScreenshot: null,
              lastScreenshotBytes: null,
              capturing: false,
              error: null,
              onCapture: () {},
              displays: const [_display1],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (d) => selected = d,
            ),
          ),
        );

        expect(
          find.byKey(const Key('screenshot-display-selector')),
          findsNothing,
        );

        await tester.pumpWidget(
          wrap(
            StatusScreenshotCard(
              lastScreenshot: null,
              lastScreenshotBytes: null,
              capturing: false,
              error: null,
              onCapture: () {},
              displays: const [_display1, _display2],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (d) => selected = d,
            ),
          ),
        );

        expect(
          find.byKey(const Key('screenshot-display-selector')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('screenshot-display-selector')));
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('Monitor 2').last);
        await tester.pumpAndSettle();

        expect(selected?.id, 'DISPLAY2');
      },
    );

    testWidgets(
      'DisplaySelectorMenu hides on single monitor, renders DisplaySelectorChip and formatted items, and selects display',
      (tester) async {
        DisplayInfo? selected;

        await tester.pumpWidget(
          wrap(
            DisplaySelectorMenu(
              buttonKey: const Key('shared-display-selector'),
              displays: const [_display1],
              selectedDisplayId: 'DISPLAY1',
              onSelected: (d) => selected = d,
              triggerBuilder: (_, active) =>
                  DisplaySelectorChip(label: active.name),
            ),
          ),
        );

        expect(find.byKey(const Key('shared-display-selector')), findsNothing);

        await tester.pumpWidget(
          wrap(
            DisplaySelectorMenu(
              buttonKey: const Key('shared-display-selector'),
              displays: const [_display1, _display2],
              selectedDisplayId: 'UNKNOWN',
              onSelected: (d) => selected = d,
              triggerBuilder: (_, active) =>
                  DisplaySelectorChip(label: active.name),
            ),
          ),
        );

        expect(
          find.byKey(const Key('shared-display-selector')),
          findsOneWidget,
        );
        expect(find.text('Monitor 1'), findsOneWidget);

        await tester.tap(find.byKey(const Key('shared-display-selector')));
        await tester.pumpAndSettle();

        expect(find.text('Monitor 1 (Principal) · 1920x1080'), findsOneWidget);
        expect(find.text('Monitor 2 · 2560x1440'), findsOneWidget);
        expect(find.byIcon(Icons.check), findsOneWidget);

        await tester.tap(find.text('Monitor 2 · 2560x1440'));
        await tester.pumpAndSettle();

        expect(selected?.id, 'DISPLAY2');
      },
    );

    testWidgets(
      'DisplaySelectorMenu renders leading monitor icon when showLeadingMonitorIcon is true',
      (tester) async {
        DisplayInfo? selected;

        await tester.pumpWidget(
          wrap(
            DisplaySelectorMenu(
              buttonKey: const Key('icon-display-selector'),
              displays: const [_display1, _display2],
              selectedDisplayId: 'DISPLAY2',
              showLeadingMonitorIcon: true,
              menuColor: Colors.black,
              menuShape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              onSelected: (d) => selected = d,
              triggerBuilder: (_, active) =>
                  Text('Active: ${active.shortLabel}'),
            ),
          ),
        );

        expect(find.text('Active: 2'), findsOneWidget);

        await tester.tap(find.byKey(const Key('icon-display-selector')));
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.monitor), findsNWidgets(2));
        expect(find.byIcon(Icons.check), findsOneWidget);

        await tester.tap(find.text('Monitor 1 (Principal) · 1920x1080'));
        await tester.pumpAndSettle();

        expect(selected?.id, 'DISPLAY1');
      },
    );

    testWidgets(
      'DesktopFullScreenViewerPage hides selector on single monitor and shows on multi-monitor',
      (tester) async {
        final streamController = _TrackingStreamController();
        addTearDown(streamController.dispose);
        DisplayInfo? selected;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: DesktopFullScreenViewerPage(
              controller: streamController,
              baseUrl: 'https://test.deck',
              displays: const [_display1],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (d) => selected = d,
            ),
          ),
        );

        expect(
          find.byKey(const Key('fullscreen-display-selector')),
          findsNothing,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: DesktopFullScreenViewerPage(
              controller: streamController,
              baseUrl: 'https://test.deck',
              displays: const [_display1, _display2],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (d) => selected = d,
            ),
          ),
        );

        expect(
          find.byKey(const Key('fullscreen-display-selector')),
          findsOneWidget,
        );
        expect(find.byType(DisplaySelectorMenu), findsOneWidget);

        await tester.tap(find.byKey(const Key('fullscreen-display-selector')));
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('Monitor 2').last);
        await tester.pumpAndSettle();

        expect(selected?.id, 'DISPLAY2');
        expect(streamController.displayId, 'DISPLAY2');
      },
    );

    testWidgets(
      'all four monitor switcher triggers delegate to DisplaySelectorMenu and measure at least 48x48dp',
      (tester) async {
        final streamController = _TrackingStreamController();
        addTearDown(streamController.dispose);

        // 1. TrackpadAppBar / TrackpadDisplaySelector
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              appBar: TrackpadAppBar(
                streamEnabled: false,
                directTouchMode: false,
                streamPreset: StreamQualityPreset.medium,
                activePc: null,
                availablePcs: const [],
                displays: const [_display1, _display2],
                selectedDisplayId: 'DISPLAY1',
                status: RemoteInputStatus.connected,
                onSelectPreset: (_) {},
                onToggleStream: () {},
                onToggleInputMode: () {},
                onSelectPc: (_) {},
                onSelectDisplay: (_) {},
              ),
            ),
          ),
        );

        expect(find.byType(DisplaySelectorMenu), findsOneWidget);
        final trackpadSize = tester.getSize(
          find.byKey(const Key('display-selector-button')),
        );
        expect(trackpadSize.width, greaterThanOrEqualTo(48.0));
        expect(trackpadSize.height, greaterThanOrEqualTo(48.0));
        final appBarSize = tester.getSize(find.byType(TrackpadAppBar));
        expect(appBarSize.height, lessThanOrEqualTo(kToolbarHeight));

        // 2. DesktopLiveStreamViewer
        await tester.pumpWidget(
          wrap(
            DesktopLiveStreamViewer(
              controller: streamController,
              baseUrl: 'https://test.deck',
              displays: const [_display1, _display2],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (_) {},
            ),
          ),
        );

        expect(find.byType(DisplaySelectorMenu), findsOneWidget);
        final liveStreamSize = tester.getSize(
          find.byKey(const Key('live-stream-display-selector')),
        );
        expect(liveStreamSize.width, greaterThanOrEqualTo(48.0));
        expect(liveStreamSize.height, greaterThanOrEqualTo(48.0));

        // 3. StatusScreenshotCard
        await tester.pumpWidget(
          wrap(
            StatusScreenshotCard(
              lastScreenshot: null,
              lastScreenshotBytes: null,
              capturing: false,
              error: null,
              onCapture: () {},
              displays: const [_display1, _display2],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (_) {},
            ),
          ),
        );

        expect(find.byType(DisplaySelectorMenu), findsOneWidget);
        final screenshotSize = tester.getSize(
          find.byKey(const Key('screenshot-display-selector')),
        );
        expect(screenshotSize.width, greaterThanOrEqualTo(48.0));
        expect(screenshotSize.height, greaterThanOrEqualTo(48.0));

        // 4. DesktopFullScreenViewerPage
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: DesktopFullScreenViewerPage(
              controller: streamController,
              baseUrl: 'https://test.deck',
              displays: const [_display1, _display2],
              selectedDisplayId: 'DISPLAY1',
              onSelectDisplay: (_) {},
            ),
          ),
        );

        expect(find.byType(DisplaySelectorMenu), findsOneWidget);
        final fullscreenSize = tester.getSize(
          find.byKey(const Key('fullscreen-display-selector')),
        );
        expect(fullscreenSize.width, greaterThanOrEqualTo(48.0));
        expect(fullscreenSize.height, greaterThanOrEqualTo(48.0));
      },
    );

    testWidgets(
      'StatusScreenshotCard renders with zero overflow on a 320px viewport with a 60-character monitor name',
      (tester) async {
        const longMonitorName =
            'UltraWide ProStudio HDR Reference Display Primary Workstation';
        expect(longMonitorName.length, greaterThanOrEqualTo(60));

        const longDisplay1 = DisplayInfo(
          id: 'DISPLAY1',
          index: 1,
          name: longMonitorName,
          isPrimary: true,
          width: 3840,
          height: 2160,
        );

        final screenshot = ScreenshotInfo(
          id: 'sc_long_1',
          requestId: 'req_long_1',
          width: 3840,
          height: 2160,
          sizeBytes: 2048,
          createdAtUtc: DateTime.utc(2026, 12, 19),
          expiresAtUtc: DateTime.utc(2026, 12, 19, 0, 10),
        );

        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: StatusScreenshotCard(
                  lastScreenshot: screenshot,
                  lastScreenshotBytes: null,
                  capturing: false,
                  error: null,
                  onCapture: () {},
                  displays: const [longDisplay1, _display2],
                  selectedDisplayId: 'DISPLAY1',
                  onSelectDisplay: (_) {},
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        final triggerSize = tester.getSize(
          find.byKey(const Key('screenshot-display-selector')),
        );
        expect(triggerSize.width, greaterThanOrEqualTo(48.0));
        expect(triggerSize.height, greaterThanOrEqualTo(48.0));
        expect(triggerSize.width, lessThanOrEqualTo(132.0));
      },
    );

    testWidgets(
      'all four switcher triggers expose semantics announcing action, active monitor name, and resolution',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final streamController = _TrackingStreamController();
          addTearDown(streamController.dispose);

          void expectValidDisplaySemantics(
            Key triggerKey, {
            required String expectedName,
            required String expectedResolution,
          }) {
            final node = tester.getSemantics(find.byKey(triggerKey));
            final data = node.getSemanticsData();
            expect(
              data.label,
              contains(tr('Selecionar monitor')),
              reason:
                  'Expected semantics label for $triggerKey to contain action label, got "${data.label}"',
            );
            expect(
              data.label,
              contains(expectedName),
              reason:
                  'Expected semantics label for $triggerKey to contain "$expectedName", got "${data.label}"',
            );
            expect(
              data.label,
              contains(expectedResolution),
              reason:
                  'Expected semantics label for $triggerKey to contain "$expectedResolution", got "${data.label}"',
            );
            expect(
              data.label,
              isNot(equals('1')),
              reason:
                  'Semantics label for $triggerKey must not be a bare monitor index',
            );
            expect(
              data.label,
              isNot(equals('2')),
              reason:
                  'Semantics label for $triggerKey must not be a bare monitor index',
            );
            expect(data.hasAction(SemanticsAction.tap), isTrue);
          }

          // 1. TrackpadAppBar / TrackpadDisplaySelector
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                appBar: TrackpadAppBar(
                  streamEnabled: false,
                  directTouchMode: false,
                  streamPreset: StreamQualityPreset.medium,
                  activePc: null,
                  availablePcs: const [],
                  displays: const [_display1, _display2],
                  selectedDisplayId: 'DISPLAY2',
                  status: RemoteInputStatus.connected,
                  onSelectPreset: (_) {},
                  onToggleStream: () {},
                  onToggleInputMode: () {},
                  onSelectPc: (_) {},
                  onSelectDisplay: (_) {},
                ),
              ),
            ),
          );
          expectValidDisplaySemantics(
            const Key('display-selector-button'),
            expectedName: 'Monitor 2',
            expectedResolution: '2560x1440',
          );

          // 2. DesktopLiveStreamViewer
          await tester.pumpWidget(
            wrap(
              DesktopLiveStreamViewer(
                controller: streamController,
                baseUrl: 'https://test.deck',
                displays: const [_display1, _display2],
                selectedDisplayId: 'DISPLAY1',
                onSelectDisplay: (_) {},
              ),
            ),
          );
          expectValidDisplaySemantics(
            const Key('live-stream-display-selector'),
            expectedName: 'Monitor 1',
            expectedResolution: '1920x1080',
          );

          // 3. StatusScreenshotCard
          await tester.pumpWidget(
            wrap(
              StatusScreenshotCard(
                lastScreenshot: null,
                lastScreenshotBytes: null,
                capturing: false,
                error: null,
                onCapture: () {},
                displays: const [_display1, _display2],
                selectedDisplayId: 'DISPLAY1',
                onSelectDisplay: (_) {},
              ),
            ),
          );
          expectValidDisplaySemantics(
            const Key('screenshot-display-selector'),
            expectedName: 'Monitor 1',
            expectedResolution: '1920x1080',
          );

          // 4. DesktopFullScreenViewerPage
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: DesktopFullScreenViewerPage(
                controller: streamController,
                baseUrl: 'https://test.deck',
                displays: const [_display1, _display2],
                selectedDisplayId: 'DISPLAY2',
                onSelectDisplay: (_) {},
              ),
            ),
          );
          expectValidDisplaySemantics(
            const Key('fullscreen-display-selector'),
            expectedName: 'Monitor 2',
            expectedResolution: '2560x1440',
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
  });
}
