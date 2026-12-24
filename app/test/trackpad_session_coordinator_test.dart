import 'dart:async';
import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/remote_input/trackpad_session_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSessionClient extends CommandClient {
  _FakeSessionClient({super.baseUrl = 'https://test.deck'});

  final List<String> calls = [];
  final List<Map<String, dynamic>> moveCalls = [];
  final List<Map<String, dynamic>> clickCalls = [];
  final List<String> textCalls = [];
  int closeCalls = 0;
  Completer<void>? endGate;

  Exception? startException;
  Completer<void>? startGate;
  Future<void> Function(double dx, double dy)? onMove;
  Future<void> Function(String text)? onText;
  Exception? inputException;

  @override
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) async {
    calls.add('start:${deviceId ?? ''}');
    if (startGate != null) {
      await startGate!.future;
    }
    if (startException != null) {
      throw startException!;
    }
    return RemoteControlSessionInfo(
      sessionId: 'sess-1',
      deviceId: deviceId ?? 'dev-1',
      timeoutSeconds: 60,
      isActive: true,
    );
  }

  @override
  Future<void> endRemoteInputSession({String? deviceId}) async {
    calls.add('end:${deviceId ?? ''}');
    if (endGate != null) {
      await endGate!.future;
    }
  }

  @override
  void close({bool force = false}) {
    closeCalls++;
    calls.add('close');
    super.close(force: force);
  }

  @override
  Future<void> sendMouseMove(double dx, double dy, {String? deviceId}) async {
    calls.add('move');
    moveCalls.add({'dx': dx, 'dy': dy, 'deviceId': deviceId});
    if (onMove != null) {
      await onMove!(dx, dy);
    }
  }

  @override
  Future<void> sendMouseClick(
    String button, {
    String action = 'click',
    double? normalizedX,
    double? normalizedY,
    String? deviceId,
    String? displayId,
  }) async {
    calls.add('click:$button:$action');
    if (inputException != null) {
      throw inputException!;
    }
    clickCalls.add({
      'button': button,
      'action': action,
      'normalizedX': normalizedX,
      'normalizedY': normalizedY,
      'deviceId': deviceId,
      if (displayId != null) 'displayId': displayId,
    });
  }

  @override
  Future<void> sendMouseScroll(
    int deltaX,
    int deltaY, {
    String? deviceId,
  }) async {
    calls.add('scroll');
  }

  @override
  Future<void> sendKeyInput(String key, {String? deviceId}) async {
    calls.add('key:$key');
    if (inputException != null) {
      throw inputException!;
    }
  }

  @override
  Future<void> sendTextInput(String text, {String? deviceId}) async {
    calls.add('text:$text');
    if (onText != null) {
      await onText!(text);
    }
    if (inputException != null) {
      throw inputException!;
    }
    textCalls.add(text);
  }
}

void main() {
  const pcA = SavedPc(
    id: 'pc-1',
    name: 'Desktop Alpha',
    ip: '192.168.1.10',
    port: '4787',
  );
  const pcB = SavedPc(
    id: 'pc-2',
    name: 'Laptop Beta',
    ip: '192.168.1.20',
    port: '4787',
  );

  group('TrackpadSessionCoordinator', () {
    late DesktopStreamController streamController;
    late List<TrackpadFeedbackMessage> feedbacks;

    setUp(() {
      streamController = DesktopStreamController();
      feedbacks = [];
    });

    tearDown(() {
      streamController.dispose();
    });

    test('sets error status when no client is configured', () async {
      final coordinator = TrackpadSessionCoordinator(
        streamController: streamController,
        loadPcs: () async => const [],
        loadCurrentPc: () async => null,
      );
      addTearDown(coordinator.dispose);

      await coordinator.bootstrapAndStartSession();

      expect(coordinator.status, RemoteInputStatus.error);
      expect(coordinator.statusMessage, tr('Bridge não configurada.'));
      expect(coordinator.isInputBlocked, isTrue);
      expect(coordinator.shouldShowStatusBanner, isTrue);
    });

    test(
      'transitions through connecting to connected and maps startSession exceptions',
      () async {
        final client = _FakeSessionClient();
        final coordinator = TrackpadSessionCoordinator(
          client: client,
          initialPc: pcA,
          availablePcs: const [pcA],
          streamController: streamController,
        );
        addTearDown(coordinator.dispose);

        // Pause stream start so unit test does not attempt a real HTTP stream connection.
        coordinator.toggleStream();

        final observedStatuses = <RemoteInputStatus>[];
        coordinator.addListener(() => observedStatuses.add(coordinator.status));

        await coordinator.startSession();
        expect(observedStatuses, [
          RemoteInputStatus.connecting,
          RemoteInputStatus.connected,
        ]);
        expect(coordinator.canSendInput, isTrue);
        expect(coordinator.shouldShowStatusBanner, isFalse);

        client.startException = const RemoteInputLockedException('PC locked');
        await coordinator.startSession();
        expect(coordinator.status, RemoteInputStatus.locked);
        expect(coordinator.statusMessage, 'PC locked');
        expect(coordinator.isInputBlocked, isTrue);

        client.startException = const RemoteInputForbiddenException(
          'Viewer only',
        );
        await coordinator.startSession();
        expect(coordinator.status, RemoteInputStatus.forbidden);
        expect(coordinator.isInputBlocked, isTrue);

        client.startException = const RemoteInputConflictException('In use');
        await coordinator.startSession();
        expect(coordinator.status, RemoteInputStatus.conflict);
        expect(coordinator.isInputBlocked, isTrue);

        client.startException = const RemoteInputSessionExpiredException(
          'NO_ACTIVE_SESSION',
        );
        await coordinator.startSession();
        expect(coordinator.status, RemoteInputStatus.expired);
        expect(
          coordinator.statusMessage,
          tr('Sessão expirada por inatividade (60s). Toque para reconectar.'),
        );
        expect(coordinator.isInputBlocked, isTrue);

        client.startException = Exception('network down');
        await coordinator.startSession();
        expect(coordinator.status, RemoteInputStatus.error);
        expect(
          coordinator.statusMessage,
          tr('Falha ao iniciar sessão de controle remoto.'),
        );
      },
    );

    test(
      'bootstraps PCs from loader and builds client via clientForPc',
      () async {
        final createdFor = <String>[];
        final clients = <String, _FakeSessionClient>{};

        final coordinator = TrackpadSessionCoordinator(
          streamController: streamController,
          loadPcs: () async => const [pcA, pcB],
          loadCurrentPc: () async => pcB,
          clientForPc: (pc) {
            createdFor.add(pc.id);
            return clients.putIfAbsent(pc.id, () => _FakeSessionClient());
          },
        );
        addTearDown(coordinator.dispose);
        coordinator.toggleStream();

        await coordinator.bootstrapAndStartSession();

        expect(coordinator.activePc?.id, pcB.id);
        expect(coordinator.availablePcs, hasLength(2));
        expect(createdFor, [pcB.id]);
        expect(coordinator.status, RemoteInputStatus.connected);
        expect(clients[pcB.id]!.calls, ['start:pc-2']);
      },
    );

    test(
      'switchPc serializes in-flight startSession before endSession and discards queued moves',
      () async {
        final clientA = _FakeSessionClient();
        final clientB = _FakeSessionClient();
        final startGateA = Completer<void>();
        clientA.startGate = startGateA;

        final coordinator = TrackpadSessionCoordinator(
          client: clientA,
          initialPc: pcA,
          availablePcs: const [pcA, pcB],
          clientForPc: (pc) => pc.id == pcB.id ? clientB : clientA,
          streamController: streamController,
        );
        addTearDown(coordinator.dispose);
        coordinator.toggleStream();

        // Kick off initial session start (still in-flight).
        final initialStart = coordinator.startSession();
        expect(clientA.calls, ['start:pc-1']);

        // Trigger PC switch while startSession is still pending.
        final switching = coordinator.switchPc(pcB);
        expect(coordinator.isSwitchingPc, isTrue);
        expect(coordinator.isInputBlocked, isTrue);

        // Concurrent switch to same/another PC is ignored while switching.
        await coordinator.switchPc(pcA);

        // endSession must not have been called yet because startSession is still pending.
        expect(clientA.calls, ['start:pc-1']);

        startGateA.complete();
        await Future.wait([initialStart, switching]);

        expect(coordinator.isSwitchingPc, isFalse);
        expect(coordinator.activePc?.id, pcB.id);
        expect(coordinator.status, RemoteInputStatus.connected);
        expect(clientA.calls, ['start:pc-1', 'end:pc-1']);
        expect(clientB.calls, ['start:pc-2']);
      },
    );

    test(
      'flushes pending moves before dispatching discrete relative click',
      () async {
        final moveGate = Completer<void>();
        final client = _FakeSessionClient()
          ..onMove = (dx, dy) async {
            if (!moveGate.isCompleted) {
              await moveGate.future;
            }
          };

        final coordinator = TrackpadSessionCoordinator(
          client: client,
          initialPc: pcA,
          availablePcs: const [pcA],
          streamController: streamController,
          pointerQueueMinDispatchInterval: Duration.zero,
        );
        addTearDown(coordinator.dispose);
        coordinator.toggleStream();

        await coordinator.startSession();

        coordinator.sendMouseMove(10, 5);
        coordinator.sendMouseMove(20, 15);
        final clickFuture = coordinator.sendMouseClick('left');

        // Click must wait for the in-flight + buffered moves to finish first.
        expect(client.clickCalls, isEmpty);

        moveGate.complete();
        await clickFuture;

        expect(client.calls, [
          'start:pc-1',
          'move',
          'move',
          'click:left:click',
        ]);
        expect(client.clickCalls, hasLength(1));
      },
    );

    test(
      'handleException maps text-too-large and throttles rate-limit feedback during cooldown',
      () async {
        final client = _FakeSessionClient();
        final coordinator = TrackpadSessionCoordinator(
          client: client,
          initialPc: pcA,
          availablePcs: const [pcA],
          streamController: streamController,
          onFeedback: feedbacks.add,
          rateLimitFeedbackCooldown: const Duration(milliseconds: 40),
        );
        addTearDown(coordinator.dispose);

        coordinator.handleException(
          const RemoteInputTextTooLargeException('Too long'),
        );
        expect(feedbacks, hasLength(1));
        expect(feedbacks.last.message, 'Too long');
        expect(feedbacks.last.severity, TrackpadFeedbackSeverity.error);
        expect(feedbacks.last.replaceCurrent, isFalse);

        // First rate-limit emits warning with replaceCurrent.
        coordinator.handleException(
          const RemoteInputRateLimitException('Slow down 1'),
        );
        expect(feedbacks, hasLength(2));
        expect(feedbacks.last.message, 'Slow down 1');
        expect(feedbacks.last.severity, TrackpadFeedbackSeverity.warning);
        expect(feedbacks.last.replaceCurrent, isTrue);

        // Repeated rate-limit within cooldown is suppressed.
        coordinator.handleException(
          const RemoteInputRateLimitException('Slow down 2'),
        );
        expect(feedbacks, hasLength(2));

        // After cooldown elapses, rate-limit feedback emits again.
        await Future<void>.delayed(const Duration(milliseconds: 60));
        coordinator.handleException(
          const RemoteInputRateLimitException('Slow down 3'),
        );
        expect(feedbacks, hasLength(3));
        expect(feedbacks.last.message, 'Slow down 3');
      },
    );

    test(
      'sendText validates empty and oversized payloads before calling client',
      () async {
        final client = _FakeSessionClient();
        final coordinator = TrackpadSessionCoordinator(
          client: client,
          initialPc: pcA,
          availablePcs: const [pcA],
          streamController: streamController,
          onFeedback: feedbacks.add,
        );
        addTearDown(coordinator.dispose);
        coordinator.toggleStream();
        await coordinator.startSession();

        expect(coordinator.sendText(''), isFalse);
        expect(client.textCalls, isEmpty);
        expect(feedbacks, isEmpty);

        expect(coordinator.sendText('a' * 501), isFalse);
        expect(client.textCalls, isEmpty);
        expect(feedbacks, hasLength(1));
        expect(feedbacks.last.severity, TrackpadFeedbackSeverity.error);

        expect(coordinator.sendText('hello'), isTrue);
        await Future<void>.delayed(Duration.zero);
        expect(client.textCalls, ['hello']);
      },
    );

    test(
      'keyboard queue preserves FIFO order and resets pending items on resetKeyboardQueue',
      () async {
        final inFlightGate = Completer<void>();
        final client = _FakeSessionClient();
        final coordinator = TrackpadSessionCoordinator(
          client: client,
          initialPc: pcA,
          availablePcs: const [pcA],
          streamController: streamController,
        );
        addTearDown(coordinator.dispose);
        coordinator.toggleStream();
        await coordinator.startSession();

        coordinator.enqueueText('abc');
        coordinator.sendKey('Backspace');
        coordinator.enqueueText('d');
        await Future<void>.delayed(Duration.zero);
        expect(client.calls, [
          'start:pc-1',
          'text:abc',
          'key:Backspace',
          'text:d',
        ]);

        // Verify resetKeyboardQueue drops buffered items while a request is in flight.
        client.onText = (text) async {
          if (text == 'first') {
            await inFlightGate.future;
          }
        };
        coordinator.enqueueText('first');
        coordinator.enqueueText('dropped');
        coordinator.resetKeyboardQueue();
        inFlightGate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(client.textCalls, ['abc', 'd', 'first']);
      },
    );

    test(
      'dispose discards buffered pointer deltas and serializes endSession',
      () async {
        final moveGate = Completer<void>();
        final client = _FakeSessionClient()
          ..onMove = (dx, dy) => moveGate.future;

        final coordinator = TrackpadSessionCoordinator(
          client: client,
          initialPc: pcA,
          availablePcs: const [pcA],
          streamController: streamController,
          pointerQueueMinDispatchInterval: Duration.zero,
        );
        coordinator.toggleStream();
        await coordinator.startSession();

        coordinator.sendMouseMove(5, 5);
        coordinator.sendMouseMove(10, 10);
        coordinator.dispose();
        moveGate.complete();
        await Future<void>.delayed(Duration.zero);

        // Only the first in-flight move fired; the second buffered delta was discarded on dispose.
        expect(client.moveCalls, hasLength(1));
        expect(client.calls.last, 'end:pc-1');
      },
    );

    test(
      'releases held mouse button before endSession and switchPc and clears lock when blocked',
      () async {
        final clientA = _FakeSessionClient();
        final clientB = _FakeSessionClient();
        var blockedCount = 0;

        final coordinator = TrackpadSessionCoordinator(
          client: clientA,
          initialPc: pcA,
          availablePcs: const [pcA, pcB],
          clientForPc: (pc) => pc.id == pcB.id ? clientB : clientA,
          streamController: streamController,
          onInputBlocked: () => blockedCount++,
        );
        addTearDown(coordinator.dispose);
        coordinator.toggleStream();
        await coordinator.startSession();

        // Hold left button, then switch PC -> must release left button on PC A before ending session.
        await coordinator.sendMouseClick('left', action: 'down');
        await coordinator.switchPc(pcB);

        expect(clientA.calls, [
          'start:pc-1',
          'click:left:down',
          'click:left:up',
          'end:pc-1',
        ]);
        expect(clientB.calls, ['start:pc-2']);
        expect(blockedCount, 1);

        // Hold left button on PC B, then session expires -> onInputBlocked fires and no stale up on endSession.
        await coordinator.sendMouseClick('left', action: 'down');
        coordinator.handleException(
          const RemoteInputSessionExpiredException('NO_ACTIVE_SESSION'),
        );
        expect(blockedCount, 2);

        await coordinator.endSession();
        expect(clientB.calls, ['start:pc-2', 'click:left:down', 'end:pc-2']);
      },
    );

    test(
      'closes owned CommandClient on switchPc and after endSession on dispose, leaving injected client open',
      () async {
        // 1. Constructor-injected client is never closed on switchPc or dispose.
        final injectedClient = _FakeSessionClient();
        final switchedClient = _FakeSessionClient()
          ..endGate = Completer<void>();

        final injectedCoordinator = TrackpadSessionCoordinator(
          client: injectedClient,
          initialPc: pcA,
          availablePcs: const [pcA, pcB],
          clientForPc: (_) => switchedClient,
          streamController: streamController,
        );
        injectedCoordinator.toggleStream();
        await injectedCoordinator.startSession();
        await injectedCoordinator.switchPc(pcB);
        expect(injectedClient.closeCalls, 0);

        // Dispose must wait for endSession() to finish before closing owned switchedClient.
        injectedCoordinator.dispose();
        await Future<void>.delayed(Duration.zero);
        expect(switchedClient.closeCalls, 0);

        switchedClient.endGate!.complete();
        await Future<void>.delayed(Duration.zero);
        expect(switchedClient.closeCalls, 1);
        expect(switchedClient.calls, containsAllInOrder(['end:pc-2', 'close']));
        expect(injectedClient.closeCalls, 0);

        // 2. Bootstrapped owned client is closed on switchPc and new owned client closed on dispose.
        final ownedA = _FakeSessionClient();
        final ownedB = _FakeSessionClient();
        final ownedCoordinator = TrackpadSessionCoordinator(
          initialPc: pcA,
          availablePcs: const [pcA, pcB],
          clientForPc: (pc) => pc.id == pcA.id ? ownedA : ownedB,
          streamController: streamController,
        );
        ownedCoordinator.toggleStream();
        await ownedCoordinator.bootstrapAndStartSession();
        expect(ownedA.closeCalls, 0);

        await ownedCoordinator.switchPc(pcB);
        expect(ownedA.closeCalls, 1);
        expect(ownedB.closeCalls, 0);

        ownedCoordinator.dispose();
        await Future<void>.delayed(Duration.zero);
        expect(ownedB.closeCalls, 1);
      },
    );
  });
}
