import 'package:flutter/foundation.dart';
import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/signalr_service.dart';

class HomeCallAudioCoordinator {
  final CommandClient _client;
  final SignalRService _signalR;
  final Signal<String?> _commandError;

  late final callAudioState = signal<CallAudioPolicyState?>(null);
  late final isUpdatingCallAudio = signal(false);

  void Function()? _callAudioSubDispose;

  HomeCallAudioCoordinator({
    required CommandClient client,
    required SignalRService signalR,
    required Signal<String?> commandError,
  }) : _client = client,
       _signalR = signalR,
       _commandError = commandError {
    callAudioState.value = _signalR.callAudioState.value;
    _callAudioSubDispose = _signalR.callAudioState.subscribe((state) {
      callAudioState.value = state;
    });
  }

  Future<void> fetchCallAudioState() async {
    try {
      callAudioState.value = await _client.getCallAudioState();
    } on CallAudioUnsupportedException {
      // Servidor PC anterior ao recurso de call-audio: degrada em silêncio na tela de áudio.
    } catch (e) {
      debugPrint('DEBUG ERROR (call audio state): $e');
    }
  }

  Future<bool> resumeCallAudio({VoidCallback? onResumed}) async {
    if (isUpdatingCallAudio.value) return false;
    isUpdatingCallAudio.value = true;
    try {
      final result = await _client.resumeCallAudio();
      callAudioState.value = result.state;
      _commandError.value = null;
      onResumed?.call();
      return true;
    } catch (e) {
      _commandError.value = friendlyPcError(e);
      debugPrint('DEBUG ERROR (resume call audio): $e');
      return false;
    } finally {
      isUpdatingCallAudio.value = false;
    }
  }

  Future<bool> dismissCallAudio() async {
    if (isUpdatingCallAudio.value) return false;
    isUpdatingCallAudio.value = true;
    try {
      final result = await _client.dismissCallAudio();
      callAudioState.value = result.state;
      _commandError.value = null;
      return true;
    } catch (e) {
      _commandError.value = friendlyPcError(e);
      debugPrint('DEBUG ERROR (dismiss call audio): $e');
      return false;
    } finally {
      isUpdatingCallAudio.value = false;
    }
  }

  void dispose() {
    _callAudioSubDispose?.call();
    _callAudioSubDispose = null;
  }
}
