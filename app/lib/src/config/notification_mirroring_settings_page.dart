import 'package:command/core/core.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:material_ui/material_ui.dart';

/// Tela de configuração do espelhamento opt-in de notificações Android -> Windows.
/// - Desativado por padrão; todos os apps excluídos até o usuário habilitar.
/// - Permite verificar e solicitar acesso às notificações do Android.
/// - Permite pesquisar e habilitar/desabilitar apps específicos na allowlist.
class NotificationMirroringSettingsPage extends StatefulWidget {
  final NotificationMirroringService? service;

  const NotificationMirroringSettingsPage({
    super.key,
    this.service,
  });

  @override
  State<NotificationMirroringSettingsPage> createState() =>
      _NotificationMirroringSettingsPageState();
}

class _NotificationMirroringSettingsPageState
    extends State<NotificationMirroringSettingsPage>
    with WidgetsBindingObserver {
  late final NotificationMirroringService _service;
  final TextEditingController _searchController = TextEditingController();

  bool _loading = true;
  bool _permissionGranted = false;
  bool _enabled = false;
  Set<String> _allowedPackages = <String>{};
  List<InstalledAndroidApp> _installedApps = const [];
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service = widget.service ?? NotificationMirroringService.instance;
    _loadState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionStatus();
    }
  }

  Future<void> _loadState() async {
    await _service.load();
    final granted = await _service.isPermissionGranted();
    final apps = await _service.getInstalledApps();
    if (!mounted) return;
    setState(() {
      _enabled = _service.isEnabled;
      _allowedPackages = Set<String>.from(_service.allowedPackages);
      _permissionGranted = granted;
      _installedApps = apps;
      _loading = false;
    });
  }

  Future<void> _refreshPermissionStatus() async {
    final granted = await _service.isPermissionGranted();
    if (!mounted) return;
    setState(() {
      _permissionGranted = granted;
    });
  }

  Future<void> _openPermissionSettings() async {
    final opened = await _service.openPermissionSettings();
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Não foi possível abrir as configurações de acesso a notificações do Android.'),
          ),
        ),
      );
    }
  }

  Future<void> _toggleMirroring(bool value) async {
    if (value && !_permissionGranted) {
      await _openPermissionSettings();
      await _refreshPermissionStatus();
      if (!mounted) return;
      if (!_permissionGranted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Conceda o acesso às notificações do Android para ativar o espelhamento.'),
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
    });
  }

  Future<void> _toggleApp(InstalledAndroidApp app, bool allowed) async {
    await _service.setPackageAllowed(app.packageName, allowed);
    if (!mounted) return;
    setState(() {
      _allowedPackages = Set<String>.from(_service.allowedPackages);
    });
  }

  List<InstalledAndroidApp> get _filteredApps {
    final query = _searchQuery.trim().toLowerCase();
    final list = query.isEmpty
        ? _installedApps
        : _installedApps.where((app) {
            return app.appLabel.toLowerCase().contains(query) ||
                app.packageName.toLowerCase().contains(query);
          }).toList();
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusTheme = StatusTheme.of(context);
    final filtered = _filteredApps;
    final permissionStatusText = _permissionGranted
        ? tr('Acesso às notificações concedido')
        : tr('Acesso às notificações desativado');

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Espelhamento de Notificações')),
        actions: [
          IconButton(
            key: const Key('btn_refresh_notification_permission'),
            icon: const Icon(Icons.refresh),
            tooltip: tr('Atualizar status'),
            onPressed: _loadState,
          ),
        ],
      ),
      body: _loading
          ? SectionStateView(
              kind: SectionStateKind.loading,
              title: tr('Carregando espelhamento de notificações…'),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          color: statusTheme.accent,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            tr(
                              'O espelhamento é opcional (opt-in) e envia notificações apenas dos apps permitidos diretamente pela rede local (HTTPS autenticado). O conteúdo nunca é salvo em disco ou logs.',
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
                  announcement: permissionStatusText,
                  assertiveness: Assertiveness.polite,
                  child: Card(
                    key: const Key('notification_permission_card'),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AccessibleSectionHeader.card(
                            leading: Icon(
                              _permissionGranted
                                  ? Icons.check_circle_outline
                                  : Icons.warning_amber_outlined,
                              color: _permissionGranted
                                  ? statusTheme.success
                                  : statusTheme.warning,
                            ),
                            leadingSpacing: 10,
                            title: permissionStatusText,
                            titleStyle: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _permissionGranted
                                ? tr(
                                    'O Android permite que o Command leia alertas dos apps que você escolher abaixo.',
                                  )
                                : tr(
                                    'Conceda permissão de acesso às notificações nas configurações do Android para espelhar alertas no Windows.',
                                  ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.tonalIcon(
                              key: const Key('btn_open_notification_access'),
                              onPressed: _openPermissionSettings,
                              icon: const Icon(Icons.settings_outlined, size: 18),
                              label: Text(
                                _permissionGranted
                                    ? tr('Gerenciar acesso no Android')
                                    : tr('Conceder acesso às notificações'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  key: const Key('switch_notification_mirror_enabled'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Espelhar notificações para o Windows')),
                  subtitle: Text(
                    _enabled && !_permissionGranted
                        ? tr(
                            'Pausado até conceder novamente o acesso às notificações no Android.',
                          )
                        : tr(
                            'Envia alertas dos apps selecionados para o PC pareado na rede local.',
                          ),
                  ),
                  value: _enabled,
                  onChanged: _toggleMirroring,
                ),
                const Divider(height: 24),
                AccessibleSectionHeader.section(
                  title: tr('Apps permitidos'),
                  titleStyle: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                  trailing: Text(
                    tr('{count} permitido(s)', {
                      'count': _allowedPackages.length.toString(),
                    }),
                    key: const Key('allowed_apps_count_label'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tr(
                    'Todos os apps começam bloqueados por privacidade. Ative apenas os que deseja ver no Windows.',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                LabeledTextField(
                  key: const Key('input_search_mirror_apps'),
                  controller: _searchController,
                  labelText: tr('Buscar app'),
                  hintText: tr('Ex.: WhatsApp, Mensagens…'),
                  onChanged: (value) => setState(() => _searchQuery = value),
                ),
                const SizedBox(height: 12),
                if (filtered.isEmpty)
                  SectionStateView(
                    kind: SectionStateKind.empty,
                    title: _installedApps.isEmpty
                        ? tr('Nenhum aplicativo elegível encontrado neste dispositivo.')
                        : tr('Nenhum aplicativo corresponde à busca.'),
                    padding: const EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 12,
                    ),
                  )
                else
                  for (final app in filtered)
                    SwitchListTile(
                      key: Key('mirror_app_${app.packageName}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(app.appLabel),
                      subtitle: Text(
                        app.packageName,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      value: _allowedPackages.contains(app.packageName),
                      onChanged: (allowed) => _toggleApp(app, allowed),
                    ),
              ],
            ),
    );
  }
}
