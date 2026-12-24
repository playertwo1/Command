import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Folha de histórico volátil (até 20 itens em memória) e sincronização de
/// imagens PNG da área de transferência do PC.
class ClipboardHistorySheet extends StatefulWidget {
  const ClipboardHistorySheet({super.key, required this.client});

  final CommandClient client;

  static Future<void> show(
    BuildContext context, {
    required CommandClient client,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ClipboardHistorySheet(client: client),
    );
  }

  @override
  State<ClipboardHistorySheet> createState() => _ClipboardHistorySheetState();
}

class _ClipboardHistorySheetState extends State<ClipboardHistorySheet> {
  List<ClipboardHistoryEntry> _entries = const [];
  Uint8List? _previewPng;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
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
