import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Modal bottom sheet to list, focus, minimize, maximize, and close open
/// desktop windows on the PC (with explicit confirmation before closing).
class WindowSwitcherSheet extends StatefulWidget {
  final CommandClient? client;

  const WindowSwitcherSheet({super.key, this.client});

  static Future<void> show(BuildContext context, {CommandClient? client}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => WindowSwitcherSheet(client: client),
    );
  }

  @override
  State<WindowSwitcherSheet> createState() => _WindowSwitcherSheetState();
}

class _WindowSwitcherSheetState extends State<WindowSwitcherSheet> {
  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  List<DesktopWindowInfo> _windows = const [];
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
      final list = await _client.windows.listWindows();
      if (!mounted) return;
      setState(() {
        _windows = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _runAction(
    Future<void> Function() action, {
    bool closeSheet = false,
  }) async {
    try {
      await action();
      if (!mounted) return;
      if (closeSheet) {
        Navigator.of(context).pop();
      } else {
        await _load();
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível controlar a janela.'))),
      );
    }
  }

  Future<void> _confirmClose(DesktopWindowInfo window) async {
    final colors = CommandColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Fechar janela')),
        content: Text(tr('Deseja fechar "{title}"?', {'title': window.title})),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: colors.onDanger,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Fechar')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runAction(
      () => _client.windows.closeWindow(window.handle, confirm: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: AccessibleSectionHeader(
                      title: tr('Janelas abertas'),
                    ),
                  ),
                  AccessibleIconButton(
                    icon: const Icon(Icons.refresh),
                    tooltip: tr('Atualizar'),
                    onPressed: _load,
                  ),
                ],
              ),
            ),
            if (_loading)
              Padding(
                padding: const EdgeInsets.all(24),
                child: LinearProgressIndicator(
                  minHeight: 2,
                  semanticsLabel: tr('Carregando janelas...'),
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: SectionStateView(
                  kind: SectionStateKind.error,
                  title: tr('Não foi possível listar as janelas.'),
                  message: _error,
                  actionLabel: tr('Tentar novamente'),
                  onAction: _load,
                ),
              )
            else if (_windows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tr('Nenhuma janela aberta encontrada.'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _windows.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final w = _windows[index];
                    return ListTile(
                      leading: Icon(
                        w.isForeground
                            ? Icons.web_asset
                            : (w.isMinimized
                                  ? Icons.minimize
                                  : Icons.window_outlined),
                        color: w.isForeground
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      title: Text(
                        w.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        w.processName.isNotEmpty
                            ? w.processName
                            : 'PID ${w.processId}',
                      ),
                      onTap: () => _runAction(
                        () => _client.windows.focusWindow(w.handle),
                        closeSheet: true,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AccessibleIconButton(
                            icon: const Icon(Icons.minimize, size: 18),
                            tooltip: tr('Minimizar'),
                            onPressed: () => _runAction(
                              () => _client.windows.minimizeWindow(w.handle),
                            ),
                          ),
                          AccessibleIconButton(
                            icon: const Icon(Icons.crop_square, size: 18),
                            tooltip: tr('Maximizar'),
                            onPressed: () => _runAction(
                              () => _client.windows.maximizeWindow(w.handle),
                            ),
                          ),
                          AccessibleIconButton(
                            icon: Icon(
                              Icons.close,
                              size: 18,
                              color: CommandColors.of(context).danger,
                            ),
                            tooltip: tr('Fechar janela'),
                            onPressed: () => _confirmClose(w),
                          ),
                        ],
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
