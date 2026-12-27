import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:command/core/core.dart';
import 'package:command/src/services/clipboard_media_channel.dart';
import 'package:command/src/services/signalr/signalr_clipboard_sync_bridge.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class _ClipboardStatusFeedback {
  const _ClipboardStatusFeedback({
    required this.message,
    required this.tone,
    required this.icon,
  });

  final String message;
  final StatusBannerTone tone;
  final IconData icon;
}

/// Displays the modal bottom sheet listing the PC's volatile in-memory
/// clipboard history (text and image entries, up to 20 items) and PNG sync.
Future<void> showClipboardHistorySheet({
  required BuildContext context,
  required CommandClient client,
  void Function(String message, {bool isSuccess})? onFeedback,
  Future<Uint8List?> Function()? pickPngBytes,
  Signal<ClipboardImageUpdatePayload?>? imageUpdateSignal,
}) {
  return ClipboardHistorySheet.show(
    context,
    client: client,
    onFeedback: onFeedback,
    pickPngBytes: pickPngBytes,
    imageUpdateSignal: imageUpdateSignal,
  );
}

/// Folha de histórico volátil (até 20 itens em memória) e sincronização de
/// imagens PNG da área de transferência do PC.
class ClipboardHistorySheet extends StatefulWidget {
  static const int maxPngBytes = 8 * 1024 * 1024;
  static const List<int> _pngMagic = [137, 80, 78, 71, 13, 10, 26, 10];

  final CommandClient client;
  final void Function(String message, {bool isSuccess})? onFeedback;
  final Future<Uint8List?> Function()? pickPngBytes;
  final Signal<ClipboardImageUpdatePayload?>? imageUpdateSignal;

  const ClipboardHistorySheet({
    super.key,
    required this.client,
    this.onFeedback,
    this.pickPngBytes,
    this.imageUpdateSignal,
  });

  static bool isValidPng(Uint8List bytes) {
    if (bytes.length < _pngMagic.length) return false;
    for (var i = 0; i < _pngMagic.length; i++) {
      if (bytes[i] != _pngMagic[i]) return false;
    }
    return true;
  }

  static Future<void> show(
    BuildContext context, {
    required CommandClient client,
    void Function(String message, {bool isSuccess})? onFeedback,
    Future<Uint8List?> Function()? pickPngBytes,
    Signal<ClipboardImageUpdatePayload?>? imageUpdateSignal,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ClipboardHistorySheet(
        client: client,
        onFeedback: onFeedback,
        pickPngBytes: pickPngBytes,
        imageUpdateSignal: imageUpdateSignal,
      ),
    );
  }

  @override
  State<ClipboardHistorySheet> createState() => _ClipboardHistorySheetState();
}

class _ClipboardHistorySheetState extends State<ClipboardHistorySheet> {
  static const double _thumbnailLogicalSize = 56;
  static const int _maxConcurrentThumbnailLoads = 3;

  ClipboardHistorySnapshot? _snapshot;
  bool _loading = true;
  bool _busy = false;
  bool _uploadingImage = false;
  String? _errorMessage;
  String? _busyEntryId;
  Uint8List? _previewPng;
  _ClipboardStatusFeedback? _statusFeedback;
  EffectCleanup? _imageUpdateCleanup;
  String? _seenImageHash;

  final Map<String, Uint8List> _thumbnailCache = {};
  final Set<String> _inFlightThumbnails = {};
  final ListQueue<_ThumbnailLoadRequest> _pendingThumbnailQueue =
      ListQueue<_ThumbnailLoadRequest>();
  final Set<String> _pendingThumbnailIds = {};
  final Set<String> _failedThumbnails = {};
  int _thumbnailRequestGeneration = 0;
  bool _drainScheduled = false;

  List<ClipboardHistoryEntry> get _entries =>
      _snapshot?.entries ?? const <ClipboardHistoryEntry>[];

  Signal<ClipboardImageUpdatePayload?>? _resolveImageSignal() {
    if (widget.imageUpdateSignal != null) return widget.imageUpdateSignal;
    try {
      return Injector.get<SignalRService>().lastClipboardImageUpdate;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
    final imageSignal = _resolveImageSignal();
    if (imageSignal != null) {
      _seenImageHash = imageSignal.value?.contentHash;
      _imageUpdateCleanup = effect(() {
        final update = imageSignal.value;
        if (update == null || update.contentHash.isEmpty) return;
        if (update.contentHash == _seenImageHash) return;
        _seenImageHash = update.contentHash;
        if (mounted) {
          unawaited(_loadHistory());
        }
      });
    }
  }

  @override
  void dispose() {
    _imageUpdateCleanup?.call();
    _thumbnailRequestGeneration++;
    _pendingThumbnailQueue.clear();
    _pendingThumbnailIds.clear();
    _inFlightThumbnails.clear();
    super.dispose();
  }

  void _setFeedback(
    String message, {
    StatusBannerTone tone = StatusBannerTone.info,
    IconData? icon,
    bool forwardCallback = false,
  }) {
    if (!mounted) return;
    final resolvedIcon =
        icon ??
        switch (tone) {
          StatusBannerTone.success => Icons.check_circle_outline_rounded,
          StatusBannerTone.error => Icons.error_outline_rounded,
          StatusBannerTone.warning => Icons.warning_amber_rounded,
          StatusBannerTone.info ||
          StatusBannerTone.neutral => Icons.info_outline_rounded,
        };
    setState(() {
      _statusFeedback = _ClipboardStatusFeedback(
        message: message,
        tone: tone,
        icon: resolvedIcon,
      );
    });
    if (forwardCallback && widget.onFeedback != null) {
      widget.onFeedback!(message, isSuccess: tone == StatusBannerTone.success);
    }
  }

  Future<void> _loadHistory() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _loading = true;
      _errorMessage = null;
    });

    try {
      final snapshot = await widget.client.getClipboardHistory();
      if (!mounted) return;
      final validIds = snapshot.entries.map((e) => e.id).toSet();
      _thumbnailRequestGeneration++;
      _pendingThumbnailQueue.clear();
      _pendingThumbnailIds.clear();
      _inFlightThumbnails.clear();
      _thumbnailCache.removeWhere((id, _) => !validIds.contains(id));
      _failedThumbnails.clear();
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
    } on ClipboardUnauthorizedException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = tr(
          'Permissão expirada. Confira o pareamento com o PC.',
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = tr(
          'Não foi possível carregar o histórico da área de transferência.',
        );
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<Uint8List?> _defaultPickPng() async {
    const group = XTypeGroup(label: 'PNG', extensions: ['png']);
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return null;
    return file.readAsBytes();
  }

  Future<void> _sendImage() async {
    if (_busy || _uploadingImage) return;
    final bytes = await (widget.pickPngBytes ?? _defaultPickPng)();
    if (bytes == null || !mounted) return;

    if (bytes.isEmpty || !ClipboardHistorySheet.isValidPng(bytes)) {
      _setFeedback(
        tr('Selecione um arquivo de imagem PNG válido.'),
        tone: StatusBannerTone.error,
      );
      return;
    }
    if (bytes.length > ClipboardHistorySheet.maxPngBytes) {
      _setFeedback(
        tr('A imagem PNG excede o limite de 8 MiB.'),
        tone: StatusBannerTone.error,
      );
      return;
    }

    setState(() {
      _uploadingImage = true;
      _statusFeedback = null;
    });
    try {
      await widget.client.setClipboardImage(bytes, mimeType: 'image/png');
      if (!mounted) return;
      setState(() {
        _uploadingImage = false;
        _previewPng = bytes;
      });
      _setFeedback(
        tr('Imagem enviada para a área de transferência do PC.'),
        tone: StatusBannerTone.success,
        forwardCallback: true,
      );
      await _loadHistory();
    } on ClipboardUnauthorizedException {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      _setFeedback(
        tr('Permissão expirada. Confira o pareamento com o PC.'),
        tone: StatusBannerTone.error,
      );
    } on ClipboardTooLargeException {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      _setFeedback(
        tr('A imagem PNG excede o limite de 8 MiB.'),
        tone: StatusBannerTone.error,
      );
    } on DioException catch (e) {
      if (!mounted) return;
      final code = e.response?.statusCode;
      final message = switch (code) {
        401 || 403 => tr('Permissão expirada. Confira o pareamento com o PC.'),
        413 => tr('A imagem PNG excede o limite de 8 MiB.'),
        _ => tr('Falha ao enviar imagem para a área de transferência do PC.'),
      };
      setState(() => _uploadingImage = false);
      _setFeedback(message, tone: StatusBannerTone.error);
    } catch (_) {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      _setFeedback(
        tr('Falha ao enviar imagem para a área de transferência do PC.'),
        tone: StatusBannerTone.error,
      );
    }
  }

  Future<void> _pullImage() async {
    if (_busy || _uploadingImage) return;
    setState(() {
      _busy = true;
      _statusFeedback = null;
    });
    try {
      final payload = await widget.client.getClipboardImage();
      if (!mounted) return;
      final png = payload != null && payload.bytes.isNotEmpty
          ? payload.bytes
          : null;
      setState(() => _previewPng = png);
      if (png == null) {
        _setFeedback(
          tr('Nenhuma imagem disponível no PC.'),
          tone: StatusBannerTone.info,
        );
      } else {
        _setFeedback(
          tr('Imagem da área de transferência carregada.'),
          tone: StatusBannerTone.success,
        );
      }
    } catch (_) {
      if (!mounted) return;
      _setFeedback(
        tr('Falha ao ler imagem da área de transferência.'),
        tone: StatusBannerTone.error,
      );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  int _computeThumbnailDimension(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (_thumbnailLogicalSize * dpr).round().clamp(
      kMinClipboardThumbnailDimension,
      kMaxClipboardThumbnailDimension,
    );
  }

  void _enqueueThumbnailLoad(String entryId, int maxDimension) {
    if (_thumbnailCache.containsKey(entryId) ||
        _inFlightThumbnails.contains(entryId) ||
        _pendingThumbnailIds.contains(entryId) ||
        _failedThumbnails.contains(entryId)) {
      return;
    }
    _pendingThumbnailIds.add(entryId);
    _pendingThumbnailQueue.addLast(
      _ThumbnailLoadRequest(entryId: entryId, maxDimension: maxDimension),
    );
    if (!_drainScheduled) {
      _drainScheduled = true;
      scheduleMicrotask(_drainThumbnailQueue);
    }
  }

  void _drainThumbnailQueue() {
    _drainScheduled = false;
    if (!mounted) return;
    while (_inFlightThumbnails.length < _maxConcurrentThumbnailLoads &&
        _pendingThumbnailQueue.isNotEmpty) {
      final request = _pendingThumbnailQueue.removeFirst();
      _pendingThumbnailIds.remove(request.entryId);
      if (_thumbnailCache.containsKey(request.entryId) ||
          _inFlightThumbnails.contains(request.entryId) ||
          _failedThumbnails.contains(request.entryId)) {
        continue;
      }
      unawaited(
        _fetchThumbnail(request.entryId, maxDimension: request.maxDimension),
      );
    }
  }

  Future<void> _fetchThumbnail(
    String entryId, {
    required int maxDimension,
  }) async {
    final generation = _thumbnailRequestGeneration;
    _inFlightThumbnails.add(entryId);
    try {
      final bytes = await widget.client.getClipboardHistoryImage(
        entryId,
        maxDimension: maxDimension,
      );
      if (!mounted || generation != _thumbnailRequestGeneration) return;
      setState(() {
        _inFlightThumbnails.remove(entryId);
        if (bytes != null && bytes.isNotEmpty) {
          _thumbnailCache[entryId] = bytes;
          _failedThumbnails.remove(entryId);
        } else {
          _failedThumbnails.add(entryId);
        }
      });
    } catch (_) {
      if (mounted && generation == _thumbnailRequestGeneration) {
        setState(() {
          _inFlightThumbnails.remove(entryId);
          _failedThumbnails.add(entryId);
        });
      }
    } finally {
      if (mounted && generation == _thumbnailRequestGeneration) {
        _inFlightThumbnails.remove(entryId);
        _drainThumbnailQueue();
      }
    }
  }

  Future<void> _confirmAndClear() async {
    if (_busy || _entries.isEmpty) return;
    final colors = CommandColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Limpar histórico da área de transferência?')),
        content: Text(
          tr('Todos os itens recentes em memória no PC serão removidos.'),
        ),
        actions: [
          TextButton(
            key: const Key('clipboard-history-cancel-clear-button'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: const Key('clipboard-history-confirm-clear-button'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: colors.onDanger,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Limpar histórico')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _clearHistory();
  }

  Future<void> _clearHistory() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusFeedback = null;
    });
    try {
      await widget.client.clearClipboardHistory();
      if (!mounted) return;
      _thumbnailRequestGeneration++;
      _pendingThumbnailQueue.clear();
      _pendingThumbnailIds.clear();
      _inFlightThumbnails.clear();
      setState(() {
        _thumbnailCache.clear();
        _failedThumbnails.clear();
        _previewPng = null;
        _snapshot = ClipboardHistorySnapshot(
          entries: const [],
          maxEntries: _snapshot?.maxEntries ?? 20,
          totalImageBytes: 0,
          maxImageBytes: _snapshot?.maxImageBytes ?? (50 * 1024 * 1024),
        );
      });
      _setFeedback(
        tr('Histórico da área de transferência limpo.'),
        tone: StatusBannerTone.success,
        forwardCallback: true,
      );
    } on ClipboardUnauthorizedException {
      if (!mounted) return;
      _setFeedback(
        tr('Permissão expirada. Confira o pareamento com o PC.'),
        tone: StatusBannerTone.error,
        forwardCallback: true,
      );
    } catch (_) {
      if (!mounted) return;
      _setFeedback(
        tr('Não foi possível limpar o histórico da área de transferência.'),
        tone: StatusBannerTone.error,
        forwardCallback: true,
      );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _copyEntryLocally(ClipboardHistoryEntry entry) async {
    if (_busy || _busyEntryId != null) return;
    setState(() {
      _busy = true;
      _busyEntryId = entry.id;
      _statusFeedback = null;
    });
    try {
      if (entry.isImage) {
        final bytes = await widget.client.getClipboardHistoryImage(entry.id);
        if (bytes == null || bytes.isEmpty) {
          _setFeedback(
            tr('Não foi possível baixar a imagem do histórico.'),
            tone: StatusBannerTone.error,
            forwardCallback: true,
          );
          return;
        }
        final ok = await ClipboardMediaChannel.instance.writeClipboardImage(
          bytes,
          mimeType: entry.mimeType ?? 'image/png',
        );
        if (ok) {
          _setFeedback(
            tr('Imagem copiada para este dispositivo.'),
            tone: StatusBannerTone.success,
            forwardCallback: true,
          );
        } else {
          _setFeedback(
            tr('Não foi possível copiar a imagem neste dispositivo.'),
            tone: StatusBannerTone.error,
            forwardCallback: true,
          );
        }
      } else {
        final text = entry.text ?? entry.textPreview ?? '';
        if (text.isEmpty) {
          _setFeedback(
            tr('Item de histórico sem conteúdo de texto.'),
            tone: StatusBannerTone.info,
            forwardCallback: true,
          );
          return;
        }
        await Clipboard.setData(ClipboardData(text: text));
        _setFeedback(
          tr('Texto copiado para este dispositivo.'),
          tone: StatusBannerTone.success,
          forwardCallback: true,
        );
      }
    } catch (_) {
      _setFeedback(
        tr('Não foi possível copiar o item para este dispositivo.'),
        tone: StatusBannerTone.error,
        forwardCallback: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyEntryId = null;
        });
      }
    }
  }

  Future<void> _restoreEntryOnPc(ClipboardHistoryEntry entry) async {
    if (_busy || _busyEntryId != null) return;
    setState(() {
      _busy = true;
      _busyEntryId = entry.id;
      _statusFeedback = null;
    });
    try {
      await widget.client.restoreClipboardHistoryEntry(entry.id);
      _setFeedback(
        tr('Item restaurado na área de transferência do PC.'),
        tone: StatusBannerTone.success,
        forwardCallback: true,
      );
    } on ClipboardUnauthorizedException {
      _setFeedback(
        tr('Permissão expirada. Confira o pareamento com o PC.'),
        tone: StatusBannerTone.error,
        forwardCallback: true,
      );
    } catch (_) {
      _setFeedback(
        tr('Não foi possível restaurar o item na área de transferência do PC.'),
        tone: StatusBannerTone.error,
        forwardCallback: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyEntryId = null;
        });
      }
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  Widget _buildPreviewCard(double maxPreviewHeight) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxPreviewHeight),
        child: AccessibleImage.memory(
          _previewPng!,
          semanticLabel: tr('Imagem da área de transferência do PC'),
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  Widget _buildImageThumbnail(
    ClipboardHistoryEntry entry,
    ColorScheme scheme,
    CommandTheme cmd,
  ) {
    final thumbnailDim = _computeThumbnailDimension(context);
    final cached = _thumbnailCache[entry.id];
    if (cached != null && cached.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: AccessibleImage.memory(
          cached,
          width: _thumbnailLogicalSize,
          height: _thumbnailLogicalSize,
          cacheWidth: thumbnailDim,
          cacheHeight: thumbnailDim,
          fit: BoxFit.cover,
          semanticLabel: tr('Miniatura da imagem copiada'),
          errorBuilder: (_, _, _) => _buildImagePlaceholder(scheme, cmd),
        ),
      );
    }
    if (!_failedThumbnails.contains(entry.id)) {
      _enqueueThumbnailLoad(entry.id, thumbnailDim);
    }
    if (_inFlightThumbnails.contains(entry.id) ||
        _pendingThumbnailIds.contains(entry.id)) {
      return Container(
        width: _thumbnailLogicalSize,
        height: _thumbnailLogicalSize,
        decoration: BoxDecoration(
          color: cmd.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cmd.border),
        ),
        alignment: Alignment.center,
        child: SizedBox(
          width: 20,
          height: 20,
          child: AccessibleProgressIndicator(
            strokeWidth: 2,
            semanticsLabel: tr('Carregando miniatura da imagem'),
          ),
        ),
      );
    }
    return _buildImagePlaceholder(scheme, cmd);
  }

  Widget _buildImagePlaceholder(ColorScheme scheme, CommandTheme cmd) {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: cmd.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cmd.border),
      ),
      alignment: Alignment.center,
      child: Icon(Icons.image_outlined, color: scheme.primary, size: 24),
    );
  }

  Widget _buildEntryCard(
    ClipboardHistoryEntry entry,
    ColorScheme scheme,
    CommandTheme cmd,
  ) {
    final isBusy = _busy || _busyEntryId == entry.id;
    final mutedColor = ensureMinContrast(
      cmd.muted,
      cmd.elevated,
      minRatio: kWcagMinNormalTextContrast,
    );
    final subtitleParts = <String>[
      if (entry.isImage && entry.width != null && entry.height != null)
        '${entry.width}×${entry.height}',
      if (entry.isImage && entry.mimeType != null) entry.mimeType!,
      _formatBytes(entry.byteLength),
      _formatTimestamp(entry.timestampUtc),
    ];

    final titleText = entry.isImage
        ? tr('Imagem na área de transferência')
        : (entry.textPreview?.trim().isNotEmpty == true
              ? entry.textPreview!.trim()
              : (entry.text?.trim() ?? ''));

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AccessibleSurface(
        key: Key('clipboard-history-entry-${entry.id}'),
        onTap: isBusy ? null : () => unawaited(_copyEntryLocally(entry)),
        borderRadius: BorderRadius.circular(12),
        semanticLabel: tr('Copiar item do histórico para este dispositivo'),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cmd.elevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cmd.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entry.isImage)
                    _buildImageThumbnail(entry, scheme, cmd)
                  else
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: cmd.surface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: cmd.border),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.notes_rounded,
                        color: scheme.primary,
                        size: 20,
                      ),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          titleText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitleParts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: mutedColor, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: Key('clipboard-history-copy-${entry.id}'),
                    onPressed: isBusy
                        ? null
                        : () => unawaited(_copyEntryLocally(entry)),
                    icon: const Icon(Icons.content_copy_rounded, size: 16),
                    label: Text(
                      tr('Copiar aqui'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    key: Key('clipboard-history-restore-${entry.id}'),
                    onPressed: isBusy
                        ? null
                        : () => unawaited(_restoreEntryOnPc(entry)),
                    icon: const Icon(Icons.desktop_windows_outlined, size: 16),
                    label: Text(
                      tr('Restaurar no PC'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ColorScheme scheme,
    CommandTheme cmd,
    Color mutedColor,
    double maxPreviewHeight,
  ) {
    if (_loading) {
      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Center(
            child: AccessibleProgressIndicator(
              semanticsLabel: tr(
                'Carregando histórico da área de transferência',
              ),
            ),
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: StatusBanner(
            key: const Key('clipboard-history-error-banner'),
            tone: StatusBannerTone.error,
            icon: Icons.error_outline_rounded,
            liveRegion: true,
            announcement: _errorMessage!,
            assertiveness: Assertiveness.assertive,
            trailing: TextButton(
              key: const Key('clipboard-history-retry-button'),
              onPressed: _busy ? null : () => unawaited(_loadHistory()),
              child: Text(tr('Tentar novamente')),
            ),
            child: Text(_errorMessage!),
          ),
        ),
      );
    }

    final entries = _entries;
    if (entries.isEmpty) {
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_previewPng != null) ...[
              _buildPreviewCard(maxPreviewHeight),
              const SizedBox(height: 8),
            ],
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                tr(
                  'Nenhum item no histórico recente. Copie texto ou imagem no PC para começar.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(color: mutedColor, fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    final hasPreview = _previewPng != null;
    final totalCount = entries.length + (hasPreview ? 1 : 0);

    return ListView.builder(
      shrinkWrap: true,
      itemCount: totalCount,
      itemBuilder: (context, index) {
        if (hasPreview && index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _buildPreviewCard(maxPreviewHeight),
          );
        }
        final entry = entries[hasPreview ? index - 1 : index];
        return _buildEntryCard(entry, scheme, cmd);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);
    final colors = CommandColors.of(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxSheetHeight = math.max(220.0, screenHeight * 0.82);
    final maxPreviewHeight = math.min(160.0, maxSheetHeight * 0.35);
    final mutedColor = ensureMinContrast(
      cmd.muted,
      theme.scaffoldBackgroundColor,
      minRatio: kWcagMinNormalTextContrast,
    );
    final isActionBusy = _busy || _uploadingImage;

    return Material(
      key: const Key('clipboard-history-sheet'),
      color: theme.scaffoldBackgroundColor,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border.all(
            color: scheme.primary.withValues(alpha: 0.3),
            width: 1,
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AccessibleSectionHeader.sheet(
                  leading: Icon(
                    Icons.history_rounded,
                    color: scheme.primary,
                    size: 22,
                  ),
                  title: tr('Histórico da área de transferência'),
                  headingLevel: 2,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AccessibleIconButton(
                        key: const Key('clipboard-history-send-image-button'),
                        tooltip: tr('Enviar imagem PNG para o PC'),
                        icon: const Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 20,
                        ),
                        onPressed: isActionBusy ? null : _sendImage,
                      ),
                      AccessibleIconButton(
                        key: const Key('clipboard-history-pull-image-button'),
                        tooltip: tr('Ler imagem do PC'),
                        icon: const Icon(Icons.image_outlined, size: 20),
                        onPressed: isActionBusy ? null : _pullImage,
                      ),
                      AccessibleIconButton(
                        key: const Key('clipboard-history-refresh-button'),
                        tooltip: tr('Atualizar histórico'),
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        onPressed: isActionBusy
                            ? null
                            : () => unawaited(_loadHistory()),
                      ),
                      AccessibleIconButton(
                        key: const Key('clipboard-history-close-button'),
                        tooltip: tr('Fechar'),
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tr(
                    'Armazenado apenas em memória no PC (até 20 itens; senhas são ignoradas).',
                  ),
                  style: TextStyle(color: mutedColor, fontSize: 12),
                ),
                if (isActionBusy && !_loading) ...[
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    key: const Key('clipboard-history-busy-indicator'),
                    semanticsLabel: tr('Processando…'),
                  ),
                ],
                if (_statusFeedback != null) ...[
                  const SizedBox(height: 8),
                  StatusBanner(
                    key: const Key('clipboard-history-status-banner'),
                    tone: _statusFeedback!.tone,
                    icon: _statusFeedback!.icon,
                    liveRegion: true,
                    announcement: _statusFeedback!.message,
                    assertiveness:
                        _statusFeedback!.tone == StatusBannerTone.error
                        ? Assertiveness.assertive
                        : Assertiveness.polite,
                    child: Text(_statusFeedback!.message),
                  ),
                ],
                const SizedBox(height: 8),
                Flexible(
                  child: _buildBody(
                    context,
                    scheme,
                    cmd,
                    mutedColor,
                    maxPreviewHeight,
                  ),
                ),
                if (!_loading && _entries.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Divider(height: 1),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      key: const Key('clipboard-history-clear-button'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.danger,
                        side: BorderSide(
                          color: colors.danger.withValues(alpha: 0.65),
                        ),
                      ),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                      label: Text(tr('Limpar histórico')),
                      onPressed: isActionBusy ? null : _confirmAndClear,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThumbnailLoadRequest {
  final String entryId;
  final int maxDimension;

  const _ThumbnailLoadRequest({
    required this.entryId,
    required this.maxDimension,
  });
}
