import 'dart:async';

import 'package:command/core/i18n/i18n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../home/friendly_pc_error.dart';
import 'desktop_stream_models.dart';

/// Manages the native `command/pc_audio_stream` MethodChannel lifecycle and
/// reactive state for the low-latency PC audio stream.
class PcAudioStreamBridge {
  PcAudioStreamBridge({
    required this.onStateChanged,
    bool? audioSupportedForTesting,
    MethodChannel? channel,
  }) : _audioSupportedForTesting = audioSupportedForTesting,
       _channel = channel ?? _defaultChannel;

  static const MethodChannel _defaultChannel = MethodChannel(
    'command/pc_audio_stream',
  );
  static PcAudioStreamBridge? _activeBridge;
  static bool _channelHandlerRegistered = false;

  final VoidCallback onStateChanged;
  final bool? _audioSupportedForTesting;
  final MethodChannel _channel;

  bool _enabled = false;
  PcAudioStreamState _state = PcAudioStreamState.idle;
  String? _errorMessage;
  bool _isDisposed = false;

  bool get isSupported =>
      _audioSupportedForTesting ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  bool get enabled => _enabled;
  PcAudioStreamState get state => _state;
  String? get errorMessage => _errorMessage;

  static String buildWebSocketUrl(String baseUrl) {
    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final wsBase = cleanBase
        .replaceFirst(RegExp(r'^https://', caseSensitive: false), 'wss://')
        .replaceFirst(RegExp(r'^http://', caseSensitive: false), 'ws://');
    return '$wsBase/api/stream/audio';
  }

  static String localizedErrorForCode(String? code, {Object? statusCode}) {
    if (code == 'STREAM_BUSY') {
      return tr('O áudio do PC já está em uso por outro dispositivo.');
    }
    if (code == 'AUDIO_UNAVAILABLE' ||
        code == 'AUDIO_STREAM_UNAVAILABLE' ||
        statusCode == 503) {
      return tr(
        'Captura de áudio indisponível no PC no momento. Verifique o dispositivo de saída.',
      );
    }
    return tr('Falha ao conectar ao áudio do PC.');
  }

  void _ensureChannelHandler() {
    _activeBridge = this;
    if (identical(_channel, _defaultChannel)) {
      if (!_channelHandlerRegistered) {
        _channelHandlerRegistered = true;
        _channel.setMethodCallHandler((call) async {
          final active = _activeBridge;
          if (active == null || active._isDisposed) return;
          await active.handleMethodCall(call);
        });
      }
    } else {
      _channel.setMethodCallHandler((call) async {
        if (_isDisposed) return;
        await handleMethodCall(call);
      });
    }
  }

  void clearError() {
    if (_isDisposed) return;
    if (_errorMessage == null && _state != PcAudioStreamState.error) {
      return;
    }
    _errorMessage = null;
    if (_state == PcAudioStreamState.error) {
      _state = PcAudioStreamState.idle;
    }
    onStateChanged();
  }

  Future<void> handleMethodCall(MethodCall call) async {
    if (_isDisposed) return;
    switch (call.method) {
      case 'onAudioConnected':
        if (_state == PcAudioStreamState.connecting ||
            _state == PcAudioStreamState.playing) {
          _state = PcAudioStreamState.playing;
          _enabled = true;
          _errorMessage = null;
          onStateChanged();
        }
      case 'onAudioError':
        final args = call.arguments is Map ? call.arguments as Map : const {};
        final code = args['code']?.toString();
        final statusCode = args['statusCode'];
        _enabled = false;
        _state = PcAudioStreamState.error;
        _errorMessage = localizedErrorForCode(code, statusCode: statusCode);
        onStateChanged();
      case 'onAudioClosed':
        if (_state == PcAudioStreamState.connecting ||
            _state == PcAudioStreamState.playing) {
          _enabled = false;
          _state = PcAudioStreamState.idle;
          _errorMessage = tr('A conexão de áudio do PC foi encerrada.');
          onStateChanged();
        } else if (_state != PcAudioStreamState.error) {
          _enabled = false;
          _state = PcAudioStreamState.idle;
          onStateChanged();
        }
    }
  }

  Future<void> setEnabled(
    bool enabled, {
    String? baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    if (_isDisposed) return;
    if (!enabled) {
      final wasActive =
          _enabled ||
          _state == PcAudioStreamState.connecting ||
          _state == PcAudioStreamState.playing;
      final hadError =
          _errorMessage != null || _state == PcAudioStreamState.error;
      _enabled = false;
      _state = PcAudioStreamState.idle;
      _errorMessage = null;
      if (wasActive || hadError) {
        onStateChanged();
      }
      if (wasActive) {
        await stopNative();
      }
      return;
    }
    if (!isSupported) return;
    if (baseUrl == null || baseUrl.isEmpty) return;

    _ensureChannelHandler();
    _enabled = true;
    _state = PcAudioStreamState.connecting;
    _errorMessage = null;
    onStateChanged();
    try {
      await _channel.invokeMethod('start', {
        'url': buildWebSocketUrl(baseUrl),
        'apiKey': apiKey,
        'bearerToken': bearerToken,
        'certificatePin': certificatePin,
      });
    } on MissingPluginException {
      if (_isDisposed) return;
      _enabled = false;
      _state = PcAudioStreamState.error;
      _errorMessage = tr('Áudio do PC não suportado neste dispositivo.');
      onStateChanged();
    } on PlatformException catch (e) {
      if (_isDisposed) return;
      _enabled = false;
      _state = PcAudioStreamState.error;
      _errorMessage = localizedErrorForCode(e.code);
      onStateChanged();
    } catch (e) {
      if (_isDisposed) return;
      _enabled = false;
      _state = PcAudioStreamState.error;
      _errorMessage = friendlyPcError(e);
      onStateChanged();
    }
  }

  Future<void> stopNative() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('stop');
    } on MissingPluginException {
      // Ignored in tests.
    } catch (_) {}
  }

  /// Resets local state during a full stream stop and returns whether native
  /// audio was active and needs an async stop call.
  bool resetForStop() {
    final wasActive = _enabled || _state != PcAudioStreamState.idle;
    _enabled = false;
    _state = PcAudioStreamState.idle;
    _errorMessage = null;
    return wasActive;
  }

  void applyTestingState({
    PcAudioStreamState? audioState,
    String? audioErrorMessage,
  }) {
    if (audioState != null) {
      _state = audioState;
      _enabled =
          audioState == PcAudioStreamState.connecting ||
          audioState == PcAudioStreamState.playing;
    }
    if (audioErrorMessage != null) {
      _errorMessage = audioErrorMessage;
    }
  }

  void dispose() {
    _isDisposed = true;
    if (identical(_activeBridge, this)) {
      _activeBridge = null;
      _channelHandlerRegistered = false;
      try {
        _channel.setMethodCallHandler(null);
      } catch (_) {}
    } else if (!identical(_channel, _defaultChannel)) {
      try {
        _channel.setMethodCallHandler(null);
      } catch (_) {}
    }
  }
}
