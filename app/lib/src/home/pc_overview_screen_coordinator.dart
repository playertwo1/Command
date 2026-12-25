import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../desktop_stream/desktop_stream_controller.dart';
import 'friendly_pc_error.dart';
import 'pc_overview_session_coordinator.dart';

/// Coordinates monitor selection, live stream controller state, and screenshot
/// capture for the active target PC.
class PcOverviewScreenCoordinator {
  PcOverviewScreenCoordinator({
    required this.session,
    required this.notifyChanged,
  });

  final PcOverviewSessionCoordinator session;
  final VoidCallback notifyChanged;

  final DesktopStreamController streamController = DesktopStreamController(
    decodePreview: true,
  );

  ScreenshotInfo? _lastScreenshot;
  Uint8List? _lastScreenshotBytes;
  bool _capturingScreenshot = false;
  String? _screenshotError;

  List<DisplayInfo> _displays = const [];
  String? _selectedDisplayId;
  bool _disposed = false;

  ScreenshotInfo? get lastScreenshot => _lastScreenshot;
  Uint8List? get lastScreenshotBytes => _lastScreenshotBytes;
  bool get capturingScreenshot => _capturingScreenshot;
  String? get screenshotError => _screenshotError;
  List<DisplayInfo> get displays => List<DisplayInfo>.unmodifiable(_displays);
  String? get selectedDisplayId => _selectedDisplayId;

  void resetForTargetSwitch() {
    _lastScreenshot = null;
    _lastScreenshotBytes = null;
    _screenshotError = null;
    _displays = const [];
    _selectedDisplayId = null;
    streamController.setDisplays(const []);
    streamController.setDisplayId(null);
  }

  Future<void> fetchDisplays() async {
    final c = session.targetClient;
    if (c == null) return;
    final generation = session.targetGeneration;
    try {
      final fetched = await c.getDisplays(deviceId: session.targetPc?.id);
      if (_disposed || generation != session.targetGeneration) return;
      _displays = fetched;
      if (_selectedDisplayId != null &&
          !_displays.any((d) => d.id == _selectedDisplayId)) {
        _selectedDisplayId = null;
      }
      if (_selectedDisplayId == null && _displays.isNotEmpty) {
        final primary = _displays.firstWhere(
          (d) => d.isPrimary,
          orElse: () => _displays.first,
        );
        _selectedDisplayId = primary.id;
      }
      streamController.setDisplays(_displays);
      streamController.setDisplayId(_selectedDisplayId);
      notifyChanged();
    } catch (_) {
      // Older PC servers without /api/v1/stream/displays stay on single-monitor mode.
    }
  }

  void selectDisplay(String? displayId) {
    final normalized = (displayId != null && displayId.trim().isNotEmpty)
        ? displayId.trim()
        : null;
    if (_selectedDisplayId == normalized) return;
    _selectedDisplayId = normalized;
    streamController.setDisplayId(normalized);
    notifyChanged();
  }

  Future<void> captureScreenshot({
    bool rethrowOnError = false,
    String? displayId,
    VoidCallback? onFinished,
  }) async {
    final c = session.targetClient;
    if (c == null) {
      final message = tr('Nenhum PC conectado está selecionado.');
      if (!_disposed) {
        _screenshotError = message;
        notifyChanged();
      }
      if (rethrowOnError) {
        throw StateError(message);
      }
      return;
    }
    if (_capturingScreenshot) {
      if (rethrowOnError) {
        throw StateError(tr('Já existe uma captura de tela em andamento.'));
      }
      return;
    }

    _capturingScreenshot = true;
    _screenshotError = null;
    notifyChanged();

    final reqId = 'sc_${DateTime.now().millisecondsSinceEpoch}';
    final effectiveDisplayId = displayId ?? _selectedDisplayId;

    try {
      final info = await c.captureScreenshot(
        requestId: reqId,
        deviceId: session.targetPc?.id,
        displayId: effectiveDisplayId,
      );

      final bytes = await c.getScreenshotBytes(
        info.id,
        deviceId: session.targetPc?.id,
      );

      if (!_disposed) {
        _lastScreenshot = info;
        _lastScreenshotBytes = bytes;
        _screenshotError = null;
        notifyChanged();
        onFinished?.call();
      }
    } catch (e) {
      if (!_disposed) {
        _screenshotError = friendlyScreenshotError(e);
        notifyChanged();
        onFinished?.call();
      }
      if (rethrowOnError) rethrow;
    } finally {
      if (!_disposed) {
        _capturingScreenshot = false;
        notifyChanged();
      }
    }
  }

  void dispose() {
    _disposed = true;
    streamController.dispose();
  }
}
