import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:command/core/core.dart';
import 'package:command/src/home/status_transfer_card.dart';
import 'package:command/src/transfers/remote_file_manager_controller.dart';
import 'package:command/src/transfers/remote_file_manager_dialogs.dart';
import 'package:command/src/transfers/remote_file_manager_page.dart';
import 'package:command/src/transfers/remote_file_manager_widgets.dart';
import 'package:command/src/transfers/transfer_device_id.dart';

class MockCommandClient extends Mock implements CommandClient {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockCommandClient mockClient;

  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(CancelToken());
    registerFallbackValue((int _, int __) => const Stream<List<int>>.empty());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockClient = MockCommandClient();
  });

  final testItemsRoot = [
    DirectoryBrowseItem(
      name: 'relatorios',
      relativePath: 'relatorios',
      sizeBytes: 0,
      modifiedAtUtc: DateTime.utc(2026, 10, 17, 12, 0),
      extension: '',
      isDirectory: true,
    ),
    DirectoryBrowseItem(
      name: 'manual.pdf',
      relativePath: 'manual.pdf',
      sizeBytes: 2048,
      modifiedAtUtc: DateTime.utc(2026, 10, 17, 14, 30),
      extension: '.pdf',
      isDirectory: false,
    ),
  ];

  final testItemsSubfolder = [
    DirectoryBrowseItem(
      name: 'dados.csv',
      relativePath: 'relatorios/dados.csv',
      sizeBytes: 1024,
      modifiedAtUtc: DateTime.utc(2026, 10, 17, 15, 0),
      extension: '.csv',
      isDirectory: false,
    ),
  ];

  testWidgets('Renders items and breadcrumbs in RemoteFileManagerPage', (
    tester,
  ) async {
    when(
      () => mockClient.browseDirectory(
        'outbound',
        subPath: null,
        deviceId: any(named: 'deviceId'),
      ),
    ).thenAnswer(
      (_) async => DirectoryBrowseResult(
        rootId: 'outbound',
        currentPath: '',
        items: testItemsRoot,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(home: RemoteFileManagerPage(client: mockClient)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Gerenciador de Arquivos'), findsOneWidget);
    expect(find.text('Pasta de saída'), findsAtLeast(1));
    expect(find.text('relatorios'), findsOneWidget);
    expect(find.text('manual.pdf'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);
    expect(find.byIcon(Icons.folder), findsOneWidget);
    expect(find.byIcon(Icons.picture_as_pdf), findsOneWidget);
  });

  testWidgets('Navigates into folder and returns via breadcrumbs', (
    tester,
  ) async {
    when(
      () => mockClient.browseDirectory(
        'outbound',
        subPath: null,
        deviceId: any(named: 'deviceId'),
      ),
    ).thenAnswer(
      (_) async => DirectoryBrowseResult(
        rootId: 'outbound',
        currentPath: '',
        items: testItemsRoot,
      ),
    );

    when(
      () => mockClient.browseDirectory(
        'outbound',
        subPath: 'relatorios',
        deviceId: any(named: 'deviceId'),
      ),
    ).thenAnswer(
      (_) async => DirectoryBrowseResult(
        rootId: 'outbound',
        currentPath: 'relatorios',
        items: testItemsSubfolder,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(home: RemoteFileManagerPage(client: mockClient)),
    );
    await tester.pumpAndSettle();

    // Toca na pasta relatorios
    await tester.tap(find.text('relatorios'));
    await tester.pumpAndSettle();

    expect(find.text('dados.csv'), findsOneWidget);
    expect(find.textContaining('1.0 KB'), findsOneWidget);
    expect(find.byIcon(Icons.table_chart_outlined), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsOneWidget);

    // Toca no crumb 'Pasta de saída' para voltar à raiz
    await tester.tap(find.text('Pasta de saída').first);
    await tester.pumpAndSettle();

    expect(find.text('manual.pdf'), findsOneWidget);
  });

  testWidgets('Downloads file and verifies SHA-256 integrity', (tester) async {
    final fileBytes = Uint8List.fromList(utf8.encode('conteudo do manual'));
    final expectedSha = sha256.convert(fileBytes).toString();

    when(
      () => mockClient.browseDirectory(
        'outbound',
        subPath: null,
        deviceId: any(named: 'deviceId'),
      ),
    ).thenAnswer(
      (_) async => DirectoryBrowseResult(
        rootId: 'outbound',
        currentPath: '',
        items: testItemsRoot,
      ),
    );

    when(
      () => mockClient.downloadNestedFile(
        'manual.pdf',
        deviceId: any(named: 'deviceId'),
        onReceiveProgress: any(named: 'onReceiveProgress'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer(
      (_) async => FileDownloadData(
        fileName: 'manual.pdf',
        bytes: fileBytes,
        checksumSha256: expectedSha,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(home: RemoteFileManagerPage(client: mockClient)),
    );
    await tester.pumpAndSettle();

    // Clica no botão de download
    await tester.tap(find.byIcon(Icons.download_outlined));
    await tester.pumpAndSettle();

    expect(find.text('manual.pdf baixado com sucesso!'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(Icons.share_outlined), findsOneWidget);
  });

  testWidgets(
    'Lists registered destinations, switches root, and downloads to storage',
    (tester) async {
      const destId = 'dest-desktop-1';
      final fileBytes = Uint8List.fromList(
        utf8.encode('pdf content from desktop'),
      );
      final expectedSha = sha256.convert(fileBytes).toString();
      String? savedName;
      Uint8List? savedBytes;

      when(() => mockClient.listDestinations()).thenAnswer(
        (_) async => const [
          DestinationFolder(id: destId, name: 'Desktop', icon: 'doc'),
        ],
      );

      when(
        () => mockClient.browseDirectory(
          'outbound',
          subPath: null,
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer(
        (_) async => DirectoryBrowseResult(
          rootId: 'outbound',
          currentPath: '',
          items: testItemsRoot,
        ),
      );

      when(
        () => mockClient.browseDirectory(
          destId,
          subPath: null,
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer(
        (_) async => DirectoryBrowseResult(
          rootId: destId,
          currentPath: '',
          items: [
            DirectoryBrowseItem(
              name: 'Relatório (1).pdf',
              relativePath: 'Relatório (1).pdf',
              sizeBytes: fileBytes.length,
              modifiedAtUtc: DateTime.utc(2026, 10, 17, 16, 0),
              extension: '.pdf',
              isDirectory: false,
            ),
          ],
        ),
      );

      when(
        () => mockClient.downloadNestedFile(
          'Relatório (1).pdf',
          rootId: destId,
          deviceId: any(named: 'deviceId'),
          onReceiveProgress: any(named: 'onReceiveProgress'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => FileDownloadData(
          fileName: 'Relatório (1).pdf',
          bytes: fileBytes,
          checksumSha256: expectedSha,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RemoteFileManagerPage(
            client: mockClient,
            saveFile: (name, bytes) async {
              savedName = name;
              savedBytes = bytes;
              return '/tmp/saved/$name';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Upload button must be hidden on outbound
      expect(find.byIcon(Icons.upload_file_outlined), findsNothing);

      // Open root switcher and choose Desktop
      await tester.tap(find.byIcon(Icons.folder_shared_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Desktop'), findsOneWidget);

      await tester.tap(find.text('Desktop'));
      await tester.pumpAndSettle();

      // Friendly root label and upload button appear on configured destination
      expect(find.text('Desktop'), findsAtLeast(1));
      expect(find.byIcon(Icons.upload_file_outlined), findsOneWidget);
      expect(find.text('Relatório (1).pdf'), findsOneWidget);

      // Download button is visible and downloads from destId
      await tester.tap(find.byIcon(Icons.download_outlined));
      await tester.pumpAndSettle();

      expect(savedName, 'Relatório (1).pdf');
      expect(savedBytes, fileBytes);
      expect(
        find.text('Relatório (1).pdf baixado com sucesso!'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.share_outlined), findsOneWidget);
      verify(
        () => mockClient.downloadNestedFile(
          'Relatório (1).pdf',
          rootId: destId,
          deviceId: any(named: 'deviceId'),
          onReceiveProgress: any(named: 'onReceiveProgress'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).called(1);
    },
  );

  testWidgets(
    'Uploads selected file into active destination root and refreshes listing',
    (tester) async {
      const destId = 'dest-downloads-1';
      final uploadBytes = Uint8List.fromList(utf8.encode('photo bytes'));
      final uploadSha = sha256.convert(uploadBytes).toString();
      var browseCount = 0;

      when(() => mockClient.listDestinations()).thenAnswer(
        (_) async => const [
          DestinationFolder(id: destId, name: 'Downloads', icon: 'folder'),
        ],
      );

      when(
        () => mockClient.browseDirectory(
          destId,
          subPath: null,
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer((_) async {
        browseCount++;
        return DirectoryBrowseResult(
          rootId: destId,
          currentPath: '',
          items: browseCount == 1
              ? const []
              : [
                  DirectoryBrowseItem(
                    name: 'foto (1).jpg',
                    relativePath: 'foto (1).jpg',
                    sizeBytes: uploadBytes.length,
                    modifiedAtUtc: DateTime.utc(2026, 10, 17, 17, 0),
                    extension: '.jpg',
                    isDirectory: false,
                  ),
                ],
        );
      });

      when(
        () => mockClient.uploadInboundFile(
          fileName: 'foto (1).jpg',
          bytes: any(named: 'bytes'),
          expectedSha256: uploadSha,
          rootId: destId,
          deviceId: any(named: 'deviceId'),
          subPath: any(named: 'subPath'),
          onSendProgress: any(named: 'onSendProgress'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => UploadTransferResult(
          success: true,
          item: TransferItem(
            name: 'foto (1).jpg',
            sizeBytes: uploadBytes.length,
            sha256: uploadSha,
            modifiedAtUtc: DateTime.utc(2026, 10, 17, 17, 0),
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RemoteFileManagerPage(
            client: mockClient,
            initialRootId: destId,
            pickFiles: () async => [
              PlatformFile(
                name: 'foto (1).jpg',
                size: uploadBytes.length,
                bytes: uploadBytes,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Esta pasta está vazia'), findsOneWidget);
      expect(find.byIcon(Icons.upload_file_outlined), findsOneWidget);

      await tester.tap(find.byIcon(Icons.upload_file_outlined));
      await tester.pumpAndSettle();

      expect(find.text('foto (1).jpg enviado com sucesso!'), findsOneWidget);
      expect(find.text('foto (1).jpg'), findsOneWidget);
      expect(browseCount, 2);
    },
  );

  testWidgets(
    'Renders 5+ nested folders at 320x640 and 1.5x text scale with zero overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final folders = [
        'projetos-2026',
        'documentacao-tecnica',
        'arquivos-muito-longos-de-producao',
        'relatorios-mensais',
        'versao-final-aprovada',
        'anexos-complementares',
      ];

      when(
        () => mockClient.browseDirectory(
          'outbound',
          subPath: null,
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer(
        (_) async => DirectoryBrowseResult(
          rootId: 'outbound',
          currentPath: '',
          items: [
            DirectoryBrowseItem(
              name: folders[0],
              relativePath: folders[0],
              sizeBytes: 0,
              modifiedAtUtc: DateTime.utc(2026, 10, 17, 12, 0),
              extension: '',
              isDirectory: true,
            ),
          ],
        ),
      );

      for (int i = 0; i < folders.length; i++) {
        final path = folders.take(i + 1).join('/');
        final nextItems = i + 1 < folders.length
            ? [
                DirectoryBrowseItem(
                  name: folders[i + 1],
                  relativePath: folders.take(i + 2).join('/'),
                  sizeBytes: 0,
                  modifiedAtUtc: DateTime.utc(2026, 10, 17, 12, 0),
                  extension: '',
                  isDirectory: true,
                ),
              ]
            : <DirectoryBrowseItem>[];
        when(
          () => mockClient.browseDirectory(
            'outbound',
            subPath: path,
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async => DirectoryBrowseResult(
            rootId: 'outbound',
            currentPath: path,
            items: nextItems,
          ),
        );
      }

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: RemoteFileManagerPage(
            client: mockClient,
            targetPcName: 'Meu Computador Principal de Trabalho',
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final folder in folders) {
        await tester.tap(find.text(folder).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      expect(find.byType(Wrap), findsOneWidget);
      expect(find.text(folders.last), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Delete confirmation button uses CommandColors.danger and onDanger tokens',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDeleteItemDialog(context, 'notes.txt'),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final deleteButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey('confirm_delete_item_button')),
      );
      final element = tester.element(
        find.byKey(const ValueKey('confirm_delete_item_button')),
      );
      final colors = CommandColors.of(element);
      expect(
        deleteButton.style?.backgroundColor?.resolve({}),
        equals(colors.danger),
      );
      expect(
        deleteButton.style?.foregroundColor?.resolve({}),
        equals(colors.onDanger),
      );
    },
  );

  testWidgets(
    'Downloaded row consolidates trailing into <= 48dp overflow menu on 360dp phone',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fileBytes = Uint8List.fromList(utf8.encode('conteudo'));
      final expectedSha = sha256.convert(fileBytes).toString();

      when(
        () => mockClient.listDestinations(),
      ).thenAnswer((_) async => const []);
      when(
        () => mockClient.browseDirectory(
          'inbound',
          subPath: null,
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer(
        (_) async => DirectoryBrowseResult(
          rootId: 'inbound',
          currentPath: '',
          items: [
            DirectoryBrowseItem(
              name: 'relatorio_financeiro_anual_2026.pdf',
              relativePath: 'relatorio_financeiro_anual_2026.pdf',
              sizeBytes: fileBytes.length,
              modifiedAtUtc: DateTime.utc(2026, 10, 17, 14, 30),
              extension: '.pdf',
              isDirectory: false,
            ),
          ],
        ),
      );
      when(
        () => mockClient.downloadNestedFile(
          'relatorio_financeiro_anual_2026.pdf',
          rootId: 'inbound',
          deviceId: any(named: 'deviceId'),
          onReceiveProgress: any(named: 'onReceiveProgress'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => FileDownloadData(
          fileName: 'relatorio_financeiro_anual_2026.pdf',
          bytes: fileBytes,
          checksumSha256: expectedSha,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RemoteFileManagerPage(
            client: mockClient,
            initialRootId: 'inbound',
            saveFile: (name, bytes) async => '/tmp/$name',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.download_outlined));
      await tester.pumpAndSettle();

      final overflowFinder = find.byKey(
        const ValueKey(
          'downloaded_row_overflow_relatorio_financeiro_anual_2026.pdf',
        ),
      );
      expect(overflowFinder, findsOneWidget);
      expect(tester.getSize(overflowFinder).width, lessThanOrEqualTo(48));
      // Checkmark is still visible inline in subtitle
      expect(find.byIcon(Icons.check_circle), findsOneWidget);

      await tester.tap(overflowFinder);
      await tester.pumpAndSettle();
      expect(find.text('Compartilhar'), findsOneWidget);
      expect(find.text('Renomear'), findsOneWidget);
      expect(find.text('Excluir'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('RemoteFileUploadBanner displays real UploadPhase labels', (
    tester,
  ) async {
    final progress = TransferProgressState(totalBytes: 1000);
    progress.transferredBytes = 500;
    progress.bytesPerSecond = 2 * 1024 * 1024;

    Widget buildBanner(UploadPhase phase) => MaterialApp(
      home: Scaffold(
        body: RemoteFileUploadBanner(
          uploadingFileName: 'backup.zip',
          progress: progress,
          phase: phase,
          onCancel: () {},
        ),
      ),
    );

    await tester.pumpWidget(buildBanner(UploadPhase.connecting));
    expect(find.text('Conectando ao PC…'), findsOneWidget);

    await tester.pumpWidget(buildBanner(UploadPhase.sending));
    expect(find.text('50% · 2.0 MB/s'), findsOneWidget);

    await tester.pumpWidget(buildBanner(UploadPhase.validating));
    expect(find.text('Validando integridade no PC…'), findsOneWidget);
  });

  final uuidV4Pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  test(
    'getOrCreateTransferDeviceId persists, reuses, and repairs invalid values',
    () async {
      SharedPreferences.setMockInitialValues({});
      final first = await getOrCreateTransferDeviceId();
      expect(first, matches(uuidV4Pattern));

      final second = await getOrCreateTransferDeviceId();
      expect(second, equals(first));

      SharedPreferences.setMockInitialValues({
        transferDeviceIdPrefsKey: 'invalid-base36-id',
      });
      final repaired = await getOrCreateTransferDeviceId();
      expect(repaired, matches(uuidV4Pattern));
      expect(repaired, isNot('invalid-base36-id'));
    },
  );

  testWidgets(
    'Streams disk-backed PlatformFile with UUID v4 session and persisted device headers even when bytes are present',
    (tester) async {
      const destId = 'dest-videos-1';
      final tempDir = Directory.systemTemp.createTempSync('rfm-stream-test-');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final payload = Uint8List.fromList(
        utf8.encode('streamed video bytes from disk'),
      );
      final diskFile = File('${tempDir.path}/viagem-4k.mp4');
      diskFile.writeAsBytesSync(payload, flush: true);

      final uploadCompleted = Completer<void>();
      String? capturedSessionId;
      String? capturedDeviceId;
      Uint8List? streamedBytes;

      when(() => mockClient.listDestinations()).thenAnswer(
        (_) async => const [
          DestinationFolder(id: destId, name: 'Vídeos', icon: 'movie'),
        ],
      );
      when(
        () => mockClient.browseDirectory(
          destId,
          subPath: null,
          deviceId: 'pc123base36',
        ),
      ).thenAnswer(
        (_) async => const DirectoryBrowseResult(
          rootId: destId,
          currentPath: '',
          items: [],
        ),
      );
      when(
        () => mockClient.uploadStream(
          sessionId: any(named: 'sessionId'),
          deviceId: any(named: 'deviceId'),
          fileName: 'viagem-4k.mp4',
          length: payload.length,
          openRead: any(named: 'openRead'),
          rootId: destId,
          subPath: null,
          cancelToken: any(named: 'cancelToken'),
          onProgress: any(named: 'onProgress'),
          onPhase: any(named: 'onPhase'),
        ),
      ).thenAnswer((invocation) async {
        capturedSessionId = invocation.namedArguments[#sessionId] as String;
        capturedDeviceId = invocation.namedArguments[#deviceId] as String;
        final openRead =
            invocation.namedArguments[#openRead]
                as Stream<List<int>> Function(int, int);
        final chunks = await openRead(0, payload.length).toList();
        streamedBytes = Uint8List.fromList(chunks.expand((c) => c).toList());
        if (!uploadCompleted.isCompleted) uploadCompleted.complete();
        return ChunkUploadResponse(
          success: true,
          isComplete: true,
          bytesReceived: payload.length,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: RemoteFileManagerPage(
            client: mockClient,
            initialRootId: destId,
            deviceId: 'pc123base36',
            pickFiles: () async => [
              PlatformFile(
                name: 'viagem-4k.mp4',
                path: diskFile.path,
                size: payload.length,
                bytes: payload,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.upload_file_outlined));
      await tester.pump();
      for (var i = 0; i < 30 && !uploadCompleted.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(uploadCompleted.isCompleted, isTrue);
      await tester.pumpAndSettle();

      expect(capturedSessionId, isNotNull);
      expect(capturedSessionId, matches(uuidV4Pattern));
      expect(capturedDeviceId, isNotNull);
      expect(capturedDeviceId, matches(uuidV4Pattern));
      expect(capturedDeviceId, isNot('pc123base36'));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(transferDeviceIdPrefsKey), capturedDeviceId);
      expect(streamedBytes, equals(payload));

      verifyNever(
        () => mockClient.uploadInboundFile(
          fileName: any(named: 'fileName'),
          bytes: any(named: 'bytes'),
          expectedSha256: any(named: 'expectedSha256'),
          rootId: any(named: 'rootId'),
          deviceId: any(named: 'deviceId'),
          subPath: any(named: 'subPath'),
          onSendProgress: any(named: 'onSendProgress'),
          cancelToken: any(named: 'cancelToken'),
        ),
      );
      expect(find.text('viagem-4k.mp4 enviado com sucesso!'), findsOneWidget);
    },
  );

  testWidgets(
    'Shows UploadPhase updates in banner without overflow and cancels with matching UUID v4 headers',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const destId = 'inbound';
      final tempDir = Directory.systemTemp.createTempSync('rfm-cancel-test-');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final payload = Uint8List(1024 * 1024);
      final diskFile = File('${tempDir.path}/viagem-4k.mp4');
      diskFile.writeAsBytesSync(payload, flush: true);

      final uploadStarted = Completer<void>();
      final uploadCompleter = Completer<ChunkUploadResponse>();
      String? capturedSessionId;
      String? capturedDeviceId;
      CancelToken? capturedCancelToken;
      void Function(UploadPhase)? capturedOnPhase;
      void Function(int)? capturedOnProgress;

      when(
        () => mockClient.listDestinations(),
      ).thenAnswer((_) async => const []);
      when(
        () => mockClient.browseDirectory(
          destId,
          subPath: null,
          deviceId: 'pc123base36',
        ),
      ).thenAnswer(
        (_) async => const DirectoryBrowseResult(
          rootId: destId,
          currentPath: '',
          items: [],
        ),
      );
      when(
        () => mockClient.cancelStreamUpload(any(), any()),
      ).thenAnswer((_) async {});
      when(
        () => mockClient.uploadStream(
          sessionId: any(named: 'sessionId'),
          deviceId: any(named: 'deviceId'),
          fileName: 'viagem-4k.mp4',
          length: payload.length,
          openRead: any(named: 'openRead'),
          rootId: destId,
          subPath: null,
          cancelToken: any(named: 'cancelToken'),
          onProgress: any(named: 'onProgress'),
          onPhase: any(named: 'onPhase'),
        ),
      ).thenAnswer((invocation) {
        capturedSessionId = invocation.namedArguments[#sessionId] as String;
        capturedDeviceId = invocation.namedArguments[#deviceId] as String;
        capturedCancelToken =
            invocation.namedArguments[#cancelToken] as CancelToken;
        capturedOnPhase =
            invocation.namedArguments[#onPhase] as void Function(UploadPhase)?;
        capturedOnProgress =
            invocation.namedArguments[#onProgress] as void Function(int)?;
        if (!uploadStarted.isCompleted) uploadStarted.complete();
        return uploadCompleter.future;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: RemoteFileManagerPage(
            client: mockClient,
            initialRootId: destId,
            deviceId: 'pc123base36',
            pickFiles: () async => [
              PlatformFile(
                name: 'viagem-4k.mp4',
                path: diskFile.path,
                size: payload.length,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('file_manager_more_actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enviar arquivos'));
      await tester.pump();
      for (var i = 0; i < 30 && !uploadStarted.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(uploadStarted.isCompleted, isTrue);
      await tester.pump();

      expect(
        find.byKey(const ValueKey('active_upload_banner')),
        findsOneWidget,
      );
      expect(find.text('viagem-4k.mp4'), findsOneWidget);
      expect(find.text('Conectando ao PC…'), findsOneWidget);

      capturedOnPhase?.call(UploadPhase.legacyPreparing);
      await tester.pump();
      expect(find.text('Preparando arquivo para envio…'), findsOneWidget);

      capturedOnProgress?.call(payload.length ~/ 2);
      capturedOnPhase?.call(UploadPhase.sending);
      await tester.pump();
      expect(find.textContaining('50%'), findsOneWidget);

      capturedOnPhase?.call(UploadPhase.validating);
      await tester.pump();
      expect(find.text('Validando integridade no PC…'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('cancel_upload_button')));
      uploadCompleter.completeError(
        DioException(
          requestOptions: RequestOptions(path: '/api/transfers/upload/session'),
          type: DioExceptionType.cancel,
        ),
      );
      await tester.pumpAndSettle();

      expect(capturedCancelToken?.isCancelled, isTrue);
      expect(capturedSessionId, matches(uuidV4Pattern));
      expect(capturedDeviceId, matches(uuidV4Pattern));
      verify(
        () => mockClient.cancelStreamUpload(
          capturedSessionId!,
          capturedDeviceId!,
        ),
      ).called(1);
      expect(find.byKey(const ValueKey('active_upload_banner')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'StatusTransferCard download button maintains >= 48dp height at 200% text scale',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatusTransferCard(
                targetPcName: 'Workstation',
                outboundFiles: [
                  TransferItem(
                    name: 'demo.pdf',
                    sizeBytes: 4096,
                    sha256: 'abcdef1234567890',
                    modifiedAtUtc: DateTime.utc(2026, 10, 17),
                  ),
                ],
                loading: false,
                error: null,
                pendingDownloads: const {},
                uploadingInbound: false,
                onOpenRemoteFileManager: () {},
                onRefresh: () {},
                onDownloadFile: (_) {},
                onPickAndSendFile: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final downloadBtn = find.ancestor(
        of: find.text('Baixar'),
        matching: find.byType(OutlinedButton),
      );
      expect(downloadBtn, findsOneWidget);
      expect(tester.getSize(downloadBtn).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [320.0, 360.0, 390.0]) {
    testWidgets(
      'Compact width ${width.toInt()}dp with upload enabled shows at most 2 trailing actions and folds secondary tools into Mais ações',
      (tester) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var browseCalls = 0;
        when(
          () => mockClient.browseDirectory(
            'inbound',
            subPath: null,
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer((_) async {
          browseCalls++;
          return DirectoryBrowseResult(
            rootId: 'inbound',
            currentPath: '',
            items: testItemsRoot,
          );
        });
        when(() => mockClient.listDestinations()).thenAnswer(
          (_) async => const [
            DestinationFolder(id: 'dest-videos', name: 'Vídeos', icon: 'movie'),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => RemoteFileManagerPage(
                            client: mockClient,
                            initialRootId: 'inbound',
                            targetPcName: 'PC Escritório',
                          ),
                        ),
                      );
                    },
                    child: const Text('Abrir'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final appBar = tester.widget<AppBar>(find.byType(AppBar));
        expect(appBar.actions, isNotNull);
        expect(appBar.actions!.length, lessThanOrEqualTo(2));

        // Primary controls visible inline
        expect(
          find.byKey(const ValueKey('root_switcher_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('file_manager_more_actions')),
          findsOneWidget,
        );

        // Secondary controls folded out of the AppBar
        expect(
          find.byKey(const ValueKey('create_folder_button')),
          findsNothing,
        );
        expect(find.byTooltip('Enviar arquivos'), findsNothing);
        expect(find.byTooltip('Atualizar'), findsNothing);

        // Title stays readable with >= 140dp on 360dp+ phones
        final titleRect = tester.getRect(find.text('Gerenciador de Arquivos'));
        if (width >= 360) {
          expect(titleRect.width, greaterThanOrEqualTo(140));
        }

        // Open overflow menu and verify upload, create folder, and refresh
        await tester.tap(
          find.byKey(const ValueKey('file_manager_more_actions')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Enviar arquivos'), findsOneWidget);
        expect(find.text('Nova pasta'), findsOneWidget);
        expect(find.text('Atualizar'), findsOneWidget);

        final callsBefore = browseCalls;
        await tester.tap(find.text('Atualizar'));
        await tester.pumpAndSettle();
        expect(browseCalls, greaterThan(callsBefore));
      },
    );
  }

  testWidgets(
    'Compact overflow menu omits upload and create folder on outbound root',
    (tester) async {
      tester.view.physicalSize = const Size(360, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      when(
        () => mockClient.browseDirectory(
          'outbound',
          subPath: null,
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer(
        (_) async => DirectoryBrowseResult(
          rootId: 'outbound',
          currentPath: '',
          items: testItemsRoot,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(home: RemoteFileManagerPage(client: mockClient)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('file_manager_more_actions')));
      await tester.pumpAndSettle();

      expect(find.text('Enviar arquivos'), findsNothing);
      expect(find.text('Nova pasta'), findsNothing);
      expect(find.text('Atualizar'), findsOneWidget);
    },
  );

  testWidgets(
    'Expanded width 600dp preserves full 4-button action row when upload is enabled',
    (tester) async {
      tester.view.physicalSize = const Size(600, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      when(
        () => mockClient.browseDirectory(
          'inbound',
          subPath: null,
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer(
        (_) async => DirectoryBrowseResult(
          rootId: 'inbound',
          currentPath: '',
          items: testItemsRoot,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RemoteFileManagerPage(
            client: mockClient,
            initialRootId: 'inbound',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('create_folder_button')),
        findsOneWidget,
      );
      expect(find.byTooltip('Enviar arquivos'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('root_switcher_button')),
        findsOneWidget,
      );
      expect(find.byTooltip('Atualizar'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('file_manager_more_actions')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Alterar Raiz marks active root with check icon, accent weight, and semantic selected state',
    (tester) async {
      const customDestId = 'dest-docs-1';
      when(() => mockClient.listDestinations()).thenAnswer(
        (_) async => const [
          DestinationFolder(id: customDestId, name: 'Documentos', icon: 'doc'),
        ],
      );
      for (final root in ['outbound', 'inbound', customDestId]) {
        when(
          () => mockClient.browseDirectory(
            root,
            subPath: null,
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async => DirectoryBrowseResult(
            rootId: root,
            currentPath: '',
            items: testItemsRoot,
          ),
        );
      }

      await tester.pumpWidget(
        MaterialApp(home: RemoteFileManagerPage(client: mockClient)),
      );
      await tester.pumpAndSettle();

      Future<void> expectActiveRootInMenu(String expectedActiveLabel) async {
        await tester.tap(find.byKey(const ValueKey('root_switcher_button')));
        await tester.pumpAndSettle();

        final menuItems = find.byType(PopupMenuItem<String>);
        expect(menuItems, findsNWidgets(3));

        for (final label in [
          'Pasta de saída',
          'Pasta de entrada',
          'Documentos',
        ]) {
          final itemFinder = find.ancestor(
            of: find.descendant(of: menuItems, matching: find.text(label)),
            matching: menuItems,
          );
          expect(itemFinder, findsOneWidget);

          final isExpectedActive = label == expectedActiveLabel;
          final checkFinder = find.descendant(
            of: itemFinder,
            matching: find.byIcon(Icons.check),
          );
          expect(checkFinder, isExpectedActive ? findsOneWidget : findsNothing);

          final textWidget = tester.widget<Text>(
            find.descendant(of: itemFinder, matching: find.text(label)),
          );
          expect(
            textWidget.style?.fontWeight,
            isExpectedActive ? FontWeight.w600 : FontWeight.w400,
          );

          final semanticsWidget = tester.widget<Semantics>(
            find
                .descendant(
                  of: itemFinder,
                  matching: find.byWidgetPredicate(
                    (w) => w is Semantics && w.properties.selected != null,
                  ),
                )
                .first,
          );
          expect(semanticsWidget.properties.selected, isExpectedActive);
        }
      }

      // 1. Default outbound is active
      await expectActiveRootInMenu('Pasta de saída');

      // 2. Switch to inbound
      await tester.tap(
        find.descendant(
          of: find.byType(PopupMenuItem<String>),
          matching: find.text('Pasta de entrada'),
        ),
      );
      await tester.pumpAndSettle();
      await expectActiveRootInMenu('Pasta de entrada');

      // 3. Switch to custom destination
      await tester.tap(
        find.descendant(
          of: find.byType(PopupMenuItem<String>),
          matching: find.text('Documentos'),
        ),
      );
      await tester.pumpAndSettle();
      await expectActiveRootInMenu('Documentos');
    },
  );
}
