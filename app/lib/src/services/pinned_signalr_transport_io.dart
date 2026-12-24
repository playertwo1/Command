import 'dart:async';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:command/core/command_client/pinned_tls_client.dart';
import 'package:command/core/command_client/pinned_tls_client_io.dart'
    as tls_io;
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:signalr_netcore/errors.dart';
import 'package:signalr_netcore/ihub_protocol.dart';
import 'package:signalr_netcore/signalr_client.dart';

HttpConnectionOptions? createPinnedSignalROptions(
  PinnedTlsConfig config, {
  AccessTokenFactory? accessTokenFactory,
  Logger? logger,
}) {
  return HttpConnectionOptions(
    httpClient: PinnedSignalRHttpClient(config, logger: logger),
    transport: PinnedWebSocketTransport(
      config,
      accessTokenFactory: accessTokenFactory,
      logger: logger,
    ),
    accessTokenFactory: accessTokenFactory,
    logger: logger,
  );
}

/// [SignalRHttpClient] that routes SignalR HTTP negotiation requests through a
/// pinned TLS [http.Client] validating [config.certificatePin].
class PinnedSignalRHttpClient extends SignalRHttpClient {
  PinnedSignalRHttpClient(this._config, {Logger? logger}) : _logger = logger;

  final PinnedTlsConfig _config;
  final Logger? _logger;

  @override
  Future<SignalRHttpResponse> send(SignalRHttpRequest request) {
    if ((request.abortSignal != null) && request.abortSignal!.aborted == true) {
      return Future.error(AbortError());
    }
    if (request.method == null || request.method!.isEmpty) {
      return Future.error(ArgumentError('No method defined.'));
    }
    if (request.url == null || request.url!.isEmpty) {
      return Future.error(ArgumentError('No url defined.'));
    }

    return Future<SignalRHttpResponse>(() async {
      final uri = Uri.parse(request.url!);
      final httpClient = createPinnedHttpClient(_config);

      try {
        final abortFuture = Future<void>(() {
          final completer = Completer<void>();
          if (request.abortSignal != null) {
            request.abortSignal!.onabort = () {
              if (!completer.isCompleted) completer.completeError(AbortError());
            };
          }
          return completer.future;
        });

        final isJson =
            request.content != null &&
            request.content is String &&
            (request.content as String).startsWith('{');

        final headers = MessageHeaders();
        headers.setHeaderValue('X-Requested-With', 'FlutterHttpClient');
        headers.setHeaderValue(
          'content-type',
          isJson
              ? 'application/json;charset=UTF-8'
              : 'text/plain;charset=UTF-8',
        );
        headers.addMessageHeaders(request.headers);

        final resp =
            await Future.any([
                  _sendHttpRequest(httpClient, request, uri, headers),
                  abortFuture,
                ])
                as http.Response;

        if (request.abortSignal != null) {
          request.abortSignal!.onabort = null;
        }

        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          return SignalRHttpResponse(
            resp.statusCode,
            statusText: resp.reasonPhrase,
            content: resp.body,
          );
        }
        throw HttpError(resp.reasonPhrase, resp.statusCode);
      } finally {
        httpClient.close();
      }
    });
  }

  Future<http.Response> _sendHttpRequest(
    http.Client httpClient,
    SignalRHttpRequest request,
    Uri uri,
    MessageHeaders headers,
  ) {
    Future<http.Response> httpResponse;
    switch (request.method!.toLowerCase()) {
      case 'post':
        httpResponse = httpClient.post(
          uri,
          body: request.content,
          headers: headers.asMap,
        );
        break;
      case 'put':
        httpResponse = httpClient.put(
          uri,
          body: request.content,
          headers: headers.asMap,
        );
        break;
      case 'delete':
        httpResponse = httpClient.delete(
          uri,
          body: request.content,
          headers: headers.asMap,
        );
        break;
      case 'get':
      default:
        httpResponse = httpClient.get(uri, headers: headers.asMap);
    }

    if (request.timeout != null && request.timeout! > 0) {
      httpResponse = httpResponse.timeout(
        Duration(milliseconds: request.timeout!),
      );
    }
    _logger?.finest('PinnedSignalRHttpClient: ${request.method} ${uri.path}');
    return httpResponse;
  }
}

/// SignalR [ITransport] using `dart:io` [io.WebSocket.connect] with a custom
/// pinned [io.HttpClient] so every `wss://` upgrade enforces [PinnedTlsConfig].
class PinnedWebSocketTransport implements ITransport {
  PinnedWebSocketTransport(
    this._config, {
    AccessTokenFactory? accessTokenFactory,
    Logger? logger,
  }) : _accessTokenFactory = accessTokenFactory,
       _logger = logger;

  final PinnedTlsConfig _config;
  final AccessTokenFactory? _accessTokenFactory;
  final Logger? _logger;

  io.WebSocket? _webSocket;
  io.HttpClient? _ioClient;
  StreamSubscription<dynamic>? _webSocketListenSub;
  Future<void>? _pendingRelease;
  int _connectionAttempt = 0;
  int _notifiedCloseAttempt = -1;

  @override
  OnClose? onClose;

  @override
  OnReceive? onReceive;

  @override
  Future<void> connect(String? url, TransferFormat transferFormat) async {
    if (url == null || url.isEmpty) {
      throw ArgumentError('WebSocket url must not be empty.');
    }

    await _releaseResources();
    final attemptId = ++_connectionAttempt;

    final headers = <String, String>{};
    if (_accessTokenFactory != null) {
      final token = await _accessTokenFactory();
      if (token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    final wsUrl = url.replaceFirst('http', 'ws');
    final completer = Completer<void>();
    var opened = false;

    final ioClient = tls_io.createPinnedDartHttpClient(_config);
    _ioClient = ioClient;

    try {
      final socket = await io.WebSocket.connect(
        wsUrl,
        headers: headers,
        customClient: ioClient,
      );
      _webSocket = socket;
      opened = true;
      if (!completer.isCompleted) completer.complete();

      _webSocketListenSub = socket.listen(
        (Object? message) {
          if (onReceive != null) {
            try {
              onReceive!(message);
            } catch (error) {
              _logger?.severe(
                '(PinnedWebSocketTransport) error calling onReceive: $error',
              );
              unawaited(_close());
            }
          }
        },
        onError: (Object? error) {
          final e = error ?? 'Unknown websocket error';
          if (!completer.isCompleted) {
            completer.completeError(e);
          }
        },
        onDone: () async {
          if (attemptId == _connectionAttempt) {
            await _releaseResources();
          }
          if (opened) {
            if (attemptId == _connectionAttempt) {
              _notifyCloseOnce(attemptId);
            }
          } else if (!completer.isCompleted) {
            completer.completeError('There was an error with the transport.');
          }
        },
      );
    } catch (e) {
      ioClient.close(force: true);
      if (_ioClient == ioClient) _ioClient = null;
      if (!completer.isCompleted) {
        completer.completeError(e);
      }
    }

    return completer.future;
  }

  @override
  Future<void> send(Object data) {
    if (_webSocket != null) {
      if (data is String || data is Uint8List) {
        _webSocket!.add(data);
        return Future<void>.value();
      }
      throw GeneralError('Content type is not handled.');
    }
    return Future<void>.error(
      GeneralError('WebSocket is not in the OPEN state'),
    );
  }

  @override
  Future<void> stop() async {
    await _close();
  }

  Future<void> _releaseResources() {
    final sub = _webSocketListenSub;
    _webSocketListenSub = null;

    final ws = _webSocket;
    _webSocket = null;

    final client = _ioClient;
    _ioClient = null;

    if (sub == null && ws == null && client == null) {
      return _pendingRelease ?? Future<void>.value();
    }

    final previous = _pendingRelease;
    late final Future<void> releaseFuture;
    releaseFuture =
        () async {
          if (previous != null) {
            await previous;
          }
          if (sub != null) {
            try {
              await sub.cancel();
            } catch (error) {
              _logger?.finest(
                '(PinnedWebSocketTransport) error cancelling listener: $error',
              );
            }
          }
          if (ws != null) {
            try {
              await ws.close();
            } catch (error) {
              _logger?.finest(
                '(PinnedWebSocketTransport) error closing websocket: $error',
              );
            }
          }
          client?.close(force: true);
        }().whenComplete(() {
          if (identical(_pendingRelease, releaseFuture)) {
            _pendingRelease = null;
          }
        });
    _pendingRelease = releaseFuture;
    return releaseFuture;
  }

  void _notifyCloseOnce(int attemptId) {
    if (_notifiedCloseAttempt == attemptId) return;
    _notifiedCloseAttempt = attemptId;
    onClose?.call();
  }

  Future<void> _close() async {
    final attemptId = _connectionAttempt;
    await _releaseResources();
    _notifyCloseOnce(attemptId);
  }
}
