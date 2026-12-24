import 'dart:io';

import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:signalr_netcore/iretry_policy.dart';
import 'package:signalr_netcore/signalr_client.dart';

class _FakeHubConnection extends Mock implements HubConnection {
  HubConnectionState _state = HubConnectionState.Disconnected;
  ClosedCallback? closeCallback;
  ReconnectedCallback? reconnectedCallback;
  Future<void> Function()? onStart;

  @override
  HubConnectionState? get state => _state;

  @override
  void on(String methodName, MethodInvocationFunc newMethod) {}

  @override
  void onclose(ClosedCallback callback) {
    closeCallback = callback;
  }

  @override
  void onreconnecting(ReconnectingCallback callback) {}

  @override
  void onreconnected(ReconnectedCallback callback) {
    reconnectedCallback = callback;
  }

  @override
  Future<void>? start() async {
    _state = HubConnectionState.Connecting;
    try {
      if (onStart != null) {
        await onStart!();
      }
      _state = HubConnectionState.Connected;
    } catch (_) {
      _state = HubConnectionState.Disconnected;
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    _state = HubConnectionState.Disconnected;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SignalR TLS certificate mismatch handling', () {
    test(
      'retry policy returns null on TLS/Handshake errors and retries transient errors',
      () {
        final policy = SignalRService.createRetryPolicy();

        expect(
          policy.nextRetryDelayInMilliseconds(
            RetryContext(
              0,
              0,
              const HandshakeException('CERTIFICATE_VERIFY_FAILED'),
            ),
          ),
          isNull,
        );
        expect(
          policy.nextRetryDelayInMilliseconds(
            RetryContext(1, 2000, const TlsException('TLS handshake failed')),
          ),
          isNull,
        );
        expect(
          policy.nextRetryDelayInMilliseconds(
            RetryContext(
              0,
              0,
              Exception('HandshakeException: Handshake error in client'),
            ),
          ),
          isNull,
        );

        // Transient network failures keep retrying.
        expect(
          policy.nextRetryDelayInMilliseconds(
            RetryContext(0, 0, const SocketException('Connection refused')),
          ),
          0,
        );
        expect(
          policy.nextRetryDelayInMilliseconds(
            RetryContext(0, 1, Exception('Connection reset by peer')),
          ),
          2000,
        );
      },
    );

    test(
      'init sets isCertMismatch and halts retry timer on HandshakeException',
      () async {
        final fakeHub = _FakeHubConnection()
          ..onStart = () async {
            throw const HandshakeException('CERTIFICATE_VERIFY_FAILED');
          };
        final service = SignalRService(
          retryDelaysMs: const [50],
          hubConnectionFactory: (_, __) => fakeHub,
        );
        addTearDown(service.dispose);

        await service.init('https://192.168.1.10:4788', bearerToken: 'tok');

        expect(service.isCertMismatch.value, isTrue);
        expect(service.hasPendingRetry, isFalse);
      },
    );

    test(
      'init schedules retry and leaves isCertMismatch false on SocketException',
      () async {
        final fakeHub = _FakeHubConnection()
          ..onStart = () async {
            throw const SocketException('Connection refused');
          };
        final service = SignalRService(
          retryDelaysMs: const [5000],
          hubConnectionFactory: (_, __) => fakeHub,
        );
        addTearDown(service.dispose);

        await service.init('https://192.168.1.10:4788', bearerToken: 'tok');

        expect(service.isCertMismatch.value, isFalse);
        expect(service.hasPendingRetry, isTrue);
      },
    );

    test(
      'onclose with TLS error sets isCertMismatch and halts retries; updateUrl clears it',
      () async {
        var attempt = 0;
        late _FakeHubConnection currentHub;
        final service = SignalRService(
          retryDelaysMs: const [5000],
          hubConnectionFactory: (_, __) {
            attempt++;
            currentHub = _FakeHubConnection();
            return currentHub;
          },
        );
        addTearDown(service.dispose);

        await service.init('https://192.168.1.10:4788', bearerToken: 'tok');
        expect(service.isCertMismatch.value, isFalse);

        currentHub.closeCallback?.call(
          error: Exception('TlsException: CERTIFICATE_VERIFY_FAILED'),
        );

        expect(service.isCertMismatch.value, isTrue);
        expect(service.hasPendingRetry, isFalse);

        // Re-pairing updates URL with a new certificate pin and clears isCertMismatch.
        await service.updateUrl(
          'https://192.168.1.10:4788',
          bearerToken: 'new-tok',
          certificatePin: 'aa:bb:cc',
        );
        expect(attempt, 2);
        expect(service.isCertMismatch.value, isFalse);
        expect(service.connectionStatus.value, 'Connected');
      },
    );

    test('onreconnected resets isCertMismatch to false', () async {
      late _FakeHubConnection hub;
      final service = SignalRService(
        hubConnectionFactory: (_, __) {
          hub = _FakeHubConnection();
          return hub;
        },
      );
      addTearDown(service.dispose);

      await service.init('https://192.168.1.10:4788', bearerToken: 'tok');
      service.isCertMismatch.value = true;

      hub.reconnectedCallback?.call(connectionId: 'conn-2');

      expect(service.isCertMismatch.value, isFalse);
      expect(service.connectionStatus.value, 'Connected');
    });
  });
}
