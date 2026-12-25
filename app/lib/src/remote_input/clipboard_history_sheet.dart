import 'dart:async';
import 'dart:collection';

import 'package:command/core/core.dart';
import 'package:command/src/services/clipboard_media_channel.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Displays the modal bottom sheet listing the PC's volatile in-memory
/// clipboard history (text and image entries, up to 20 items).
Future<void> showClipboardHistorySheet({
  required BuildContext context,
  required CommandClient client,
  void Function(String message, {bool isSuccess})? onFeedback,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        ClipboardHistorySheet(client: client, onFeedback: onFeedback),
  );
}

class ClipboardHistorySheet extends StatefulWidget {
  final CommandClient client;
  final void Function(String message, {bool isSuccess})? onFeedback;

  const ClipboardHistorySheet({
    super.key,
    required this.client,
    this.onFeedback,
  });

  @override
  State<ClipboardHistorySheet> createState() => _ClipboardHistorySheetState();
}

class _ClipboardHistorySheetState extends State<ClipboardHistorySheet> {
  static const double _thumbnailLogicalSize = 56;
  static const int _maxConcurrentThumbnailLoads = 3;

  ClipboardHistorySnapshot? _snapshot;
  bool _loading = true;
  bool _clearing = false;
  String? _errorMessage;
  String? _busyEntryId;

  final Map<String, Uint8List> _thumbnailCache = {};
  final Set<String> _inFlightThumbnails = {};
  final ListQueue<_ThumbnailLoadRequest> _pendingThumbnailQueue =
      ListQueue<_ThumbnailLoadRequest>();
  final Set<String> _pendingThumbnailIds = {};
  final Set<String> _failedThumbnails = {};
  int _thumbnailRequestGeneration = 0;
  bool _drainScheduled = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
  }

  @override
  void dispose() {
    _thumbnailRequestGeneration++;
    _pendingThumbnailQueue.clear();
    _pendingThumbnailIds.clear();
    _inFlightThumbnails.clear();
    super.dispose();
  }

  void _emitFeedback(String message, {bool isSuccess = false}) {
    if (!mounted) return;
    if (widget.onFeedback != null) {
      widget.onFeedback!(message, isSuccess: isSuccess);
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isSuccess ? StatusTheme.of(context).success : null,
      ),
    );
  }

  Future<void> _loadHistory() async {
    setState(() {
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

  Future<void> _clearHistory() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    try {
      await widget.client.clearClipboardHistory();
      if (!mounted) return;
      _thumbnailRequestGeneration++;
      _pendingThumbnailQueue.clear();
      _pendingThumbnailIds.clear();
      _inFlightThumbnails.clear();
      setState(() {
        _clearing = false;
        _thumbnailCache.clear();
        _failedThumbnails.clear();
        _snapshot = ClipboardHistorySnapshot(
          entries: const [],
          maxEntries: _snapshot?.maxEntries ?? 20,
          totalImageBytes: 0,
          maxImageBytes: _snapshot?.maxImageBytes ?? (50 * 1024 * 1024),
        );
      });
      _emitFeedback(
        tr('Histórico da área de transferência limpo.'),
        isSuccess: true,
      );
    } on ClipboardUnauthorizedException {
      if (!mounted) return;
      setState(() => _clearing = false);
      _emitFeedback(tr('Permissão expirada. Confira o pareamento com o PC.'));
    } catch (_) {
      if (!mounted) return;
      setState(() => _clearing = false);
      _emitFeedback(
        tr('Não foi possível limpar o histórico da área de transferência.'),
      );
    }
  }

  Future<void> _copyEntryLocally(ClipboardHistoryEntry entry) async {
    if (_busyEntryId != null) return;
    setState(() => _busyEntryId = entry.id);
    try {
      if (entry.isImage) {
        final bytes = await widget.client.getClipboardHistoryImage(entry.id);
        if (bytes == null || bytes.isEmpty) {
          _emitFeedback(tr('Não foi possível baixar a imagem do histórico.'));
          return;
        }
        final ok = await ClipboardMediaChannel.instance.writeClipboardImage(
          bytes,
          mimeType: entry.mimeType ?? 'image/png',
        );
        if (ok) {
          _emitFeedback(
            tr('Imagem copiada para este dispositivo.'),
            isSuccess: true,
          );
        } else {
          _emitFeedback(
            tr('Não foi possível copiar a imagem neste dispositivo.'),
          );
        }
      } else {
        final text = entry.text ?? entry.textPreview ?? '';
        if (text.isEmpty) {
          _emitFeedback(tr('Item de histórico sem conteúdo de texto.'));
          return;
        }
        await Clipboard.setData(ClipboardData(text: text));
        _emitFeedback(
          tr('Texto copiado para este dispositivo.'),
          isSuccess: true,
        );
      }
    } catch (_) {
      _emitFeedback(
        tr('Não foi possível copiar o item para este dispositivo.'),
      );
    } finally {
      if (mounted) setState(() => _busyEntryId = null);
    }
  }

  Future<void> _restoreEntryOnPc(ClipboardHistoryEntry entry) async {
    if (_busyEntryId != null) return;
    setState(() => _busyEntryId = entry.id);
    try {
      await widget.client.restoreClipboardHistoryEntry(entry.id);
      _emitFeedback(
        tr('Item restaurado na área de transferência do PC.'),
        isSuccess: true,
      );
    } on ClipboardUnauthorizedException {
      _emitFeedback(tr('Permissão expirada. Confira o pareamento com o PC.'));
    } catch (_) {
      _emitFeedback(
        tr('Não foi possível restaurar o item na área de transferência do PC.'),
      );
    } finally {
      if (mounted) setState(() => _busyEntryId = null);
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
    final isBusy = _busyEntryId == entry.id;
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
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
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
                  const SizedBox(width: 8),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);
    final entries = _snapshot?.entries ?? const <ClipboardHistoryEntry>[];
    final mutedColor = ensureMinContrast(
      cmd.muted,
      theme.scaffoldBackgroundColor,
      minRatio: kWcagMinNormalTextContrast,
    );

    return Material(
      key: const Key('clipboard-history-sheet'),
      color: theme.scaffoldBackgroundColor,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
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
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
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
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AccessibleIconButton(
                        key: const Key('clipboard-history-refresh-button'),
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        tooltip: tr('Atualizar histórico'),
                        onPressed: _loading
                            ? null
                            : () => unawaited(_loadHistory()),
                      ),
                      AccessibleIconButton(
                        key: const Key('clipboard-history-clear-button'),
                        icon: const Icon(Icons.delete_sweep_outlined, size: 20),
                        tooltip: tr('Limpar histórico'),
                        onPressed: (_loading || _clearing || entries.isEmpty)
                            ? null
                            : () => unawaited(_clearHistory()),
                      ),
                      AccessibleIconButton(
                        key: const Key('clipboard-history-close-button'),
                        icon: const Icon(Icons.close, size: 20),
                        tooltip: tr('Fechar'),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  tr(
                    'Armazenado apenas em memória no PC (até 20 itens; senhas são ignoradas).',
                  ),
                  style: TextStyle(color: mutedColor, fontSize: 12),
                ),
                const SizedBox(height: 14),
                if (_loading)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: AccessibleProgressIndicator(
                        semanticsLabel: tr(
                          'Carregando histórico da área de transferência',
                        ),
                      ),
                    ),
                  )
                else if (_errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () => unawaited(_loadHistory()),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: Text(
                            tr('Tentar novamente'),
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Text(
                      tr(
                        'Nenhum item no histórico recente. Copie texto ou imagem no PC para começar.',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: mutedColor, fontSize: 13),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: entries.length,
                      itemBuilder: (context, index) =>
                          _buildEntryCard(entries[index], scheme, cmd),
                    ),
                  ),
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
