import 'dart:async';

import 'package:command/src/desktop_stream/desktop_stream_models.dart';
import 'package:command/src/desktop_stream/desktop_stream_telemetry.dart';
import 'package:command/src/desktop_stream/h264_video_stream_bridge.dart';
import 'package:command/src/desktop_stream/mjpeg_frame_buffer.dart';
import 'package:command/src/desktop_stream/pc_audio_stream_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MjpegFrameBuffer', () {
    test('extracts frames split across chunks including 0xFF boundary', () {
      final buffer = MjpegFrameBuffer(maxFrameBytes: 1024, initialCapacity: 16);
      final frames = <Uint8List>[];

      // Junk ending with 0xFF, followed by 0xD8 in next chunk
      buffer.appendRange([0x01, 0x02, 0xFF], 0, 3);
      buffer.extractFrames(frames.add);
      expect(frames, isEmpty);

      // Complete first frame + start of second frame
      buffer.appendRange(
        [0xD8, 0xAA, 0xBB, 0xFF, 0xD9, 0xFF, 0xD8, 0xCC],
        0,
        8,
      );
      buffer.extractFrames(frames.add);
      expect(frames, hasLength(1));
      expect(frames.first, equals([0xFF, 0xD8, 0xAA, 0xBB, 0xFF, 0xD9]));

      // Finish second frame
      buffer.appendRange([0xDD, 0xFF, 0xD9], 0, 3);
      buffer.extractFrames(frames.add);
      expect(frames, hasLength(2));
      expect(frames.last, equals([0xFF, 0xD8, 0xCC, 0xDD, 0xFF, 0xD9]));
    });

    test(
      'drops oversized incomplete frame and recovers on next valid SOI/EOI',
      () {
        final buffer = MjpegFrameBuffer(maxFrameBytes: 8, initialCapacity: 8);
        final frames = <Uint8List>[];

        buffer.appendRange([0xFF, 0xD8, 1, 2, 3, 4, 5, 6, 7, 8, 9], 0, 11);
        buffer.extractFrames(frames.add);
        expect(frames, isEmpty);

        buffer.appendRange([0xFF, 0xD8, 0x42, 0xFF, 0xD9], 0, 5);
        buffer.extractFrames(frames.add);
        expect(frames, hasLength(1));
        expect(frames.single, equals([0xFF, 0xD8, 0x42, 0xFF, 0xD9]));
      },
    );
  });

  group('DesktopStreamTelemetry', () {
    test('tracks rolling 1s FPS, bitrate, interval, and resets cleanly', () {
      var nowMs = 1000;
      final telemetry = DesktopStreamTelemetry(nowMs: () => nowMs);
      addTearDown(telemetry.dispose);

      telemetry.recordMjpegFrame(
        frameBytes: 10000,
        decodePreview: false,
        width: 1920,
        height: 1080,
        aspectRatio: 16 / 9,
      );
      expect(telemetry.fps, 1);
      expect(telemetry.stats.bitrateKbps, 80);
      expect(telemetry.stats.resolutionLabel, '1920x1080');
      expect(telemetry.stats.frameIntervalMs, 0);

      nowMs = 1050;
      telemetry.recordMjpegFrame(frameBytes: 10000, decodePreview: false);
      expect(telemetry.fps, 2);
      expect(telemetry.stats.bitrateKbps, 160);
      expect(telemetry.stats.frameIntervalMs, 50);

      // Advance past 1s window: first sample (at 1000) is evicted at 2001.
      nowMs = 2001;
      telemetry.recordMjpegFrame(frameBytes: 5000, decodePreview: false);
      expect(telemetry.fps, 2);
      expect(telemetry.stats.bitrateKbps, 120);

      telemetry.recordH264Config(1280, 720);
      telemetry.recordH264Stats(
        reportedFps: 60,
        bitrateKbps: 6000,
        frameIntervalMs: 16,
      );
      expect(telemetry.stats.transport, 'H.264');
      expect(telemetry.stats.width, 1280);
      expect(telemetry.stats.height, 720);
      expect(telemetry.stats.receivedFps, 60);
      expect(telemetry.stats.bitrateKbps, 6000);

      telemetry.reset();
      expect(telemetry.fps, 0);
      expect(telemetry.stats.width, 0);
      expect(telemetry.stats.transport, 'MJPEG');
    });
  });

  group('PcAudioStreamBridge', () {
    test(
      'builds ws/wss URLs and transitions through connecting/playing/error/idle',
      () async {
        expect(
          PcAudioStreamBridge.buildWebSocketUrl('http://192.168.1.5:4787/'),
          'ws://192.168.1.5:4787/api/stream/audio',
        );
        expect(
          PcAudioStreamBridge.buildWebSocketUrl('https://pc.local:4787'),
          'wss://pc.local:4787/api/stream/audio',
        );

        const channel = MethodChannel('command/test_audio_bridge');
        final invoked = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              invoked.add(call.method);
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );

        var notifications = 0;
        final bridge = PcAudioStreamBridge(
          onStateChanged: () => notifications++,
          audioSupportedForTesting: true,
          channel: channel,
        );
        addTearDown(bridge.dispose);

        await bridge.setEnabled(true, baseUrl: 'http://127.0.0.1:4787');
        expect(bridge.state, PcAudioStreamState.connecting);
        expect(bridge.enabled, isTrue);
        expect(invoked, contains('start'));

        await bridge.handleMethodCall(const MethodCall('onAudioConnected'));
        expect(bridge.state, PcAudioStreamState.playing);

        await bridge.handleMethodCall(
          const MethodCall('onAudioError', {'code': 'STREAM_BUSY'}),
        );
        expect(bridge.state, PcAudioStreamState.error);
        expect(bridge.enabled, isFalse);
        expect(bridge.errorMessage, isNotNull);

        bridge.clearError();
        expect(bridge.state, PcAudioStreamState.idle);
        expect(bridge.errorMessage, isNull);
        expect(notifications, greaterThan(0));
      },
    );
  });

  group('H264VideoStreamBridge', () {
    test(
      'builds URL, times out hung probe cleanly, and dispatches inbound callbacks',
      () async {
        expect(
          H264VideoStreamBridge.buildWebSocketUrl(
            'https://10.0.0.2:4787/',
            fps: 60,
            bitrateKbps: 8000,
            maxShortSide: 1080,
            displayId: 'DISPLAY 1',
          ),
          'wss://10.0.0.2:4787/api/v1/stream/h264?fps=60&bitrateKbps=8000&maxShortSide=1080&displayId=DISPLAY+1',
        );

        const channel = MethodChannel('command/test_video_bridge');
        final neverCompletes = Completer<bool>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) {
              if (call.method == 'isHardwareH264Supported') {
                return neverCompletes.future;
              }
              return Future<dynamic>.value(null);
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );

        int? configW;
        int? configH;
        int? statsFps;
        String? sessionState;
        int? adaptedBitrate;
        String? errCode;
        var closed = false;

        final bridge = H264VideoStreamBridge(
          channel: channel,
          probeTimeout: const Duration(milliseconds: 25),
          onVideoConfig: (w, h) {
            configW = w;
            configH = h;
          },
          onVideoStats: ({required fps, bitrateKbps, frameIntervalMs}) {
            statsFps = fps;
          },
          onVideoState: (msg) => sessionState = msg,
          onVideoAdapt: (b) => adaptedBitrate = b,
          onVideoError: ({code, message}) => errCode = code,
          onVideoClosed: () => closed = true,
          onRecordingStateChanged: () {},
        );
        addTearDown(bridge.dispose);

        // Hung native probe must time out and return false rather than hanging.
        final supported = await bridge.isNativeH264Supported(
          platformOverride: true,
        );
        expect(supported, isFalse);

        await bridge.handleMethodCall(
          const MethodCall('onVideoConfig', {'width': 1920, 'height': 1080}),
        );
        expect(configW, 1920);
        expect(configH, 1080);

        await bridge.handleMethodCall(
          const MethodCall('onVideoStats', {'fps': 30, 'bitrateKbps': 4500}),
        );
        expect(statsFps, 30);

        await bridge.handleMethodCall(
          const MethodCall('onVideoState', {
            'state': 'Locked',
            'message': 'PC bloqueado',
          }),
        );
        expect(sessionState, 'PC bloqueado');

        await bridge.handleMethodCall(
          const MethodCall('onVideoAdapt', {'bitrateKbps': 3000}),
        );
        expect(adaptedBitrate, 3000);

        await bridge.handleMethodCall(
          const MethodCall('onVideoError', {'code': 'STREAM_BUSY'}),
        );
        expect(errCode, 'STREAM_BUSY');

        await bridge.handleMethodCall(const MethodCall('onVideoClosed'));
        expect(closed, isTrue);
      },
    );
  });
}
