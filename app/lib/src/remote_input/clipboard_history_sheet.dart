import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/services/signalr/signalr_clipboard_sync_bridge.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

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
  bool _uploadingImage = false;
  String? _error;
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
    setState(() {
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
    }
  }

  Future<Uint8List?> _defaultPickPng() async {
    const group = XTypeGroup(label: 'PNG', extensions: ['png']);
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return null;
    return file.readAsBytes();
  }

  Future<void> _sendImage() async {
    if (_uploadingImage) return;
    final bytes = await (widget.pickPngBytes ?? _defaultPickPng)();
    if (bytes == null || !mounted) return;

    if (bytes.isEmpty || !ClipboardHistorySheet.isValidPng(bytes)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Selecione um arquivo de imagem PNG válido.')),
        ),
      );
      return;
    }
    if (bytes.length > ClipboardHistorySheet.maxPngBytes) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('A imagem PNG excede o limite de 8 MiB.'))),
      );
      return;
    }

    setState(() => _uploadingImage = true);
    try {
      await widget.client.clipboard.sendClipboardImage(bytes);
      if (!mounted) return;
      setState(() {
        _uploadingImage = false;
        _previewPng = bytes;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Imagem enviada para a área de transferência do PC.'),
          ),
        ),
      );
      await _load();
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      final code = e.response?.statusCode;
      final message = switch (code) {
        401 || 403 => tr('Permissão expirada. Confira o pareamento com o PC.'),
        413 => tr('A imagem PNG excede o limite de 8 MiB.'),
        _ => tr('Falha ao enviar imagem para a área de transferência do PC.'),
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Falha ao enviar imagem para a área de transferência do PC.'),
          ),
        ),
      );
    }
  }

  Future<void> _pullImage() async {
    try {
      final png = await widget.client.clipboard.getClipboardImage();
      if (!mounted) return;
      setState(() => _previewPng = png);
      if (png == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Nenhuma imagem disponível no PC.'))),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Falha ao ler imagem da área de transferência.')),
        ),
      );
    }
  }

  Future<void> _restore(ClipboardHistoryEntry entry) async {
    try {
      await widget.client.clipboard.restoreClipboardHistory(entry.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Item restaurado na área de transferência do PC.')),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível restaurar o item.'))),
      );
    }
  }

  Future<void> _clear() async {
    try {
      await widget.client.clipboard.clearClipboardHistory();
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _previewPng = null;
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Histórico da área de transferência'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                AccessibleIconButton(
                  key: const Key('clipboard-history-send-image-button'),
                  tooltip: tr('Enviar imagem PNG para o PC'),
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  onPressed: _uploadingImage ? null : _sendImage,
                ),
                AccessibleIconButton(
                  tooltip: tr('Ler imagem do PC'),
                  icon: const Icon(Icons.image_outlined),
                  onPressed: _pullImage,
                ),
                AccessibleIconButton(
                  tooltip: tr('Limpar histórico'),
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: _entries.isEmpty ? null : _clear,
                ),
                AccessibleIconButton(
                  tooltip: tr('Atualizar'),
                  icon: const Icon(Icons.refresh),
                  onPressed: _load,
                ),
              ],
            ),
            if (_previewPng != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: AccessibleImage.memory(
                    _previewPng!,
                    semanticLabel: tr('Imagem da área de transferência do PC'),
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (_loading)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: CircularProgressIndicator(
                    semanticsLabel: tr('Carregando…'),
                  ),
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              )
            else if (_entries.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tr('Nenhum item recente na área de transferência.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = _entries[index];
                    final isImage = item.kind == 'image';
                    final title = isImage
                        ? tr('Imagem PNG ({w}x{h})', {
                            'w': '${item.width ?? 0}',
                            'h': '${item.height ?? 0}',
                          })
                        : (item.previewText?.isNotEmpty == true
                              ? item.previewText!
                              : tr('Texto'));
                    final kb = (item.byteLength / 1024).toStringAsFixed(1);
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        isImage
                            ? Icons.image_outlined
                            : Icons.content_paste_outlined,
                      ),
                      title: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text('$kb KB'),
                      trailing: AccessibleIconButton(
                        tooltip: tr('Restaurar no PC'),
                        icon: const Icon(Icons.restore),
                        onPressed: () => _restore(item),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
