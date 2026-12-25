import 'dart:math' as math;
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr/signalr_clipboard_sync_bridge.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:file_selector/file_selector.dart';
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

/// Folha de histórico volátil (até 20 itens em memória) e sincronização de
/// imagens PNG da área de transferência do PC.
class ClipboardHistorySheet extends StatefulWidget {
  static const int maxPngBytes = 8 * 1024 * 1024;
  static const List<int> _pngMagic = [137, 80, 78, 71, 13, 10, 26, 10];

  const ClipboardHistorySheet({
    super.key,
    required this.client,
    this.pickPngBytes,
    this.imageUpdateSignal,
  });

  final CommandClient client;
  final Future<Uint8List?> Function()? pickPngBytes;
  final Signal<ClipboardImageUpdatePayload?>? imageUpdateSignal;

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
    Future<Uint8List?> Function()? pickPngBytes,
    Signal<ClipboardImageUpdatePayload?>? imageUpdateSignal,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ClipboardHistorySheet(
        client: client,
        pickPngBytes: pickPngBytes,
        imageUpdateSignal: imageUpdateSignal,
      ),
    );
  }

  @override
  State<ClipboardHistorySheet> createState() => _ClipboardHistorySheetState();
}

class _ClipboardHistorySheetState extends State<ClipboardHistorySheet> {
  List<ClipboardHistoryEntry> _entries = const [];
  Uint8List? _previewPng;
  bool _loading = true;
  bool _busy = false;
  bool _uploadingImage = false;
  String? _error;
  _ClipboardStatusFeedback? _statusFeedback;
  EffectCleanup? _imageUpdateCleanup;
  String? _seenImageHash;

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
    _load();
    final imageSignal = _resolveImageSignal();
    if (imageSignal != null) {
      _seenImageHash = imageSignal.value?.contentHash;
      _imageUpdateCleanup = effect(() {
        final update = imageSignal.value;
        if (update == null || update.contentHash.isEmpty) return;
        if (update.contentHash == _seenImageHash) return;
        _seenImageHash = update.contentHash;
        if (mounted) {
          _load();
        }
      });
    }
  }

  @override
  void dispose() {
    _imageUpdateCleanup?.call();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.client.clipboard.getClipboardHistory();
      if (!mounted) return;
      setState(() {
        _entries = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = tr(
          'Não foi possível carregar o histórico da área de transferência.',
        );
        _loading = false;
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
      setState(() {
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr('Selecione um arquivo de imagem PNG válido.'),
          tone: StatusBannerTone.error,
          icon: Icons.error_outline_rounded,
        );
      });
      return;
    }
    if (bytes.length > ClipboardHistorySheet.maxPngBytes) {
      setState(() {
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr('A imagem PNG excede o limite de 8 MiB.'),
          tone: StatusBannerTone.error,
          icon: Icons.error_outline_rounded,
        );
      });
      return;
    }

    setState(() {
      _uploadingImage = true;
      _statusFeedback = null;
    });
    try {
      await widget.client.clipboard.sendClipboardImage(bytes);
      if (!mounted) return;
      setState(() {
        _uploadingImage = false;
        _previewPng = bytes;
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr('Imagem enviada para a área de transferência do PC.'),
          tone: StatusBannerTone.success,
          icon: Icons.check_circle_outline_rounded,
        );
      });
      await _load();
    } on DioException catch (e) {
      if (!mounted) return;
      final code = e.response?.statusCode;
      final message = switch (code) {
        401 || 403 => tr('Permissão expirada. Confira o pareamento com o PC.'),
        413 => tr('A imagem PNG excede o limite de 8 MiB.'),
        _ => tr('Falha ao enviar imagem para a área de transferência do PC.'),
      };
      setState(() {
        _uploadingImage = false;
        _statusFeedback = _ClipboardStatusFeedback(
          message: message,
          tone: StatusBannerTone.error,
          icon: Icons.error_outline_rounded,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _uploadingImage = false;
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr(
            'Falha ao enviar imagem para a área de transferência do PC.',
          ),
          tone: StatusBannerTone.error,
          icon: Icons.error_outline_rounded,
        );
      });
    }
  }

  Future<void> _pullImage() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusFeedback = null;
    });
    try {
      final png = await widget.client.clipboard.getClipboardImage();
      if (!mounted) return;
      setState(() {
        _previewPng = png;
        _statusFeedback = png == null
            ? _ClipboardStatusFeedback(
                message: tr('Nenhuma imagem disponível no PC.'),
                tone: StatusBannerTone.info,
                icon: Icons.info_outline_rounded,
              )
            : _ClipboardStatusFeedback(
                message: tr('Imagem da área de transferência carregada.'),
                tone: StatusBannerTone.success,
                icon: Icons.check_circle_outline_rounded,
              );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr('Falha ao ler imagem da área de transferência.'),
          tone: StatusBannerTone.error,
          icon: Icons.error_outline_rounded,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _restore(ClipboardHistoryEntry entry) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusFeedback = null;
    });
    try {
      await widget.client.clipboard.restoreClipboardHistory(entry.id);
      if (!mounted) return;
      setState(() {
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr('Item restaurado na área de transferência do PC.'),
          tone: StatusBannerTone.success,
          icon: Icons.check_circle_outline_rounded,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr('Não foi possível restaurar o item.'),
          tone: StatusBannerTone.error,
          icon: Icons.error_outline_rounded,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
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
    await _clear();
  }

  Future<void> _clear() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusFeedback = null;
    });
    try {
      await widget.client.clipboard.clearClipboardHistory();
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _previewPng = null;
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr('Histórico da área de transferência limpo.'),
          tone: StatusBannerTone.success,
          icon: Icons.check_circle_outline_rounded,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusFeedback = _ClipboardStatusFeedback(
          message: tr(
            'Não foi possível limpar o histórico da área de transferência.',
          ),
          tone: StatusBannerTone.error,
          icon: Icons.error_outline_rounded,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _entryTitle(ClipboardHistoryEntry item) {
    if (item.kind == 'image') {
      return tr('Imagem PNG ({w}x{h})', {
        'w': '${item.width ?? 0}',
        'h': '${item.height ?? 0}',
      });
    }
    return item.previewText?.isNotEmpty == true
        ? item.previewText!
        : tr('Texto');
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

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    double maxPreviewHeight,
  ) {
    if (_loading) {
      return SingleChildScrollView(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: CircularProgressIndicator(semanticsLabel: tr('Carregando…')),
          ),
        ),
      );
    }

    if (_error != null) {
      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: StatusBanner(
            key: const Key('clipboard-history-error-banner'),
            tone: StatusBannerTone.error,
            icon: Icons.error_outline_rounded,
            liveRegion: true,
            announcement: _error!,
            assertiveness: Assertiveness.assertive,
            trailing: TextButton(
              key: const Key('clipboard-history-retry-button'),
              onPressed: _busy ? null : _load,
              child: Text(tr('Tentar novamente')),
            ),
            child: Text(_error!),
          ),
        ),
      );
    }

    if (_entries.isEmpty) {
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
              padding: const EdgeInsets.all(20),
              child: Text(
                tr('Nenhum item recente na área de transferência.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }

    final hasPreview = _previewPng != null;
    final totalCount = _entries.length + (hasPreview ? 1 : 0);

    return ListView.separated(
      shrinkWrap: true,
      itemCount: totalCount,
      separatorBuilder: (_, index) => hasPreview && index == 0
          ? const SizedBox(height: 8)
          : const Divider(height: 1),
      itemBuilder: (context, index) {
        if (hasPreview && index == 0) {
          return _buildPreviewCard(maxPreviewHeight);
        }
        final item = _entries[hasPreview ? index - 1 : index];
        final isImage = item.kind == 'image';
        final title = _entryTitle(item);
        final kb = (item.byteLength / 1024).toStringAsFixed(1);
        return ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            isImage ? Icons.image_outlined : Icons.content_paste_outlined,
          ),
          title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text('$kb KB'),
          trailing: AccessibleIconButton(
            key: Key('clipboard-history-restore-${item.id}'),
            tooltip: tr('Restaurar "{title}" no PC', {'title': title}),
            icon: const Icon(Icons.restore),
            onPressed: _busy ? null : () => _restore(item),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxSheetHeight = math.max(220.0, screenHeight * 0.82);
    final maxPreviewHeight = math.min(160.0, maxSheetHeight * 0.35);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: AccessibleSectionHeader.sheet(
                      title: tr('Histórico da área de transferência'),
                      headingLevel: 2,
                    ),
                  ),
                  AccessibleIconButton(
                    key: const Key('clipboard-history-send-image-button'),
                    tooltip: tr('Enviar imagem PNG para o PC'),
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    onPressed: (_busy || _uploadingImage) ? null : _sendImage,
                  ),
                  AccessibleIconButton(
                    key: const Key('clipboard-history-pull-image-button'),
                    tooltip: tr('Ler imagem do PC'),
                    icon: const Icon(Icons.image_outlined),
                    onPressed: (_busy || _uploadingImage) ? null : _pullImage,
                  ),
                  AccessibleIconButton(
                    key: const Key('clipboard-history-refresh-button'),
                    tooltip: tr('Atualizar'),
                    icon: const Icon(Icons.refresh),
                    onPressed: (_busy || _uploadingImage) ? null : _load,
                  ),
                ],
              ),
              if ((_busy || _uploadingImage) && !_loading) ...[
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
                  assertiveness: _statusFeedback!.tone == StatusBannerTone.error
                      ? Assertiveness.assertive
                      : Assertiveness.polite,
                  child: Text(_statusFeedback!.message),
                ),
              ],
              const SizedBox(height: 8),
              Flexible(child: _buildBody(context, theme, maxPreviewHeight)),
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
                    onPressed: _busy ? null : _confirmAndClear,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
