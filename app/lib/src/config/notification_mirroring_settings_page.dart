import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:material_ui/material_ui.dart';

enum _AppListFilter { all, allowed }

/// Tela de configuração do espelhamento opt-in de notificações Android -> Windows.
/// - Desativado por padrão; todos os apps excluídos até o usuário habilitar.
/// - Conclui ativação pendente automaticamente ao retornar das configurações do Android.
/// - Sincroniza o estado de pausa da bandeja do Windows e exibe bloqueios em banner único.
/// - Permite enviar notificação de teste, filtrar apps permitidos e exibir ícones dos apps.
class NotificationMirroringSettingsPage extends StatefulWidget {
  final NotificationMirroringService? service;
  final CommandClient? client;

  const NotificationMirroringSettingsPage({
    super.key,
    this.service,
    this.client,
  });

  @override
  State<NotificationMirroringSettingsPage> createState() =>
      _NotificationMirroringSettingsPageState();
}

class _NotificationMirroringSettingsPageState
    extends State<NotificationMirroringSettingsPage>
    with WidgetsBindingObserver {
  static const String _testPackageName =
      '${NotificationMirroringService.commandPackageName}.test';

  late final NotificationMirroringService _service;
  final TextEditingController _searchController = TextEditingController();

  bool _loading = true;
  bool _permissionGranted = false;
  bool _enabled = false;
  bool _pendingActivation = false;
  bool? _windowsPaused;
  bool _sendingTest = false;
  Set<String> _allowedPackages = <String>{};
  List<InstalledAndroidApp> _installedApps = const [];
  Map<String, int> _labelCounts = const {};
  String _searchQuery = '';
  _AppListFilter _filter = _AppListFilter.all;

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

  CommandClient? _resolveClient() {
    if (widget.client != null) {
      return widget.client;
    }
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_handleAppResumed());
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
      _labelCounts = _countLabels(apps);
      _loading = false;
    });
    await _refreshWindowsMirrorStatus();
  }

  Map<String, int> _countLabels(List<InstalledAndroidApp> apps) {
    final counts = <String, int>{};
    for (final app in apps) {
      final normalized = app.appLabel.trim().toLowerCase();
      counts[normalized] = (counts[normalized] ?? 0) + 1;
    }
    return counts;
  }

  Future<void> _handleAppResumed() async {
    final granted = await _service.isPermissionGranted();
    if (!mounted) return;

    final wasPending = _pendingActivation;
    if (wasPending) {
      _pendingActivation = false;
      if (granted) {
        await _service.setEnabled(true);
        if (!mounted) return;
        setState(() {
          _permissionGranted = true;
          _enabled = _service.isEnabled;
        });
      } else {
        setState(() {
          _permissionGranted = false;
        });
        _showSnackBar(
          tr(
            'Ativação não concluída. Conceda o acesso às notificações do Android para ativar o espelhamento.',
          ),
        );
      }
    } else {
      setState(() {
        _permissionGranted = granted;
      });
    }

    await _refreshWindowsMirrorStatus();
  }

  Future<void> _refreshWindowsMirrorStatus() async {
    final client = _resolveClient();
    if (client == null) {
      return;
    }
    try {
      final status = await client.getMirrorStatus();
      if (!mounted) return;
      setState(() {
        _windowsPaused = status.isPaused;
      });
    } catch (_) {
      // Degradação graciosa quando o PC está inacessível, sem bloquear edições locais.
      if (!mounted) return;
      if (_windowsPaused != null) {
        setState(() {
          _windowsPaused = null;
        });
      }
    }
  }

  Future<bool> _openPermissionSettings() async {
    final opened = await _service.openPermissionSettings();
    if (!mounted) return false;
    if (!opened) {
      _showSnackBar(
        tr(
          'Não foi possível abrir as configurações de acesso a notificações do Android.',
        ),
      );
    }
    return opened;
  }

  Future<void> _toggleMirroring(bool value) async {
    if (value && !_permissionGranted) {
      _pendingActivation = true;
      final opened = await _openPermissionSettings();
      if (!opened) {
        _pendingActivation = false;
      }
      return;
    }

    _pendingActivation = false;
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

  Future<void> _sendTestNotification() async {
    if (!_enabled || !_permissionGranted || _sendingTest) {
      return;
    }

    final client = _resolveClient();
    if (client == null) {
      _showSnackBar(
        tr(
          'Não foi possível conectar ao PC para enviar a notificação de teste.',
        ),
      );
      return;
    }

    final now = DateTime.now().toUtc();
    final payload = NotificationMirroringService.prepareMirrorPayload(
      notificationKey: 'test-${now.microsecondsSinceEpoch}',
      packageName: _testPackageName,
      appLabel: 'Command',
      title: tr('Notificação de teste'),
      text: tr('O espelhamento de notificações está funcionando no Windows.'),
      timestamp: now,
      now: now,
    );
    if (payload == null) {
      return;
    }

    setState(() => _sendingTest = true);
    try {
      final result = await client.mirrorNotification(payload);
      if (!mounted) return;
      final normalizedStatus = result.status.trim().toLowerCase();
      if (normalizedStatus == 'paused') {
        setState(() => _windowsPaused = true);
        _showSnackBar(
          tr(
            'Espelhamento pausado no Windows. Retome na bandeja do Windows para ver alertas.',
          ),
        );
      } else if (result.displayed || normalizedStatus == 'displayed') {
        setState(() => _windowsPaused = false);
        _showSnackBar(tr('Notificação de teste exibida no Windows.'));
      } else {
        _showSnackBar(
          tr('Notificação de teste enviada ({status}).', {
            'status': result.status,
          }),
        );
      }
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        tr(
          'Não foi possível conectar ao PC para enviar a notificação de teste.',
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _sendingTest = false);
      }
    }
  }

  void _showSnackBar(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  List<InstalledAndroidApp> get _filteredApps {
    final query = _searchQuery.trim().toLowerCase();
    return _installedApps.where((app) {
      if (_filter == _AppListFilter.allowed &&
          !_allowedPackages.contains(app.packageName)) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      return app.appLabel.toLowerCase().contains(query) ||
          app.packageName.toLowerCase().contains(query);
    }).toList();
  }

  Widget? _buildUnifiedStatusBanner(ThemeData theme) {
    // Prioridade: 1) Permissão Android ausente, 2) Pausa na bandeja do Windows,
    // 3) Espelhamento ativo com zero apps permitidos.
    if (!_permissionGranted) {
      final title = tr('Acesso às notificações desativado');
      final body = tr(
        'Conceda permissão de acesso às notificações nas configurações do Android para espelhar alertas no Windows.',
      );
      return StatusBanner(
        key: const Key('notification_permission_card'),
        tone: StatusBannerTone.warning,
        icon: Icons.warning_amber_rounded,
        iconSize: 22,
        borderRadius: 12,
        padding: const EdgeInsets.all(14),
        crossAxisAlignment: CrossAxisAlignment.start,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AccessibleSectionHeader.card(
              title: title,
              titleStyle: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              body,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                key: const Key('btn_open_notification_access'),
                onPressed: _openPermissionSettings,
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: Text(tr('Conceder acesso às notificações')),
              ),
            ),
          ],
        ),
      );
    }

    if (_windowsPaused == true) {
      final title = tr('Espelhamento pausado no Windows');
      final body = tr(
        'Os alertas do celular não serão exibidos até você retomar o espelhamento na bandeja do Windows.',
      );
      return StatusBanner(
        key: const Key('windows_paused_banner'),
        tone: StatusBannerTone.warning,
        icon: Icons.pause_circle_filled_rounded,
        iconSize: 22,
        borderRadius: 12,
        padding: const EdgeInsets.all(14),
        crossAxisAlignment: CrossAxisAlignment.start,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AccessibleSectionHeader.card(
              title: title,
              titleStyle: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              body,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      );
    }

    if (_enabled && _allowedPackages.isEmpty) {
      final title = tr('Nenhum app permitido');
      final body = tr(
        'Escolha pelo menos um aplicativo abaixo para começar a espelhar notificações para o Windows.',
      );
      return StatusBanner(
        key: const Key('empty_allowlist_banner'),
        tone: StatusBannerTone.warning,
        icon: Icons.warning_amber_rounded,
        iconSize: 22,
        borderRadius: 12,
        padding: const EdgeInsets.all(14),
        crossAxisAlignment: CrossAxisAlignment.start,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AccessibleSectionHeader.card(
              title: title,
              titleStyle: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              body,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      );
    }

    return null;
  }

  Widget _buildMasterControlCard(ThemeData theme, StatusTheme statusTheme) {
    final scheme = theme.colorScheme;
    final canSendTest = _enabled && _permissionGranted && !_sendingTest;

    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const Key('switch_notification_mirror_enabled'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                tr('Espelhar notificações para o Windows'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: _permissionGranted
                    ? Row(
                        children: [
                          Icon(
                            Icons.check_circle,
                            size: 16,
                            color: statusTheme.success,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              tr('Acesso às notificações concedido'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Text(
                        _enabled
                            ? tr(
                                'Pausado até conceder novamente o acesso às notificações no Android.',
                              )
                            : tr(
                                'Envia alertas dos apps selecionados para o PC pareado na rede local.',
                              ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
              ),
              value: _enabled,
              onChanged: _toggleMirroring,
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              key: const Key('btn_send_test_notification'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                shape: const StadiumBorder(),
              ),
              onPressed: canSendTest ? _sendTestNotification : null,
              icon: _sendingTest
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 18),
              label: Text(
                _sendingTest
                    ? tr('Enviando notificação de teste…')
                    : tr('Enviar notificação de teste'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final statusTheme = StatusTheme.of(context);
    final filtered = _filteredApps;
    final statusBanner = _buildUnifiedStatusBanner(theme);
    final statusAnnouncement = !_permissionGranted
        ? tr('Acesso às notificações desativado')
        : _windowsPaused == true
            ? tr('Espelhamento pausado no Windows')
            : (_enabled && _allowedPackages.isEmpty)
                ? tr('Nenhum app permitido')
                : tr('Acesso às notificações concedido');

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
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                AccessibleStatusRegion(
                  announcement: statusAnnouncement,
                  assertiveness: Assertiveness.polite,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (statusBanner != null) ...[
                        statusBanner,
                        const SizedBox(height: 14),
                      ],
                      _buildMasterControlCard(theme, statusTheme),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                AccessibleSectionHeader.section(
                  title: tr('Apps permitidos'),
                  titleStyle: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  trailing: Text(
                    tr('{count} permitido(s)', {
                      'count': _allowedPackages.length.toString(),
                    }),
                    key: const Key('allowed_apps_count_label'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      key: const Key('filter_chip_all_apps'),
                      label: Text(tr('Todos')),
                      selected: _filter == _AppListFilter.all,
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      onSelected: (_) {
                        setState(() => _filter = _AppListFilter.all);
                      },
                    ),
                    ChoiceChip(
                      key: const Key('filter_chip_allowed_apps'),
                      label: Text(tr('Permitidos')),
                      selected: _filter == _AppListFilter.allowed,
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      onSelected: (_) {
                        setState(() => _filter = _AppListFilter.allowed);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LabeledTextField(
                  key: const Key('input_search_mirror_apps'),
                  controller: _searchController,
                  labelText: tr('Buscar app'),
                  hintText: tr('Ex.: WhatsApp, Mensagens…'),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    filled: true,
                    fillColor: scheme.surfaceContainer,
                    isDense: true,
                  ),
                  onChanged: (value) => setState(() => _searchQuery = value),
                ),
                const SizedBox(height: 12),
                if (filtered.isEmpty)
                  SectionStateView(
                    kind: SectionStateKind.empty,
                    title: _installedApps.isEmpty
                        ? tr(
                            'Nenhum aplicativo elegível encontrado neste dispositivo.',
                          )
                        : _searchQuery.trim().isNotEmpty
                            ? tr('Nenhum aplicativo corresponde à busca.')
                            : tr('Nenhum aplicativo permitido ainda.'),
                    padding: const EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 12,
                    ),
                  )
                else
                  Material(
                    color: scheme.surfaceContainer,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: scheme.outlineVariant),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (var i = 0; i < filtered.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 1,
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          _buildAppRow(theme, filtered[i]),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      size: 18,
                      color: statusTheme.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr(
                          'O espelhamento é opcional (opt-in) e envia notificações apenas dos apps permitidos diretamente pela rede local (HTTPS autenticado). O conteúdo nunca é salvo em disco ou logs.',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _buildAppRow(ThemeData theme, InstalledAndroidApp app) {
    final normalizedLabel = app.appLabel.trim().toLowerCase();
    final hasDuplicateLabel = (_labelCounts[normalizedLabel] ?? 0) > 1;

    return SwitchListTile(
      key: Key('mirror_app_${app.packageName}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      secondary: _AppIconAvatar(app: app),
      title: Text(
        app.appLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: hasDuplicateLabel
          ? Text(
              app.packageName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          : null,
      value: _allowedPackages.contains(app.packageName),
      onChanged: (allowed) => _toggleApp(app, allowed),
    );
  }
}

class _AppIconAvatar extends StatelessWidget {
  const _AppIconAvatar({required this.app});

  final InstalledAndroidApp app;

  @override
  Widget build(BuildContext context) {
    final bytes = app.iconBytes;
    if (bytes != null && bytes.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: AccessibleImage.memory(
          bytes,
          decorative: true,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) =>
              _AppMonogramAvatar(label: app.appLabel),
        ),
      );
    }
    return _AppMonogramAvatar(label: app.appLabel);
  }
}

class _AppMonogramAvatar extends StatelessWidget {
  const _AppMonogramAvatar({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusTheme = StatusTheme.of(context);
    final trimmed = label.trim();
    final initial = trimmed.isEmpty ? '?' : trimmed.substring(0, 1).toUpperCase();

    final palette = [
      statusTheme.accent,
      statusTheme.success,
      statusTheme.info,
      statusTheme.warning,
      statusTheme.error,
    ];
    final hash = trimmed.codeUnits.fold<int>(0, (acc, c) => acc + c);
    final token = palette[hash % palette.length];
    final surface = theme.colorScheme.surfaceContainer;
    final bg = Color.alphaBlend(token.withValues(alpha: 0.18), surface);
    final fg = StatusTheme.onTintedSurface(token, surface, tintAlpha: 0.18);
    final border = StatusTheme.onTintedSurface(
      token,
      surface,
      tintAlpha: 0.18,
      minRatio: 3.0,
    );

    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border.withValues(alpha: 0.5)),
      ),
      child: Text(
        initial,
        style: theme.textTheme.titleMedium?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
