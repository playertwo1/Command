import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/call_audio_service.dart';
import 'package:material_ui/material_ui.dart';

/// Tela de configuração opt-in para pausar mídia e mutar o áudio do PC durante ligações no Android.
/// - Desativado por padrão; só solicita `READ_PHONE_STATE` quando o usuário habilita o recurso.
/// - Nunca lê números de telefone, contatos, registros de chamadas ou áudio.
class CallAudioSettingsPage extends StatefulWidget {
  final CallAudioService? service;

  const CallAudioSettingsPage({super.key, this.service});

  @override
  State<CallAudioSettingsPage> createState() => _CallAudioSettingsPageState();
}

class _CallAudioSettingsPageState extends State<CallAudioSettingsPage>
    with WidgetsBindingObserver {
  late final CallAudioService _service;

  bool _loading = true;
  bool _refreshing = false;
  bool _permissionGranted = false;
  bool _enabled = false;
  CallAudioTrigger _trigger = CallAudioTrigger.ringing;
  bool _pauseMedia = true;
  bool _muteSystemAudio = false;
  bool _autoResume = true;
  bool _pcUpdateRequired = false;
  bool _showMinActionHint = false;
  String? _probeError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service = widget.service ?? CallAudioService.instance;
    _loadState(isInitial: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionStatus();
    }
  }

  Future<void> _loadState({bool isInitial = false}) async {
    if (_refreshing) return;
    if (isInitial) {
      _refreshing = true;
      _probeError = null;
    } else {
      setState(() {
        _refreshing = true;
        _probeError = null;
      });
    }

    try {
      await _service.load();
      final granted = await _service.isPermissionGranted();
      final probeResult = await _service.probePcSupport();
      if (!mounted) return;
      setState(() {
        _enabled = _service.isEnabled;
        _trigger = _service.trigger;
        _pauseMedia = _service.pauseMedia;
        _muteSystemAudio = _service.muteSystemAudio;
        _autoResume = _service.autoResume;
        _permissionGranted = granted;
        _pcUpdateRequired = _service.pcUpdateRequired;
        _showMinActionHint = false;
        _probeError = probeResult.isUnreachable
            ? friendlyPcError(
                probeResult.error ?? StateError(tr('PC indisponível')),
              )
            : null;
        _loading = false;
        _refreshing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _probeError = friendlyPcError(e);
        _loading = false;
        _refreshing = false;
      });
    }
  }

  Future<void> _refreshPermissionStatus() async {
    final granted = await _service.isPermissionGranted();
    if (!mounted) return;
    setState(() {
      _permissionGranted = granted;
    });
  }

  Future<void> _requestPermission() async {
    final granted = await _service.requestPermission();
    if (!mounted) return;
    setState(() {
      _permissionGranted = granted;
    });
    if (!granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Conceda a permissão de estado do telefone para pausar o áudio do PC durante ligações.',
            ),
          ),
          action: SnackBarAction(
            label: tr('Abrir configurações'),
            onPressed: _openAppSettings,
          ),
        ),
      );
    }
  }

  Future<void> _openAppSettings() async {
    final opened = await _service.openAppSettings();
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Não foi possível abrir as configurações do aplicativo no Android.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _toggleEnabled(bool value) async {
    if (value && !_permissionGranted) {
      final granted = await _service.requestPermission();
      if (!mounted) return;
      setState(() {
        _permissionGranted = granted;
      });
      if (!granted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'Conceda a permissão de estado do telefone para ativar a pausa automática em ligações.',
              ),
            ),
            action: SnackBarAction(
              label: tr('Abrir configurações'),
              onPressed: _openAppSettings,
            ),
          ),
        );
        return;
      }
    }

    await _service.setEnabled(value);
    if (!mounted) return;
    setState(() {
      _enabled = _service.isEnabled;
      if (!_enabled) {
        _showMinActionHint = false;
      }
    });
  }

  Future<void> _setTrigger(CallAudioTrigger trigger) async {
    await _service.setTrigger(trigger);
    if (!mounted) return;
    setState(() {
      _trigger = _service.trigger;
    });
  }

  Future<void> _setPauseMedia(bool value) async {
    if (_enabled && !value && !_muteSystemAudio) {
      setState(() {
        _showMinActionHint = true;
      });
      return;
    }
    await _service.setPauseMedia(value);
    if (!mounted) return;
    setState(() {
      _pauseMedia = _service.pauseMedia;
      _showMinActionHint = false;
    });
  }

  Future<void> _setMuteSystemAudio(bool value) async {
    if (_enabled && !value && !_pauseMedia) {
      setState(() {
        _showMinActionHint = true;
      });
      return;
    }
    await _service.setMuteSystemAudio(value);
    if (!mounted) return;
    setState(() {
      _muteSystemAudio = _service.muteSystemAudio;
      _showMinActionHint = false;
    });
  }

  Future<void> _setAutoResume(bool value) async {
    await _service.setAutoResume(value);
    if (!mounted) return;
    setState(() {
      _autoResume = _service.autoResume;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusTheme = StatusTheme.of(context);
    final controlsEnabled = _enabled && !_pcUpdateRequired;
    final hasNoOpActions = _enabled && !_pauseMedia && !_muteSystemAudio;

    Widget dimWhenInactive(
      Widget child, {
      Key? opacityKey,
      double disabledOpacity = 0.75,
    }) => AnimatedOpacity(
      key: opacityKey,
      opacity: controlsEnabled ? 1.0 : disabledOpacity,
      duration: const Duration(milliseconds: 200),
      child: child,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Pausar áudio do PC em ligações')),
        actions: [
          IconButton(
            key: const Key('btn_refresh_call_audio_status'),
            icon: _refreshing
                ? const ExcludeSemantics(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : const Icon(Icons.refresh),
            tooltip: _refreshing
                ? tr('Atualizando status…')
                : tr('Atualizar status'),
            onPressed: _refreshing ? null : () => _loadState(),
          ),
        ],
      ),
      body: _loading
          ? SectionStateView(
              kind: SectionStateKind.loading,
              title: tr('Carregando configurações de áudio em ligações…'),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_refreshing) ...[
                  LinearProgressIndicator(
                    key: const Key('call_audio_refresh_progress'),
                    semanticsLabel: tr('Carregando...'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_probeError != null && _probeError!.isNotEmpty) ...[
                  StatusBanner(
                    key: const Key('call_audio_probe_error_banner'),
                    tone: StatusBannerTone.error,
                    icon: Icons.cloud_off_outlined,
                    iconSize: 22,
                    borderRadius: 12,
                    padding: const EdgeInsets.all(14),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Não foi possível verificar o PC'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(_probeError!, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.shield_outlined, color: statusTheme.accent),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            tr(
                              'O Command lê apenas o estado da ligação (tocando, atendida ou encerrada) para pausar ou mutar o áudio do PC. Números de telefone, contatos, registros de chamadas e áudio nunca são lidos nem enviados.',
                            ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                AccessibleStatusRegion(
                  key: const Key('call_audio_permission_card'),
                  announceOnMount: false,
                  announcement: _permissionGranted
                      ? '${tr('Permissão de estado do telefone concedida')}. ${tr('O Android permite que o Command detecte quando uma ligação começa ou termina.')}'
                      : '${tr('Permissão de estado do telefone necessária')}. ${tr('Conceda a permissão de telefone para detectar o início e o fim de ligações celulares.')}',
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _permissionGranted
                                    ? Icons.check_circle_outline
                                    : Icons.warning_amber_outlined,
                                color: _permissionGranted
                                    ? statusTheme.success
                                    : statusTheme.warning,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _permissionGranted
                                      ? tr(
                                          'Permissão de estado do telefone concedida',
                                        )
                                      : tr(
                                          'Permissão de estado do telefone necessária',
                                        ),
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _permissionGranted
                                ? tr(
                                    'O Android permite que o Command detecte quando uma ligação começa ou termina.',
                                  )
                                : tr(
                                    'Conceda a permissão de telefone para detectar o início e o fim de ligações celulares.',
                                  ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.tonalIcon(
                              key: const Key(
                                'btn_request_call_audio_permission',
                              ),
                              onPressed: _permissionGranted
                                  ? _openAppSettings
                                  : _requestPermission,
                              icon: Icon(
                                _permissionGranted
                                    ? Icons.settings_outlined
                                    : Icons.phone_in_talk_outlined,
                                size: 18,
                              ),
                              label: Text(
                                _permissionGranted
                                    ? tr('Gerenciar permissão no Android')
                                    : tr('Conceder permissão'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_pcUpdateRequired) ...[
                  const SizedBox(height: 12),
                  AccessibleStatusRegion(
                    key: const Key('call_audio_pc_update_card'),
                    announcement:
                        '${tr('Atualização do Command no PC necessária')}. ${tr('O PC pareado está executando uma versão anterior sem suporte à política de áudio em ligações. Atualize o Command no Windows para usar este recurso.')}',
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.system_update_alt_outlined,
                              color: statusTheme.warning,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr(
                                      'Atualização do Command no PC necessária',
                                    ),
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    tr(
                                      'O PC pareado está executando uma versão anterior sem suporte à política de áudio em ligações. Atualize o Command no Windows para usar este recurso.',
                                    ),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                SwitchListTile(
                  key: const Key('switch_call_audio_enabled'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Pausar áudio do PC em ligações')),
                  subtitle: Text(
                    _enabled && !_permissionGranted
                        ? tr(
                            'Pausado até conceder novamente a permissão de estado do telefone no Android.',
                          )
                        : tr(
                            'Envia eventos de início e fim de ligação para o PC pareado na rede local.',
                          ),
                  ),
                  value: _enabled,
                  onChanged: _toggleEnabled,
                ),
                if (hasNoOpActions) ...[
                  const SizedBox(height: 12),
                  StatusBanner(
                    key: const Key('call_audio_noop_policy_banner'),
                    tone: StatusBannerTone.warning,
                    icon: Icons.warning_amber_rounded,
                    iconSize: 22,
                    borderRadius: 12,
                    padding: const EdgeInsets.all(14),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    child: Column(
                      key: const Key('call_audio_noop_warning_card'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Nenhuma ação de áudio selecionada'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tr(
                            'Ative "Pausar mídia em reprodução" ou "Mutar saídas de áudio do PC" para que ligações tenham efeito no computador.',
                          ),
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.tonal(
                            key: const Key(
                              'btn_call_audio_restore_pause_media',
                            ),
                            onPressed: controlsEnabled
                                ? () => _setPauseMedia(true)
                                : null,
                            child: Text(tr('Ativar pausa de mídia')),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const Divider(height: 24),
                dimWhenInactive(
                  opacityKey: const Key('call_audio_dependent_controls'),
                  disabledOpacity: 0.5,
                  AccessibleSectionHeader.section(
                    title: tr('Quando pausar o áudio'),
                    headingLevel: 2,
                    titleStyle: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                dimWhenInactive(
                  SegmentedButton<CallAudioTrigger>(
                    key: const Key('segmented_call_audio_trigger'),
                    segments: [
                      ButtonSegment<CallAudioTrigger>(
                        value: CallAudioTrigger.ringing,
                        label: Text(tr('Ao tocar')),
                        icon: const Icon(Icons.ring_volume_outlined, size: 18),
                      ),
                      ButtonSegment<CallAudioTrigger>(
                        value: CallAudioTrigger.answered,
                        label: Text(tr('Ao atender')),
                        icon: const Icon(Icons.call_outlined, size: 18),
                      ),
                    ],
                    selected: {_trigger},
                    onSelectionChanged: controlsEnabled
                        ? (selection) {
                            if (selection.isNotEmpty) {
                              _setTrigger(selection.first);
                            }
                          }
                        : null,
                  ),
                ),
                const SizedBox(height: 16),
                if (_showMinActionHint &&
                    !hasNoOpActions &&
                    controlsEnabled) ...[
                  Card(
                    key: const Key('call_audio_min_action_hint'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline,
                            color: statusTheme.info,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              tr(
                                'Mantenha pelo menos uma ação ativada (pausar mídia ou mutar o PC) enquanto o recurso estiver ligado.',
                              ),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                dimWhenInactive(
                  SwitchListTile(
                    key: const Key('switch_call_audio_pause_media'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Pausar mídia em reprodução')),
                    subtitle: Text(
                      tr(
                        'Pausa players ativos no Windows (como Spotify e YouTube) sem alterar sessões já pausadas.',
                      ),
                    ),
                    value: _pauseMedia,
                    onChanged: controlsEnabled ? _setPauseMedia : null,
                  ),
                ),
                dimWhenInactive(
                  SwitchListTile(
                    key: const Key('switch_call_audio_mute_system'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Mutar saídas de áudio do PC')),
                    subtitle: Text(
                      tr(
                        'Silencia saídas de áudio ativas durante a ligação e desmuta apenas as que estavam ativas.',
                      ),
                    ),
                    value: _muteSystemAudio,
                    onChanged: controlsEnabled ? _setMuteSystemAudio : null,
                  ),
                ),
                dimWhenInactive(
                  SwitchListTile(
                    key: const Key('switch_call_audio_auto_resume'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Retomar ao encerrar a ligação')),
                    subtitle: Text(
                      tr(
                        'Restaura automaticamente apenas as sessões pausadas e saídas mutadas pelo Command.',
                      ),
                    ),
                    value: _autoResume,
                    onChanged: controlsEnabled ? _setAutoResume : null,
                  ),
                ),
                if (!controlsEnabled) ...[
                  const SizedBox(height: 8),
                  Text(
                    key: const Key('call_audio_controls_disabled_hint'),
                    _pcUpdateRequired
                        ? tr(
                            'Atualize o Command no PC para editar estas regras.',
                          )
                        : tr('Ative a opção acima para editar estas regras.'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: statusTheme.mutedText,
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
