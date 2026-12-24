import 'package:command/core/core.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

class DeckAppBar extends StatelessWidget implements PreferredSizeWidget {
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
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  ({IconData icon, Color color, String label}) _connectionIndicatorInfo(
    BuildContext context,
    String status,
  ) {
    final statusTheme = StatusTheme.of(context);
    if (status == 'Connected') {
      return (
        icon: Icons.wifi,
        color: statusTheme.success,
        label: tr('Conectado ao PC'),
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

  @override
  Widget build(BuildContext context) {
    return AppBar(
      leading: showBackButton
          ? IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: tr('Voltar'),
              onPressed: onBack,
            )
          : null,
      title: Text(title),
      actions: [
        Builder(
          builder: (context) {
            final status = Injector.get<SignalRService>()
                .connectionStatus
                .watch(context);
            final info = _connectionIndicatorInfo(context, status);
            return AccessibleIconButton(
              key: const ValueKey('deck_connection_status_button'),
              onPressed: onOpenConnectionTroubleshooter,
              tooltip: info.label,
              icon: Icon(info.icon, color: info.color),
            );
          },
        ),
        const PcMenuButton(),
        IconButton(
          icon: Icon(editMode ? Icons.check : Icons.edit),
          tooltip: editMode ? tr('Concluir edição') : tr('Editar botões'),
          onPressed: onToggleEditMode,
        ),
        IconButton(
          icon: const Icon(Icons.layers_outlined),
          tooltip: tr('Gerenciar perfis'),
          onPressed: onManageProfiles,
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
