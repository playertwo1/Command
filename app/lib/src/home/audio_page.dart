import 'package:command/core/core.dart';
import 'package:flutter/material.dart';
import 'home_controller.dart';
import 'mixer_page.dart';

/// Tela única de áudio: saídas e entradas juntas.
/// Deitado (largura > 600) = lado a lado; em pé = um scroll contínuo
/// (seção Saídas e logo abaixo Entradas), aproveitando o espaço.
class AudioPage extends StatelessWidget {
  final HomeController controller;
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;

  const AudioPage({
    super.key,
    required this.controller,
    required this.isFullscreen,
    required this.onToggleFullscreen,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: onToggleFullscreen,
        mini: true,
        backgroundColor: Theme.of(context)
            .colorScheme
            .surfaceContainerHighest
            .withValues(alpha: 0.7),
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        child: Icon(
          isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
        ),
      ),
      appBar: isFullscreen
          ? null
          : AppBar(
              title: Text(tr('Áudio')),
              actions: [
                IconButton(
                  icon: const Icon(Icons.settings),
                  tooltip: tr('Configurações'),
                  onPressed: () => Navigator.of(context).pushNamed('/config'),
                ),
              ],
            ),
      body: Watch((context) {
        final outputs = controller.outputs.value;
        final inputs = controller.inputs.value;
        final commandErr = controller.commandError.value;

        return Column(
          children: [
            if (commandErr != null && commandErr.isNotEmpty)
              Container(
                key: const Key('audio_command_error_banner'),
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF87171).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFFF87171).withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: Color(0xFFF87171),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        commandErr,
                        style: const TextStyle(
                          color: Color(0xFFF87171),
                          fontSize: 12,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('btn_dismiss_audio_command_error'),
                      icon: const Icon(
                        Icons.close,
                        size: 18,
                        color: Color(0xFFF87171),
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: controller.clearCommandError,
                    ),
                  ],
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  final wide = c.maxWidth > 600; // deitado/tablet
                  if (wide) {
                    // Lado a lado, cada coluna com seu próprio scroll/refresh.
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _labeled(
                            'Saídas',
                            Icons.volume_up,
                            MixerList(
                              devices: outputs,
                              controller: controller,
                              isInput: false,
                              onRefresh: controller.fetchOutputs,
                            ),
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: _labeled(
                            'Entradas',
                            Icons.mic,
                            MixerList(
                              devices: inputs,
                              controller: controller,
                              isInput: true,
                              onRefresh: controller.fetchInputs,
                            ),
                          ),
                        ),
                      ],
                    );
                  }

                  // Em pé: scroll contínuo (Saídas, depois Entradas).
                  return RefreshIndicator(
                    onRefresh: () async {
                      await controller.fetchOutputs();
                      await controller.fetchInputs();
                    },
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 80),
                      children: [
                        _header('Saídas', Icons.volume_up),
                        if (outputs.isEmpty)
                          _empty('Nenhuma saída encontrada.')
                        else
                          ...outputs.map((e) => MixerDeviceCard(
                                item: e,
                                controller: controller,
                                isInput: false,
                              )),
                        const SizedBox(height: 8),
                        _header('Entradas', Icons.mic),
                        if (inputs.isEmpty)
                          _empty('Nenhuma entrada encontrada.')
                        else
                          ...inputs.map((e) => MixerDeviceCard(
                                item: e,
                                controller: controller,
                                isInput: true,
                              )),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        );
      }),
    );
  }

  // Coluna com cabeçalho + lista que preenche (modo deitado).
  Widget _labeled(String title, IconData icon, Widget list) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(title, icon),
        Expanded(child: list),
      ],
    );
  }

  Widget _header(String title, IconData icon) {
    return Builder(builder: (context) {
      final muted = Theme.of(context).colorScheme.onSurfaceVariant;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: Row(
          children: [
            Icon(icon, size: 18, color: muted),
            const SizedBox(width: 8),
            Text(
              tr(title).toUpperCase(),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: muted,
                fontSize: 12,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _empty(String msg) {
    return Builder(
      builder: (context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(tr(msg),
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      ),
    );
  }
}
