import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

class _ScriptedUploadAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  _ScriptedUploadAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(int statusCode, Map<String, Object?> body) =>
    ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  group('TransferUploadCoordinator', () {
    test(
      'uploadInboundFile sends X-Device-Id header and parses TransferItem',
      () async {
        final dio = Dio();
        final adapter = _ScriptedUploadAdapter((options) async {
          expect(options.path, '/api/transfers/upload');
          expect(options.headers['X-Device-Id'], 'dev-upload-1');
          return _jsonResponse(200, {
            'name': 'notes.txt',
            'sizeBytes': 5,
            'sha256': 'abc123',
            'modifiedAtUtc': '2026-01-01T00:00:00Z',
          });
        });
        dio.httpClientAdapter = adapter;

        final transport = CommandHttpTransport(
          baseUrl: 'http://pc.local',
          dio: dio,
        );
        final coordinator = TransferUploadCoordinator(transport);

        final result = await coordinator.uploadInboundFile(
          fileName: 'notes.txt',
          bytes: Uint8List.fromList(utf8.encode('hello')),
          deviceId: 'dev-upload-1',
          conflictPolicy: 'replace',
        );

        expect(result.success, isTrue);
        expect(result.item?.name, 'notes.txt');
        expect(result.item?.sizeBytes, 5);
      },
    );

    test(
      'uploadStream throws ArgumentError before network call on invalid sessionId',
      () async {
        final dio = Dio();
        final adapter = _ScriptedUploadAdapter(
          (options) async => _jsonResponse(200, {}),
        );
        dio.httpClientAdapter = adapter;

        final coordinator = TransferUploadCoordinator(
          CommandHttpTransport(baseUrl: 'http://pc.local', dio: dio),
        );
        final phases = <UploadPhase>[];

        await expectLater(
          coordinator.uploadStream(
            sessionId: 'rfm_1700000000_123',
            deviceId: 'bd15ad2b-59fd-4450-a279-b412e76cbf48',
            fileName: 'a.bin',
            length: 10,
            openRead: (s, e) => const Stream.empty(),
            rootId: 'inbound',
            cancelToken: CancelToken(),
            onPhase: phases.add,
          ),
          throwsA(isA<ArgumentError>()),
        );
        expect(adapter.requests, isEmpty);
        expect(phases, isEmpty);
      },
    );

    test(
      'uploadStream throws ArgumentError before network call on invalid deviceId',
      () async {
        final dio = Dio();
        final adapter = _ScriptedUploadAdapter(
          (options) async => _jsonResponse(200, {}),
        );
        dio.httpClientAdapter = adapter;

        final coordinator = TransferUploadCoordinator(
          CommandHttpTransport(baseUrl: 'http://pc.local', dio: dio),
        );

        await expectLater(
          coordinator.uploadStream(
            sessionId: 'c6675c64-269d-403a-91fd-06adb0968129',
            deviceId: 'mobile',
            fileName: 'a.bin',
            length: 10,
            openRead: (s, e) => const Stream.empty(),
            rootId: 'inbound',
            cancelToken: CancelToken(),
          ),
          throwsA(isA<ArgumentError>()),
        );
        expect(adapter.requests, isEmpty);
      },
    );

    test(
      'uploadStream throws ArgumentError before network call on all-zero GUID',
      () async {
        final dio = Dio();
        final adapter = _ScriptedUploadAdapter(
          (options) async => _jsonResponse(200, {}),
        );
        dio.httpClientAdapter = adapter;

        final coordinator = TransferUploadCoordinator(
          CommandHttpTransport(baseUrl: 'http://pc.local', dio: dio),
        );

        await expectLater(
          coordinator.uploadStream(
            sessionId: '00000000-0000-0000-0000-000000000000',
            deviceId: 'bd15ad2b-59fd-4450-a279-b412e76cbf48',
            fileName: 'a.bin',
            length: 10,
            openRead: (s, e) => const Stream.empty(),
            rootId: 'inbound',
            cancelToken: CancelToken(),
          ),
          throwsA(isA<ArgumentError>()),
        );
        expect(adapter.requests, isEmpty);
      },
    );

    test(
      'uploadStream throws FormatException when PC returns invalid progress',
      () async {
        final dio = Dio();
        dio.httpClientAdapter = _ScriptedUploadAdapter((options) async {
          return _jsonResponse(200, {
            'success': true,
            'lateDigest': true,
            'bytesReceived': 999,
            'isComplete': false,
          });
        });

        final coordinator = TransferUploadCoordinator(
          CommandHttpTransport(baseUrl: 'http://pc.local', dio: dio),
        );

        await expectLater(
          coordinator.uploadStream(
            sessionId: 'c6675c64-269d-403a-91fd-06adb0968129',
            deviceId: 'bd15ad2b-59fd-4450-a279-b412e76cbf48',
            fileName: 'a.bin',
            length: 10,
            openRead: (s, e) => const Stream.empty(),
            rootId: 'inbound',
            cancelToken: CancelToken(),
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'uploadStream falls back to legacy flow on 400 INVALID_METADATA',
      () async {
        const legacySessionId = 'a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d';
        const legacyDeviceId = '11223344-5566-4777-8888-99aabbccddee';
        final data = Uint8List.fromList(utf8.encode('legacy-payload'));
        final expectedDigest = sha256.convert(data).toString();
        var prepareCalls = 0;

        final dio = Dio();
        final adapter = _ScriptedUploadAdapter((options) async {
          expect(options.headers['X-Device-Id'], legacyDeviceId);
          expect(options.headers['X-Upload-Session'], legacySessionId);

          if (options.method == 'POST') {
            prepareCalls++;
            if (prepareCalls == 1) {
              return _jsonResponse(400, {'code': 'INVALID_METADATA'});
            }
            expect((options.data as Map)['sha256'], expectedDigest);
            return _jsonResponse(200, {
              'success': true,
              'bytesReceived': 0,
              'isComplete': false,
            });
          }

          expect(options.method, 'PUT');
          expect(options.queryParameters['offset'], 0);
          return _jsonResponse(200, {
            'success': true,
            'bytesReceived': data.length,
            'isComplete': true,
          });
        });
        dio.httpClientAdapter = adapter;

        final coordinator = TransferUploadCoordinator(
          CommandHttpTransport(baseUrl: 'http://pc.local', dio: dio),
        );

        final phases = <UploadPhase>[];
        final res = await coordinator.uploadStream(
          sessionId: legacySessionId,
          deviceId: legacyDeviceId,
          fileName: 'legacy.bin',
          length: data.length,
          openRead: (s, e) => Stream.value(data.sublist(s, e)),
          rootId: 'inbound',
          cancelToken: CancelToken(),
          onPhase: phases.add,
        );

        expect(res.isComplete, isTrue);
        expect(res.bytesReceived, data.length);
        expect(phases, [
          UploadPhase.connecting,
          UploadPhase.legacyPreparing,
          UploadPhase.sending,
        ]);
      },
    );

    test(
      'cancelStreamUpload sends DELETE with X-Device-Id and X-Upload-Session',
      () async {
        const cancelSessionId = '55555555-5555-4555-8555-555555555555';
        const cancelDeviceId = '66666666-6666-4666-8666-666666666666';
        final dio = Dio();
        final adapter = _ScriptedUploadAdapter((options) async {
          expect(options.method, 'DELETE');
          expect(options.path, '/api/transfers/upload/session');
          expect(options.headers['X-Device-Id'], cancelDeviceId);
          expect(options.headers['X-Upload-Session'], cancelSessionId);
          return _jsonResponse(200, {});
        });
        dio.httpClientAdapter = adapter;

        final coordinator = TransferUploadCoordinator(
          CommandHttpTransport(baseUrl: 'http://pc.local', dio: dio),
        );

        await coordinator.cancelStreamUpload(cancelSessionId, cancelDeviceId);
        expect(adapter.requests, hasLength(1));
      },
    );

    test(
      'uploadFileResumable resumes from server offset and finishes cleanly',
      () async {
        final payload = Uint8List.fromList(List.generate(10, (i) => i));
        final chunkOffsets = <int>[];
        final progress = <int>[];

        final dio = Dio();
        dio.httpClientAdapter = _ScriptedUploadAdapter((options) async {
          expect(options.headers['X-Device-Id'], 'dev-r');
          if (options.path == '/api/transfers/upload/status') {
            return _jsonResponse(200, {
              'exists': true,
              'isComplete': false,
              'bytesReceived': 4,
            });
          }
          expect(options.path, '/api/transfers/upload/chunk');
          final form = options.data as FormData;
          final fields = Map<String, String>.fromEntries(form.fields);
          final offset = int.parse(fields['offset']!);
          chunkOffsets.add(offset);
          final isLast = fields['isLastChunk'] == 'true';
          return _jsonResponse(200, {
            'success': true,
            'isComplete': isLast,
            'bytesReceived': isLast ? payload.length : offset + 4,
          });
        });

        final coordinator = TransferUploadCoordinator(
          CommandHttpTransport(baseUrl: 'http://pc.local', dio: dio),
        );

        final result = await coordinator.uploadFileResumable(
          fileName: 'resume.bin',
          bytes: payload,
          uploadId: 'upl-1',
          chunkSize: 4,
          deviceId: 'dev-r',
          onProgress: (sent, _) => progress.add(sent),
        );

        expect(result.success, isTrue);
        expect(result.isComplete, isTrue);
        expect(chunkOffsets, [4, 8]);
        expect(progress, [4, 8, 10]);
      },
    );
  });
}
