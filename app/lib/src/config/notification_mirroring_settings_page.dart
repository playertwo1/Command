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
  bool _refreshing = false;
  bool _checkingResume = false;
  bool _pendingEnableOnResume = false;
  bool _permissionGranted = false;
  bool _enabled = false;
  Set<String> _allowedPackages = <String>{};
  List<InstalledAndroidApp> _installedApps = const [];
  String _searchQuery = '';
  String? _loadError;
  String? _statusAnnouncement;
  Assertiveness _statusAssertiveness = Assertiveness.polite;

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
      _handleAppResumed();
    }
  }

  Future<void> _loadState({bool announceResult = false}) async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      _loadError = null;
    });

    bool configLoaded = false;
    bool granted = _permissionGranted;
    List<InstalledAndroidApp> apps = _installedApps;
    String? errorMessage;

    try {
      await _service.load();
      configLoaded = true;
    } catch (_) {
      errorMessage = tr(
        'Não foi possível carregar as configurações de espelhamento. Tente novamente.',
      );
    }

    if (errorMessage == null) {
      try {
        granted = await _service.isPermissionGranted();
      } catch (_) {
        errorMessage = tr(
          'Não foi possível verificar a permissão de notificações. Tente novamente.',
        );
      }
    }

    if (errorMessage == null) {
      try {
        apps = await _service.getInstalledApps();
      } catch (_) {
        errorMessage = tr(
          'Não foi possível carregar os aplicativos instalados no dispositivo. Tente novamente.',
        );
      }
    }

    if (!mounted) return;
    setState(() {
      if (configLoaded) {
        _enabled = _service.isEnabled;
        _allowedPackages = Set<String>.from(_service.allowedPackages);
      }
      _permissionGranted = granted;
      if (errorMessage == null) {
        _installedApps = apps;
      }
      _loadError = errorMessage;
      _loading = false;
      _refreshing = false;
      if (announceResult) {
        if (errorMessage == null) {
          _statusAssertiveness = Assertiveness.polite;
          _statusAnnouncement = tr('Status e lista de aplicativos atualizados.');
        } else {
          _statusAssertiveness = Assertiveness.assertive;
          _statusAnnouncement = errorMessage;
        }
      }
    });
  }

  Future<void> _handleAppResumed() async {
    if (_checkingResume) return;
    _checkingResume = true;
    try {
      final granted = await _service.isPermissionGranted();
      if (!mounted) return;

      final wasPendingEnable = _pendingEnableOnResume;
      if (wasPendingEnable) {
        _pendingEnableOnResume = false;
        if (granted) {
          try {
            await _service.setEnabled(true);
            if (!mounted) return;
            final successMessage = tr(
              'Acesso concedido. Espelhamento de notificações ativado.',
            );
            setState(() {
              _permissionGranted = true;
              _enabled = _service.isEnabled;
              _statusAssertiveness = Assertiveness.polite;
              _statusAnnouncement = successMessage;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(successMessage)),
            );
          } catch (_) {
            if (!mounted) return;
            final errorMessage = tr(
              'Não foi possível salvar a configuração de espelhamento. Tente novamente.',
            );
            setState(() {
              _permissionGranted = true;
              _enabled = _service.isEnabled;
              _statusAssertiveness = Assertiveness.assertive;
              _statusAnnouncement = errorMessage;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(errorMessage)),
            );
          }
          return;
        }

        final guidance = tr(
          'Conceda o acesso às notificações do Android para ativar o espelhamento.',
        );
        setState(() {
          _permissionGranted = false;
          _statusAssertiveness = Assertiveness.assertive;
          _statusAnnouncement = guidance;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(guidance)),
        );
        return;
      }

      if (granted != _permissionGranted) {
        setState(() {
          _permissionGranted = granted;
          _statusAssertiveness = Assertiveness.polite;
          _statusAnnouncement = granted
              ? tr('Acesso às notificações concedido')
              : tr('Acesso às notificações desativado');
        });
      }
    } catch (_) {
      if (!mounted) return;
      _pendingEnableOnResume = false;
      final errorMessage = tr(
        'Não foi possível verificar a permissão de notificações. Tente novamente.',
      );
      setState(() {
        _statusAssertiveness = Assertiveness.assertive;
        _statusAnnouncement = errorMessage;
      });
    } finally {
      _checkingResume = false;
    }
  }

  Future<bool> _openPermissionSettings() async {
    final opened = await _service.openPermissionSettings();
    if (!mounted) return false;
    if (!opened) {
      final errorMessage = tr(
        'Não foi possível abrir as configurações de acesso a notificações do Android.',
      );
      setState(() {
        _statusAssertiveness = Assertiveness.assertive;
        _statusAnnouncement = errorMessage;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMessage)),
      );
    }
    return opened;
  }

  Future<void> _toggleMirroring(bool value) async {
    if (value && !_permissionGranted) {
      final opened = await _openPermissionSettings();
      if (!mounted) return;
      if (opened) {
        setState(() {
          _pendingEnableOnResume = true;
        });
      }
      return;
    }

    _pendingEnableOnResume = false;
    try {
      await _service.setEnabled(value);
      if (!mounted) return;
      setState(() {
        _enabled = _service.isEnabled;
      });
    } catch (_) {
      if (!mounted) return;
      final errorMessage = tr(
        'Não foi possível salvar a configuração de espelhamento. Tente novamente.',
      );
      setState(() {
        _enabled = _service.isEnabled;
        _statusAssertiveness = Assertiveness.assertive;
        _statusAnnouncement = errorMessage;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMessage)),
      );
    }
  }

  Future<void> _toggleApp(InstalledAndroidApp app, bool allowed) async {
    try {
      await _service.setPackageAllowed(app.packageName, allowed);
      if (!mounted) return;
      setState(() {
        _allowedPackages = Set<String>.from(_service.allowedPackages);
      });
    } catch (_) {
      if (!mounted) return;
      final errorMessage = tr(
        'Não foi possível salvar a configuração de espelhamento. Tente novamente.',
      );
      setState(() {
        _allowedPackages = Set<String>.from(_service.allowedPackages);
        _statusAssertiveness = Assertiveness.assertive;
        _statusAnnouncement = errorMessage;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMessage)),
      );
    }
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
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

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Espelhamento de Notificações')),
        actions: [
          IconButton(
            key: const Key('btn_refresh_notification_permission'),
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            tooltip: _refreshing
                ? tr('Atualizando status…')
                : tr('Atualizar status'),
            onPressed: _refreshing
                ? null
                : () => _loadState(announceResult: true),
          ),
        ],
      ),
      body: _loading
          ? SectionStateView(
              key: const Key('notification_mirror_loading_state'),
              kind: SectionStateKind.loading,
              title: tr('Carregando espelhamento de notificações…'),
              message: tr('Verificando permissão e aplicativos instalados.'),
            )
          : CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  sliver: SliverList.list(
                    children: [
                      if (_refreshing) ...[
                        const LinearProgressIndicator(
                          key: Key('notification_mirror_refresh_progress'),
                        ),
                        const SizedBox(height: 12),
                      ],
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
                        announcement: _statusAnnouncement,
                        assertiveness: _statusAssertiveness,
                        child: StatusBanner(
                          key: const Key('notification_permission_card'),
                          tone: _permissionGranted
                              ? StatusBannerTone.success
                              : StatusBannerTone.warning,
                          icon: _permissionGranted
                              ? Icons.check_circle_outline
                              : Icons.warning_amber_outlined,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          padding: const EdgeInsets.all(14),
                          borderRadius: 12,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _permissionGranted
                                    ? tr('Acesso às notificações concedido')
                                    : tr('Acesso às notificações desativado'),
                                style: theme.textTheme.titleSmall?.copyWith(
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
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: FilledButton.tonalIcon(
                                  key: const Key('btn_open_notification_access'),
                                  onPressed: _openPermissionSettings,
                                  icon: const Icon(
                                    Icons.settings_outlined,
                                    size: 18,
                                  ),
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
                        headingLevel: 2,
                        titleStyle: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                        subtitle: tr(
                          'Todos os apps começam bloqueados por privacidade. Ative apenas os que deseja ver no Windows.',
                        ),
                        subtitleSpacing: 4,
                        trailing: Text(
                          tr('{count} permitido(s)', {
                            'count': _allowedPackages.length.toString(),
                          }),
                          key: const Key('allowed_apps_count_label'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        trailingSpacing: 8,
                        crossAxisAlignment: CrossAxisAlignment.start,
                      ),
                      const SizedBox(height: 12),
                      LabeledTextField(
                        key: const Key('input_search_mirror_apps'),
                        controller: _searchController,
                        labelText: tr('Buscar app'),
                        hintText: tr('Ex.: WhatsApp, Mensagens…'),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  key: const Key(
                                    'btn_clear_search_mirror_apps',
                                  ),
                                  icon: const Icon(Icons.clear),
                                  tooltip: tr('Limpar busca'),
                                  onPressed: _clearSearch,
                                )
                              : null,
                        ),
                        onChanged: (value) =>
                            setState(() => _searchQuery = value),
                      ),
                    ],
                  ),
                ),
                if (_loadError != null)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    sliver: SliverToBoxAdapter(
                      child: SectionStateView(
                        key: const Key('notification_mirror_error_state'),
                        kind: SectionStateKind.error,
                        title: tr('Não foi possível carregar os aplicativos'),
                        message: _loadError,
                        actionLabel: tr('Tentar novamente'),
                        actionIcon: Icons.refresh,
                        onAction: _refreshing
                            ? null
                            : () => _loadState(announceResult: true),
                      ),
                    ),
                  )
                else if (filtered.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    sliver: SliverToBoxAdapter(
                      child: _installedApps.isEmpty
                          ? SectionStateView(
                              key: const Key('notification_mirror_empty_state'),
                              kind: SectionStateKind.empty,
                              title: tr(
                                'Nenhum aplicativo elegível encontrado neste dispositivo.',
                              ),
                              message: tr(
                                'Atualize a lista após instalar aplicativos compatíveis.',
                              ),
                            )
                          : SectionStateView(
                              key: const Key(
                                'notification_mirror_empty_search_state',
                              ),
                              kind: SectionStateKind.empty,
                              icon: Icons.search_off_rounded,
                              title: tr(
                                'Nenhum aplicativo corresponde à busca.',
                              ),
                              message: tr(
                                'Tente outro nome ou limpe o filtro de busca.',
                              ),
                              actionLabel: tr('Limpar busca'),
                              actionIcon: Icons.clear,
                              onAction: _clearSearch,
                            ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    sliver: SliverList.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final app = filtered[index];
                        return SwitchListTile(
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
                        );
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}
