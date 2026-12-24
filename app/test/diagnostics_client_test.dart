import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubHttpClientAdapter implements HttpClientAdapter {
  _StubHttpClientAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('DiagnosticsClient PC network diagnostics & server logs', () {
    test('getNetworkDiagnostics deserializes Bridge JSON response', () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:4787'));
      final adapter = _StubHttpClientAdapter((options) {
        expect(options.path, '/api/v1/diagnostics/network');
        return ResponseBody.fromString(
          jsonEncode({
            'generatedAtUtc': '2026-12-22T10:00:00Z',
            'hostName': 'DESKTOP-LAB',
            'overallStatus': 'pass',
            'listeners': [
              {
                'id': 'https',
                'protocol': 'TCP',
                'port': 4788,
                'listening': true,
                'detail': 'Listening on 4788',
              },
            ],
            'adapters': [
              {
                'name': 'Wi-Fi',
                'category': 'physical_lan',
                'hasGateway': true,
                'maskedIp': '192.168.*.***',
                'isPrivate': true,
              },
            ],
            'firewall': {
              'allRulesPresent': true,
              'rules': [
                {
                  'name': 'Command Bridge HTTPS',
                  'protocol': 'TCP',
                  'port': 4788,
                  'present': true,
                },
              ],
            },
            'checks': [
              {
                'id': 'firewall',
                'title': 'Windows Firewall',
                'status': 'pass',
                'summary': 'All rules present',
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });
      dio.httpClientAdapter = adapter;

      final client = CommandClient(baseUrl: 'http://127.0.0.1:4787', dio: dio);
      final report = await client.getNetworkDiagnostics(
        timeout: const Duration(seconds: 2),
      );

      expect(report, isNotNull);
      expect(report!.hostName, 'DESKTOP-LAB');
      expect(report.overallStatus, 'pass');
      expect(report.listeners.single.port, 4788);
      expect(report.listeners.single.listening, isTrue);
      expect(report.adapters.single.maskedIp, '192.168.*.***');
      expect(report.firewall.allRulesPresent, isTrue);
      expect(report.firewall.rules.single.name, 'Command Bridge HTTPS');
      expect(report.checks.single.status, 'pass');
    });

    test(
      'getServerLogs sends query parameters and deserializes entries',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:4787'));
        final adapter = _StubHttpClientAdapter((options) {
          expect(options.path, '/api/v1/diagnostics/logs');
          expect(options.queryParameters['limit'], 100);
          expect(options.queryParameters['minLevel'], 'Warn');
          expect(options.queryParameters['sanitize'], isTrue);
          return ResponseBody.fromString(
            jsonEncode({
              'generatedAtUtc': '2026-12-22T10:05:00Z',
              'source': 'Command.log',
              'sanitized': true,
              'truncated': false,
              'totalMatched': 2,
              'entries': [
                {
                  'timestamp': '2026-12-22 10:04:00.0000',
                  'level': 'Warn',
                  'logger': 'Command.Hubs.DeckHub',
                  'message': 'Slow client reconnect',
                },
                {
                  'timestamp': '2026-12-22 10:04:10.0000',
                  'level': 'Error',
                  'logger': 'Command.Services.MixerService',
                  'message': 'Audio endpoint lost',
                  'exception': 'System.IO.IOException: Lost device',
                },
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });
        dio.httpClientAdapter = adapter;

        final client = CommandClient(
          baseUrl: 'http://127.0.0.1:4787',
          dio: dio,
        );
        final logs = await client.getServerLogs(
          limit: 100,
          minLevel: 'Warn',
          sanitize: true,
          timeout: const Duration(seconds: 2),
        );

        expect(logs, isNotNull);
        expect(logs!.source, 'Command.log');
        expect(logs.sanitized, isTrue);
        expect(logs.truncated, isFalse);
        expect(logs.totalMatched, 2);
        expect(logs.entries.length, 2);
        expect(logs.entries.first.level, 'Warn');
        expect(logs.entries.last.exception, contains('IOException'));
      },
    );

    test(
      'getNetworkDiagnostics and getServerLogs return null on HTTP 404',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:4787'));
        dio.httpClientAdapter = _StubHttpClientAdapter(
          (_) => ResponseBody.fromString('Not Found', 404),
        );

        final client = CommandClient(
          baseUrl: 'http://127.0.0.1:4787',
          dio: dio,
        );
        expect(await client.getNetworkDiagnostics(), isNull);
        expect(await client.getServerLogs(), isNull);
      },
    );
  });
}
