import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/transfers/android_share_upload_helper.dart';
import 'package:command/src/transfers/share_receiver_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late _MockCommandClient client;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    client = _MockCommandClient();
    when(() => client.listDestinations()).thenAnswer((_) async => const []);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(androidShareUploadChannel, null);
  });

  void mockChannel(Future<dynamic> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(androidShareUploadChannel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  test(
    'readAndroidSharedFile streams data in 1 MiB chunks with expected channel args',
    () async {
      const totalSize = androidShareUploadChunkSize + 512;
      mockChannel((call) async {
        expect(call.method, 'read');
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final length = args['length'] as int;
        final offset = args['offset'] as int;
        return Uint8List.fromList(
          List<int>.filled(length, offset == 0 ? 1 : 2),
        );
      });

      final chunks = await readAndroidSharedFile(
        'src-1',
        totalSize,
        0,
        totalSize,
      ).toList();

      expect(chunks, hasLength(2));
      expect(chunks[0].length, androidShareUploadChunkSize);
      expect(chunks[0].first, 1);
      expect(chunks[1].length, 512);
      expect(chunks[1].first, 2);

      expect(calls, hasLength(2));
      expect(calls[0].arguments, {
        'id': 'src-1',
        'size': totalSize,
        'offset': 0,
        'length': androidShareUploadChunkSize,
      });
      expect(calls[1].arguments, {
        'id': 'src-1',
        'size': totalSize,
        'offset': androidShareUploadChunkSize,
        'length': 512,
      });
    },
  );

  test(
    'readAndroidSharedFile throws FormatException when native read returns null',
    () async {
      mockChannel((call) async => null);

      await expectLater(
        readAndroidSharedFile('src-null', 16, 0, 16).toList(),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'O arquivo compartilhado foi alterado.',
          ),
        ),
      );
    },
  );

  test(
    'readAndroidSharedFile throws FormatException when native read returns short chunk',
    () async {
      mockChannel((call) async => Uint8List(3));

      await expectLater(
        readAndroidSharedFile('src-short', 16, 0, 16).toList(),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'O arquivo compartilhado foi alterado.',
          ),
        ),
      );
    },
  );

  testWidgets(
    'showAndroidShareUpload presents ShareReceiverSheet and releases handle in finally',
    (tester) async {
      mockChannel((call) async => null);

      late Future<void> uploadFuture;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  uploadFuture = showAndroidShareUpload(
                    context: context,
                    source: const {
                      'id': 'share-42',
                      'name': 'relatorio.pdf',
                      'length': 1024,
                    },
                    client: client,
                    targetPc: const SavedPc(
                      id: 'pc-1',
                      name: 'Desktop',
                      ip: '192.0.2.10',
                      port: '5000',
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(ShareReceiverSheet), findsOneWidget);
      expect(find.text('relatorio.pdf'), findsOneWidget);
      expect(calls.where((c) => c.method == 'release'), isEmpty);

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.pop();
      await tester.pumpAndSettle();
      await uploadFuture;

      expect(calls, hasLength(1));
      expect(calls.single.method, 'release');
      expect(calls.single.arguments, {'id': 'share-42'});
    },
  );

  testWidgets(
    'showAndroidShareUpload still releases handle when context is unmounted',
    (tester) async {
      mockChannel((call) async => null);

      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      expect(capturedContext.mounted, isFalse);

      await showAndroidShareUpload(
        context: capturedContext,
        source: const {
          'id': 'share-unmounted',
          'name': 'video.mp4',
          'length': 2048,
        },
        client: client,
        targetPc: null,
      );

      expect(calls, hasLength(1));
      expect(calls.single.method, 'release');
      expect(calls.single.arguments, {'id': 'share-unmounted'});
    },
  );

  testWidgets(
    'showShareErrorSnackBar shows message when mounted and ignores unmounted context',
    (tester) async {
      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                capturedContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      showShareErrorSnackBar(capturedContext, 'Falha no envio.');
      await tester.pump();
      expect(find.text('Falha no envio.'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(
        () => showShareErrorSnackBar(capturedContext, 'Ignorado'),
        returnsNormally,
      );
    },
  );
}
