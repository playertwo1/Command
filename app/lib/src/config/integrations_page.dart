import 'dart:async';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../home/friendly_pc_error.dart';
import 'account_integration_page.dart';
import 'discord_settings_page.dart';
import 'obs_settings_page.dart';
import 'soundboard_settings_page.dart';
import 'tuya_settings_page.dart';

/// Lista de todas as integrações, com o atalho para a tela de cada uma.
class IntegrationsPage extends StatelessWidget {
  final CommandClient? client;

  const IntegrationsPage({super.key, this.client});

  /// Tela de configuração pela chave usada no schema (`settings`).
  static Widget? pageFor(String? key) => switch (key) {
    'obs' => const ObsSettingsPage(),
    'discord' => const DiscordSettingsPage(),
    'tuya' => const TuyaSettingsPage(),
    'soundboard' => const SoundboardSettingsPage(),
    'homeassistant' => const AccountIntegrationPage(spec: homeAssistantSpec),
    'spotify' => const AccountIntegrationPage(spec: spotifySpec),
    'twitch' => const AccountIntegrationPage(spec: twitchSpec),
    'youtube' => const AccountIntegrationPage(spec: youTubeSpec),
    _ => null,
  };

  static const _entries = [
    (
      'discord',
      Icons.headset_mic,
      'Discord',
      'Mudo, canais de voz, volume por usuário',
    ),
    (
      'obs',
      Icons.videocam,
      'OBS Studio',
      'Cenas, gravação, transmissão, fontes',
    ),
    (
      'twitch',
      Icons.sensors,
      'Twitch',
      'Marcador, clipe, anúncio, chat e enquete',
    ),
    (
      'youtube',
      Icons.smart_display_outlined,
      'YouTube',
      'Chat da live e espectadores',
    ),
    (
      'spotify',
      Icons.music_note,
      'Spotify',
      'Player, curtir, playlists e capa no botão',
    ),
    (
      'soundboard',
      Icons.library_music,
      'Soundboard',
      'Sons do MyInstants: saída e volume',
    ),
    (
      'homeassistant',
      Icons.home_outlined,
      'Home Assistant',
      'Luzes, cenas, scripts e sensores',
    ),
    (
      'tuya',
      Icons.lightbulb_outline,
      'Casa inteligente (Tuya)',
      'Smart Life, Nova Digital e outras marcas',
    ),
  ];

  @override
  Widget build(BuildContext context) => _IntegrationList(client: client);
}

/// A lista, com quem está conectado (GET /api/integrations). Recarrega ao voltar de uma tela.
class _IntegrationList extends StatefulWidget {
  final CommandClient? client;

  const _IntegrationList({this.client});

  @override
  State<_IntegrationList> createState() => _IntegrationListState();
}

class _IntegrationListState extends State<_IntegrationList> {
  Map<String, bool> _connected = {};
  bool _isLoading = false;
  String? _errorMessage;

  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }
    try {
      final list = await _client.integrations.getIntegrations();
      if (!mounted) return;
      setState(() {
        _connected = {for (final i in list) i.name: i.connected};
        _isLoading = false;
        _errorMessage = null;
      });
    } on DioException catch (e) {
      if (!mounted) return;
      if (e.response?.statusCode == 404) {
        // PC antigo, sem a lista: fica sem os indicadores.
        setState(() {
          _isLoading = false;
          _errorMessage = null;
        });
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = friendlyPcError(e);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = friendlyPcError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Integrações'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            children: [
              if (_isLoading)
                LinearProgressIndicator(
                  key: const Key('integrations_loading_indicator'),
                  color: scheme.primary,
                  semanticsLabel: tr('Carregando...'),
                ),
              if (_errorMessage != null)
                Container(
                  key: const Key('integrations_error_banner'),
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.wifi_off, color: colors.danger, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(
                                color: colors.danger,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          key: const Key('btn_retry_integrations'),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.danger,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            minimumSize: const Size(24, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _isLoading ? null : _load,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: Text(tr('Tentar novamente')),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: ListView(
                  children: [
                    for (final (key, icon, title, subtitle)
                        in IntegrationsPage._entries)
                      ListTile(
                        leading: Icon(icon),
                        title: Text(tr(title)),
                        subtitle: Text(tr(subtitle)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_connected[key] == true && key != 'soundboard')
                              Text(
                                tr('Conectado'),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.success,
                                ),
                              ),
                            Icon(
                              Icons.chevron_right,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => IntegrationsPage.pageFor(key)!,
                            ),
                          );
                          unawaited(_load());
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
