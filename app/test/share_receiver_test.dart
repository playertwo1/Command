import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/transfers/share_receiver_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockCommandClient extends Mock implements CommandClient {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bytes = utf8.encode('arquivo fictício');
  Stream<Uint8List> openRead(int start, int end) =>
      Stream.value(bytes.sublist(start, end));
  late MockCommandClient client;

  setUpAll(() => registerFallbackValue(CancelToken()));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    client = MockCommandClient();
    when(() => client.listDestinations()).thenAnswer((_) async => const []);
    when(
      () => client.cancelStreamUpload(any(), any()),
    ).thenAnswer((_) async {});
  });

  Future<void> showSheet(
    WidgetTester tester, {
    String name = 'documento.pdf',
    int? size,
    SavedPc? target,
    VoidCallback? onCompleted,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShareReceiverSheet(
            fileName: name,
            fileSize: size ?? bytes.length,
            openRead: openRead,
            client: client,
            targetPc: target,
            onCompleted: onCompleted,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<ChunkUploadResponse> upload({
    String root = 'inbound',
    String? policy,
  }) => client.uploadStream(
    sessionId: any(named: 'sessionId'),
    deviceId: any(named: 'deviceId'),
    fileName: 'documento.pdf',
    length: bytes.length,
    openRead: openRead,
    rootId: root,
    cancelToken: any(named: 'cancelToken'),
    confirmedOffset: any(named: 'confirmedOffset'),
    onProgress: any(named: 'onProgress'),
    onPhase: any(named: 'onPhase'),
    conflictPolicy: policy,
  );

  testWidgets('Mostra o arquivo e o PC de destino', (tester) async {
    await showSheet(
      tester,
      target: const SavedPc(
        id: 'pc-1',
        name: 'Meu Desktop',
        ip: '192.0.2.10',
        port: '5000',
      ),
    );
    expect(find.text('documento.pdf'), findsOneWidget);
    expect(find.text('Destino: Meu Desktop (pasta inbound)'), findsOneWidget);
  });

  testWidgets('Permite preparar arquivo acima de 100 MiB sem buffer', (
    tester,
  ) async {
    await showSheet(tester, size: 300 * 1024 * 1024);
    final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    expect(button.onPressed, isNotNull);
    expect(find.text('300.0 MB'), findsOneWidget);
  });

  testWidgets('Confirma o envio para inbound', (tester) async {
    when(upload).thenAnswer(
      (_) async => const ChunkUploadResponse(success: true, isComplete: true),
    );
    var completed = false;
    await showSheet(tester, onCompleted: () => completed = true);

    await tester.tap(find.text('Confirmar e Enviar para o PC'));
    await tester.pumpAndSettle();

    verify(upload).called(1);
    expect(
      find.text('Arquivo enviado com sucesso para a pasta inbound do PC!'),
      findsOneWidget,
    );
    expect(completed, isTrue);
  });

  testWidgets(
    'Mostra as etapas reais: conectando, enviando, validando e concluído',
    (tester) async {
      final release = Completer<ChunkUploadResponse>();
      void Function(UploadPhase)? emit;
      void Function(int)? progress;
      when(upload).thenAnswer((invocation) {
        emit =
            invocation.namedArguments[#onPhase] as void Function(UploadPhase);
        progress = invocation.namedArguments[#onProgress] as void Function(int);
        return release.future;
      });
      await showSheet(tester);

      await tester.tap(find.text('Confirmar e Enviar para o PC'));
      await tester.pump();
      expect(find.text('Conectando ao PC…'), findsOneWidget);

      emit!(UploadPhase.sending);
      progress!(4);
      await tester.pump();
      expect(
        find.textContaining('Enviando 4 B de ${bytes.length} B'),
        findsOneWidget,
      );

      emit!(UploadPhase.validating);
      await tester.pump();
      expect(find.textContaining('Validando no PC'), findsWidgets);
      expect(find.textContaining('Enviando 4 B'), findsNothing);

      release.complete(
        const ChunkUploadResponse(success: true, isComplete: true),
      );
      await tester.pumpAndSettle();
      expect(find.text('Concluído'), findsWidgets);
    },
  );

  testWidgets(
    'Avisa quando o PC é de versão anterior e lê tudo antes de enviar',
    (tester) async {
      final release = Completer<ChunkUploadResponse>();
      void Function(UploadPhase)? emit;
      when(upload).thenAnswer((invocation) {
        emit =
            invocation.namedArguments[#onPhase] as void Function(UploadPhase);
        return release.future;
      });
      await showSheet(tester);
      await tester.tap(find.text('Confirmar e Enviar para o PC'));
      await tester.pump();
      emit!(UploadPhase.legacyPreparing);
      await tester.pump();
      expect(find.textContaining('PC com versão anterior'), findsOneWidget);
      release.complete(
        const ChunkUploadResponse(success: true, isComplete: true),
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets('Mantém os dois arquivos só após confirmar a colisão', (
    tester,
  ) async {
    when(() => client.listDestinations()).thenAnswer(
      (_) async => const [
        DestinationFolder(id: 'abc', name: 'Séries', icon: 'tv'),
      ],
    );
    final request = RequestOptions(path: '/api/transfers/upload/session');
    when(() => upload(root: 'abc')).thenThrow(
      DioException(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          data: {'code': 'FILE_ALREADY_EXISTS'},
        ),
      ),
    );
    when(() => upload(root: 'abc', policy: 'keepBoth')).thenAnswer(
      (_) async => const ChunkUploadResponse(success: true, isComplete: true),
    );

    await showSheet(tester);
    await tester.tap(find.text('Séries'));
    await tester.pump();
    await tester.tap(find.text('Confirmar e Enviar para o PC'));
    await tester.pumpAndSettle();

    expect(find.text('Arquivo já existe'), findsOneWidget);
    await tester.tap(find.text('Manter os dois'));
    await tester.pumpAndSettle();

    verify(() => upload(root: 'abc', policy: 'keepBoth')).called(1);
    expect(
      find.text('Arquivo enviado com sucesso para "Séries" no PC!'),
      findsOneWidget,
    );
  });

  testWidgets('Cancela a requisição e pede ao PC para apagar a sessão', (
    tester,
  ) async {
    final response = Completer<ChunkUploadResponse>();
    CancelToken? token;
    when(upload).thenAnswer((invocation) {
      token = invocation.namedArguments[#cancelToken] as CancelToken;
      return response.future;
    });

    await showSheet(tester);
    await tester.tap(find.text('Confirmar e Enviar para o PC'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Cancelar envio'));
    response.complete(
      const ChunkUploadResponse(success: true, isComplete: true),
    );
    await tester.pumpAndSettle();

    expect(token?.isCancelled, isTrue);
    verify(() => client.cancelStreamUpload(any(), any())).called(1);
    expect(find.text('Envio cancelado.'), findsOneWidget);
    expect(find.text('Concluído'), findsNothing);
  });
}
