import 'package:command/core/core.dart';
import 'package:command/src/services/remote_keyboard_ime_service.dart';
import 'package:material_ui/material_ui.dart';

/// Onboarding and status screen for the Android Command Remote Keyboard IME.
class RemoteKeyboardImeSettingsPage extends StatefulWidget {
  final RemoteKeyboardImeService? service;

  const RemoteKeyboardImeSettingsPage({super.key, this.service});

  @override
  State<RemoteKeyboardImeSettingsPage> createState() =>
      _RemoteKeyboardImeSettingsPageState();
}

class _RemoteKeyboardImeSettingsPageState
    extends State<RemoteKeyboardImeSettingsPage>
    with WidgetsBindingObserver {
  late final RemoteKeyboardImeService _service;
  bool _loading = true;
  bool _enabled = false;
  bool _selected = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? const RemoteKeyboardImeService();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final enabled = await _service.isImeEnabled();
    final selected = await _service.isImeSelected();
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _selected = selected;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Teclado Remoto (Android IME)'))),
      body: _loading
          ? Center(
              child: AccessibleProgressIndicator(
                semanticsLabel: tr('Carregando…'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  tr(
                    'Use o teclado físico do PC para digitar diretamente em qualquer aplicativo do celular.',
                  ),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _enabled
                                  ? Icons.check_circle_outline
                                  : Icons.keyboard_alt_outlined,
                              color: _enabled
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _enabled
                                    ? tr('Teclado habilitado no Android')
                                    : tr(
                                        'Passo 1: Habilitar teclado no sistema',
                                      ),
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          tr(
                            'Ative "Teclado Remoto Command" nas configurações de idioma e entrada do Android.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                          key: const Key('ime_open_settings_button'),
                          onPressed: () async {
                            await _service.openImeSettings();
                          },
                          child: Text(tr('Abrir configurações de teclado')),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _selected
                                  ? Icons.check_circle_outline
                                  : Icons.swap_horiz_outlined,
                              color: _selected
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _selected
                                    ? tr('Teclado remoto selecionado')
                                    : tr(
                                        'Passo 2: Selecionar como teclado ativo',
                                      ),
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          tr(
                            'Depois, clique em "Digitar no celular (Teclado remoto)…" no ícone da bandeja do Windows.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          key: const Key('ime_show_picker_button'),
                          onPressed: _enabled
                              ? () async {
                                  await _service.showImePicker();
                                  await _refresh();
                                }
                              : null,
                          child: Text(tr('Escolher teclado ativo')),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
