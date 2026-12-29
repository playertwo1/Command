import 'package:command/core/core.dart';
import 'package:command/src/config/integrations_page.dart';
import 'package:command/src/stream_deck/backup/backup_buttons.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/share_profile_dialog.dart';
import 'package:material_ui/material_ui.dart';

class DesktopProfileSidebar extends StatelessWidget {
  final double width;
  final StreamDeckController controller;
  final List<DeckProfile> profiles;
  final DeckProfile? currentProfile;
  final void Function(DeckProfile profile) onSelectProfile;
  final void Function(DeckProfile profile) onDeleteProfile;
  final VoidCallback onCreateProfile;
  final VoidCallback onOpenStarterTemplates;

  const DesktopProfileSidebar({
    super.key,
    required this.width,
    required this.controller,
    required this.profiles,
    required this.currentProfile,
    required this.onSelectProfile,
    required this.onDeleteProfile,
    required this.onCreateProfile,
    required this.onOpenStarterTemplates,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(right: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Material(
          color: scheme.surfaceContainer,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Text(
                  tr('PERFIS'),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: profiles.length,
                  itemBuilder: (context, index) {
                    final profile = profiles[index];
                    final isSelected = profile.id == currentProfile?.id;
                    final canDelete = controller.canDeleteProfile(profile);
                    return ListTile(
                      selected: isSelected,
                      selectedColor: CommandColors.onTintedPrimary(
                        scheme,
                        surfaceColor: scheme.surfaceContainer,
                        tintAlpha: 0.2,
                      ),
                      selectedTileColor: scheme.primary.withValues(alpha: 0.2),
                      leading: profile.isFolder
                          ? const Icon(Icons.folder_outlined, size: 18)
                          : null,
                      title: Text(profile.name),
                      trailing: PopupMenuButton<String>(
                        tooltip: tr('Opções do perfil'),
                        icon: Icon(
                          Icons.more_vert,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                        onSelected: (action) async {
                          if (action == 'duplicate') {
                            final copy = await controller.duplicateProfile(
                              profile.id,
                            );
                            if (!context.mounted) return;
                            final msg = copy != null
                                ? tr('Perfil duplicado.')
                                : (controller.actionFailure.value ??
                                      tr(
                                        'Não foi possível duplicar o perfil.',
                                      ));
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(SnackBar(content: Text(msg)));
                          } else if (action == 'share') {
                            await ShareProfileDialog.show(
                              context,
                              controller: controller,
                              profile: profile,
                            );
                          } else if (action == 'delete' && canDelete) {
                            onDeleteProfile(profile);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'duplicate',
                            child: Text(tr('Duplicar perfil')),
                          ),
                          PopupMenuItem(
                            value: 'share',
                            child: Text(tr('Compartilhar perfil')),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            enabled: canDelete,
                            child: Text(tr('Excluir perfil')),
                          ),
                        ],
                      ),
                      onTap: () => onSelectProfile(profile),
                    );
                  },
                ),
              ),
              Divider(color: scheme.outlineVariant),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: ElevatedButton.icon(
                  onPressed: onCreateProfile,
                  icon: const Icon(Icons.add),
                  label: Text(tr('Novo perfil')),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 40),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final imported = await ImportSharedProfileDialog.show(
                      context,
                      controller: controller,
                    );
                    if (!context.mounted || imported == null) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('Perfil importado.'))),
                    );
                  },
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: Text(tr('Importar por código')),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 38),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: OutlinedButton.icon(
                  onPressed: onOpenStarterTemplates,
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  label: Text(tr('Modelos prontos')),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 38),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const IntegrationsPage()),
                  ),
                  icon: const Icon(Icons.extension_outlined, size: 18),
                  label: Text(tr('Integrações')),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(double.infinity, 36),
                    foregroundColor: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Divider(color: scheme.outlineVariant),
              BackupButtons(dense: true, onImported: controller.loadProfiles),
            ],
          ),
        ),
      ),
    );
  }
}
