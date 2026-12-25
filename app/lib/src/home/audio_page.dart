import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'home_controller.dart';
import 'mixer_page.dart';

/// Tela única de áudio: saídas e entradas juntas.
/// Deitado com altura suficiente (largura > 600 e altura >= 520) = lado a lado;
/// em pé ou paisagem compacta = um scroll contínuo (banner, Tocando agora,
/// Saídas e logo abaixo Entradas), aproveitando o espaço sem overflow.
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
      floatingActionButton: FullscreenToggleFab(
        isFullscreen: isFullscreen,
        onPressed: onToggleFullscreen,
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
        final mediaSessions = controller.mediaSessions.value;
        final activeSession = controller.selectedMediaSession;
        final callAudioState = controller.callAudioState.value;
        final isUpdatingCallAudio = controller.isUpdatingCallAudio.value;

        return Column(
          children: [
            if (commandErr != null && commandErr.isNotEmpty)
              StatusBanner(
                key: const Key('audio_command_error_banner'),
                tone: StatusBannerTone.error,
                icon: Icons.error_outline,
                iconSize: 18,
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                borderRadius: 12,
                liveRegion: true,
                announcement: commandErr,
                trailing: AccessibleIconButton(
                  key: const Key('btn_dismiss_audio_command_error'),
                  tooltip: tr('Fechar'),
                  icon: const Icon(Icons.close, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  onPressed: controller.clearCommandError,
                ),
                child: Text(commandErr, style: const TextStyle(fontSize: 12)),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  final useSplitLayout = c.maxWidth > 600 && c.maxHeight >= 520;
                  final isCompactHeight = c.maxHeight < 520;
                  final callBanner =
                      (callAudioState != null && callAudioState.active)
                      ? _activeCallBanner(
                          context,
                          callAudioState,
                          isUpdatingCallAudio,
                        )
                      : null;
                  final nowPlaying = activeSession != null
                      ? _nowPlayingSection(
                          context,
                          mediaSessions.values.toList(),
                          activeSession,
                          compact: isCompactHeight,
                        )
                      : null;

                  if (useSplitLayout) {
                    // Lado a lado, cada coluna com seu próprio scroll/refresh.
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (callBanner != null) callBanner,
                        if (nowPlaying != null) nowPlaying,
                        Expanded(
                          child: Row(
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
                                    onRefresh: () async {
                                      await controller.fetchOutputs();
                                      await controller.fetchMediaSessions();
                                    },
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
                                    onRefresh: () async {
                                      await controller.fetchInputs();
                                      await controller.fetchMediaSessions();
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }

                  // Em pé: scroll contínuo (Tocando agora, Saídas, depois Entradas).
                  return RefreshIndicator(
                    onRefresh: () async {
                      await controller.fetchMediaSessions();
                      await controller.fetchOutputs();
                      await controller.fetchInputs();
                    },
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 80),
                      children: [
                        if (callBanner != null) callBanner,
                        if (nowPlaying != null) nowPlaying,
                        _header('Saídas', Icons.volume_up),
                        if (outputs.isEmpty)
                          _empty('Nenhuma saída encontrada.')
                        else
                          ...outputs.map(
                            (e) => MixerDeviceCard(
                              item: e,
                              controller: controller,
                              isInput: false,
                            ),
                          ),
                        const SizedBox(height: 8),
                        _header('Entradas', Icons.mic),
                        if (inputs.isEmpty)
                          _empty('Nenhuma entrada encontrada.')
                        else
                          ...inputs.map(
                            (e) => MixerDeviceCard(
                              item: e,
                              controller: controller,
                              isInput: true,
                            ),
                          ),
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

  Widget _nowPlayingSection(
    BuildContext context,
    List<MediaSession> sessions,
    MediaSession activeSession, {
    bool compact = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _header('Tocando agora', Icons.music_note),
        Semantics(
          label: tr('Selecionar player de mídia'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final session in sessions)
                  ChoiceChip(
                    key: Key('media-switcher-${session.id ?? ''}'),
                    selected: session.id == activeSession.id,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      session.isPlaying ? Icons.play_arrow : Icons.music_note,
                      size: 16,
                    ),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Text(
                        _sessionSwitcherLabel(session),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    onSelected: session.id == null
                        ? null
                        : (_) => controller.selectMediaSession(session.id),
                  ),
              ],
            ),
          ),
        ),
        MediaControlWidget(
          session: activeSession,
          compact: compact,
          onCommand: (command) async {
            final id = activeSession.id;
            if (id == null) return;
            final error = await controller.sendMediaCommand(id, command);
            if (error != null && context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(error)));
            }
          },
          onSeek: (position) async {
            final id = activeSession.id;
            if (id == null) return;
            final error = await controller.seekMediaSession(id, position);
            if (error != null && context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(error)));
            }
          },
          onToggleShuffle: (enabled) async {
            final id = activeSession.id;
            if (id == null) return;
            final error = await controller.setMediaShuffle(id, enabled);
            if (error != null && context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(error)));
            }
          },
          onCycleRepeat: (nextMode) async {
            final id = activeSession.id;
            if (id == null) return;
            final error = await controller.setMediaRepeat(id, nextMode);
            if (error != null && context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(error)));
            }
          },
          onSkipRelative: (delta) async {
            final id = activeSession.id;
            if (id == null) return;
            final error = await controller.skipMediaSession(id, delta);
            if (error != null && context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(error)));
            }
          },
        ),
      ],
    );
  }

  String _sessionSwitcherLabel(MediaSession session) {
    final app = _formatSourceApp(session.id);
    final title = session.title?.trim();
    if (title != null && title.isNotEmpty) {
      return app.isNotEmpty ? '$app · $title' : title;
    }
    return app.isNotEmpty ? app : tr('Faixa desconhecida');
  }

  String _formatSourceApp(String? rawId) {
    if (rawId == null || rawId.trim().isEmpty) return '';
    var cleaned = rawId.trim();
    if (cleaned.contains('!')) {
      cleaned = cleaned.split('!').first;
    }
    if (cleaned.contains('_')) {
      cleaned = cleaned.split('_').first;
    }
    if (cleaned.contains('\\')) {
      cleaned = cleaned.split('\\').last;
    }
    if (cleaned.contains('/')) {
      cleaned = cleaned.split('/').last;
    }
    if (cleaned.toLowerCase().endsWith('.exe')) {
      cleaned = cleaned.substring(0, cleaned.length - 4);
    }
    if (cleaned.contains('.')) {
      final parts = cleaned.split('.');
      cleaned = parts.last.isNotEmpty ? parts.last : cleaned;
    }
    return cleaned;
  }

  // Coluna com cabeçalho + lista que preenche (modo deitado).
  Widget _activeCallBanner(
    BuildContext context,
    CallAudioPolicyState state,
    bool isUpdating,
  ) {
    final theme = Theme.of(context);
    final statusTheme = StatusTheme.of(context);

    final title = tr('Áudio do PC pausado pela ligação');
    final subtitle = _describeCallAudioSummary(state);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    final leadingIcon = Icon(
      Icons.phone_in_talk_outlined,
      color: statusTheme.warning,
    );

    final textColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: theme.colorScheme.onSecondaryContainer,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSecondaryContainer,
          ),
        ),
      ],
    );

    final resumeButton = FilledButton.tonal(
      key: const Key('btn_call_audio_resume_now'),
      style: FilledButton.styleFrom(
        backgroundColor: theme.colorScheme.primaryContainer,
        foregroundColor: theme.colorScheme.onPrimaryContainer,
      ),
      onPressed: isUpdating ? null : controller.resumeCallAudio,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isUpdating) ...[
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                key: const Key('call_audio_banner_loading'),
                strokeWidth: 2,
                semanticsLabel: tr('Carregando...'),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(child: Text(tr('Retomar agora'))),
        ],
      ),
    );

    final dismissButton = IconButton(
      key: const Key('btn_call_audio_dismiss'),
      icon: const Icon(Icons.close, size: 20),
      color: theme.colorScheme.onSecondaryContainer,
      tooltip: tr('Dispensar aviso'),
      onPressed: isUpdating ? null : controller.dismissCallAudio,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final stackActions = constraints.maxWidth < 480 || textScale > 1.15;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: AccessibleStatusRegion(
            key: const Key('active_call_audio_banner'),
            announcement: '$title. $subtitle',
            child: Card(
              color: theme.colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                child: stackActions
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: leadingIcon,
                              ),
                              const SizedBox(width: 12),
                              Expanded(child: textColumn),
                              dismissButton,
                            ],
                          ),
                          const SizedBox(height: 10),
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: resumeButton,
                            ),
                          ),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          leadingIcon,
                          const SizedBox(width: 12),
                          Expanded(child: textColumn),
                          const SizedBox(width: 8),
                          resumeButton,
                          dismissButton,
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _describeCallAudioSummary(CallAudioPolicyState state) {
    if (state.pausedMediaCount > 0 && state.mutedOutputCount > 0) {
      return tr('{media} mídia(s) pausada(s) e {outputs} saída(s) mutada(s).', {
        'media': state.pausedMediaCount.toString(),
        'outputs': state.mutedOutputCount.toString(),
      });
    }
    if (state.pausedMediaCount > 0) {
      return tr('{media} mídia(s) pausada(s) durante a ligação.', {
        'media': state.pausedMediaCount.toString(),
      });
    }
    if (state.mutedOutputCount > 0) {
      return tr('{outputs} saída(s) de áudio mutada(s) durante a ligação.', {
        'outputs': state.mutedOutputCount.toString(),
      });
    }
    return tr('O áudio será restaurado automaticamente ao encerrar a ligação.');
  }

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
    return Builder(
      builder: (context) {
        final muted = Theme.of(context).colorScheme.onSurfaceVariant;
        return AccessibleSectionHeader.section(
          title: tr(title),
          headingLevel: 2,
          uppercase: true,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          leading: Icon(icon, size: 18, color: muted),
          leadingSpacing: 8,
          titleStyle: TextStyle(
            fontWeight: FontWeight.bold,
            color: muted,
            fontSize: 12,
            letterSpacing: 0.5,
          ),
        );
      },
    );
  }

  Widget _empty(String msg) {
    return Builder(
      builder: (context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(
            tr(msg),
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
