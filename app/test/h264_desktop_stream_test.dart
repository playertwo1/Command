import 'dart:async';
import 'dart:convert';
import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/desktop_stream_video_surface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

class _NegotiatingMockHttpClient extends http.BaseClient {
  _NegotiatingMockHttpClient({
    required this.profileResponseBody,
    Stream<List<int>>? mjpegStream,
  }) : _mjpegStream = mjpegStream ?? const Stream<List<int>>.empty();

  final String profileResponseBody;
  final Stream<List<int>> _mjpegStream;
  final List<Uri> requestedUris = [];
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestedUris.add(request.url);
    if (request.url.path.contains('/stream/profiles')) {
      return http.StreamedResponse(
        Stream<List<int>>.value(utf8.encode(profileResponseBody)),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.StreamedResponse(_mjpegStream, 200);
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const videoChannel = MethodChannel('command/pc_video_stream');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(videoChannel, null);
  });

  group('H.264 WebSocket Stream Negotiation & Transport', () {
    test(
      'negotiates ws-h264 on Android, starts native decoder, and reconfigures live without dropping session',
      () async {
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
              calls.add(call);
              switch (call.method) {
                case 'isHardwareH264Supported':
                  return true;
                case 'start':
                  return 77;
                case 'reconfigure':
                  return true;
                case 'stop':
                  return null;
              }
              return null;
            });

        final client = _NegotiatingMockHttpClient(
          profileResponseBody: jsonEncode({
            'selectedTransport': 'ws-h264',
            'h264Enabled': true,
            'supportedTransports': ['ws-h264', 'mjpeg'],
            'h264Endpoint': '/api/v1/stream/h264',
          }),
        );

        final controller = DesktopStreamController(
          initialPreset: StreamQualityPreset.smooth30,
        );

        await controller.start(
          baseUrl: 'https://192.168.1.50:5000',
          bearerToken: 'paired-token',
          certificatePin: 'sha256/testpin',
          displayId: 'DISPLAY1',
          clientOverride: client,
        );

        expect(controller.isPlaying, isTrue);
        expect(controller.activeTransport, StreamTransport.wsH264);
        expect(controller.textureId, 77);
        expect(client.requestedUris.length, 1);
        expect(client.requestedUris.single.path, '/api/v1/stream/profiles');

        final startCall = calls.firstWhere((c) => c.method == 'start');
        final startArgs = startCall.arguments as Map;
        expect(
          startArgs['url'].toString(),
          contains(
            'wss://192.168.1.50:5000/api/v1/stream/h264?fps=30&bitrateKbps=4500&maxShortSide=720&displayId=DISPLAY1',
          ),
        );
        expect(startArgs['bearerToken'], 'paired-token');
        expect(startArgs['certificatePin'], 'sha256/testpin');

        // Live preset change to 60 FPS reconfigures over WebSocket without calling start again
        controller.setPreset(StreamQualityPreset.fluid60);
        await Future<void>.delayed(Duration.zero);
        expect(calls.where((c) => c.method == 'start').length, 1);
        final presetReconfig = calls.lastWhere(
          (c) => c.method == 'reconfigure',
        );
        expect((presetReconfig.arguments as Map)['fps'], 60);
        expect((presetReconfig.arguments as Map)['bitrateKbps'], 8000);

        // Live showCursor toggle reconfigures H.264 over WebSocket without restarting
        expect(controller.showCursor, isTrue);
        controller.setShowCursor(false);
        await Future<void>.delayed(Duration.zero);
        expect(calls.where((c) => c.method == 'start').length, 1);
        final cursorReconfig = calls.lastWhere(
          (c) => c.method == 'reconfigure',
        );
        expect((cursorReconfig.arguments as Map)['showCursor'], isFalse);
        expect(
          DesktopStreamController.buildH264WebSocketUrl(
            'https://192.168.1.50:5000',
            fps: 30,
            bitrateKbps: 4500,
            maxShortSide: 720,
            showCursor: false,
          ),
          contains('showCursor=false'),
        );

        // Live monitor switch reconfigures displayId without dropping session
        controller.setDisplayId('DISPLAY2');
        await Future<void>.delayed(Duration.zero);
        final displayReconfig = calls.lastWhere(
          (c) => c.method == 'reconfigure',
        );
        expect((displayReconfig.arguments as Map)['displayId'], 'DISPLAY2');

        // Live custom bitrate adjustment
        controller.setBitrateKbps(6000);
        await Future<void>.delayed(Duration.zero);
        final bitrateReconfig = calls.lastWhere(
          (c) => c.method == 'reconfigure',
        );
        expect((bitrateReconfig.arguments as Map)['bitrateKbps'], 6000);

        await controller.stop();
        expect(calls.any((c) => c.method == 'stop'), isTrue);
        expect(controller.textureId, isNull);
        expect(controller.activeTransport, StreamTransport.mjpeg);
        controller.dispose();
      },
    );

    test(
      'falls back seamlessly to MJPEG when host returns mjpeg or client disables H.264',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
              if (call.method == 'isHardwareH264Supported') return true;
              return null;
            });

        final hostFallbackSource = StreamController<List<int>>();
        final hostFallbackClient = _NegotiatingMockHttpClient(
          profileResponseBody: jsonEncode({
            'selectedTransport': 'mjpeg',
            'h264Enabled': false,
            'fallbackReason': 'H264_ENCODER_UNAVAILABLE',
            'supportedTransports': ['mjpeg'],
          }),
          mjpegStream: hostFallbackSource.stream,
        );

        final controller = DesktopStreamController(
          initialPreset: StreamQualityPreset.smooth30,
        );
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: hostFallbackClient,
        );

        expect(controller.isPlaying, isTrue);
        expect(controller.activeTransport, StreamTransport.mjpeg);
        expect(controller.textureId, isNull);
        expect(hostFallbackClient.requestedUris.length, 2);
        expect(
          hostFallbackClient.requestedUris.last.path,
          '/api/stream/desktop',
        );
        // MJPEG fallback clamps FPS to 20
        expect(
          hostFallbackClient.requestedUris.last.queryParameters['fps'],
          '20',
        );

        await controller.stop();
        await hostFallbackSource.close();

        // Disabling H.264 on client skips profile negotiation and goes straight to MJPEG
        final disabledSource = StreamController<List<int>>();
        final disabledClient = _NegotiatingMockHttpClient(
          profileResponseBody: '{}',
          mjpegStream: disabledSource.stream,
        );
        controller.setPreferH264(false);
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: disabledClient,
        );
        expect(controller.activeTransport, StreamTransport.mjpeg);
        expect(disabledClient.requestedUris.single.path, '/api/stream/desktop');

        await controller.stop();
        await disabledSource.close();
        controller.dispose();
      },
    );

    test(
      'handles onVideoConfig aspect ratio, onVideoState lock/resume, and STREAM_BUSY error',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
              if (call.method == 'isHardwareH264Supported') return true;
              if (call.method == 'start') return 99;
              return null;
            });

        final client = _NegotiatingMockHttpClient(
          profileResponseBody: jsonEncode({
            'selectedTransport': 'ws-h264',
            'h264Enabled': true,
            'h264Endpoint': '/api/v1/stream/h264',
          }),
        );

        final controller = DesktopStreamController();
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: client,
        );

        const codec = StandardMethodCodec();
        // Simulate host sending 1920x1080 config
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              videoChannel.name,
              codec.encodeMethodCall(
                const MethodCall('onVideoConfig', {
                  'width': 1920,
                  'height': 1080,
                  'fps': 60,
                  'bitrateKbps': 8000,
                }),
              ),
              (_) {},
            );
        expect(controller.aspectRatio, closeTo(16.0 / 9.0, 0.001));

        // Simulate Windows lock state
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              videoChannel.name,
              codec.encodeMethodCall(
                const MethodCall('onVideoState', {
                  'state': 'SessionLocked',
                  'message': 'Área de trabalho bloqueada.',
                }),
              ),
              (_) {},
            );
        expect(controller.sessionStateMessage, 'Área de trabalho bloqueada.');

        // Simulate unlock -> Ready
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              videoChannel.name,
              codec.encodeMethodCall(
                const MethodCall('onVideoState', {
                  'state': 'Ready',
                  'message': '',
                }),
              ),
              (_) {},
            );
        expect(controller.sessionStateMessage, isNull);

        // Simulate STREAM_BUSY 409 error
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              videoChannel.name,
              codec.encodeMethodCall(
                const MethodCall('onVideoError', {
                  'code': 'STREAM_BUSY',
                  'message': 'Busy',
                }),
              ),
              (_) {},
            );
        expect(controller.isPlaying, isFalse);
        expect(controller.errorMessage, contains('Ocupado'));

        controller.dispose();
      },
    );

    testWidgets(
      'DesktopStreamVideoSurface renders Flutter Texture with BoxFit.contain when H.264 is active and shows lock overlay',
      (tester) async {
        final controller = DesktopStreamController();
        controller.setStreamStateForTesting(
          isPlaying: true,
          activeTransport: StreamTransport.wsH264,
          textureId: 42,
          videoWidth: 1920,
          videoHeight: 1080,
          fps: 60,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 300,
                child: DesktopStreamVideoSurface(
                  controller: controller,
                  expand: true,
                ),
              ),
            ),
          ),
        );

        final textureFinder = find.byType(Texture);
        expect(textureFinder, findsOneWidget);
        expect(tester.widget<Texture>(textureFinder).textureId, 42);

        final fittedBox = tester.widget<FittedBox>(find.byType(FittedBox));
        expect(fittedBox.fit, BoxFit.contain);

        // Lock overlay appears cleanly when sessionStateMessage is set
        controller.setStreamStateForTesting(
          sessionStateMessage: 'Tela segura do Windows (UAC)',
        );
        await tester.pump();
        expect(find.text('Tela segura do Windows (UAC)'), findsOneWidget);

        // Clears when session returns to Ready
        controller.setStreamStateForTesting(sessionStateMessage: '');
        await tester.pump();
        expect(find.text('Tela segura do Windows (UAC)'), findsNothing);

        controller.dispose();
      },
    );

    testWidgets(
      'DesktopLiveStreamViewer renders Texture surface cleanly in inline preview',
      (tester) async {
        final controller = DesktopStreamController(
          initialPreset: StreamQualityPreset.fluid60,
        );
        controller.setStreamStateForTesting(
          isPlaying: true,
          activeTransport: StreamTransport.wsH264,
          textureId: 12,
          videoWidth: 1920,
          videoHeight: 1080,
          fps: 60,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: Scaffold(
              body: DesktopLiveStreamViewer(
                controller: controller,
                baseUrl: 'https://192.168.1.50:5000',
              ),
            ),
          ),
        );

        expect(find.byType(Texture), findsOneWidget);
        expect(find.text('60 FPS'), findsOneWidget);
        controller.dispose();
      },
    );

    testWidgets(
      'disposing DesktopStreamController while Android H.264 probe is pending leaves no pending timers',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final pendingProbe = Completer<bool>();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          videoChannel,
          (call) {
            if (call.method == 'isHardwareH264Supported') {
              return pendingProbe.future;
            }
            return Future<dynamic>.value();
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            videoChannel,
            null,
          );
        });

        final controller = DesktopStreamController(decodePreview: false);
        unawaited(
          controller.start(
            baseUrl: 'https://192.168.1.50:5000',
            bearerToken: 'paired-token',
          ),
        );
        await tester.pump();

        // Dispose before the 150ms probe timeout expires; FakeAsync post-test
        // invariant verification will fail if the probe timer was leaked.
        controller.dispose();
        await tester.pump();
      },
    );
  });
}
