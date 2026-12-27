import 'dart:async';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../home/friendly_pc_error.dart';

class DesktopWindowSwitcherSheet extends StatefulWidget {
  const DesktopWindowSwitcherSheet({
    super.key,
    required this.client,
    this.onStatusMessage,
  });

  final CommandClient client;
  final void Function(String message, {bool isError})? onStatusMessage;

  @override
  State<DesktopWindowSwitcherSheet> createState() =>
      _DesktopWindowSwitcherSheetState();
}

class _DesktopWindowSwitcherSheetState
    extends State<DesktopWindowSwitcherSheet> {
  List<DesktopWindow> _windows = const [];
  bool _isLoading = true;
  bool _isBusy = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_loadWindows());
  }

  Future<void> _loadWindows() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final windows = await widget.client.getWindows();
      if (!mounted) return;
      setState(() {
        _windows = windows;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = friendlyPcError(e);
      });
    }
  }

  Future<void> _performAction(
    DesktopWindow window,
    String action, {
    bool confirmed = false,
  }) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      final result = await widget.client.performWindowAction(
        handle: window.handle,
        action: action,
        confirmed: confirmed,
      );
      if (!mounted) return;
      if (!result.success) {
        final msg = result.errorMessage ?? tr('Falha ao controlar janela');
        setState(() {
          _isBusy = false;
          _errorMessage = msg;
        });
        widget.onStatusMessage?.call(msg, isError: true);
        return;
      }

      final successMsg = switch (action) {
        'focus' => tr('Janela "{title}" focada.', {'title': window.title}),
        'minimize' => tr('Janela "{title}" minimizada.', {
          'title': window.title,
        }),
        'maximize' => tr('Janela "{title}" maximizada.', {
          'title': window.title,
        }),
        'close' => tr('Comando para fechar "{title}" enviado.', {
          'title': window.title,
        }),
        _ => '',
      };
      if (successMsg.isNotEmpty) {
        widget.onStatusMessage?.call(successMsg, isError: false);
      }

      if (action == 'focus') {
        Navigator.of(context).pop(true);
        return;
      }

      setState(() {
        _isBusy = false;
      });
      await _loadWindows();
    } catch (e) {
      if (!mounted) return;
      final msg = '${tr("Falha ao controlar janela")}: ${friendlyPcError(e)}';
      setState(() {
        _isBusy = false;
        _errorMessage = msg;
      });
      widget.onStatusMessage?.call(msg, isError: true);
    }
  }

  Future<void> _confirmAndClose(DesktopWindow window) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Confirmar fechamento de janela')),
        content: Text(
          tr('Deseja enviar o comando para fechar "{title}"?', {
            'title': window.title,
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: ValueKey('confirm_close_window_${window.handle}'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Fechar janela')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _performAction(window, 'close', confirmed: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cmd = CommandTheme.of(context);
    final colors = CommandColors.of(context);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: AccessibleSectionHeader.sheet(
                      leading: Icon(
                        Icons.view_carousel_outlined,
                        color: scheme.primary,
                      ),
                      leadingSpacing: 8,
                      title: tr('Janelas abertas'),
                      headingLevel: 2,
                      titleStyle: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  AccessibleIconButton(
                    key: const ValueKey('window_switcher_refresh_button'),
                    tooltip: tr('Atualizar janelas'),
                    icon: const Icon(Icons.refresh, size: 20),
                    onPressed: _isLoading || _isBusy ? null : _loadWindows,
                  ),
                  AccessibleIconButton(
                    key: const ValueKey('window_switcher_close_sheet_button'),
                    tooltip: tr('Fechar'),
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 8),
                AccessibleStatusRegion(
                  announcement: _errorMessage!,
                  assertiveness: Assertiveness.assertive,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: colors.danger.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: colors.danger.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: colors.danger,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              if (_isLoading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: AccessibleProgressIndicator(
                      semanticsLabel: tr('Carregando janelas...'),
                    ),
                  ),
                )
              else if (_windows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _errorMessage != null
                              ? tr(
                                  'Não foi possível carregar as janelas abertas.',
                                )
                              : tr('Nenhuma janela aberta encontrada.'),
                          style: TextStyle(color: cmd.muted, fontSize: 13),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _loadWindows,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: Text(tr('Tentar novamente')),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _windows.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final window = _windows[index];
                      return Container(
                        decoration: BoxDecoration(
                          color: cmd.elevated,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: window.isFocused
                                ? scheme.primary
                                : cmd.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: AccessibleSurface(
                                key: ValueKey('window_item_${window.handle}'),
                                borderRadius: BorderRadius.circular(10),
                                alignment: Alignment.centerLeft,
                                onTap: _isBusy
                                    ? null
                                    : () => unawaited(
                                        _performAction(window, 'focus'),
                                      ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        window.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: scheme.onSurface,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            window.processName,
                                            style: TextStyle(
                                              color: cmd.muted,
                                              fontSize: 12,
                                            ),
                                          ),
                                          if (window.isFocused)
                                            Text(
                                              tr('Em foco'),
                                              style: TextStyle(
                                                color: scheme.primary,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          if (window.isMinimized)
                                            Text(
                                              tr('Minimizada'),
                                              style: TextStyle(
                                                color: cmd.warning,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            AccessibleIconButton(
                              key: ValueKey('window_minimize_${window.handle}'),
                              tooltip: tr('Minimizar janela {title}', {
                                'title': window.title,
                              }),
                              icon: const Icon(Icons.minimize, size: 18),
                              onPressed: _isBusy
                                  ? null
                                  : () => unawaited(
                                      _performAction(window, 'minimize'),
                                    ),
                            ),
                            AccessibleIconButton(
                              key: ValueKey('window_maximize_${window.handle}'),
                              tooltip: tr('Maximizar janela {title}', {
                                'title': window.title,
                              }),
                              icon: const Icon(Icons.crop_square, size: 18),
                              onPressed: _isBusy
                                  ? null
                                  : () => unawaited(
                                      _performAction(window, 'maximize'),
                                    ),
                            ),
                            AccessibleIconButton(
                              key: ValueKey('window_close_${window.handle}'),
                              tooltip: tr('Fechar janela {title}', {
                                'title': window.title,
                              }),
                              icon: Icon(
                                Icons.close,
                                size: 18,
                                color: colors.danger,
                              ),
                              onPressed: _isBusy
                                  ? null
                                  : () => unawaited(_confirmAndClose(window)),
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
      ),
    );
  }
}
