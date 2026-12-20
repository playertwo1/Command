import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/config/pairing_flow.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/pinned_signalr_transport_io.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:signalr_netcore/itransport.dart';

class _TrackingHttpClient implements HttpClient {
  _TrackingHttpClient(this._inner, this.id);

  final HttpClient _inner;
  final int id;
  bool closed = false;
  bool? closedWithForce;

  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;

  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;

  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;

  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => _inner.maxConnectionsPerHost = value;

  @override
  String? get userAgent => _inner.userAgent;
  @override
  set userAgent(String? value) => _inner.userAgent = value;

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addCredentials(url, realm, credentials);

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addProxyCredentials(host, port, realm, credentials);

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => _inner.authenticate = f;

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => _inner.authenticateProxy = f;

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => _inner.badCertificateCallback = callback;

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => _inner.connectionFactory = f;

  @override
  set findProxy(String Function(Uri url)? f) => _inner.findProxy = f;

  @override
  set keyLog(void Function(String line)? callback) => _inner.keyLog = callback;

  @override
  void close({bool force = false}) {
    if (!closed) {
      closed = true;
      closedWithForce = force;
    }
    _inner.close(force: force);
  }

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _inner.delete(host, port, path);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => _inner.deleteUrl(url);

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _inner.get(host, port, path);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => _inner.getUrl(url);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _inner.head(host, port, path);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => _inner.headUrl(url);

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) => _inner.open(method, host, port, path);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _inner.openUrl(method, url);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _inner.patch(host, port, path);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => _inner.patchUrl(url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _inner.post(host, port, path);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => _inner.postUrl(url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _inner.put(host, port, path);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => _inner.putUrl(url);
}

class _TrackingHttpOverrides extends HttpOverrides {
  final List<_TrackingHttpClient> clients = [];

  int get openCount => clients.where((c) => !c.closed).length;
  int get closedCount => clients.where((c) => c.closed).length;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final inner = super.createHttpClient(context);
    final tracked = _TrackingHttpClient(inner, clients.length + 1);
    clients.add(tracked);
    return tracked;
  }
}

class _RecordingAdapter implements HttpClientAdapter {
  bool closed = false;
  bool? closedWithForce;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString('{}', 200);
  }

  @override
  void close({bool force = false}) {
    closed = true;
    closedWithForce = force;
  }
}

class _NoopSignalRService extends SignalRService {
  final List<({String baseUrl, String? apiKey, String? bearer, String? pin})>
  updateCalls = [];

  @override
  Future<void> updateUrl(
    String baseUrl, {
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    updateCalls.add((
      baseUrl: baseUrl,
      apiKey: apiKey,
      bearer: bearerToken,
      pin: certificatePin,
    ));
  }

  @override
  Future<void> dispose() async {}
}

Future<({SecurityContext context, String sha256Pin, Directory tempDir})>
_createEphemeralTlsCert() async {
  final tempDir = await Directory.systemTemp.createTemp('cmd_lifecycle_tls_');
  final keyPath = '${tempDir.path}/server.key';
  final certPath = '${tempDir.path}/server.pem';
  final derPath = '${tempDir.path}/server.der';

  final genResult = await Process.run('openssl', [
    'req',
    '-x509',
    '-newkey',
    'rsa:2048',
    '-keyout',
    keyPath,
    '-out',
    certPath,
    '-days',
    '1',
    '-nodes',
    '-subj',
    '/CN=127.0.0.1',
  ]);
  if (genResult.exitCode != 0) {
    throw StateError('openssl req failed: ${genResult.stderr}');
  }

  final derResult = await Process.run('openssl', [
    'x509',
    '-in',
    certPath,
    '-outform',
    'DER',
    '-out',
    derPath,
  ]);
  if (derResult.exitCode != 0) {
    throw StateError('openssl x509 failed: ${derResult.stderr}');
  }

  final derBytes = await File(derPath).readAsBytes();
  final pin = sha256.convert(derBytes).toString().toLowerCase();

  final ctx = SecurityContext()
    ..useCertificateChain(certPath)
    ..usePrivateKey(keyPath);

  return (context: ctx, sha256Pin: pin, tempDir: tempDir);
}

void main() {
  group('PinnedTlsConfig value equality', () {
    test('normalizes host and certificatePin for == and hashCode', () {
      const a = PinnedTlsConfig(
        host: '192.168.1.10',
        port: 4788,
        certificatePin: 'abcdef012345',
      );
      const b = PinnedTlsConfig(
        host: ' 192.168.1.10 ',
        port: 4788,
        certificatePin: ' ABCDEF012345 ',
      );
      const differentHost = PinnedTlsConfig(
        host: '192.168.1.11',
        port: 4788,
        certificatePin: 'abcdef012345',
      );
      const differentPort = PinnedTlsConfig(
        host: '192.168.1.10',
        port: 5443,
        certificatePin: 'abcdef012345',
      );
      const differentPin = PinnedTlsConfig(
        host: '192.168.1.10',
        port: 4788,
        certificatePin: 'fedcba543210',
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(differentHost)));
      expect(a, isNot(equals(differentPort)));
      expect(a, isNot(equals(differentPin)));
    });
  });

  group('PinnedWebSocketTransport HttpClient lifecycle', () {
    test(
      'closes client #1 on remote socket close and client #2 on stop(), leaving zero open clients',
      () async {
        final overrides = _TrackingHttpOverrides();
        await HttpOverrides.runWithHttpOverrides(() async {
          final cert = await _createEphemeralTlsCert();
          final serverSockets = <WebSocket>[];
          final server = await HttpServer.bindSecure(
            InternetAddress.loopbackIPv4,
            0,
            cert.context,
          );
          final serverSub = server.listen((request) async {
            final ws = await WebSocketTransformer.upgrade(request);
            serverSockets.add(ws);
          });

          try {
            final config = PinnedTlsConfig(
              host: '127.0.0.1',
              port: server.port,
              certificatePin: cert.sha256Pin,
            );
            final transport = PinnedWebSocketTransport(config);
            var closeCompleter = Completer<void>();
            transport.onClose = ({Exception? error}) {
              if (!closeCompleter.isCompleted) {
                closeCompleter.complete();
              }
            };

            final url = 'https://127.0.0.1:${server.port}/deckHub';

            // 1) Initial connect opens HttpClient #1.
            await transport.connect(url, TransferFormat.Text);
            expect(overrides.clients, hasLength(1));
            expect(overrides.openCount, equals(1));
            expect(serverSockets, hasLength(1));

            // 2) Remote close triggers onDone -> releases HttpClient #1 before onClose.
            await serverSockets.first.close();
            await closeCompleter.future.timeout(const Duration(seconds: 5));

            expect(overrides.clients[0].closed, isTrue);
            expect(overrides.clients[0].closedWithForce, isTrue);
            expect(overrides.openCount, equals(0));

            // 3) Reconnect opens HttpClient #2.
            closeCompleter = Completer<void>();
            await transport.connect(url, TransferFormat.Text);
            expect(overrides.clients, hasLength(2));
            expect(overrides.openCount, equals(1));
            expect(serverSockets, hasLength(2));

            // 4) stop() closes HttpClient #2 -> zero open clients remain.
            await transport.stop();
            expect(overrides.clients[1].closed, isTrue);
            expect(overrides.clients[1].closedWithForce, isTrue);
            expect(overrides.openCount, equals(0));
            expect(overrides.closedCount, equals(2));
          } finally {
            for (final ws in serverSockets) {
              await ws.close();
            }
            await serverSub.cancel();
            await server.close(force: true);
            await cert.tempDir.delete(recursive: true);
          }
        }, overrides);
      },
    );

    test(
      'invokes onClose at most once when remote onDone and stop() both run for the same connection',
      () async {
        final overrides = _TrackingHttpOverrides();
        await HttpOverrides.runWithHttpOverrides(() async {
          final cert = await _createEphemeralTlsCert();
          final serverSockets = <WebSocket>[];
          final server = await HttpServer.bindSecure(
            InternetAddress.loopbackIPv4,
            0,
            cert.context,
          );
          final serverSub = server.listen((request) async {
            final ws = await WebSocketTransformer.upgrade(request);
            serverSockets.add(ws);
          });

          try {
            final config = PinnedTlsConfig(
              host: '127.0.0.1',
              port: server.port,
              certificatePin: cert.sha256Pin,
            );
            final transport = PinnedWebSocketTransport(config);
            var closeCount = 0;
            var firstClose = Completer<void>();
            transport.onClose = ({Exception? error}) {
              closeCount++;
              if (!firstClose.isCompleted) {
                firstClose.complete();
              }
            };

            final url = 'https://127.0.0.1:${server.port}/deckHub';
            await transport.connect(url, TransferFormat.Text);

            // Remote close fires onDone, then explicit stop() runs on the same connection.
            await serverSockets.first.close();
            await firstClose.future.timeout(const Duration(seconds: 5));
            await transport.stop();

            expect(closeCount, equals(1));
            expect(overrides.openCount, equals(0));

            // Reconnect resets the per-attempt guard so the next connection can notify once.
            firstClose = Completer<void>();
            await transport.connect(url, TransferFormat.Text);
            await transport.stop();
            await serverSockets.last.close();
            await Future<void>.delayed(const Duration(milliseconds: 50));

            expect(closeCount, equals(2));
            expect(overrides.openCount, equals(0));
          } finally {
            for (final ws in serverSockets) {
              await ws.close();
            }
            await serverSub.cancel();
            await server.close(force: true);
            await cert.tempDir.delete(recursive: true);
          }
        }, overrides);
      },
    );

    test(
      'connect() silently releases stale HttpClient and subscription before opening a new connection',
      () async {
        final overrides = _TrackingHttpOverrides();
        await HttpOverrides.runWithHttpOverrides(() async {
          final cert = await _createEphemeralTlsCert();
          final serverSockets = <WebSocket>[];
          final server = await HttpServer.bindSecure(
            InternetAddress.loopbackIPv4,
            0,
            cert.context,
          );
          final serverSub = server.listen((request) async {
            final ws = await WebSocketTransformer.upgrade(request);
            serverSockets.add(ws);
          });

          try {
            final config = PinnedTlsConfig(
              host: '127.0.0.1',
              port: server.port,
              certificatePin: cert.sha256Pin,
            );
            final transport = PinnedWebSocketTransport(config);
            var closeCount = 0;
            transport.onClose = ({Exception? error}) {
              closeCount++;
            };

            final url = 'https://127.0.0.1:${server.port}/deckHub';
            await transport.connect(url, TransferFormat.Text);
            expect(overrides.clients, hasLength(1));
            expect(overrides.openCount, equals(1));

            // Re-calling connect() without stop() silently closes client #1 without firing onClose.
            await transport.connect(url, TransferFormat.Text);
            expect(overrides.clients, hasLength(2));
            expect(overrides.clients[0].closed, isTrue);
            expect(overrides.clients[0].closedWithForce, isTrue);
            expect(overrides.openCount, equals(1));
            expect(closeCount, equals(0));

            await transport.stop();
            expect(overrides.clients[1].closed, isTrue);
            expect(overrides.openCount, equals(0));
            expect(closeCount, equals(1));
          } finally {
            for (final ws in serverSockets) {
              await ws.close();
            }
            await serverSub.cancel();
            await server.close(force: true);
            await cert.tempDir.delete(recursive: true);
          }
        }, overrides);
      },
    );
  });

  group('CommandHttpTransport adapter lifecycle and deduplication', () {
    test(
      'repeated configurePinnedHttps with different hosts or pins closes every replaced HttpClient',
      () async {
        final overrides = _TrackingHttpOverrides();
        await HttpOverrides.runWithHttpOverrides(() async {
          final certA = await _createEphemeralTlsCert();
          final certB = await _createEphemeralTlsCert();

          final serverA = await HttpServer.bindSecure(
            InternetAddress.loopbackIPv4,
            0,
            certA.context,
          );
          final serverB = await HttpServer.bindSecure(
            InternetAddress.loopbackIPv4,
            0,
            certB.context,
          );

          void handlePing(HttpRequest request) async {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'hostName': 'TEST-PC',
                  'status': 'ok',
                  'serverTimeUtc': DateTime.now().toUtc().toIso8601String(),
                }),
              );
            await request.response.close();
          }

          final subA = serverA.listen(handlePing);
          final subB = serverB.listen(handlePing);

          try {
            final client = CommandClient(
              baseUrl: 'https://127.0.0.1:${serverA.port}',
            );

            // 1) Pin to server A and make a request (creates HttpClient #1).
            client.configurePinnedHttps(
              baseUrl: 'https://127.0.0.1:${serverA.port}',
              bearerToken: 'tok-a',
              certificatePin: certA.sha256Pin,
            );
            await client.ping();
            expect(overrides.clients, hasLength(1));
            expect(overrides.openCount, equals(1));

            // 2) Switch to server B (different port + pin) -> closes HttpClient #1 immediately.
            client.configurePinnedHttps(
              baseUrl: 'https://127.0.0.1:${serverB.port}',
              bearerToken: 'tok-b',
              certificatePin: certB.sha256Pin,
            );
            expect(overrides.clients[0].closed, isTrue);
            expect(overrides.clients[0].closedWithForce, isTrue);

            await client.ping();
            expect(overrides.clients, hasLength(2));
            expect(overrides.openCount, equals(1));

            // 3) Switch to unpinned HTTP -> closes HttpClient #2 immediately.
            client.configureUnpinnedHttp(
              baseUrl: 'http://127.0.0.1:4787',
              apiKey: 'legacy-key',
            );
            expect(overrides.clients[1].closed, isTrue);
            expect(overrides.clients[1].closedWithForce, isTrue);
            expect(overrides.openCount, equals(0));

            // 4) Close owned client cleanly.
            client.close(force: true);
            expect(overrides.openCount, equals(0));
          } finally {
            await subA.cancel();
            await subB.cancel();
            await serverA.close(force: true);
            await serverB.close(force: true);
            await certA.tempDir.delete(recursive: true);
            await certB.tempDir.delete(recursive: true);
          }
        }, overrides);
      },
    );

    test(
      'repeating configurePinnedHttps or configureUnpinnedHttp with unchanged TLS settings keeps the same adapter instance',
      () {
        final pin = List.filled(64, 'a').join();
        final transport = CommandHttpTransport(
          baseUrl: 'http://10.0.0.1:4787',
        );
        final initialAdapter = transport.dio.httpClientAdapter;

        // Already unpinned -> configureUnpinnedHttp performs 0 swaps.
        transport.configureUnpinnedHttp(
          baseUrl: 'http://10.0.0.2:4787',
          apiKey: 'k1',
        );
        expect(transport.dio.httpClientAdapter, same(initialAdapter));
        expect(transport.currentBaseUrl, equals('http://10.0.0.2:4787'));
        expect(transport.apiKey, equals('k1'));
        expect(transport.bearerToken, isNull);
        expect(transport.certificatePin, isNull);

        // Transition to pinned HTTPS -> 1 swap.
        transport.configurePinnedHttps(
          baseUrl: 'https://10.0.0.1:4788',
          bearerToken: 'tok-1',
          certificatePin: pin,
        );
        final pinnedAdapter = transport.dio.httpClientAdapter;
        expect(pinnedAdapter, isNot(same(initialAdapter)));

        // Repeat pinned HTTPS with same host/port/pin (different case & token) -> 0 swaps.
        transport.configurePinnedHttps(
          baseUrl: 'https://10.0.0.1:4788',
          bearerToken: 'tok-2',
          certificatePin: pin.toUpperCase(),
        );
        expect(transport.dio.httpClientAdapter, same(pinnedAdapter));
        expect(transport.bearerToken, equals('tok-2'));

        // Transition back to unpinned HTTP -> 1 swap.
        transport.configureUnpinnedHttp(
          baseUrl: 'http://10.0.0.3:4787',
          apiKey: 'k2',
        );
        final unpinnedAdapter = transport.dio.httpClientAdapter;
        expect(unpinnedAdapter, isNot(same(pinnedAdapter)));
        expect(transport.bearerToken, isNull);
        expect(transport.certificatePin, isNull);
        expect(transport.apiKey, equals('k2'));

        // Repeat unpinned HTTP -> 0 swaps.
        transport.configureUnpinnedHttp(
          baseUrl: 'http://10.0.0.4:4787',
          apiKey: 'k3',
        );
        expect(transport.dio.httpClientAdapter, same(unpinnedAdapter));

        transport.close(force: true);
      },
    );

    test(
      'close() closes owned Dio but does not close injected custom Dio',
      () {
        final customAdapter = _RecordingAdapter();
        final customDio = Dio()..httpClientAdapter = customAdapter;
        final customClient = CommandClient(
          baseUrl: 'http://10.0.0.1:4787',
          dio: customDio,
        );
        customClient.close(force: true);
        expect(customAdapter.closed, isFalse);

        final ownedClient = CommandClient(baseUrl: 'http://10.0.0.1:4787');
        final ownedAdapter = _RecordingAdapter();
        ownedClient.transport.dio.httpClientAdapter = ownedAdapter;
        ownedClient.close(force: true);
        expect(ownedAdapter.closed, isTrue);
        expect(ownedAdapter.closedWithForce, isTrue);
      },
    );

    test(
      'configureCommandClientForPc performs at most one swap from pinned to unpinned and zero swaps when already unpinned',
      () {
        final pin = List.filled(64, 'c').join();
        final pinnedPc = SavedPc(
          id: 'pc-1',
          name: 'Pinned',
          ip: '192.168.1.10',
          port: '4787',
          controlPort: '4788',
          apiKey: 'legacy-1',
          controlCertificatePin: pin,
          controlCredential: 'bearer-1',
        );
        const unpinnedPc = SavedPc(
          id: 'pc-2',
          name: 'Legacy',
          ip: '192.168.1.20',
          port: '4787',
          apiKey: 'legacy-2',
        );

        final client = CommandClient(baseUrl: 'http://unset:4787');
        final initialAdapter = client.transport.dio.httpClientAdapter;

        // Already unpinned -> 0 swaps.
        configureCommandClientForPc(client, unpinnedPc);
        expect(client.transport.dio.httpClientAdapter, same(initialAdapter));

        // Unpinned -> pinned: 1 swap.
        configureCommandClientForPc(client, pinnedPc);
        final pinnedAdapter = client.transport.dio.httpClientAdapter;
        expect(pinnedAdapter, isNot(same(initialAdapter)));

        // Pinned -> unpinned: replace with tracking adapter to verify close + single swap.
        final sentinelAdapter = _RecordingAdapter();
        client.transport.dio.httpClientAdapter = sentinelAdapter;
        configureCommandClientForPc(client, unpinnedPc);
        final afterUnpinnedAdapter = client.transport.dio.httpClientAdapter;

        expect(sentinelAdapter.closed, isTrue);
        expect(sentinelAdapter.closedWithForce, isTrue);
        expect(afterUnpinnedAdapter, isNot(same(sentinelAdapter)));
        expect(client.currentBaseUrl, equals('http://192.168.1.20:4787'));
        expect(client.certificatePin, isNull);
        expect(client.bearerToken, isNull);
        expect(client.apiKey, equals('legacy-2'));

        // Repeating unpinned -> 0 swaps.
        configureCommandClientForPc(client, unpinnedPc);
        expect(
          client.transport.dio.httpClientAdapter,
          same(afterUnpinnedAdapter),
        );

        client.close(force: true);
      },
    );

    test(
      'PairingFlow._defaultApplyConnection performs at most one swap from pinned to unpinned and zero swaps when already unpinned',
      () async {
        await GetIt.I.reset();
        addTearDown(() async => GetIt.I.reset());

        final client = CommandClient(baseUrl: 'http://unset:4787');
        final signalR = _NoopSignalRService();
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);

        const flow = PairingFlow();
        final pin = List.filled(64, 'd').join();
        final initialAdapter = client.transport.dio.httpClientAdapter;

        // Already unpinned -> 0 swaps.
        await flow.applyConnection('http://192.168.1.30:4787', 'api-key-1');
        expect(client.transport.dio.httpClientAdapter, same(initialAdapter));
        expect(client.apiKey, equals('api-key-1'));
        expect(client.bearerToken, isNull);

        // Unpinned -> pinned: 1 swap.
        await flow.applyConnection(
          'https://192.168.1.30:4788',
          'bearer-tok',
          certificatePin: pin,
        );
        final pinnedAdapter = client.transport.dio.httpClientAdapter;
        expect(pinnedAdapter, isNot(same(initialAdapter)));

        // Pinned -> unpinned: closes prior adapter and performs 1 swap.
        final sentinelAdapter = _RecordingAdapter();
        client.transport.dio.httpClientAdapter = sentinelAdapter;
        await flow.applyConnection('http://192.168.1.31:4787', 'api-key-2');
        final afterUnpinnedAdapter = client.transport.dio.httpClientAdapter;

        expect(sentinelAdapter.closed, isTrue);
        expect(sentinelAdapter.closedWithForce, isTrue);
        expect(afterUnpinnedAdapter, isNot(same(sentinelAdapter)));
        expect(client.currentBaseUrl, equals('http://192.168.1.31:4787'));
        expect(client.certificatePin, isNull);
        expect(client.bearerToken, isNull);
        expect(client.apiKey, equals('api-key-2'));

        // Already unpinned again -> 0 swaps.
        await flow.applyConnection('http://192.168.1.32:4787', 'api-key-3');
        expect(
          client.transport.dio.httpClientAdapter,
          same(afterUnpinnedAdapter),
        );

        client.close(force: true);
      },
    );
  });
}
