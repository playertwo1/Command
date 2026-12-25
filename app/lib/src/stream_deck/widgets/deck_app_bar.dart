import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

class DeckAppBar extends StatelessWidget implements PreferredSizeWidget {
  static const double compactBreakpoint = 600;

  final String title;
  final bool showBackButton;
  final VoidCallback? onBack;
  final bool editMode;
  final bool hasActiveProfile;
  final bool canImportBackup;
  final VoidCallback onOpenConnectionTroubleshooter;
  final VoidCallback? onToggleEditMode;
  final VoidCallback onManageProfiles;
  final VoidCallback? onManageVariables;
  final VoidCallback onOpenProfileSettings;
  final VoidCallback onOpenStarterTemplates;
  final VoidCallback onImportProfile;
  final VoidCallback onOpenSettings;
  final VoidCallback? onOpenTriggers;
  final ConnectionTransport? transport;

  const DeckAppBar({
    super.key,
    required this.title,
    required this.showBackButton,
    required this.onBack,
    required this.editMode,
    required this.hasActiveProfile,
    required this.canImportBackup,
    required this.onOpenConnectionTroubleshooter,
    required this.onToggleEditMode,
    required this.onManageProfiles,
    this.onManageVariables,
    required this.onOpenProfileSettings,
    required this.onOpenStarterTemplates,
    required this.onImportProfile,
    required this.onOpenSettings,
    this.onOpenTriggers,
    this.transport,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  ({IconData icon, Color color, String label}) _connectionIndicatorInfo(
    BuildContext context,
    String status,
    ConnectionTransport effectiveTransport,
  ) {
    final statusTheme = StatusTheme.of(context);
    final isUsb = effectiveTransport == ConnectionTransport.usb;
    if (status == 'Connected') {
      return (
        icon: isUsb ? Icons.usb : Icons.wifi,
        color: statusTheme.success,
        label: isUsb ? tr('Conectado via USB') : tr('Conectado ao PC'),
      );
    }
    if (status == 'Connecting...') {
      return (
        icon: Icons.sync,
        color: statusTheme.warning,
        label: tr('Conectando…'),
      );
    }
    if (status.startsWith('Reconnecting')) {
      return (
        icon: Icons.sync,
        color: statusTheme.warning,
        label: tr('Reconectando…'),
      );
    }
    if (status == 'URL Empty') {
      return (
        icon: Icons.wifi_off,
        color: statusTheme.mutedText,
        label: tr('PC não configurado'),
      );
    }
    if (status == 'Build Error') {
      return (
        icon: Icons.wifi_off,
        color: statusTheme.error,
        label: tr('Falha ao iniciar conexão'),
      );
    }
    if (status.startsWith('Conn Error')) {
      return (
        icon: Icons.wifi_off,
        color: statusTheme.error,
        label: tr('Erro de conexão'),
      );
    }
    if (status == 'Suspended') {
      return (
        icon: Icons.wifi_off,
        color: statusTheme.mutedText,
        label: tr('Conexão suspensa'),
      );
    }
    return (
      icon: Icons.wifi_off,
      color: statusTheme.error,
      label: tr('Sem conexão com o PC'),
    );
  }

  Widget _buildConnectionStatusButton() {
    return Builder(
      builder: (context) {
        final signalR = Injector.get<SignalRService>();
        final status = signalR.connectionStatus.watch(context);
        final effectiveTransport =
            transport ??
            resolveConnectionTransport(baseUrl: signalR.activeBaseUrl);
        final info = _connectionIndicatorInfo(
          context,
          status,
          effectiveTransport,
        );
        return AccessibleIconButton(
          key: const ValueKey('deck_connection_status_button'),
          onPressed: onOpenConnectionTroubleshooter,
          tooltip: info.label,
          icon: Icon(info.icon, color: info.color),
        );
      },
    );
  }

  Widget _buildEditToggleButton() {
    return IconButton(
      icon: Icon(editMode ? Icons.check : Icons.edit),
      tooltip: editMode ? tr('Concluir edição') : tr('Editar botões'),
      onPressed: onToggleEditMode,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = MediaQuery.sizeOf(context).width < compactBreakpoint;

    return AppBar(
      titleSpacing: isCompact && showBackButton ? 4 : null,
      leading: showBackButton
          ? IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: tr('Voltar'),
              onPressed: onBack,
            )
          : null,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: isCompact
          ? [
              _buildConnectionStatusButton(),
              _buildEditToggleButton(),
              _DeckOverflowMenuButton(
                hasActiveProfile: hasActiveProfile,
                canImportBackup: canImportBackup,
                onManageProfiles: onManageProfiles,
                onManageVariables: onManageVariables,
                onOpenProfileSettings: onOpenProfileSettings,
                onOpenStarterTemplates: onOpenStarterTemplates,
                onImportProfile: onImportProfile,
                onOpenTriggers: onOpenTriggers,
                onOpenSettings: onOpenSettings,
              ),
            ]
          : [
              _buildConnectionStatusButton(),
              const PcMenuButton(),
              _buildEditToggleButton(),
              IconButton(
                icon: const Icon(Icons.layers_outlined),
                tooltip: tr('Gerenciar perfis'),
                onPressed: onManageProfiles,
              ),
              if (onOpenTriggers != null)
                IconButton(
                  key: const ValueKey('deck_app_bar_triggers_button'),
                  icon: const Icon(Icons.bolt_outlined),
                  tooltip: tr('Gatilhos do Deck'),
                  onPressed: onOpenTriggers,
                ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.tune),
                tooltip: tr('Perfil'),
                onSelected: (choice) {
                  switch (choice) {
                    case 'settings':
                      onOpenProfileSettings();
                      break;
                    case 'variables':
                      onManageVariables?.call();
                      break;
                    case 'templates':
                      onOpenStarterTemplates();
                      break;
                    case 'import':
                      onImportProfile();
                      break;
                  }
                },
                itemBuilder: (ctx) => [
                  if (hasActiveProfile)
                    PopupMenuItem(
                      value: 'settings',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.tune),
                        title: Text(tr('Configurar perfil')),
                      ),
                    ),
                  if (onManageVariables != null)
                    PopupMenuItem(
                      value: 'variables',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.code),
                        title: Text(tr('Variáveis')),
                      ),
                    ),
                  PopupMenuItem(
                    value: 'templates',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.auto_awesome),
                      title: Text(tr('Modelos prontos')),
                    ),
                  ),
                  if (canImportBackup)
                    PopupMenuItem(
                      value: 'import',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.upload_file),
                        title: Text(tr('Importar perfil')),
                      ),
                    ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.settings),
                tooltip: tr('Configurações'),
                onPressed: onOpenSettings,
              ),
            ],
    );
  }
}

class _DeckOverflowMenuButton extends StatefulWidget {
  const _DeckOverflowMenuButton({
    required this.hasActiveProfile,
    required this.canImportBackup,
    required this.onManageProfiles,
    this.onManageVariables,
    required this.onOpenProfileSettings,
    required this.onOpenStarterTemplates,
    required this.onImportProfile,
    required this.onOpenSettings,
    this.onOpenTriggers,
  });

  final bool hasActiveProfile;
  final bool canImportBackup;
  final VoidCallback onManageProfiles;
  final VoidCallback? onManageVariables;
  final VoidCallback onOpenProfileSettings;
  final VoidCallback onOpenStarterTemplates;
  final VoidCallback onImportProfile;
  final VoidCallback onOpenSettings;
  final VoidCallback? onOpenTriggers;

  @override
  State<_DeckOverflowMenuButton> createState() =>
      _DeckOverflowMenuButtonState();
}

class _DeckOverflowMenuButtonState extends State<_DeckOverflowMenuButton> {
  bool _hasMultiplePcs = false;

  @override
  void initState() {
    super.initState();
    _loadPcCount();
  }

  Future<void> _loadPcCount() async {
    final pcs = await PcStore.load();
    if (!mounted) return;
    final hasMultiple = pcs.length >= 2;
    if (hasMultiple != _hasMultiplePcs) {
      setState(() => _hasMultiplePcs = hasMultiple);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      key: const ValueKey('deck_app_bar_more_actions'),
      icon: const Icon(Icons.more_vert),
      tooltip: tr('Mais ações'),
      onSelected: (choice) {
        switch (choice) {
          case 'manage_profiles':
            widget.onManageProfiles();
            break;
          case 'profile_settings':
            widget.onOpenProfileSettings();
            break;
          case 'variables':
            widget.onManageVariables?.call();
            break;
          case 'templates':
            widget.onOpenStarterTemplates();
            break;
          case 'import':
            widget.onImportProfile();
            break;
          case 'triggers':
            widget.onOpenTriggers?.call();
            break;
          case 'switch_pc':
            unawaited(showPcSwitcherSheet(context));
            break;
          case 'settings':
            widget.onOpenSettings();
            break;
        }
      },
      itemBuilder: (ctx) => [
        PopupMenuItem<String>(
          value: 'manage_profiles',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.layers_outlined),
            title: Text(tr('Gerenciar perfis')),
          ),
        ),
        if (widget.hasActiveProfile)
          PopupMenuItem<String>(
            value: 'profile_settings',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.tune),
              title: Text(tr('Configurar perfil')),
            ),
          ),
        if (widget.onManageVariables != null)
          PopupMenuItem<String>(
            value: 'variables',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.code),
              title: Text(tr('Variáveis')),
            ),
          ),
        PopupMenuItem<String>(
          value: 'templates',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.auto_awesome),
            title: Text(tr('Modelos prontos')),
          ),
        ),
        if (widget.canImportBackup)
          PopupMenuItem<String>(
            value: 'import',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.upload_file),
              title: Text(tr('Importar perfil')),
            ),
          ),
        if (widget.onOpenTriggers != null)
          PopupMenuItem<String>(
            key: const ValueKey('deck_menu_triggers'),
            value: 'triggers',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bolt_outlined),
              title: Text(tr('Gatilhos do Deck')),
            ),
          ),
        const PopupMenuDivider(),
        if (_hasMultiplePcs)
          PopupMenuItem<String>(
            value: 'switch_pc',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.computer),
              title: Text(tr('Trocar de PC')),
            ),
          ),
        PopupMenuItem<String>(
          value: 'settings',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.settings),
            title: Text(tr('Configurações')),
          ),
        ),
      ],
    );
  }
}
