import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:command/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'legacy PC: falls back to pre-hashed session and streams 300 MiB with bounded RSS',
    () async {
      const length = 300 * 1024 * 1024;
      const block = 4 * 1024 * 1024;
      final dir = await Directory.systemTemp.createTemp('command-stream-test-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/fixture.bin');
      final fixture = await file.open(mode: FileMode.write);
      await fixture.truncate(length);
      await fixture.close();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var confirmed = block;
      var requests = 0;
      final initialRss = ProcessInfo.currentRss;
      var peakRss = initialRss;
      String? sha;
      server.listen((request) async {
        if (request.method == 'POST') {
          final meta =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          expect(meta['totalSize'], length);
          if (meta['sha256'] == null) {
            // PC anterior: exige o SHA-256 na preparação e rejeita o pedido de digest tardio.
            request.response.statusCode = 400;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({'code': 'INVALID_METADATA'}));
            await request.response.close();
            return;
          }
          sha = meta['sha256'] as String;
        } else {
          expect(request.method, 'PUT');
          expect(request.uri.queryParameters['offset'], '$confirmed');
          expect(request.contentLength, block);
          var received = 0;
          await for (final bytes in request) {
            received += bytes.length;
          }
          expect(received, block);
          confirmed += received;
          requests++;
        }

        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'success': true,
            'isComplete': confirmed == length,
            'bytesReceived': confirmed,
          }),
        );
        await request.response.close();
      });

      final client = CommandClient(baseUrl: 'http://127.0.0.1:${server.port}');
      final progress = <int>[];
      final phases = <UploadPhase>[];
      final result = await client.uploadStream(
        sessionId: 'c6675c64-269d-403a-91fd-06adb0968129',
        deviceId: 'bd15ad2b-59fd-4450-a279-b412e76cbf48',
        fileName: 'fixture.bin',
        length: length,
        openRead: file.openRead,
        rootId: 'inbound',
        cancelToken: CancelToken(),
        onPhase: phases.add,
        onProgress: (bytes) {
          progress.add(bytes);
          final rss = ProcessInfo.currentRss;
          if (rss > peakRss) peakRss = rss;
        },
      );
      expect(result.isComplete, isTrue);
      expect(phases, contains(UploadPhase.legacyPreparing));
      expect(sha, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(progress.first, block);
      expect(progress.last, length);
      expect(requests, length ~/ block - 1);
      expect(peakRss - initialRss, lessThan(160 * 1024 * 1024));
      debugPrint('Crescimento amostrado de RSS: ${peakRss - initialRss} bytes');
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
