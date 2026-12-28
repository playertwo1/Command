import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_fullscreen_overlays.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/desktop_stream_video_surface.dart';
import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/desktop_stream/live_screen_viewport_controller.dart';
import 'package:command/src/desktop_stream/screen_coordinate_mapper.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/remote_input/trackpad_gesture_controller.dart';
import 'package:command/src/remote_input/trackpad_keyboard_panel.dart';
import 'package:command/src/remote_input/trackpad_surface.dart';

class MockStreamHttpClient extends http.BaseClient {
  final int statusCode;
  final Stream<List<int>> responseStream;
  final List<Uri> requestedUris = [];
  bool closed = false;

  MockStreamHttpClient({this.statusCode = 200, required this.responseStream});

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestedUris.add(request.url);
    return http.StreamedResponse(
      responseStream,
      statusCode,
      headers: {'content-type': 'multipart/x-mixed-replace; boundary=frame'},
    );
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

class _ThrowingStreamHttpClient extends http.BaseClient {
  final Exception error;

  _ThrowingStreamHttpClient(this.error);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw error;
  }
}

class MockRemoteInputClient extends CommandClient {
  MockRemoteInputClient({super.baseUrl = 'https://test.deck'});

  final List<String> calls = [];
  final List<Map<String, dynamic>> clickCalls = [];
  final List<String> inputEvents = [];

  bool throwOnStart = false;
  Exception? startException;

  bool throwOnClick = false;
  Exception? clickException;

  bool throwOnText = false;
  Exception? textException;

  bool throwOnKey = false;
  Exception? keyException;

  Completer<void>? keyGate;

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    calls.add('startRemoteInputSession');
    if (throwOnStart && startException != null) {
      throw startException!;
    }
    return RemoteControlSessionInfo(
      sessionId: 'sess-test',
      deviceId: deviceId ?? 'dev-test',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {
    calls.add('endRemoteInputSession');
  }

  @override
  Future<void> sendTextInput(String text, {String? deviceId}) async {
    calls.add('sendTextInput');
    if (throwOnText && textException != null) {
      throw textException!;
    }
    inputEvents.add('text:$text');
  }

  @override
  Future<void> sendKeyInput(String key, {String? deviceId}) async {
    calls.add('sendKeyInput');
    if (keyGate != null) {
      await keyGate!.future;
    }
    if (throwOnKey && keyException != null) {
      throw keyException!;
    }
    inputEvents.add('key:$key');
  }

  @override
  Future<void> sendMouseClick(
    String button, {
    String action = 'click',
    double? normalizedX,
    double? normalizedY,
    String? deviceId,
    String? displayId,
  }) async {
    calls.add('sendMouseClick');
    if (throwOnClick && clickException != null) {
      throw clickException!;
    }
    clickCalls.add({
      'button': button,
      'action': action,
      'normalizedX': normalizedX,
      'normalizedY': normalizedY,
      if (displayId != null) 'displayId': displayId,
    });
  }

  @override
  Future<bool> getPrivacyMode({String? deviceId}) async => false;

  @override
  Future<Map<String, dynamic>> getMicUplinkStatus({String? deviceId}) async =>
      const {'ready': false, 'active': false};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Frame JPEG 1x1 válido codificado em Base64
  final dummyJpeg = base64Decode(
    '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAABAAEDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
  );

  group('ScreenCoordinateMapper Tests', () {
    test('extractJpegDimensions returns dimensions for valid JPEG', () {
      final dims = ScreenCoordinateMapper.extractJpegDimensions(dummyJpeg);
      expect(dims, isNotNull);
      expect(dims?.width, equals(1));
      expect(dims?.height, equals(1));
      expect(dims?.aspectRatio, equals(1.0));
    });

    test('extractJpegDimensions returns null for invalid bytes', () {
      expect(
        ScreenCoordinateMapper.extractJpegDimensions(Uint8List(0)),
        isNull,
      );
      expect(
        ScreenCoordinateMapper.extractJpegDimensions(
          Uint8List.fromList([1, 2, 3]),
        ),
        isNull,
      );
    });

    test('mapContainerToNormalized with exact aspect ratio', () {
      final norm = ScreenCoordinateMapper.mapContainerToNormalized(
        localPosition: const Offset(80, 45),
        containerSize: const Size(160, 90),
        imageAspectRatio: 16 / 9,
      );
      expect(norm, isNotNull);
      expect(norm!.dx, closeTo(0.5, 0.001));
      expect(norm.dy, closeTo(0.5, 0.001));
    });

    test(
      'mapContainerToNormalized with pillarbox (black bars on left and right)',
      () {
        // Container 400x100, imagem 1:1 -> imagem fica 100x100 centralizada de X=150 a X=250
        final blackBarLeft = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(50, 50),
          containerSize: const Size(400, 100),
          imageAspectRatio: 1.0,
        );
        expect(blackBarLeft, isNull);

        final blackBarRight = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(350, 50),
          containerSize: const Size(400, 100),
          imageAspectRatio: 1.0,
        );
        expect(blackBarRight, isNull);

        final center = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(200, 50),
          containerSize: const Size(400, 100),
          imageAspectRatio: 1.0,
        );
        expect(center, isNotNull);
        expect(center!.dx, closeTo(0.5, 0.001));
        expect(center.dy, closeTo(0.5, 0.001));
      },
    );

    test(
      'mapContainerToNormalized with letterbox (black bars on top and bottom)',
      () {
        // Container 100x400, imagem 1:1 -> imagem fica 100x100 centralizada de Y=150 a Y=250
        final blackBarTop = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(50, 50),
          containerSize: const Size(100, 400),
          imageAspectRatio: 1.0,
        );
        expect(blackBarTop, isNull);

        final blackBarBottom = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(50, 350),
          containerSize: const Size(100, 400),
          imageAspectRatio: 1.0,
        );
        expect(blackBarBottom, isNull);

        final center = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(50, 200),
          containerSize: const Size(100, 400),
          imageAspectRatio: 1.0,
        );
        expect(center, isNotNull);
        expect(center!.dx, closeTo(0.5, 0.001));
        expect(center.dy, closeTo(0.5, 0.001));
      },
    );

    test('mapContainerToNormalized returns null on invalid dimensions', () {
      final result = ScreenCoordinateMapper.mapContainerToNormalized(
        localPosition: const Offset(10, 10),
        containerSize: Size.zero,
        imageAspectRatio: 1.0,
      );
      expect(result, isNull);
    });

    test(
      'mapContainerToNormalized inverts identity, zoomed, and panned transforms',
      () {
        const container = Size(400, 200);
        const aspect = 2.0; // exact fit

        // Identity transform matches unzoomed mapping.
        final identityResult = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(100, 50),
          containerSize: container,
          imageAspectRatio: aspect,
          viewportTransform: Matrix4.identity(),
        );
        expect(identityResult, isNotNull);
        expect(identityResult!.dx, closeTo(0.25, 0.001));
        expect(identityResult.dy, closeTo(0.25, 0.001));

        // 2x zoom centered at (200, 100) -> tx = -200, ty = -100.
        // Screen (0, 0) corresponds to unzoomed (100, 50) -> normalized (0.25, 0.25).
        final zoomed = Matrix4.identity()
          ..storage[0] = 2.0
          ..storage[5] = 2.0
          ..storage[12] = -200.0
          ..storage[13] = -100.0;
        final zoomedOrigin = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: Offset.zero,
          containerSize: container,
          imageAspectRatio: aspect,
          viewportTransform: zoomed,
        );
        expect(zoomedOrigin, isNotNull);
        expect(zoomedOrigin!.dx, closeTo(0.25, 0.001));
        expect(zoomedOrigin.dy, closeTo(0.25, 0.001));

        // Panned 2x zoom: tx = -300, ty = -50.
        // Screen (100, 150) -> unzoomed ((100 + 300)/2, (150 + 50)/2) = (200, 100) -> (0.5, 0.5).
        final panned = Matrix4.identity()
          ..storage[0] = 2.0
          ..storage[5] = 2.0
          ..storage[12] = -300.0
          ..storage[13] = -50.0;
        final pannedCenter = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(100, 150),
          containerSize: container,
          imageAspectRatio: aspect,
          viewportTransform: panned,
        );
        expect(pannedCenter, isNotNull);
        expect(pannedCenter!.dx, closeTo(0.5, 0.001));
        expect(pannedCenter.dy, closeTo(0.5, 0.001));
      },
    );

    test(
      'mapContainerToNormalized rejects black margins after inversion in pillarbox and letterbox',
      () {
        // Pillarbox: 400x200 container, 1:1 image -> unzoomed frame is [100..300] x [0..200].
        // 1.5x zoom centered at (200, 100) -> tx = -100, ty = -50.
        // Rendered image occupies screen [50..350]. Tap at x=20 is still in left black bar.
        final pillarZoom = Matrix4.identity()
          ..storage[0] = 1.5
          ..storage[5] = 1.5
          ..storage[12] = -100.0
          ..storage[13] = -50.0;
        expect(
          ScreenCoordinateMapper.mapContainerToNormalized(
            localPosition: const Offset(20, 100),
            containerSize: const Size(400, 200),
            imageAspectRatio: 1.0,
            viewportTransform: pillarZoom,
          ),
          isNull,
        );
        final pillarInside = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(50, 100),
          containerSize: const Size(400, 200),
          imageAspectRatio: 1.0,
          viewportTransform: pillarZoom,
        );
        expect(pillarInside, isNotNull);
        expect(pillarInside!.dx, closeTo(0.0, 0.001));
        expect(pillarInside.dy, closeTo(0.5, 0.001));

        // Letterbox: 200x400 container, 1:1 image -> unzoomed frame is [0..200] x [100..300].
        // 1.5x zoom centered at (100, 200) -> tx = -50, ty = -100.
        // Rendered image occupies screen y in [50..350]. Tap at y=20 is in top black bar.
        final letterZoom = Matrix4.identity()
          ..storage[0] = 1.5
          ..storage[5] = 1.5
          ..storage[12] = -50.0
          ..storage[13] = -100.0;
        expect(
          ScreenCoordinateMapper.mapContainerToNormalized(
            localPosition: const Offset(100, 20),
            containerSize: const Size(200, 400),
            imageAspectRatio: 1.0,
            viewportTransform: letterZoom,
          ),
          isNull,
        );
        final letterInside = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(100, 350),
          containerSize: const Size(200, 400),
          imageAspectRatio: 1.0,
          viewportTransform: letterZoom,
        );
        expect(letterInside, isNotNull);
        expect(letterInside!.dx, closeTo(0.5, 0.001));
        expect(letterInside.dy, closeTo(1.0, 0.001));
      },
    );

    test(
      'mapContainerToNormalized safely returns null for singular matrices',
      () {
        final result = ScreenCoordinateMapper.mapContainerToNormalized(
          localPosition: const Offset(100, 100),
          containerSize: const Size(400, 200),
          imageAspectRatio: 2.0,
          viewportTransform: Matrix4.zero(),
        );
        expect(result, isNull);
      },
    );
  });

  group('DesktopStreamController Tests', () {
    test('Initial state is idle with medium preset', () {
      final controller = DesktopStreamController();
      expect(controller.isPlaying, isFalse);
      expect(controller.preset, equals(StreamQualityPreset.medium));
      expect(controller.latestFrame, isNull);
      expect(controller.fps, equals(0));
      expect(controller.errorMessage, isNull);
      controller.dispose();
    });

    test('Changes preset and updates stream parameters', () {
      final controller = DesktopStreamController();
      controller.setPreset(StreamQualityPreset.high);
      expect(controller.preset, equals(StreamQualityPreset.high));
      expect(controller.preset.fps, equals(15));
      controller.dispose();
    });

    test(
      'Parses MJPEG stream chunks and updates latestFrame and FPS',
      () async {
        final controller = DesktopStreamController();
        final streamController = StreamController<List<int>>();

        final mockClient = MockStreamHttpClient(
          statusCode: 200,
          responseStream: streamController.stream,
        );

        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          apiKey: 'test-api-key',
          clientOverride: mockClient,
        );

        expect(controller.isPlaying, isTrue);

        // Simula envio de chunks contendo frame JPEG
        streamController.add([0xFF, 0xD8, 0x00, 0x01]);
        streamController.add([0x02, 0xFF, 0xD9]);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(controller.latestFrame, isNotNull);
        expect(controller.latestFrame!.length, equals(7));
        expect(controller.fps, equals(1));

        await controller.stop();
        expect(controller.isPlaying, isFalse);
        await streamController.close();
        controller.dispose();
      },
    );

    test(
      'fragmented markers and a burst retain only the newest preview',
      () async {
        final source = StreamController<List<int>>();
        final controller = DesktopStreamController(
          initialPreset: StreamQualityPreset.fluid,
        );
        var updates = 0;
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: source.stream,
          ),
        );
        controller.addListener(() => updates++);

        source.add([0, 0, 0, 0xFF]);
        source.add([0xD8, 1, 0xFF, 0xD9, 0xFF, 0xD8, 2, 0xFF, 0xD9]);
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, [0xFF, 0xD8, 2, 0xFF, 0xD9]);
        expect(controller.fps, 2);
        expect(updates, 1);

        await controller.stop();
        expect(controller.latestFrame, isNull);
        expect(source.hasListener, isFalse);
        await source.close();
        controller.dispose();
      },
    );

    test(
      'switching preset closes previous stream without orphan connection and passes maxShortSide for fluid',
      () async {
        final firstSource = StreamController<List<int>>();
        final secondSource = StreamController<List<int>>();
        final firstClient = MockStreamHttpClient(
          statusCode: 200,
          responseStream: firstSource.stream,
        );
        final secondClient = MockStreamHttpClient(
          statusCode: 200,
          responseStream: secondSource.stream,
        );

        final controller = DesktopStreamController(
          initialPreset: StreamQualityPreset.medium,
        );
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: firstClient,
        );
        expect(firstSource.hasListener, isTrue);
        expect(firstClient.requestedUris.single.queryParameters['fps'], '10');
        expect(
          firstClient.requestedUris.single.queryParameters.containsKey(
            'maxShortSide',
          ),
          isFalse,
        );

        controller.setPreset(StreamQualityPreset.fluid);
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: secondClient,
        );

        expect(firstSource.hasListener, isFalse);
        expect(firstClient.closed, isTrue);
        expect(secondSource.hasListener, isTrue);
        expect(secondClient.requestedUris.single.queryParameters['fps'], '20');
        expect(
          secondClient.requestedUris.single.queryParameters['maxShortSide'],
          '720',
        );

        await controller.stop();
        expect(secondSource.hasListener, isFalse);
        expect(secondClient.closed, isTrue);
        await firstSource.close();
        await secondSource.close();
        controller.dispose();
      },
    );

    test(
      'decodePreview decodes latest JPEG and counts distinct rendered frames separately',
      () async {
        final source = StreamController<List<int>>();
        final controller = DesktopStreamController(
          initialPreset: StreamQualityPreset.fluid,
          decodePreview: true,
        );
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: source.stream,
          ),
        );

        source.add(dummyJpeg);
        for (var i = 0; i < 20 && controller.previewImage == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        final firstImage = controller.previewImage;
        expect(firstImage, isNotNull);
        expect(controller.fps, 1);
        expect(controller.renderedFps, 0);

        controller.markRendered(firstImage!);
        controller.markRendered(
          firstImage,
        ); // Mesmo ui.Image não deve contar duas vezes
        expect(controller.renderedFps, 1);

        await controller.stop();
        expect(controller.renderedFps, 0);
        await source.close();
        controller.dispose();
      },
    );

    test('Handles 409 conflict when another client is streaming', () async {
      final controller = DesktopStreamController();
      final mockClient = MockStreamHttpClient(
        statusCode: 409,
        responseStream: const Stream<List<int>>.empty(),
      );

      await controller.start(
        baseUrl: 'http://127.0.0.1:5000',
        clientOverride: mockClient,
      );

      expect(controller.isPlaying, isFalse);
      expect(controller.errorMessage, contains('Ocupado'));
      controller.dispose();
    });

    test(
      'Formats stream onError and send exceptions via friendlyPcError',
      () async {
        final controller = DesktopStreamController();
        final streamController = StreamController<List<int>>();
        final mockClient = MockStreamHttpClient(
          responseStream: streamController.stream,
        );

        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: mockClient,
        );
        streamController.addError(
          const SocketException('Connection reset by peer'),
        );
        await Future<void>.delayed(Duration.zero);

        expect(controller.isPlaying, isFalse);
        expect(controller.errorMessage, contains('O PC não respondeu'));
        expect(controller.errorMessage, isNot(contains('SocketException')));

        final failingClient = _ThrowingStreamHttpClient(
          http.ClientException('Failed host lookup'),
        );
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: failingClient,
        );

        expect(controller.isPlaying, isFalse);
        expect(controller.errorMessage, contains('O PC não respondeu'));
        expect(controller.errorMessage, isNot(contains('ClientException')));

        await streamController.close();
        controller.dispose();
      },
    );

    test(
      'extracts frames when SOI and EOI markers are split across chunk boundaries',
      () async {
        final source = StreamController<List<int>>();
        final controller = DesktopStreamController();
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: source.stream,
          ),
        );

        // Split SOI: trailing 0xFF followed by 0xD8, and split EOI: trailing 0xFF followed by 0xD9
        source.add([0x10, 0x20, 0xFF]);
        source.add([0xD8, 0xAA, 0xBB, 0xFF]);
        source.add([0xD9]);
        await Future<void>.delayed(Duration.zero);

        expect(
          controller.latestFrame,
          equals([0xFF, 0xD8, 0xAA, 0xBB, 0xFF, 0xD9]),
        );
        expect(controller.fps, equals(1));

        // Minimal 4-byte frame split right between SOI and EOI, then split inside EOI
        source.add([0xFF, 0xD8]);
        source.add([0xFF]);
        source.add([0xD9]);
        await Future<void>.delayed(Duration.zero);

        expect(controller.latestFrame, equals([0xFF, 0xD8, 0xFF, 0xD9]));
        expect(controller.fps, equals(2));

        await controller.stop();
        await source.close();
        controller.dispose();
      },
    );

    test(
      'discards orphan bytes before, between, and after valid frames',
      () async {
        final source = StreamController<List<int>>();
        final controller = DesktopStreamController();
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: source.stream,
          ),
        );

        // Pure orphan chunks without SOI
        source.add([0x01, 0x02, 0x03, 0x04]);
        source.add([0xFF, 0x00, 0x05]);
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, isNull);
        expect(controller.fps, equals(0));

        // Valid frame surrounded by orphan bytes, ending with trailing 0xFF that starts next frame
        source.add([
          0x09,
          0x08,
          0xFF,
          0xD8,
          0x11,
          0xFF,
          0xD9,
          0x00,
          0x07,
          0xFF,
        ]);
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, equals([0xFF, 0xD8, 0x11, 0xFF, 0xD9]));
        expect(controller.fps, equals(1));

        source.add([0xD8, 0x22, 0xFF, 0xD9, 0x99, 0x88]);
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, equals([0xFF, 0xD8, 0x22, 0xFF, 0xD9]));
        expect(controller.fps, equals(2));

        await controller.stop();
        await source.close();
        controller.dispose();
      },
    );

    test(
      'discards oversized incomplete and complete frames above 16 MiB and recovers',
      () async {
        final source = StreamController<List<int>>();
        final controller = DesktopStreamController();
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: source.stream,
          ),
        );

        // 1) Incomplete frame exceeding 16 MiB without EOI is discarded
        final fillChunk = Uint8List(1024 * 1024)
          ..fillRange(0, 1024 * 1024, 0x42);
        source.add([0xFF, 0xD8]);
        for (var i = 0; i < 16; i++) {
          source.add(fillChunk);
        }
        source.add([0x42]); // pushes incomplete frame to 16 MiB + 3 bytes
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, isNull);
        expect(controller.fps, equals(0));

        // Stream recovers cleanly on the next valid frame
        source.add([0xFF, 0xD8, 0x33, 0xFF, 0xD9]);
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, equals([0xFF, 0xD8, 0x33, 0xFF, 0xD9]));
        expect(controller.fps, equals(1));

        // 2) Complete frame exceeding 16 MiB with EOI + trailing valid frame in same chunk
        source.add([0xFF, 0xD8]);
        for (var i = 0; i < 16; i++) {
          source.add(fillChunk);
        }
        source.add([0x42, 0xFF, 0xD9, 0xFF, 0xD8, 0x44, 0xFF, 0xD9]);
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, equals([0xFF, 0xD8, 0x44, 0xFF, 0xD9]));
        expect(controller.fps, equals(2));

        await controller.stop();
        await source.close();
        controller.dispose();
      },
    );

    test(
      'multi-frame burst notifies once per chunk and parser resets across start calls',
      () async {
        final firstSource = StreamController<List<int>>();
        final secondSource = StreamController<List<int>>();
        final controller = DesktopStreamController();
        var notifications = 0;

        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: firstSource.stream,
          ),
        );
        controller.addListener(() => notifications++);

        // 3 complete frames in a single chunk + start of an incomplete 4th frame
        firstSource.add([
          0xFF,
          0xD8,
          0x01,
          0xFF,
          0xD9,
          0xFF,
          0xD8,
          0x02,
          0xFF,
          0xD9,
          0xFF,
          0xD8,
          0x03,
          0xFF,
          0xD9,
          0xFF,
          0xD8,
          0x04,
        ]);
        await Future<void>.delayed(Duration.zero);

        expect(controller.latestFrame, equals([0xFF, 0xD8, 0x03, 0xFF, 0xD9]));
        expect(controller.fps, equals(3));
        expect(notifications, equals(1));

        // Restart stream: incomplete 4th frame from previous stream must not complete with new stream's EOI
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: secondSource.stream,
          ),
        );
        secondSource.add([0x05, 0xFF, 0xD9]);
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, isNull);
        expect(controller.fps, equals(0));

        secondSource.add([0xFF, 0xD8, 0x06, 0xFF, 0xD9]);
        await Future<void>.delayed(Duration.zero);
        expect(controller.latestFrame, equals([0xFF, 0xD8, 0x06, 0xFF, 0xD9]));
        expect(controller.fps, equals(1));

        await controller.stop();
        await firstSource.close();
        await secondSource.close();
        controller.dispose();
      },
    );
  });

  group('DesktopLiveStreamViewer Widget Tests', () {
    testWidgets('Renders live stream card with play button and quality menu', (
      tester,
    ) async {
      final controller = DesktopStreamController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DesktopLiveStreamViewer(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
            ),
          ),
        ),
      );

      expect(find.text('Tela ao Vivo'), findsOneWidget);
      expect(find.text('Assistir Tela ao Vivo'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.byIcon(Icons.tune), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets('Shows FPS badge and pause button when playing', (
      tester,
    ) async {
      final controller = DesktopStreamController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DesktopLiveStreamViewer(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
            ),
          ),
        ),
      );

      // Simula estado ativo com frame e 10 FPS
      controller.setStreamStateForTesting(
        isPlaying: true,
        frame: dummyJpeg,
        fps: 10,
      );
      await tester.pump();

      expect(find.text('Pausar Transmissão'), findsOneWidget);
      expect(find.byIcon(Icons.pause), findsOneWidget);
      expect(find.text('10 FPS'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets(
      'Tapping on fullscreen button navigates to DesktopFullScreenViewerPage',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();

        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DesktopLiveStreamViewer(
                controller: controller,
                baseUrl: 'http://192.168.1.100:5000',
                client: mockClient,
              ),
            ),
          ),
        );

        await tester.tap(find.byIcon(Icons.fullscreen));
        await tester.pumpAndSettle();

        expect(find.byType(DesktopFullScreenViewerPage), findsOneWidget);
        expect(find.byIcon(Icons.touch_app), findsWidgets);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Preview surface is non-focusable when paused, and when playing shows >= 3.0:1 focus ring and opens fullscreen on Enter and Space',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();
        final theme = buildAppTheme(const ThemeSettings(), Brightness.dark);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: DesktopLiveStreamViewer(
                controller: controller,
                baseUrl: 'http://192.168.1.100:5000',
                client: mockClient,
              ),
            ),
          ),
        );

        final surfaceFinder = find.byKey(
          const ValueKey('desktop_live_stream_preview_surface'),
        );
        expect(surfaceFinder, findsOneWidget);

        // When paused, AccessibleSurface is non-interactive (no FocusableActionDetector).
        expect(
          find.descendant(
            of: surfaceFinder,
            matching: find.byType(FocusableActionDetector),
          ),
          findsNothing,
        );

        // Start playing -> AccessibleSurface becomes focusable with localized semantic label.
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
        );
        await tester.pump();

        expect(
          find.descendant(
            of: surfaceFinder,
            matching: find.byType(FocusableActionDetector),
          ),
          findsOneWidget,
        );
        final sem = tester.getSemantics(surfaceFinder);
        expect(sem.flagsCollection.isButton, isTrue);
        expect(sem.label, contains('Abrir tela ao vivo em tela cheia'));

        // Focus via Tab traversal until the preview surface has focus.
        final previewFocus = Focus.of(
          tester.element(
            find
                .descendant(
                  of: surfaceFinder,
                  matching: find.byType(GestureDetector),
                )
                .first,
          ),
        );
        for (var i = 0; i < 10 && !previewFocus.hasFocus; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(previewFocus.hasFocus, isTrue);

        // Verify visible focus ring with >= 3.0:1 contrast ratio.
        final decoratedBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: surfaceFinder,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.position == DecorationPosition.foreground,
            ),
          ),
        );
        final decoration = decoratedBox.decoration as BoxDecoration;
        expect(decoration.border, isNotNull);
        final ringColor = (decoration.border! as Border).top.color;
        expect(
          AccessibleSurface.contrastRatio(
            ringColor,
            theme.scaffoldBackgroundColor,
          ),
          greaterThanOrEqualTo(3.0),
        );

        // Enter opens DesktopFullScreenViewerPage.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(DesktopFullScreenViewerPage), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        semantics.dispose();
      },
    );

    testWidgets('Preview surface opens fullscreen on Space when focused', (
      tester,
    ) async {
      final controller = DesktopStreamController();
      final mockClient = MockRemoteInputClient();
      controller.setStreamStateForTesting(
        isPlaying: true,
        frame: dummyJpeg,
        fps: 10,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
          home: Scaffold(
            body: DesktopLiveStreamViewer(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        ),
      );

      final surfaceFinder = find.byKey(
        const ValueKey('desktop_live_stream_preview_surface'),
      );
      final previewFocus = Focus.of(
        tester.element(
          find
              .descendant(
                of: surfaceFinder,
                matching: find.byType(GestureDetector),
              )
              .first,
        ),
      );
      for (var i = 0; i < 10 && !previewFocus.hasFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(previewFocus.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(DesktopFullScreenViewerPage), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  });

  group('DesktopFullScreenViewerPage Tap-to-Click Tests', () {
    testWidgets('Tapping on preview sends click with normalized coordinates', (
      tester,
    ) async {
      final controller = DesktopStreamController();
      final mockClient = MockRemoteInputClient();

      controller.setStreamStateForTesting(
        isPlaying: true,
        frame: dummyJpeg,
        fps: 10,
        aspectRatio: 1.0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DesktopFullScreenViewerPage(
            controller: controller,
            baseUrl: 'http://192.168.1.100:5000',
            client: mockClient,
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(mockClient.calls, contains('startRemoteInputSession'));

      // Toca no centro da tela
      final detector = find.byKey(
        const ValueKey('desktop_preview_gesture_detector'),
      );
      expect(detector, findsOneWidget);
      final center = tester.getCenter(detector);
      await tester.tapAt(center);
      await tester.pump();

      expect(mockClient.calls, contains('sendMouseClick'));
      expect(mockClient.clickCalls, isNotEmpty);
      final lastClick = mockClient.clickCalls.last;
      expect(lastClick['button'], equals('left'));
      expect(lastClick['normalizedX'], closeTo(0.5, 0.05));
      expect(lastClick['normalizedY'], closeTo(0.5, 0.05));

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets('Long press sends right click with normalized coordinates', (
      tester,
    ) async {
      final controller = DesktopStreamController();
      final mockClient = MockRemoteInputClient();

      controller.setStreamStateForTesting(
        isPlaying: true,
        frame: dummyJpeg,
        fps: 10,
        aspectRatio: 1.0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DesktopFullScreenViewerPage(
            controller: controller,
            baseUrl: 'http://192.168.1.100:5000',
            client: mockClient,
          ),
        ),
      );

      await tester.pumpAndSettle();

      final detector = find.byKey(
        const ValueKey('desktop_preview_gesture_detector'),
      );
      expect(detector, findsOneWidget);
      final center = tester.getCenter(detector);
      await tester.longPressAt(center);
      await tester.pump();

      expect(mockClient.calls, contains('sendMouseClick'));
      final lastClick = mockClient.clickCalls.last;
      expect(lastClick['button'], equals('right'));

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets(
      'Toggling mode switches between touch-to-click and zoom/pan without swapping viewer',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();

        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
          aspectRatio: 1.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );

        await tester.pumpAndSettle();
        final detector = find.byKey(
          const ValueKey('desktop_preview_gesture_detector'),
        );
        expect(detector, findsOneWidget);
        expect(find.byType(InteractiveViewer), findsNothing);

        // Alterna para modo Zoom/Navegação mantendo o mesmo viewer unificado
        await tester.tap(
          find.byKey(const ValueKey('desktop_mode_toggle_button')),
        );
        await tester.pumpAndSettle();

        expect(detector, findsOneWidget);
        expect(find.byType(InteractiveViewer), findsNothing);
        expect(find.byIcon(Icons.pan_tool_outlined), findsOneWidget);

        // Toques no modo Zoom/Navegação não disparam cliques remotos
        await tester.tapAt(tester.getCenter(detector));
        await tester.pump();
        expect(mockClient.clickCalls, isEmpty);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Pinch zoom in Direct Touch maps inverted tap coordinates and resets via 100% chip',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
          aspectRatio: 1.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final detector = find.byKey(
          const ValueKey('desktop_preview_gesture_detector'),
        );
        final rect = tester.getRect(detector);
        final center = rect.center;

        // Two-finger pinch out around center (two steps so scale exceeds 1.5x after breaking touch slop).
        final f1 = await tester.startGesture(
          center - const Offset(30, 0),
          pointer: 1,
        );
        final f2 = await tester.startGesture(
          center + const Offset(30, 0),
          pointer: 2,
        );
        await tester.pump();
        await f1.moveBy(const Offset(-30, 0));
        await f2.moveBy(const Offset(30, 0));
        await tester.pump();
        await f1.moveBy(const Offset(-30, 0));
        await f2.moveBy(const Offset(30, 0));
        await tester.pump();
        await f1.up();
        await f2.up();
        await tester.pumpAndSettle();

        // Pinch must not emit clicks, and zoom reset chip appears.
        expect(mockClient.clickCalls, isEmpty);
        final resetChip = find.byKey(const ValueKey('desktop_zoom_reset_chip'));
        expect(resetChip, findsOneWidget);

        final transformWidget = tester.widget<Transform>(
          find.byKey(const ValueKey('desktop_viewport_transform')),
        );
        final scale = transformWidget.transform.storage[0];
        expect(scale, greaterThan(1.5));

        // Tapping at top-left quadrant while zoomed around center maps closer to (0.5, 0.5)
        // than an unzoomed tap at the same screen offset.
        final tapPoint = Offset(
          rect.left + rect.width * 0.25,
          rect.top + rect.height * 0.25,
        );
        await tester.tapAt(tapPoint);
        await tester.pump(const Duration(milliseconds: 400));

        expect(mockClient.clickCalls, hasLength(1));
        expect(mockClient.clickCalls.last['normalizedX'], greaterThan(0.32));
        expect(mockClient.clickCalls.last['normalizedX'], lessThan(0.45));
        expect(mockClient.clickCalls.last['normalizedY'], greaterThan(0.32));
        expect(mockClient.clickCalls.last['normalizedY'], lessThan(0.45));

        // Tapping 100% chip resets transform to identity and disables the reset button.
        await tester.tap(resetChip);
        await tester.pumpAndSettle();
        expect(tester.widget<AccessibleSurface>(resetChip).onTap, isNull);

        final resetTransform = tester.widget<Transform>(
          find.byKey(const ValueKey('desktop_viewport_transform')),
        );
        expect(resetTransform.transform.storage[0], closeTo(1.0, 0.001));

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets('Container resize and aspectRatio change reset zoom to 1.0', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final controller = DesktopStreamController();
      final mockClient = MockRemoteInputClient();
      controller.setStreamStateForTesting(
        isPlaying: true,
        frame: dummyJpeg,
        fps: 10,
        aspectRatio: 1.0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DesktopFullScreenViewerPage(
            controller: controller,
            baseUrl: 'http://192.168.1.100:5000',
            client: mockClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> pinchZoomIn() async {
        final center = tester.getCenter(
          find.byKey(const ValueKey('desktop_preview_gesture_detector')),
        );
        final f1 = await tester.startGesture(
          center - const Offset(30, 0),
          pointer: 10,
        );
        final f2 = await tester.startGesture(
          center + const Offset(30, 0),
          pointer: 11,
        );
        await tester.pump();
        await f1.moveBy(const Offset(-30, 0));
        await f2.moveBy(const Offset(30, 0));
        await tester.pump();
        await f1.up();
        await f2.up();
        await tester.pumpAndSettle();
      }

      await pinchZoomIn();
      expect(
        tester
            .widget<AccessibleSurface>(
              find.byKey(const ValueKey('desktop_zoom_reset_chip')),
            )
            .onTap,
        isNotNull,
      );

      // Resize container -> resets zoom to 1.0.
      await tester.binding.setSurfaceSize(const Size(600, 300));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AccessibleSurface>(
              find.byKey(const ValueKey('desktop_zoom_reset_chip')),
            )
            .onTap,
        isNull,
      );
      expect(
        tester
            .widget<Transform>(
              find.byKey(const ValueKey('desktop_viewport_transform')),
            )
            .transform
            .storage[0],
        closeTo(1.0, 0.001),
      );

      // Zoom again, then change stream aspectRatio -> resets zoom to 1.0.
      await pinchZoomIn();
      expect(
        tester
            .widget<AccessibleSurface>(
              find.byKey(const ValueKey('desktop_zoom_reset_chip')),
            )
            .onTap,
        isNotNull,
      );

      controller.setStreamStateForTesting(aspectRatio: 16 / 9);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AccessibleSurface>(
              find.byKey(const ValueKey('desktop_zoom_reset_chip')),
            )
            .onTap,
        isNull,
      );
      expect(
        tester
            .widget<Transform>(
              find.byKey(const ValueKey('desktop_viewport_transform')),
            )
            .transform
            .storage[0],
        closeTo(1.0, 0.001),
      );

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets(
      'desktop_mode_toggle_button exposes hasToggledState and updates isToggled',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final controller = DesktopStreamController();
          final mockClient = MockRemoteInputClient();

          controller.setStreamStateForTesting(
            isPlaying: true,
            frame: dummyJpeg,
            fps: 10,
            aspectRatio: 1.0,
          );

          await tester.pumpWidget(
            MaterialApp(
              home: DesktopFullScreenViewerPage(
                controller: controller,
                baseUrl: 'http://192.168.1.100:5000',
                client: mockClient,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final modeButton = find.byKey(
            const ValueKey('desktop_mode_toggle_button'),
          );
          expect(
            tester.getSemantics(modeButton),
            matchesSemantics(
              hasToggledState: true,
              isToggled: true,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Toque-para-clicar ativo'),
            ),
          );

          await tester.tap(modeButton);
          await tester.pumpAndSettle();

          expect(
            tester.getSemantics(modeButton),
            matchesSemantics(
              hasToggledState: true,
              isToggled: false,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Zoom/Navegação ativo'),
            ),
          );

          await tester.pumpWidget(const SizedBox());
          controller.dispose();
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets('Shows lock message banner when remote input is locked', (
      tester,
    ) async {
      final controller = DesktopStreamController();
      final mockClient = MockRemoteInputClient()
        ..throwOnClick = true
        ..clickException = const RemoteInputLockedException(
          'Sessão bloqueada ou UAC.',
        );

      controller.setStreamStateForTesting(
        isPlaying: true,
        frame: dummyJpeg,
        fps: 10,
        aspectRatio: 1.0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DesktopFullScreenViewerPage(
            controller: controller,
            baseUrl: 'http://192.168.1.100:5000',
            client: mockClient,
          ),
        ),
      );

      await tester.pumpAndSettle();

      final detector = find.byKey(
        const ValueKey('desktop_preview_gesture_detector'),
      );
      expect(detector, findsOneWidget);
      final center = tester.getCenter(detector);
      await tester.tapAt(center);
      await tester.pumpAndSettle();

      expect(find.text('Sessão bloqueada ou UAC.'), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets(
      'Exiting DesktopFullScreenViewerPage stops controller stream and ends session',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();

        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(controller.isPlaying, isTrue);

        // Destrói o widget da página (simulando pop/saída da tela)
        await tester.pumpWidget(const SizedBox());

        expect(controller.isPlaying, isFalse);
        expect(mockClient.calls, contains('endRemoteInputSession'));
        controller.dispose();
      },
    );
  });

  group('DesktopFullScreenViewerPage Inline Keyboard Panel Tests', () {
    testWidgets(
      'Keyboard toggle exposes toggled semantics, opens Live mode, hides touch hint, and omits clipboard buttons',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.binding.setSurfaceSize(const Size(400, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final controller = DesktopStreamController();
          final mockClient = MockRemoteInputClient();
          controller.setStreamStateForTesting(
            isPlaying: true,
            frame: dummyJpeg,
            fps: 10,
            aspectRatio: 16 / 9,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: DesktopFullScreenViewerPage(
                controller: controller,
                baseUrl: 'http://192.168.1.100:5000',
                client: mockClient,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final keyboardButton = find.byKey(
            const ValueKey('desktop_keyboard_toggle_button'),
          );
          expect(keyboardButton, findsOneWidget);
          expect(
            find.text(tr('Toque: Clique esquerdo | Toque longo: Direito')),
            findsOneWidget,
          );
          expect(find.byType(TrackpadKeyboardPanel), findsNothing);

          expect(
            tester.getSemantics(keyboardButton),
            matchesSemantics(
              hasToggledState: true,
              isToggled: false,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Alternar Teclado'),
            ),
          );

          await tester.tap(keyboardButton);
          await tester.pumpAndSettle();

          expect(find.byType(TrackpadKeyboardPanel), findsOneWidget);
          expect(find.byKey(const Key('live-text-input')), findsOneWidget);
          expect(
            find.text(tr('Toque: Clique esquerdo | Toque longo: Direito')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('trackpad-send-clipboard-button')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('trackpad-pull-clipboard-button')),
            findsNothing,
          );
          expect(
            tester.getSemantics(keyboardButton),
            matchesSemantics(
              hasToggledState: true,
              isToggled: true,
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: tr('Alternar Teclado'),
            ),
          );

          await tester.pumpWidget(const SizedBox());
          controller.dispose();
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'Live mode streams text, Backspace, Enter, sticky modifier combos, and shortcut chips in FIFO order',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
          aspectRatio: 16 / 9,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('desktop_keyboard_toggle_button')),
        );
        await tester.pumpAndSettle();

        final liveInput = find.byKey(const Key('live-text-input'));
        expect(liveInput, findsOneWidget);

        // Type printable text in Live mode
        await tester.enterText(
          liveInput,
          '${TrackpadKeyboardController.liveSentinel}hi',
        );
        await tester.pump();

        // Backspace (clearing sentinel)
        await tester.enterText(liveInput, '');
        await tester.pump();

        // Enter via IME submit action
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await tester.pump();

        // Sticky modifier Ctrl + 'c' -> Ctrl+c
        await tester.tap(find.byKey(const Key('modifier-Ctrl')));
        await tester.pump();
        await tester.enterText(
          liveInput,
          '${TrackpadKeyboardController.liveSentinel}c',
        );
        await tester.pump();

        // Shortcut chip Alt+Tab
        final altTabChip = find.byKey(const Key('shortcut-Alt+Tab'));
        await tester.ensureVisible(altTabChip);
        await tester.tap(altTabChip);
        await tester.pump();

        // Function key F5
        final f5Chip = find.byKey(const Key('shortcut-F5'));
        await tester.ensureVisible(f5Chip);
        await tester.tap(f5Chip);
        await tester.pumpAndSettle();

        expect(
          mockClient.inputEvents,
          equals([
            'text:hi',
            'key:Backspace',
            'key:Enter',
            'key:Ctrl+c',
            'key:Alt+Tab',
            'key:F5',
          ]),
        );

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Compose mode edits and sends text up to 500 chars and clears input',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
          aspectRatio: 16 / 9,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('desktop_keyboard_toggle_button')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('keyboard-mode-compose')));
        await tester.pumpAndSettle();

        final composeInput = find.byKey(const Key('remote-text-input'));
        expect(composeInput, findsOneWidget);

        const payload = 'https://example.com/search?q=command';
        await tester.enterText(composeInput, payload);
        await tester.pump();

        await tester.tap(find.byKey(const Key('send-text-button')));
        await tester.pumpAndSettle();

        expect(mockClient.inputEvents, equals(['text:$payload']));
        final textField = tester.widget<TextField>(composeInput);
        expect(textField.controller?.text, isEmpty);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Adaptive portrait bottom dock (<=45% height) and landscape side dock (<=360px width) preserve accurate tap mapping',
      (tester) async {
        // 1. Portrait layout (400x800)
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
          aspectRatio: 1.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('desktop_keyboard_toggle_button')),
        );
        await tester.pumpAndSettle();

        final bottomDock = find.byKey(
          const ValueKey('desktop_keyboard_bottom_dock'),
        );
        expect(bottomDock, findsOneWidget);
        expect(
          find.byKey(const ValueKey('desktop_keyboard_side_dock')),
          findsNothing,
        );
        final bottomRect = tester.getRect(bottomDock);
        expect(bottomRect.height, lessThanOrEqualTo(800 * 0.45 + 0.1));

        final detector = find.byKey(
          const ValueKey('desktop_preview_gesture_detector'),
        );
        final portraitVideoRect = tester.getRect(detector);
        expect(portraitVideoRect.bottom, closeTo(bottomRect.top, 1.0));

        await tester.tapAt(portraitVideoRect.center);
        await tester.pump(const Duration(milliseconds: 400));
        expect(mockClient.clickCalls, hasLength(1));
        expect(mockClient.clickCalls.last['normalizedX'], closeTo(0.5, 0.02));
        expect(mockClient.clickCalls.last['normalizedY'], closeTo(0.5, 0.02));

        // 2. Landscape / wide layout (900x450)
        await tester.binding.setSurfaceSize(const Size(900, 450));
        await tester.pumpAndSettle();

        final sideDock = find.byKey(
          const ValueKey('desktop_keyboard_side_dock'),
        );
        expect(sideDock, findsOneWidget);
        expect(bottomDock, findsNothing);
        final sideRect = tester.getRect(sideDock);
        expect(sideRect.width, lessThanOrEqualTo(360.0 + 0.1));

        final landscapeVideoRect = tester.getRect(detector);
        expect(landscapeVideoRect.right, closeTo(sideRect.left, 1.0));

        await tester.tapAt(landscapeVideoRect.center);
        await tester.pump(const Duration(milliseconds: 400));
        expect(mockClient.clickCalls, hasLength(2));
        expect(mockClient.clickCalls.last['normalizedX'], closeTo(0.5, 0.02));
        expect(mockClient.clickCalls.last['normalizedY'], closeTo(0.5, 0.02));

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Opening keyboard panel in Zoom/Pan mode starts remote input session and sends keys',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient()
          ..throwOnStart = true
          ..startException = const RemoteInputLockedException(
            'Temporarily locked',
          );
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
          aspectRatio: 16 / 9,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initial session start failed; switch to Zoom/Pan mode.
        expect(
          mockClient.calls.where((c) => c == 'startRemoteInputSession').length,
          1,
        );
        await tester.tap(
          find.byKey(const ValueKey('desktop_mode_toggle_button')),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.pan_tool_outlined), findsOneWidget);

        // Allow session start now and open keyboard panel while in Zoom/Pan mode.
        mockClient.throwOnStart = false;
        await tester.tap(
          find.byKey(const ValueKey('desktop_keyboard_toggle_button')),
        );
        await tester.pumpAndSettle();

        expect(
          mockClient.calls.where((c) => c == 'startRemoteInputSession').length,
          2,
        );

        final escChip = find.byKey(const Key('shortcut-Esc'));
        await tester.ensureVisible(escChip);
        await tester.tap(escChip);
        await tester.pumpAndSettle();

        expect(mockClient.inputEvents, equals(['key:Esc']));
        expect(find.text('Temporarily locked'), findsNothing);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Surfaces keyboard dispatch exceptions in fullscreen status banner',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
          aspectRatio: 16 / 9,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('desktop_keyboard_toggle_button')),
        );
        await tester.pumpAndSettle();

        final cases = <(Exception, String)>[
          (
            const RemoteInputLockedException('Sessão bloqueada no teclado.'),
            'Sessão bloqueada no teclado.',
          ),
          (
            const RemoteInputForbiddenException('Sem permissão de teclado.'),
            'Sem permissão de teclado.',
          ),
          (
            const RemoteInputConflictException('Outro dispositivo ativo.'),
            'Outro dispositivo ativo.',
          ),
          (
            const RemoteInputSessionExpiredException('Sessão expirada.'),
            'Sessão expirada.',
          ),
        ];

        final escChip = find.byKey(const Key('shortcut-Esc'));
        for (final (exception, expectedText) in cases) {
          mockClient
            ..throwOnKey = true
            ..keyException = exception;
          await tester.ensureVisible(escChip);
          await tester.tap(escChip);
          await tester.pumpAndSettle();
          expect(find.text(expectedText), findsOneWidget);
        }

        // After session expired, next key restarts session and clears banner.
        mockClient.throwOnKey = false;
        await tester.tap(escChip);
        await tester.pumpAndSettle();
        expect(find.text('Sessão expirada.'), findsNothing);
        expect(mockClient.inputEvents, contains('key:Esc'));

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Closing keyboard panel clears modifiers, resets queued keys, unfocuses input, and restores touch hint',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = DesktopStreamController();
        final gate = Completer<void>();
        final mockClient = MockRemoteInputClient()..keyGate = gate;
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 10,
          aspectRatio: 16 / 9,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final keyboardButton = find.byKey(
          const ValueKey('desktop_keyboard_toggle_button'),
        );
        await tester.tap(keyboardButton);
        await tester.pumpAndSettle();

        // Select sticky modifier Ctrl
        await tester.tap(find.byKey(const Key('modifier-Ctrl')));
        await tester.pump();
        expect(
          tester
              .widget<FilterChip>(find.byKey(const Key('modifier-Ctrl')))
              .selected,
          isTrue,
        );

        // Enqueue two keys while first is held in flight
        await tester.tap(find.byKey(const Key('shortcut-Esc')));
        await tester.tap(find.byKey(const Key('shortcut-Tab')));
        await tester.pump();

        // Re-select Ctrl before closing
        await tester.tap(find.byKey(const Key('modifier-Ctrl')));
        await tester.pump();

        // Close panel -> resets queue, clears modifiers, unfocuses, restores touch hint
        await tester.tap(keyboardButton);
        await tester.pumpAndSettle();

        expect(find.byType(TrackpadKeyboardPanel), findsNothing);
        expect(
          find.text(tr('Toque: Clique esquerdo | Toque longo: Direito')),
          findsOneWidget,
        );

        // Release in-flight gate; queued Tab must not be sent after reset
        gate.complete();
        await tester.pumpAndSettle();
        expect(mockClient.inputEvents, isNot(contains('key:Tab')));

        // Reopen panel -> modifier Ctrl must be cleared
        await tester.tap(keyboardButton);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilterChip>(find.byKey(const Key('modifier-Ctrl')))
              .selected,
          isFalse,
        );

        // Leaving fullscreen while panel is open disposes cleanly
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  });

  group('Scoped Notifiers, Single-Flight Decode, and RawImage Rendering', () {
    Future<ui.Image> createTestImage({int width = 16, int height = 9}) async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        ui.Paint()..color = const ui.Color(0xFF00AAFF),
      );
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(width, height);
      } finally {
        picture.dispose();
      }
    }

    const multiDisplays = [
      DisplayInfo(
        id: 'DISPLAY1',
        index: 1,
        name: 'Monitor 1',
        isPrimary: true,
        x: 0,
        y: 0,
        width: 1920,
        height: 1080,
      ),
      DisplayInfo(
        id: 'DISPLAY2',
        index: 2,
        name: 'Monitor 2',
        isPrimary: false,
        x: 1920,
        y: 0,
        width: 2560,
        height: 1440,
      ),
    ];

    test('PcOverviewController enables decodePreview on streamController', () {
      final overviewController = PcOverviewController();
      addTearDown(overviewController.dispose);

      expect(overviewController.streamController.decodePreview, isTrue);
    });

    test(
      'burst frames coalesce to a single in-flight decode in _decodeLatest',
      () async {
        final source = StreamController<List<int>>();
        var activeDecodes = 0;
        var maxConcurrentDecodes = 0;
        final decodedPayloads = <int>[];
        final pendingCompleters = <Completer<ui.Image>>[];

        final controller = DesktopStreamController(
          initialPreset: StreamQualityPreset.fluid,
          decodePreview: true,
          frameDecoderForTesting: (bytes) {
            activeDecodes++;
            if (activeDecodes > maxConcurrentDecodes) {
              maxConcurrentDecodes = activeDecodes;
            }
            // Payload marker byte sits at index 2 (after SOI 0xFF 0xD8).
            decodedPayloads.add(bytes[2]);
            final completer = Completer<ui.Image>();
            pendingCompleters.add(completer);
            return completer.future.whenComplete(() {
              activeDecodes--;
            });
          },
        );
        addTearDown(() async {
          await source.close();
          controller.dispose();
        });

        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: source.stream,
          ),
        );

        // Push first frame -> starts decode #1 and holds it in flight.
        source.add([0xFF, 0xD8, 0x01, 0xFF, 0xD9]);
        await Future<void>.delayed(Duration.zero);
        expect(pendingCompleters, hasLength(1));
        expect(maxConcurrentDecodes, 1);

        // Push burst of frames 2, 3, 4, 5 while decode #1 is still in flight.
        source.add([0xFF, 0xD8, 0x02, 0xFF, 0xD9]);
        source.add([0xFF, 0xD8, 0x03, 0xFF, 0xD9]);
        source.add([0xFF, 0xD8, 0x04, 0xFF, 0xD9]);
        source.add([0xFF, 0xD8, 0x05, 0xFF, 0xD9]);
        await Future<void>.delayed(Duration.zero);

        // Still only 1 decode in flight; intermediate frames have not started decodes.
        expect(pendingCompleters, hasLength(1));
        expect(maxConcurrentDecodes, 1);
        expect(decodedPayloads, [0x01]);

        // Complete decode #1 -> _decodeLatest must jump straight to newest frame 0x05.
        final img1 = await createTestImage();
        pendingCompleters.first.complete(img1);
        await Future<void>.delayed(Duration.zero);

        expect(pendingCompleters, hasLength(2));
        expect(maxConcurrentDecodes, 1);
        expect(decodedPayloads, [0x01, 0x05]);

        // Complete decode #2 -> no further decodes scheduled.
        final img2 = await createTestImage();
        pendingCompleters.last.complete(img2);
        await Future<void>.delayed(Duration.zero);

        expect(pendingCompleters, hasLength(2));
        expect(maxConcurrentDecodes, 1);
        expect(controller.previewImage, same(img2));

        await controller.stop();
      },
    );

    test(
      'scoped listenables isolate steady-state frame updates from controlStateListenable',
      () async {
        final controller = DesktopStreamController(decodePreview: true);
        addTearDown(controller.dispose);

        var controlNotifications = 0;
        var frameNotifications = 0;
        var previewNotifications = 0;
        var fpsNotifications = 0;

        controller.controlStateListenable.addListener(
          () => controlNotifications++,
        );
        controller.frameListenable.addListener(() => frameNotifications++);
        controller.previewImageListenable.addListener(
          () => previewNotifications++,
        );
        controller.fpsListenable.addListener(() => fpsNotifications++);

        // Initial transition: idle -> playing with first frame.
        final img1 = await createTestImage();
        controller.setStreamStateForTesting(
          isPlaying: true,
          previewImage: img1,
          fps: 20,
        );
        expect(controlNotifications, 1);
        expect(frameNotifications, 1);
        expect(previewNotifications, 1);
        expect(fpsNotifications, 1);

        // Steady-state frames with constant FPS: controlState and FPS must not fire.
        for (var i = 0; i < 5; i++) {
          final nextImg = await createTestImage();
          controller.setStreamStateForTesting(
            isPlaying: true,
            previewImage: nextImg,
            fps: 20,
          );
        }
        expect(controlNotifications, 1);
        expect(fpsNotifications, 1);
        expect(frameNotifications, 6);
        expect(previewNotifications, 6);

        // Low-frequency control state change fires controlStateListenable.
        controller.setPreset(StreamQualityPreset.fluid);
        expect(controlNotifications, 2);
      },
    );

    testWidgets(
      'DesktopLiveStreamViewer renders RawImage inside RepaintBoundary, calls markRendered, and keeps semantic label',
      (tester) async {
        final semantics = tester.ensureSemantics();

        final controller = DesktopStreamController(decodePreview: true);
        final image = await tester.runAsync(() => createTestImage());
        controller.setStreamStateForTesting(
          isPlaying: true,
          previewImage: image,
          fps: 20,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DesktopLiveStreamViewer(
                controller: controller,
                baseUrl: 'http://192.168.1.100:5000',
              ),
            ),
          ),
        );
        await tester.pump();

        final rawImageFinder = find.byType(RawImage);
        expect(rawImageFinder, findsOneWidget);
        expect(
          find.ancestor(
            of: rawImageFinder,
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );
        expect(find.byType(AccessibleImage), findsNothing);
        expect(controller.renderedFps, 1);

        final semNode = tester.getSemantics(rawImageFinder);
        expect(
          semNode.label,
          contains(tr('Transmissão ao vivo da tela do PC')),
        );

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        semantics.dispose();
      },
    );

    testWidgets(
      'DesktopFullScreenViewerPage renders RawImage inside RepaintBoundary, calls markRendered, and keeps semantic label',
      (tester) async {
        final semantics = tester.ensureSemantics();

        final controller = DesktopStreamController(decodePreview: true);
        final image = await tester.runAsync(() => createTestImage());
        controller.setStreamStateForTesting(
          isPlaying: true,
          previewImage: image,
          fps: 20,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
            ),
          ),
        );
        await tester.pump();

        final rawImageFinder = find.byType(RawImage);
        expect(rawImageFinder, findsOneWidget);
        expect(
          find.ancestor(
            of: rawImageFinder,
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );
        expect(find.byType(AccessibleImage), findsNothing);
        expect(controller.renderedFps, 1);

        final semNode = tester.getSemantics(rawImageFinder);
        expect(
          semNode.label,
          contains(tr('Transmissão ao vivo da tela do PC')),
        );

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        semantics.dispose();
      },
    );

    testWidgets(
      'DesktopLiveStreamViewer produces zero control rebuilds across 20 steady-state frames',
      (tester) async {
        final controller = DesktopStreamController(decodePreview: true);
        controller.setDisplays(multiDisplays);
        final initialImg = await tester.runAsync(() => createTestImage());
        controller.setStreamStateForTesting(
          isPlaying: true,
          previewImage: initialImg,
          fps: 20,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DesktopLiveStreamViewer(
                controller: controller,
                baseUrl: 'http://192.168.1.100:5000',
              ),
            ),
          ),
        );
        await tester.pump();

        final rebuiltTypes = <Type, int>{};
        final previousHook = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
          final type = e.widget.runtimeType;
          rebuiltTypes[type] = (rebuiltTypes[type] ?? 0) + 1;
          previousHook?.call(e, builtOnce);
        };
        addTearDown(() => debugOnRebuildDirtyWidget = previousHook);

        for (var i = 0; i < 20; i++) {
          final nextImg = await tester.runAsync(() => createTestImage());
          controller.setStreamStateForTesting(
            isPlaying: true,
            previewImage: nextImg,
            fps: 20,
          );
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(rebuiltTypes[Card], isNull);
        expect(rebuiltTypes[PopupMenuButton<DisplayInfo>], isNull);
        expect(rebuiltTypes[PopupMenuButton<StreamQualityPreset>], isNull);
        expect(rebuiltTypes[ElevatedButton], isNull);
        expect(rebuiltTypes[IconButton], isNull);
        expect(rebuiltTypes[AccessibleSurface], isNull);
        expect(rebuiltTypes[Text], isNull);
        expect(rebuiltTypes[ValueListenableBuilder<DesktopStreamFrame>], 20);
        expect(controller.renderedFps, 21);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'DesktopFullScreenViewerPage produces zero control rebuilds across 20 steady-state frames',
      (tester) async {
        final controller = DesktopStreamController(decodePreview: true);
        controller.setDisplays(multiDisplays);
        final initialImg = await tester.runAsync(() => createTestImage());
        controller.setStreamStateForTesting(
          isPlaying: true,
          previewImage: initialImg,
          fps: 20,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
            ),
          ),
        );
        await tester.pump();

        final rebuiltTypes = <Type, int>{};
        final previousHook = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
          final type = e.widget.runtimeType;
          rebuiltTypes[type] = (rebuiltTypes[type] ?? 0) + 1;
          previousHook?.call(e, builtOnce);
        };
        addTearDown(() => debugOnRebuildDirtyWidget = previousHook);

        for (var i = 0; i < 20; i++) {
          final nextImg = await tester.runAsync(() => createTestImage());
          controller.setStreamStateForTesting(
            isPlaying: true,
            previewImage: nextImg,
            fps: 20,
          );
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(rebuiltTypes[PopupMenuButton<DisplayInfo>], isNull);
        expect(rebuiltTypes[PopupMenuButton<StreamQualityPreset>], isNull);
        expect(rebuiltTypes[AccessibleIconButton], isNull);
        expect(rebuiltTypes[IconButton], isNull);
        expect(rebuiltTypes[GestureDetector], isNull);
        expect(rebuiltTypes[Text], isNull);
        expect(rebuiltTypes[ValueListenableBuilder<DesktopStreamFrame>], 20);
        expect(controller.renderedFps, 21);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  });

  group('Responsive Live Screen Header & Zoom Reset Chip Touch Targets', () {
    const twoDisplays = [
      DisplayInfo(
        id: 'DISPLAY1',
        name: 'Monitor 1',
        index: 1,
        isPrimary: true,
        width: 1920,
        height: 1080,
      ),
      DisplayInfo(
        id: 'DISPLAY2',
        name: 'Monitor 2',
        index: 2,
        isPrimary: false,
        width: 2560,
        height: 1440,
      ),
    ];

    for (final width in [320.0, 360.0]) {
      testWidgets(
        'DesktopLiveStreamViewer uses two-row header with zero overflow at ${width.toInt()}px during multi-monitor streaming',
        (tester) async {
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.binding.setSurfaceSize(Size(width, 800));

          final controller = DesktopStreamController();
          addTearDown(controller.dispose);
          controller.setDisplays(twoDisplays);
          controller.setStreamStateForTesting(isPlaying: true, fps: 30);

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    DesktopLiveStreamViewer(
                      controller: controller,
                      baseUrl: 'http://192.168.1.100:5000',
                      displays: twoDisplays,
                      selectedDisplayId: 'DISPLAY1',
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();

          expect(tester.takeException(), isNull);

          final titleRect = tester.getRect(find.text('Tela ao Vivo'));
          final fullscreenRect = tester.getRect(
            find.byTooltip('Tela Cheia com Toque'),
          );
          final fpsRect = tester.getRect(find.text('30 FPS'));
          final displaySelectorRect = tester.getRect(
            find.byKey(const Key('live-stream-display-selector')),
          );
          final qualityRect = tester.getRect(
            find.byTooltip('Qualidade do Stream'),
          );

          // Row 1 holds title and fullscreen button on the same horizontal band.
          expect(
            (titleRect.center.dy - fullscreenRect.center.dy).abs(),
            lessThan(20),
          );
          // Row 2 holds FPS badge, display selector, and quality menu below Row 1.
          expect(fpsRect.top, greaterThanOrEqualTo(titleRect.bottom));
          expect(
            displaySelectorRect.top,
            greaterThanOrEqualTo(titleRect.bottom),
          );
          expect(qualityRect.top, greaterThanOrEqualTo(titleRect.bottom));
          expect(
            (fpsRect.center.dy - qualityRect.center.dy).abs(),
            lessThan(20),
          );
        },
      );
    }

    testWidgets(
      'DesktopLiveStreamViewer preserves single-row header when available card width >= 360dp',
      (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(const Size(500, 800));

        final controller = DesktopStreamController();
        addTearDown(controller.dispose);
        controller.setDisplays(twoDisplays);
        controller.setStreamStateForTesting(isPlaying: true, fps: 30);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  DesktopLiveStreamViewer(
                    controller: controller,
                    baseUrl: 'http://192.168.1.100:5000',
                    displays: twoDisplays,
                    selectedDisplayId: 'DISPLAY1',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);

        final titleRect = tester.getRect(find.text('Tela ao Vivo'));
        final fpsRect = tester.getRect(find.text('30 FPS'));
        final qualityRect = tester.getRect(
          find.byTooltip('Qualidade do Stream'),
        );
        final fullscreenRect = tester.getRect(
          find.byTooltip('Tela Cheia com Toque'),
        );

        expect((titleRect.center.dy - fpsRect.center.dy).abs(), lessThan(20));
        expect(
          (titleRect.center.dy - qualityRect.center.dy).abs(),
          lessThan(20),
        );
        expect(
          (titleRect.center.dy - fullscreenRect.center.dy).abs(),
          lessThan(20),
        );
      },
    );
  });

  group('Fullscreen Audio Toggle & Stream Diagnostics HUD', () {
    test(
      'DesktopStreamStats computes resolution, rolling bitrate, frame interval, rendered FPS, and resets on stop',
      () async {
        final source = StreamController<List<int>>();
        final controller = DesktopStreamController();
        final emittedStats = <DesktopStreamStats>[];
        void listener() => emittedStats.add(controller.stats);
        controller.statsListenable.addListener(listener);

        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: source.stream,
          ),
        );

        expect(controller.stats, equals(const DesktopStreamStats()));

        source.add(dummyJpeg);
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(controller.stats.fps, equals(1));
        expect(controller.stats.receivedFps, equals(1));
        expect(controller.stats.width, equals(1));
        expect(controller.stats.height, equals(1));
        expect(controller.stats.hasResolution, isTrue);
        expect(controller.stats.resolutionLabel, equals('1x1'));
        expect(
          controller.stats.bitrateKbps,
          equals((dummyJpeg.length * 8) ~/ 1000),
        );
        expect(controller.stats.frameIntervalMs, equals(0));
        expect(controller.stats.transport, equals('MJPEG'));

        source.add(dummyJpeg);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(controller.stats.fps, equals(2));
        expect(
          controller.stats.bitrateKbps,
          equals((dummyJpeg.length * 2 * 8) ~/ 1000),
        );
        expect(controller.stats.frameIntervalMs, greaterThanOrEqualTo(15));
        expect(emittedStats, isNotEmpty);

        await controller.stop();
        expect(controller.stats, equals(const DesktopStreamStats()));
        expect(controller.stats.hasResolution, isFalse);

        controller.statsListenable.removeListener(listener);
        await source.close();
        controller.dispose();
      },
    );

    test(
      'DesktopStreamStats records decoded preview dimensions and updates renderedFps via markRendered',
      () async {
        final source = StreamController<List<int>>();
        final controller = DesktopStreamController(decodePreview: true);
        await controller.start(
          baseUrl: 'http://127.0.0.1:5000',
          clientOverride: MockStreamHttpClient(
            statusCode: 200,
            responseStream: source.stream,
          ),
        );

        source.add(dummyJpeg);
        for (var i = 0; i < 20 && controller.previewImage == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        final decoded = controller.previewImage;
        expect(decoded, isNotNull);
        expect(controller.stats.width, equals(decoded!.width));
        expect(controller.stats.height, equals(decoded.height));
        expect(controller.stats.renderedFps, equals(0));

        controller.markRendered(decoded);
        expect(controller.stats.renderedFps, equals(1));

        await controller.stop();
        expect(controller.stats, equals(const DesktopStreamStats()));
        await source.close();
        controller.dispose();
      },
    );

    testWidgets(
      'Fullscreen audio button toggles PC audio while playing and hides when stopped',
      (tester) async {
        const audioChannel = MethodChannel('command/pc_audio_stream');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audioChannel, (_) async => null);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(audioChannel, null);
        });

        final controller = DesktopStreamController(
          audioSupportedForTesting: true,
        );
        final mockClient = MockRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              apiKey: 'secret-key',
              client: mockClient,
            ),
          ),
        );
        await tester.pump();

        final audioButton = find.byKey(
          const ValueKey('desktop_fullscreen_audio_toggle_button'),
        );
        expect(audioButton, findsOneWidget);
        expect(find.byIcon(Icons.volume_off), findsOneWidget);
        expect(controller.audioEnabled, isFalse);

        await tester.tap(audioButton);
        await tester.pump();

        expect(controller.audioEnabled, isTrue);

        await controller.handleAudioMethodCall(
          const MethodCall('onAudioConnected'),
        );
        await tester.pump();
        expect(find.byIcon(Icons.volume_up), findsOneWidget);

        await tester.tap(audioButton);
        await tester.pump();

        expect(controller.audioEnabled, isFalse);
        expect(find.byIcon(Icons.volume_off), findsOneWidget);

        await controller.stop();
        await tester.pump();

        expect(audioButton, findsNothing);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Tapping FPS badge toggles diagnostics HUD with live metrics and placeholder dash when unknown',
      (tester) async {
        final controller = DesktopStreamController(
          initialPreset: StreamQualityPreset.high,
        );
        controller.setStreamStateForTesting(isPlaying: true, fps: 0);

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
            ),
          ),
        );
        await tester.pump();

        final statsToggle = find.byKey(
          const ValueKey('desktop_stats_toggle_button'),
        );
        final statsOverlay = find.byKey(
          const ValueKey('desktop_stream_diagnostics_hud'),
        );

        expect(statsToggle, findsOneWidget);
        expect(statsOverlay, findsNothing);

        // Open diagnostics HUD before any frame arrives -> shows unknown resolution dash.
        await tester.tap(statsToggle);
        await tester.pump();

        expect(statsOverlay, findsOneWidget);
        expect(find.text('MJPEG · —'), findsOneWidget);
        expect(find.text('FPS: 0 rx / 0 ren'), findsOneWidget);

        // Publish live metrics.
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
          renderedFps: 14,
          bitrateKbps: 1500,
          frameIntervalMs: 66,
        );
        await tester.pump();

        expect(find.text('MJPEG · 1x1'), findsOneWidget);
        expect(find.text('FPS: 15 rx / 14 ren'), findsOneWidget);
        expect(find.textContaining('1.5 Mbps · 66 ms'), findsOneWidget);

        // Close diagnostics HUD by tapping FPS pill again.
        await tester.tap(statsToggle);
        await tester.pump();

        expect(statsOverlay, findsNothing);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    testWidgets(
      'Diagnostics HUD uses IgnorePointer for gesture passthrough and shifts below status banner when visible',
      (tester) async {
        final controller = DesktopStreamController();
        final mockClient = MockRemoteInputClient();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 12,
          bitrateKbps: 640,
          frameIntervalMs: 83,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              client: mockClient,
            ),
          ),
        );
        await tester.pump();

        // Open diagnostics HUD via FPS badge.
        await tester.tap(
          find.byKey(const ValueKey('desktop_stats_toggle_button')),
        );
        await tester.pump();

        final overlayFinder = find.byKey(
          const ValueKey('desktop_stream_diagnostics_hud'),
        );
        expect(overlayFinder, findsOneWidget);

        // Tapping directly over the HUD passes through to the video canvas.
        final overlayRect = tester.getRect(overlayFinder);
        await tester.tapAt(overlayRect.center);
        await tester.pump();

        expect(mockClient.clickCalls, isNotEmpty);

        // Trigger a status banner (remote input locked) and verify HUD shifts below it.
        mockClient.throwOnClick = true;
        mockClient.clickException = const RemoteInputLockedException(
          'Controle remoto bloqueado no PC.',
        );
        await tester.tapAt(overlayRect.center);
        await tester.pump();

        final bannerFinder = find.byType(DesktopFullScreenStatusBanner);
        expect(bannerFinder, findsOneWidget);

        final bannerRect = tester.getRect(bannerFinder);
        final shiftedOverlayRect = tester.getRect(overlayFinder);
        expect(shiftedOverlayRect.top, greaterThanOrEqualTo(bannerRect.bottom));

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );

    test(
      'MJPEG stream URL includes showCursor=true by default and showCursor=false when toggled',
      () async {
        final controller = DesktopStreamController(preferH264: false);
        final streamController1 = StreamController<List<int>>.broadcast();
        final httpClient1 = MockStreamHttpClient(
          responseStream: streamController1.stream,
        );

        expect(controller.showCursor, isTrue);
        await controller.start(
          baseUrl: 'http://192.168.1.100:5000',
          apiKey: 'secret',
          clientOverride: httpClient1,
        );
        expect(
          httpClient1.requestedUris.last.queryParameters['showCursor'],
          'true',
        );
        await controller.stop();
        await streamController1.close();

        controller.setShowCursor(false);
        expect(controller.showCursor, isFalse);

        final streamController2 = StreamController<List<int>>.broadcast();
        final httpClient2 = MockStreamHttpClient(
          responseStream: streamController2.stream,
        );
        await controller.start(
          baseUrl: 'http://192.168.1.100:5000',
          apiKey: 'secret',
          clientOverride: httpClient2,
        );
        expect(
          httpClient2.requestedUris.last.queryParameters['showCursor'],
          'false',
        );
        await controller.stop();
        await streamController2.close();
        controller.dispose();
      },
    );

    testWidgets(
      'Cursor toggle button toggles showCursor in DesktopFullScreenViewerPage',
      (tester) async {
        final controller = DesktopStreamController(preferH264: false);
        final mockClient = MockRemoteInputClient();

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'http://192.168.1.100:5000',
              apiKey: 'secret',
              client: mockClient,
            ),
          ),
        );
        await tester.pump();

        final cursorButton = find.byKey(
          const ValueKey('desktop_cursor_toggle_button'),
        );
        expect(cursorButton, findsOneWidget);
        expect(controller.showCursor, isTrue);

        await tester.ensureVisible(cursorButton);
        await tester.tap(cursorButton);
        await tester.pump();
        expect(controller.showCursor, isFalse);

        await tester.tap(cursorButton);
        await tester.pump();
        expect(controller.showCursor, isTrue);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  });

  group('PC Audio Callbacks, Platform Gating, and Fullscreen Controls', () {
    const audioChannel = MethodChannel('command/pc_audio_stream');

    Future<void> dispatchNativeAudioCallback(
      String method, [
      Object? arguments,
    ]) async {
      const codec = StandardMethodCodec();
      final message = codec.encodeMethodCall(MethodCall(method, arguments));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(audioChannel.name, message, (_) {});
    }

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(audioChannel, null);
    });

    test(
      'supportsPcAudio is true only on Android and non-Android setAudioEnabled(true) is a no-op',
      () async {
        final recordedCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audioChannel, (call) async {
              recordedCalls.add(call);
              return null;
            });

        final controller = DesktopStreamController();
        addTearDown(controller.dispose);

        for (final platform in const [
          TargetPlatform.iOS,
          TargetPlatform.linux,
          TargetPlatform.macOS,
          TargetPlatform.windows,
        ]) {
          debugDefaultTargetPlatformOverride = platform;
          expect(controller.supportsPcAudio, isFalse);

          await controller.setAudioEnabled(
            true,
            baseUrl: 'https://192.168.1.10:5000',
          );

          expect(controller.audioEnabled, isFalse);
          expect(controller.audioState, PcAudioStreamState.idle);
          expect(controller.audioErrorMessage, isNull);
          expect(recordedCalls, isEmpty);
        }

        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        expect(controller.supportsPcAudio, isTrue);
      },
    );

    test(
      'Android audio transitions connecting -> playing -> error/idle via native callbacks without affecting video',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final recordedCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audioChannel, (call) async {
              recordedCalls.add(call);
              return null;
            });

        final controller = DesktopStreamController();
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await controller.setAudioEnabled(
          true,
          baseUrl: 'https://192.168.1.10:5000',
          apiKey: 'secret-key',
        );

        expect(controller.audioState, PcAudioStreamState.connecting);
        expect(controller.audioEnabled, isTrue);
        expect(controller.audioErrorMessage, isNull);
        expect(recordedCalls.length, 1);
        expect(recordedCalls.single.method, 'start');
        expect(
          (recordedCalls.single.arguments as Map)['url'],
          'wss://192.168.1.10:5000/api/stream/audio',
        );

        // WebSocket onOpen -> onAudioConnected
        await dispatchNativeAudioCallback('onAudioConnected');
        expect(controller.audioState, PcAudioStreamState.playing);
        expect(controller.audioEnabled, isTrue);
        expect(controller.audioErrorMessage, isNull);
        expect(controller.isPlaying, isTrue);

        // Unexpected disconnect -> onAudioClosed
        await dispatchNativeAudioCallback('onAudioClosed');
        expect(controller.audioState, PcAudioStreamState.idle);
        expect(controller.audioEnabled, isFalse);
        expect(
          controller.audioErrorMessage,
          tr('A conexão de áudio do PC foi encerrada.'),
        );
        expect(controller.isPlaying, isTrue);
        expect(controller.errorMessage, isNull);

        // HTTP 409 STREAM_BUSY
        await controller.setAudioEnabled(
          true,
          baseUrl: 'https://192.168.1.10:5000',
        );
        expect(controller.audioState, PcAudioStreamState.connecting);
        await dispatchNativeAudioCallback('onAudioError', {
          'code': 'STREAM_BUSY',
          'message': '409',
        });
        expect(controller.audioState, PcAudioStreamState.error);
        expect(controller.audioEnabled, isFalse);
        expect(
          controller.audioErrorMessage,
          tr('O áudio do PC já está em uso por outro dispositivo.'),
        );
        expect(controller.audioErrorMessage, isNot(contains('STREAM_BUSY')));
        expect(controller.isPlaying, isTrue);
        expect(controller.errorMessage, isNull);

        // HTTP 503 AUDIO_STREAM_UNAVAILABLE / AUDIO_UNAVAILABLE
        await controller.setAudioEnabled(
          true,
          baseUrl: 'https://192.168.1.10:5000',
        );
        await dispatchNativeAudioCallback('onAudioError', {
          'code': 'AUDIO_UNAVAILABLE',
          'statusCode': 503,
          'message': '503',
        });
        expect(controller.audioState, PcAudioStreamState.error);
        expect(
          controller.audioErrorMessage,
          tr(
            'Captura de áudio indisponível no PC no momento. Verifique o dispositivo de saída.',
          ),
        );
        expect(
          controller.audioErrorMessage,
          isNot(contains('AUDIO_UNAVAILABLE')),
        );

        // Dispose clears the method call handler and stops audio, so subsequent callbacks are ignored.
        controller.dispose();
        expect(controller.audioState, PcAudioStreamState.idle);
        ByteData? responseData;
        const codec = StandardMethodCodec();
        final message = codec.encodeMethodCall(
          const MethodCall('onAudioConnected'),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(audioChannel.name, message, (data) {
              responseData = data;
            });
        expect(responseData, isNull);
        expect(controller.audioState, PcAudioStreamState.idle);
      },
    );

    testWidgets(
      'DesktopLiveStreamViewer hides live-stream-audio-toggle on non-Android platforms',
      (tester) async {
        final controller = DesktopStreamController();
        addTearDown(controller.dispose);
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DesktopLiveStreamViewer(
                controller: controller,
                baseUrl: 'https://192.168.1.10:5000',
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('live-stream-audio-toggle')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'DesktopLiveStreamViewer on Android shows audio toggle, separate dismissible audio error strip, and working retry',
      (tester) async {
        final recordedCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audioChannel, (call) async {
              recordedCalls.add(call);
              return null;
            });

        final controller = DesktopStreamController();
        addTearDown(controller.dispose);
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DesktopLiveStreamViewer(
                controller: controller,
                baseUrl: 'https://192.168.1.10:5000',
              ),
            ),
          ),
        );
        await tester.pump();

        final toggleFinder = find.byKey(const Key('live-stream-audio-toggle'));
        expect(toggleFinder, findsOneWidget);

        // Tap audio toggle -> enters connecting state
        await tester.tap(toggleFinder);
        await tester.pump();
        expect(controller.audioState, PcAudioStreamState.connecting);
        expect(recordedCalls.length, 1);

        // Native reports STREAM_BUSY -> dedicated audio error strip appears while video stays active
        await dispatchNativeAudioCallback('onAudioError', {
          'code': 'STREAM_BUSY',
        });
        await tester.pump();

        expect(
          find.byKey(const Key('live-stream-audio-error-strip')),
          findsOneWidget,
        );
        expect(
          find.text(tr('O áudio do PC já está em uso por outro dispositivo.')),
          findsOneWidget,
        );
        expect(controller.isPlaying, isTrue);
        expect(controller.errorMessage, isNull);

        // Tap Retry -> clears error and invokes start again
        await tester.tap(find.byKey(const Key('live-stream-audio-retry')));
        await tester.pump();
        expect(recordedCalls.length, 2);
        expect(controller.audioState, PcAudioStreamState.connecting);
        expect(
          find.byKey(const Key('live-stream-audio-error-strip')),
          findsNothing,
        );

        // Native confirms connection -> playing state with volume_up icon
        await dispatchNativeAudioCallback('onAudioConnected');
        await tester.pump();
        expect(controller.audioState, PcAudioStreamState.playing);
        expect(find.byIcon(Icons.volume_up), findsOneWidget);

        // Native reports unavailable -> dismiss button clears banner
        await dispatchNativeAudioCallback('onAudioError', {
          'code': 'AUDIO_UNAVAILABLE',
          'statusCode': 503,
        });
        await tester.pump();
        expect(
          find.byKey(const Key('live-stream-audio-error-strip')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('live-stream-audio-dismiss-button')),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('live-stream-audio-error-strip')),
          findsNothing,
        );
        expect(controller.audioState, PcAudioStreamState.idle);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'DesktopFullScreenViewerPage hides audio toggle on non-Android platforms',
      (tester) async {
        final controller = DesktopStreamController();
        addTearDown(controller.dispose);
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'https://192.168.1.10:5000',
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('desktop_fullscreen_audio_toggle_button')),
          findsNothing,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'DesktopFullScreenViewerPage on Android toggles PC audio and surfaces errors/disconnects in status banner with retry',
      (tester) async {
        final recordedCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audioChannel, (call) async {
              recordedCalls.add(call);
              return null;
            });

        final controller = DesktopStreamController();
        addTearDown(controller.dispose);
        controller.setStreamStateForTesting(
          isPlaying: true,
          frame: dummyJpeg,
          fps: 15,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopFullScreenViewerPage(
              controller: controller,
              baseUrl: 'https://192.168.1.10:5000',
            ),
          ),
        );
        await tester.pump();

        final audioBtn = find.byKey(
          const ValueKey('desktop_fullscreen_audio_toggle_button'),
        );
        expect(audioBtn, findsOneWidget);

        // Tap fullscreen audio button -> connecting -> onAudioConnected -> playing
        await tester.tap(audioBtn);
        await tester.pump();
        expect(controller.audioState, PcAudioStreamState.connecting);
        expect(recordedCalls.length, 1);

        await dispatchNativeAudioCallback('onAudioConnected');
        await tester.pump();
        expect(controller.audioState, PcAudioStreamState.playing);
        expect(find.byIcon(Icons.volume_up), findsOneWidget);

        // Unexpected disconnect -> shows status banner with volume_off icon and retry button
        await dispatchNativeAudioCallback('onAudioClosed');
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop_fullscreen_audio_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text(tr('A conexão de áudio do PC foi encerrada.')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_fullscreen_banner_action_button')),
          findsOneWidget,
        );
        expect(find.byType(DesktopFullScreenViewerPage), findsOneWidget);

        // Tap retry inside fullscreen status banner -> reconnects
        await tester.tap(
          find.byKey(const ValueKey('desktop_fullscreen_banner_action_button')),
        );
        await tester.pump();
        expect(recordedCalls.length, 2);
        expect(controller.audioState, PcAudioStreamState.connecting);
        expect(
          find.byKey(const ValueKey('desktop_fullscreen_audio_error_banner')),
          findsNothing,
        );

        // Audio error (STREAM_BUSY) surfaces in status banner while video keeps playing
        await dispatchNativeAudioCallback('onAudioError', {
          'code': 'STREAM_BUSY',
        });
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop_fullscreen_audio_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text(tr('O áudio do PC já está em uso por outro dispositivo.')),
          findsOneWidget,
        );
        expect(controller.isPlaying, isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'TrackpadSurface isolates 20 steady-state frames without rebuilding gesture/zoom subtrees or reallocating control state',
      (tester) async {
        final controller = DesktopStreamController(decodePreview: true);
        addTearDown(controller.dispose);
        controller.setDisplays(const [
          DisplayInfo(
            id: 'disp-1',
            index: 0,
            name: 'Monitor 1',
            width: 1920,
            height: 1080,
            isPrimary: true,
          ),
        ]);

        final viewportController = LiveScreenViewportController();
        addTearDown(viewportController.dispose);
        final gestureController = TrackpadGestureController(
          onMouseMove: (_, _) {},
          onMouseScroll: (_, _) {},
          onMouseClick: (_, {action = 'click'}) async {},
          onDirectTap:
              (_, {required normalizedX, required normalizedY}) async {},
          isInputBlocked: () => false,
          getAspectRatio: () => controller.aspectRatio,
          viewportController: viewportController,
        );
        addTearDown(gestureController.dispose);

        var allowMarkRendered = false;
        final initialImage = await tester.runAsync(() => createTestImage());
        controller.setStreamStateForTesting(
          isPlaying: true,
          previewImage: initialImage,
          fps: 20,
          renderedFps: 20,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SizedBox(
                width: 480,
                height: 320,
                child: TrackpadSurface(
                  streamController: controller,
                  gestureController: gestureController,
                  viewportController: viewportController,
                  streamEnabled: true,
                  canMarkRendered: () => allowMarkRendered,
                  onPointerScroll: (_, _) {},
                  onMouseClick: (_, {action = 'click'}) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(DesktopStreamVideoSurface), findsOneWidget);
        expect(find.byKey(const Key('stream-fps-pill')), findsOneWidget);

        final controlStateBefore = controller.controlState;
        final displaysBefore = controller.displays;
        final gestureBefore = tester.widget<GestureDetector>(
          find.byKey(const Key('trackpad-gesture-area')),
        );
        final focusBefore = tester.widget<FocusableActionDetector>(
          find.byKey(const Key('trackpad-focus-surface')),
        );
        final zoomBefore = tester.widget<ViewportZoomControls>(
          find.byKey(const Key('trackpad-viewport-zoom-controls')),
        );

        var controlStateNotifications = 0;
        controller.controlStateListenable.addListener(
          () => controlStateNotifications++,
        );

        for (var i = 0; i < 20; i++) {
          final frameImage = await tester.runAsync(() => createTestImage());
          controller.setStreamStateForTesting(
            isPlaying: true,
            previewImage: frameImage,
            fps: 20,
            renderedFps: 20,
          );
          await tester.pump();
        }

        // Steady-state frames must not reallocate control state or displays list
        expect(controlStateNotifications, 0);
        expect(identical(controller.controlState, controlStateBefore), isTrue);
        expect(identical(controller.displays, displaysBefore), isTrue);

        // Gesture, focus, and zoom subtrees must not rebuild on steady-state frames
        expect(
          identical(
            tester.widget<GestureDetector>(
              find.byKey(const Key('trackpad-gesture-area')),
            ),
            gestureBefore,
          ),
          isTrue,
        );
        expect(
          identical(
            tester.widget<FocusableActionDetector>(
              find.byKey(const Key('trackpad-focus-surface')),
            ),
            focusBefore,
          ),
          isTrue,
        );
        expect(
          identical(
            tester.widget<ViewportZoomControls>(
              find.byKey(const Key('trackpad-viewport-zoom-controls')),
            ),
            zoomBefore,
          ),
          isTrue,
        );

        // Verify canMarkRendered guard on DesktopStreamVideoSurface
        expect(controller.renderedFps, 20);
        allowMarkRendered = true;
        final finalImage = await tester.runAsync(() => createTestImage());
        controller.setStreamStateForTesting(
          isPlaying: true,
          previewImage: finalImage,
          fps: 20,
          renderedFps: 0,
        );
        await tester.pump();
        expect(controller.renderedFps, greaterThanOrEqualTo(1));
      },
    );
  });
}
