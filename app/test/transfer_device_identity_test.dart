import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/transfers/remote_file_manager_controller.dart';
import 'package:command/src/transfers/transfer_device_identity.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(CancelToken());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('transfer_device_identity', () {
    test('persists and reuses valid hyphenated UUID v4', () async {
      final first = await getOrCreateTransferDeviceId();
      expect(isValidNonZeroHyphenatedGuid(first), isTrue);

      final second = await getOrCreateTransferDeviceId();
      expect(second, first);
    });

    test('replaces malformed or zero stored transfer_device_id', () async {
      for (final bad in [
        '',
        'm3x9ab-pc-id',
        '00000000-0000-0000-0000-000000000000',
      ]) {
        SharedPreferences.setMockInitialValues({
          kTransferDeviceIdPrefsKey: bad,
        });
        final resolved = await getOrCreateTransferDeviceId();
        expect(isValidNonZeroHyphenatedGuid(resolved), isTrue);
        expect(resolved, isNot(bad));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(kTransferDeviceIdPrefsKey), resolved);
      }
    });
  });

  group('TransferUploadCoordinator GUID validation', () {
    test(
      'uploadStream and cancelStreamUpload reject invalid GUIDs fast',
      () async {
        final client = CommandClient(baseUrl: 'http://127.0.0.1:1');
        final token = CancelToken();

        for (final bad in [
          '',
          'base36-pc-id',
          '00000000-0000-0000-0000-000000000000',
        ]) {
          await expectLater(
            client.uploadStream(
              sessionId: bad,
              deviceId: '11111111-1111-4111-8111-111111111111',
              fileName: 'a.bin',
              length: 4,
              openRead: (_, _) => const Stream.empty(),
              rootId: 'inbound',
              cancelToken: token,
            ),
            throwsArgumentError,
          );
          await expectLater(
            client.uploadStream(
              sessionId: '11111111-1111-4111-8111-111111111111',
              deviceId: bad,
              fileName: 'a.bin',
              length: 4,
              openRead: (_, _) => const Stream.empty(),
              rootId: 'inbound',
              cancelToken: token,
            ),
            throwsArgumentError,
          );
          await expectLater(
            client.cancelStreamUpload(
              bad,
              '11111111-1111-4111-8111-111111111111',
            ),
            throwsArgumentError,
          );
          await expectLater(
            client.cancelStreamUpload(
              '11111111-1111-4111-8111-111111111111',
              bad,
            ),
            throwsArgumentError,
          );
        }
        client.close();
      },
    );
  });

  group('RemoteFileManagerController streaming device ID', () {
    test(
      'ignores non-GUID SavedPc.id and sends matching UUID v4 on upload and cancel',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp('cmd_rfm_uuid_');
        addTearDown(() => tmpDir.delete(recursive: true));
        final tmpFile = File('${tmpDir.path}/sample.txt');
        await tmpFile.writeAsString('hello world');

        final client = _MockCommandClient();
        String? uploadSessionId;
        String? uploadDeviceId;
        String? cancelSessionId;
        String? cancelDeviceId;
        final uploadCompleter = Completer<ChunkUploadResponse>();

        when(
          () => client.uploadStream(
            sessionId: any(named: 'sessionId'),
            deviceId: any(named: 'deviceId'),
            fileName: any(named: 'fileName'),
            length: any(named: 'length'),
            openRead: any(named: 'openRead'),
            rootId: any(named: 'rootId'),
            cancelToken: any(named: 'cancelToken'),
            confirmedOffset: any(named: 'confirmedOffset'),
            conflictPolicy: any(named: 'conflictPolicy'),
            subPath: any(named: 'subPath'),
            onProgress: any(named: 'onProgress'),
            onPhase: any(named: 'onPhase'),
          ),
        ).thenAnswer((inv) {
          uploadSessionId = inv.namedArguments[#sessionId] as String;
          uploadDeviceId = inv.namedArguments[#deviceId] as String;
          return uploadCompleter.future;
        });

        when(() => client.cancelStreamUpload(any(), any())).thenAnswer((
          inv,
        ) async {
          cancelSessionId = inv.positionalArguments[0] as String;
          cancelDeviceId = inv.positionalArguments[1] as String;
        });

        final controller = RemoteFileManagerController(
          client: client,
          deviceId: 'm4k9x2p1', // base-36 SavedPc.id (non-GUID)
          initialRootId: 'inbound',
          pickFiles: () async => [
            PlatformFile(
              name: 'sample.txt',
              size: await tmpFile.length(),
              path: tmpFile.path,
            ),
          ],
        );

        final uploadFuture = controller.uploadFiles();
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(isValidNonZeroHyphenatedGuid(uploadSessionId), isTrue);
        expect(isValidNonZeroHyphenatedGuid(uploadDeviceId), isTrue);
        expect(uploadDeviceId, isNot('m4k9x2p1'));

        controller.cancelUpload();
        expect(cancelSessionId, uploadSessionId);
        expect(cancelDeviceId, uploadDeviceId);

        uploadCompleter.completeError(
          DioException(
            requestOptions: RequestOptions(path: '/upload'),
            type: DioExceptionType.cancel,
          ),
        );
        await uploadFuture;
        controller.dispose();
      },
    );
  });
}
