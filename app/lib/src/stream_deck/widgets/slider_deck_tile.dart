import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_client_config.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/stream_deck/buttons/colors.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

/// Shared client lifecycle and 100 ms debounced, coalescing write queue for
/// continuous slider deck tiles (monitor brightness, mixer, multi-target).
class SliderDeckClientSession<T> {
  SliderDeckClientSession({
    this.debounceDuration = const Duration(milliseconds: 100),
  });

  final Duration debounceDuration;

  CommandClient? _client;
  bool _ownsClient = false;
  String? _ownerPcId;
  bool _sending = false;
  T? _pendingValue;
  Timer? _debounce;
  String? signature;

  bool get isSending => _sending;
  bool get hasPendingWrite => _pendingValue != null;
  bool get isBusy => _sending || _pendingValue != null;
  bool get stillTargetsSelectedPc => kIsWeb || _ownerPcId == PcStore.currentId;

  void closeOwnedClient() {
    final existing = _client;
    final owns = _ownsClient;
    _client = null;
    _ownsClient = false;
    if (owns && existing != null) {
      existing.close();
    }
  }

  /// Resolves a [CommandClient] for the active PC (or injected web client),
  /// closing any newly created client if the widget unmounted or its signature
  /// changed while awaiting [PcStore.current].
  Future<CommandClient?> resolveClient({
    required String requestSignature,
    required bool Function() isMounted,
    CommandClient Function(SavedPc pc)? clientFactory,
  }) async {
    CommandClient client;
    var ownsClient = false;
    String? ownerPcId;
    if (kIsWeb) {
      client = Injector.get<CommandClient>();
      ownerPcId = PcStore.currentId;
    } else {
      final pc = await PcStore.current();
      if (pc == null) {
        client = Injector.get<CommandClient>();
        ownerPcId = PcStore.currentId;
      } else {
        client = (clientFactory ?? createCommandClientForPc)(pc);
        ownsClient = true;
        ownerPcId = pc.id;
      }
    }

    if (!isMounted() || requestSignature != signature) {
      if (ownsClient) {
        client.close();
      }
      return null;
    }

    closeOwnedClient();
    _client = client;
    _ownsClient = ownsClient;
    _ownerPcId = ownerPcId;
    return client;
  }

  /// Coalesces rapid slider drag updates behind a [debounceDuration] timer.
  void queueWrite(
    T value, {
    required Future<void> Function(CommandClient client, T value) send,
    required VoidCallback onClientUnavailable,
    required VoidCallback onError,
  }) {
    _pendingValue = value;
    _debounce?.cancel();
    _debounce = Timer(
      debounceDuration,
      () => unawaited(
        drainQueue(
          send: send,
          onClientUnavailable: onClientUnavailable,
          onError: onError,
        ),
      ),
    );
  }

  /// Cancels any pending debounce timer and immediately flushes queued writes.
  void flushQueue({
    required Future<void> Function(CommandClient client, T value) send,
    required VoidCallback onClientUnavailable,
    required VoidCallback onError,
  }) {
    _debounce?.cancel();
    unawaited(
      drainQueue(
        send: send,
        onClientUnavailable: onClientUnavailable,
        onError: onError,
      ),
    );
  }

  Future<void> drainQueue({
    required Future<void> Function(CommandClient client, T value) send,
    required VoidCallback onClientUnavailable,
    required VoidCallback onError,
  }) async {
    if (_sending || _pendingValue == null) return;
    _sending = true;
    try {
      while (_pendingValue != null) {
        final nextValue = _pendingValue as T;
        _pendingValue = null;
        final client = _client;
        if (client == null || !stillTargetsSelectedPc) {
          onClientUnavailable();
          break;
        }
        try {
          await send(client, nextValue);
        } catch (_) {
          _pendingValue = null;
          onError();
          break;
        }
      }
    } finally {
      _sending = false;
      if (_pendingValue != null) {
        unawaited(
          drainQueue(
            send: send,
            onClientUnavailable: onClientUnavailable,
            onError: onError,
          ),
        );
      }
    }
  }

  void reset() {
    _debounce?.cancel();
    _pendingValue = null;
    closeOwnedClient();
  }

  void dispose() {
    reset();
  }
}

/// Shared presentation shell for Stream Deck slider tiles.
class SliderDeckTile extends StatelessWidget {
  const SliderDeckTile({
    super.key,
    required this.button,
    required this.label,
    required this.status,
    required this.loading,
    required this.loadingSemanticsLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.valueLabel,
    required this.semanticFormatterCallback,
    required this.disabled,
    required this.isErrorStatus,
    required this.onTap,
    required this.onLongPress,
    this.onDoubleTap,
    this.onLongPressHint,
    this.onDoubleTapHint,
    this.failed = false,
    this.divisions,
    this.onChanged,
    this.onChangeEnd,
  });

  final DeckButton button;
  final String label;
  final String status;
  final bool loading;
  final String loadingSemanticsLabel;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String valueLabel;
  final SemanticFormatterCallback semanticFormatterCallback;
  final bool disabled;
  final bool isErrorStatus;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onDoubleTap;
  final String? onLongPressHint;
  final String? onDoubleTapHint;
  final bool failed;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final foreground = DeckTile.foregroundOf(context);
    return DeckTile(
      color: parseHexColor(button.backgroundColor),
      failed: failed,
      onTap: onTap,
      onLongPress: onLongPress,
      onDoubleTap: onDoubleTap,
      onLongPressHint: onLongPressHint,
      onDoubleTapHint: onDoubleTapHint,
      radius: button.cornerRadius?.toDouble(),
      borderWidth: button.borderWidth?.toDouble(),
      borderColor: parseHexColor(button.borderColor),
      haptic: button.haptic,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: foreground.withValues(alpha: 0.8),
              ),
            ),
            Expanded(
              child: loading
                  ? Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: AccessibleProgressIndicator(
                          strokeWidth: 2,
                          semanticsLabel: loadingSemanticsLabel,
                        ),
                      ),
                    )
                  : LabeledSlider(
                      label: label,
                      value: value,
                      min: min,
                      max: max,
                      divisions: divisions,
                      valueLabel: valueLabel,
                      semanticFormatterCallback: semanticFormatterCallback,
                      onChanged: disabled ? null : onChanged,
                      onChangeEnd: disabled ? null : onChangeEnd,
                    ),
            ),
            Text(
              status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: isErrorStatus
                    ? Theme.of(context).colorScheme.error
                    : foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
