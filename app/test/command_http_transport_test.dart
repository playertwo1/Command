import 'package:command/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

class _CaptureAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];
  final Object? Function(RequestOptions options)? responder;

  _CaptureAdapter([this.responder]);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final payload = responder?.call(options) ?? '{}';
    final text = payload is String ? payload : payload.toString();
    return ResponseBody.fromString(
      text,
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('CommandHttpTransport', () {
    test(
      'configures baseUrl, default 5s timeout, and Accept-Language header',
      () async {
        final transport = CommandHttpTransport(baseUrl: 'http://10.0.0.1:4787');
        expect(transport.currentBaseUrl, 'http://10.0.0.1:4787');
        expect(
          transport.dio.options.connectTimeout,
          const Duration(seconds: 5),
        );

        final adapter = _CaptureAdapter();
        transport.dio.httpClientAdapter = adapter;
        await transport.dio.get('/api/ping');

        expect(adapter.requests, hasLength(1));
        expect(
          adapter.requests.first.headers[CommandHttpTransport
              .acceptLanguageHeader],
          AppLanguage.header,
        );
      },
    );

    test('preserves custom Dio instance without overriding connectTimeout', () {
      final customDio = Dio(
        BaseOptions(connectTimeout: const Duration(seconds: 12)),
      );
      final transport = CommandHttpTransport(
        baseUrl: 'http://10.0.0.2:4787',
        dio: customDio,
      );
      expect(transport.dio, same(customDio));
      expect(transport.dio.options.baseUrl, 'http://10.0.0.2:4787');
      expect(transport.dio.options.connectTimeout, const Duration(seconds: 12));
    });

    test(
      'setBaseUrl and setApiKey update shared transport for all domain clients',
      () async {
        final dio = Dio();
        final adapter = _CaptureAdapter((_) => '[]');
        dio.httpClientAdapter = adapter;

        final client = CommandClient(baseUrl: 'http://pc-a:4787', dio: dio);
        client.setBaseUrl('http://pc-b:4787');
        client.setApiKey('secret-123');

        expect(client.currentBaseUrl, 'http://pc-b:4787');
        expect(client.apiKey, 'secret-123');

        await client.integrations.getIntegrations();
        await client.transfers.listOutboundTransfers(deviceId: 'dev-9');

        expect(adapter.requests[0].baseUrl, 'http://pc-b:4787');
        expect(adapter.requests[0].headers['X-API-KEY'], 'secret-123');
        expect(adapter.requests[1].baseUrl, 'http://pc-b:4787');
        expect(adapter.requests[1].headers['X-API-KEY'], 'secret-123');
        expect(adapter.requests[1].headers['X-Device-Id'], 'dev-9');

        client.setApiKey('');
        expect(client.apiKey, isNull);
        client.setApiKey('abc');
        client.setApiKey(null);
        expect(client.apiKey, isNull);
      },
    );

    test('deviceHeaders and deviceOptions centralize X-Device-Id handling', () {
      final transport = CommandHttpTransport(baseUrl: 'http://localhost:4787');

      expect(transport.deviceHeaders(null), isEmpty);
      expect(transport.deviceHeaders('dev-1'), {'X-Device-Id': 'dev-1'});
      expect(
        transport.deviceHeaders('dev-1', extra: {'X-Upload-Session': 'sess-1'}),
        {'X-Device-Id': 'dev-1', 'X-Upload-Session': 'sess-1'},
      );

      expect(transport.deviceOptions(null), isNull);

      final optsWithDevice = transport.deviceOptions(
        'dev-2',
        responseType: ResponseType.bytes,
        extraHeaders: {'Range': 'bytes=0-10'},
      );
      expect(optsWithDevice, isNotNull);
      expect(optsWithDevice!.responseType, ResponseType.bytes);
      expect(optsWithDevice.headers, {
        'X-Device-Id': 'dev-2',
        'Range': 'bytes=0-10',
      });
    });
  });
}
