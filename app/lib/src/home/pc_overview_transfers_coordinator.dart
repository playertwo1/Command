import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../transfers/async_sha256.dart';
import 'friendly_pc_error.dart';
import 'pc_overview_session_coordinator.dart';

class DownloadProgressInfo {
  const DownloadProgressInfo({
    required this.receivedBytes,
    required this.totalBytes,
    this.bytesPerSecond,
  });

  final int receivedBytes;
  final int totalBytes;
  final double? bytesPerSecond;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;

  int? get percent => fraction == null ? null : (fraction! * 100).round();
}

class DownloadFileResult {
  const DownloadFileResult({
    required this.fileName,
    required this.isValid,
    this.shaPrefix,
    this.errorMessage,
    this.cancelled = false,
  });

  final String fileName;
  final bool isValid;
  final String? shaPrefix;
  final String? errorMessage;
  final bool cancelled;
}

/// Coordinates outbound file listings, downloads, progress throttling,
/// cancellation, and SHA-256 verification for the active target PC.
class PcOverviewTransfersCoordinator {
  PcOverviewTransfersCoordinator({
    required this.session,
    required this.notifyChanged,
  });

  final PcOverviewSessionCoordinator session;
  final VoidCallback notifyChanged;

  final Set<String> _pendingDownloads = {};
  final Map<String, DownloadProgressInfo> _downloadProgress = {};
  final Map<String, CancelToken> _downloadCancelTokens = {};

  List<TransferItem> _outboundFiles = [];
  bool _loadingTransfers = false;
  String? _transferError;
  bool _uploadingInbound = false;
  int _transfersGeneration = -1;
  bool _disposed = false;

  List<TransferItem> get outboundFiles => _outboundFiles;
  bool get loadingTransfers => _loadingTransfers;
  String? get transferError => _transferError;
  Set<String> get pendingDownloads => _pendingDownloads;
  Map<String, DownloadProgressInfo> get downloadProgress =>
      Map<String, DownloadProgressInfo>.unmodifiable(_downloadProgress);
  bool get uploadingInbound => _uploadingInbound;

  void resetForTargetSwitch() {
    _outboundFiles = [];
  }

  void setUploadingInbound(bool value) {
    if (_uploadingInbound == value) return;
    _uploadingInbound = value;
    notifyChanged();
  }

  Future<void> fetchTransfers() async {
    final c = session.targetClient;
    if (c == null) return;
    final generation = session.targetGeneration;
    if (_loadingTransfers && _transfersGeneration == generation) return;
    _transfersGeneration = generation;
    _loadingTransfers = true;
    _transferError = null;
    notifyChanged();
    try {
      final files = await c.listOutboundTransfers(
        deviceId: session.targetPc?.id,
      );
      if (!_disposed && generation == session.targetGeneration) {
        _outboundFiles = files;
        _transferError = null;
      }
    } catch (e) {
      if (!_disposed && generation == session.targetGeneration) {
        _transferError = friendlyPcError(e);
      }
    } finally {
      if (!_disposed && generation == session.targetGeneration) {
        _loadingTransfers = false;
        notifyChanged();
      }
    }
  }

  void cancelDownload(String fileName) {
    final token = _downloadCancelTokens[fileName];
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
  }

  Future<DownloadFileResult?> downloadFile(
    TransferItem file, {
    Future<void> Function()? onDownloaded,
  }) async {
    final c = session.targetClient;
    if (c == null || _pendingDownloads.contains(file.fileName)) return null;

    final cancelToken = CancelToken();
    final startTime = DateTime.now();
    DateTime lastSampleAt = startTime;
    DateTime lastNotifyAt = startTime;
    int lastSampleBytes = 0;
    double? rollingBps;

    _pendingDownloads.add(file.fileName);
    _downloadCancelTokens[file.fileName] = cancelToken;
    _downloadProgress[file.fileName] = DownloadProgressInfo(
      receivedBytes: 0,
      totalBytes: file.sizeBytes,
    );
    notifyChanged();

    try {
      final downloadData = await c.downloadOutboundFile(
        file.fileName,
        deviceId: session.targetPc?.id,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (_disposed) return;
          final now = DateTime.now();
          final elapsedMs = now.difference(lastSampleAt).inMilliseconds;
          if (elapsedMs >= 250) {
            final delta = received - lastSampleBytes;
            if (delta >= 0) {
              final instant = delta * 1000.0 / elapsedMs;
              rollingBps = rollingBps == null
                  ? instant
                  : (rollingBps! * 0.6 + instant * 0.4);
            }
            lastSampleAt = now;
            lastSampleBytes = received;
          }
          final effectiveTotal = total > 0 ? total : file.sizeBytes;
          final isComplete = effectiveTotal > 0 && received >= effectiveTotal;
          final notifyElapsedMs = now.difference(lastNotifyAt).inMilliseconds;
          if (isComplete || notifyElapsedMs >= 100) {
            lastNotifyAt = now;
            _downloadProgress[file.fileName] = DownloadProgressInfo(
              receivedBytes: received,
              totalBytes: effectiveTotal,
              bytesPerSecond: rollingBps,
            );
            notifyChanged();
          }
        },
      );

      final calculatedHash = await computeSha256Hex(downloadData.bytes);
      if (_disposed) return null;
      final expectedHash = downloadData.checksumSha256;

      final isValid =
          expectedHash.isNotEmpty &&
          calculatedHash.toLowerCase() == expectedHash.toLowerCase();

      if (onDownloaded != null) {
        await onDownloaded();
      }
      return DownloadFileResult(
        fileName: file.fileName,
        isValid: isValid,
        shaPrefix: calculatedHash.substring(0, 8),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || cancelToken.isCancelled) {
        return DownloadFileResult(
          fileName: file.fileName,
          isValid: false,
          cancelled: true,
        );
      }
      return DownloadFileResult(
        fileName: file.fileName,
        isValid: false,
        errorMessage: friendlyPcError(e),
      );
    } catch (e) {
      return DownloadFileResult(
        fileName: file.fileName,
        isValid: false,
        errorMessage: friendlyPcError(e),
      );
    } finally {
      _downloadCancelTokens.remove(file.fileName);
      _downloadProgress.remove(file.fileName);
      if (!_disposed) {
        _pendingDownloads.remove(file.fileName);
        notifyChanged();
      }
    }
  }

  void dispose() {
    _disposed = true;
    for (final token in _downloadCancelTokens.values) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    _downloadCancelTokens.clear();
    _downloadProgress.clear();
  }
}
