import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// PC falso com o contrato de digest tardio: preparação sem hash, blocos, finalização com digest.
class _FakePc {
  _FakePc(this.totalSize);

  final int totalSize;
  final events = <String>[];
  final received = BytesBuilder(copy: false);
  int confirmed = 0;
  bool published = false;
  int finalizeCalls = 0;
  String? finalDigest;
  late final HttpServer server;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> stop() => server.close(force: true);

  Future<void> _reply(
    HttpRequest r,
    int status,
    Map<String, Object?> body,
  ) async {
    r.response.statusCode = status;
    r.response.headers.contentType = ContentType.json;
    r.response.write(jsonEncode(body));
    await r.response.close();
  }

  Map<String, Object?> _state() => {
    'success': true,
    'lateDigest': true,
    'bytesReceived': confirmed,
    'isComplete': published,
    'awaitingDigest': !published && confirmed == totalSize,
  };

  Future<void> _handle(HttpRequest r) async {
    if (r.method == 'POST' && r.uri.path.endsWith('/finalize')) {
      final body = jsonDecode(await utf8.decoder.bind(r).join()) as Map;
      finalizeCalls++;
      events.add('finalize');
      final digest = body['sha256'] as String;
      if (published) {
        return _reply(
          r,
          finalDigest == digest ? 200 : 400,
          finalDigest == digest ? _state() : {'code': 'CHECKSUM_MISMATCH'},
        );
      }
      final actual = sha256.convert(received.toBytes()).toString();
      if (confirmed != totalSize || actual != digest) {
        return _reply(r, 400, {'code': 'CHECKSUM_MISMATCH'});
      }
      published = true;
      finalDigest = digest;
      return _reply(r, 200, _state());
    }
    if (r.method == 'POST') {
      final meta = jsonDecode(await utf8.decoder.bind(r).join()) as Map;
      events.add('prepare');
      expect(meta['lateDigest'], isTrue);
      expect(meta.containsKey('sha256'), isFalse);
      return _reply(r, 200, _state());
    }
    expect(r.method, 'PUT');
    final offset = int.parse(r.uri.queryParameters['offset']!);
    if (offset != confirmed) {
      return _reply(r, 409, {'code': 'INVALID_CHUNK_OFFSET'});
    }
    events.add('block@$offset');
    await for (final bytes in r) {
      received.add(bytes);
      confirmed += bytes.length;
    }
    await _reply(r, 200, _state());
  }
}

Uint8List _fixture(int n) =>
    Uint8List.fromList(List<int>.generate(n, (i) => (i * 31 + 7) & 0xff));

void main() {
  const block = 4 * 1024 * 1024;
  const sessionId = 'c6675c64-269d-403a-91fd-06adb0968129';
  const deviceId = 'bd15ad2b-59fd-4450-a279-b412e76cbf48';

  test(
    'starts immediately: no source read before prepare, first block before the rest is read',
    () async {
      final data = _fixture(block * 2 + 12345);
      final pc = _FakePc(data.length);
      await pc.start();
      addTearDown(pc.stop);
      final client = CommandClient(
        baseUrl: 'http://127.0.0.1:${pc.server.port}',
      );

      final reads = <String>[];
      Stream<List<int>> openRead(int start, int end) async* {
        // Fonte falsa: falha se alguém ler antes de a sessão ter sido preparada.
        expect(
          pc.events,
          contains('prepare'),
          reason: 'leitura antes da preparação',
        );
        reads.add('read@$start');
        for (var o = start; o < end; o += 65536) {
          yield data.sublist(o, o + 65536 > end ? end : o + 65536);
        }
      }

      final phases = <UploadPhase>[];
      final result = await client.uploadStream(
        sessionId: sessionId,
        deviceId: deviceId,
        fileName: 'f.bin',
        length: data.length,
        openRead: openRead,
        rootId: 'inbound',
        cancelToken: CancelToken(),
        onPhase: phases.add,
      );

      expect(result.isComplete, isTrue);
      expect(pc.events.first, 'prepare');
      // O primeiro bloco chega ao PC antes de o segundo ser lido.
      expect(
        pc.events.indexOf('block@0'),
        lessThan(pc.events.indexOf('block@$block')),
      );
      expect(reads, ['read@0', 'read@$block', 'read@${block * 2}']);
      expect(pc.events.last, 'finalize');
      expect(pc.published, isTrue);
      expect(pc.finalDigest, sha256.convert(data).toString());
      expect(phases, [
        UploadPhase.connecting,
        UploadPhase.sending,
        UploadPhase.validating,
        UploadPhase.done,
      ]);
    },
  );

  test(
    'empty file finalizes with the empty digest, without sending blocks',
    () async {
      final pc = _FakePc(0);
      await pc.start();
      addTearDown(pc.stop);
      final client = CommandClient(
        baseUrl: 'http://127.0.0.1:${pc.server.port}',
      );
      final result = await client.uploadStream(
        sessionId: sessionId,
        deviceId: deviceId,
        fileName: 'empty.bin',
        length: 0,
        openRead: (s, e) => const Stream.empty(),
        rootId: 'inbound',
        cancelToken: CancelToken(),
      );
      expect(result.isComplete, isTrue);
      expect(pc.events, ['prepare', 'finalize']);
      expect(pc.finalDigest, sha256.convert(const <int>[]).toString());
    },
  );

  test(
    'resume rebuilds only the confirmed prefix hash and sends the rest',
    () async {
      final data = _fixture(block + 5000);
      final pc = _FakePc(data.length)
        ..confirmed = block
        ..received.add(data.sublist(0, block));
      await pc.start();
      addTearDown(pc.stop);
      final client = CommandClient(
        baseUrl: 'http://127.0.0.1:${pc.server.port}',
      );
      final ranges = <String>[];
      final phases = <UploadPhase>[];
      await client.uploadStream(
        sessionId: sessionId,
        deviceId: deviceId,
        fileName: 'r.bin',
        length: data.length,
        openRead: (start, end) {
          ranges.add('$start-$end');
          return Stream.value(data.sublist(start, end));
        },
        rootId: 'inbound',
        cancelToken: CancelToken(),
        onPhase: phases.add,
      );
      expect(ranges, ['0-$block', '$block-${data.length}']);
      expect(pc.events.where((e) => e.startsWith('block@')), [
        'block@$block',
      ]); // sem retransmitir o prefixo
      expect(phases, contains(UploadPhase.resuming));
      expect(pc.finalDigest, sha256.convert(data).toString());
    },
  );

  test(
    'already published session returns the receipt without reading or sending anything',
    () async {
      final data = _fixture(1000);
      final pc = _FakePc(data.length)
        ..confirmed = data.length
        ..published = true
        ..finalDigest = sha256.convert(data).toString();
      await pc.start();
      addTearDown(pc.stop);
      final client = CommandClient(
        baseUrl: 'http://127.0.0.1:${pc.server.port}',
      );
      final result = await client.uploadStream(
        sessionId: sessionId,
        deviceId: deviceId,
        fileName: 'done.bin',
        length: data.length,
        openRead: (s, e) => throw StateError('não deve ler'),
        rootId: 'inbound',
        cancelToken: CancelToken(),
      );
      expect(result.isComplete, isTrue);
      expect(pc.finalizeCalls, 0);
    },
  );

  test(
    'source changed mid-send is detected and nothing is finalized',
    () async {
      final data = _fixture(block + 100);
      final pc = _FakePc(data.length);
      await pc.start();
      addTearDown(pc.stop);
      final client = CommandClient(
        baseUrl: 'http://127.0.0.1:${pc.server.port}',
      );
      await expectLater(
        client.uploadStream(
          sessionId: sessionId,
          deviceId: deviceId,
          fileName: 'short.bin',
          length: data.length,
          // A origem entrega menos bytes do que o tamanho anunciado.
          openRead: (s, e) => Stream.value(data.sublist(s, e - 1)),
          rootId: 'inbound',
          cancelToken: CancelToken(),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(pc.published, isFalse);
      expect(pc.finalizeCalls, 0);
      expect(pc.events, ['prepare']); // nenhum bloco parcial saiu
    },
  );

  test(
    'digest mismatch from the PC is surfaced and the app never reports success',
    () async {
      final data = _fixture(2048);
      final pc = _FakePc(data.length);
      await pc.start();
      addTearDown(pc.stop);
      // Corrompe o que o PC guarda: o digest enviado pelo app não confere.
      final client = CommandClient(
        baseUrl: 'http://127.0.0.1:${pc.server.port}',
      );
      await expectLater(
        client.uploadStream(
          sessionId: sessionId,
          deviceId: deviceId,
          fileName: 'bad.bin',
          length: data.length,
          openRead: (s, e) {
            pc.received.clear();
            pc.received.add(Uint8List(data.length)); // PC "recebeu" zeros
            return Stream.value(data.sublist(s, e));
          },
          rootId: 'inbound',
          cancelToken: CancelToken(),
        ),
        throwsA(isA<DioException>()),
      );
      expect(pc.published, isFalse);
    },
  );

  test(
    '401/403 on prepare does not downgrade to the legacy protocol',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var posts = 0;
      server.listen((r) async {
        posts++;
        r.response.statusCode = 403;
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode({'code': 'DESTINATION_EXPIRED'}));
        await r.response.close();
      });
      final client = CommandClient(baseUrl: 'http://127.0.0.1:${server.port}');
      await expectLater(
        client.uploadStream(
          sessionId: sessionId,
          deviceId: deviceId,
          fileName: 'x.bin',
          length: 10,
          openRead: (s, e) => throw StateError('não deve ler'),
          rootId: 'inbound',
          cancelToken: CancelToken(),
        ),
        throwsA(isA<DioException>()),
      );
      expect(posts, 1);
    },
  );
}
