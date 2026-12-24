import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/profile_settings_dialog.dart';
import 'package:command/src/stream_deck/widgets/share_profile_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Bottom sheet mobile para trocar de perfil/pasta, criar, excluir e reordenar perfis principais.
class ProfileManagerSheet extends StatefulWidget {
  final StreamDeckController controller;
  final ValueChanged<DeckProfile> onSelectProfile;
  final ValueChanged<String>? onProfileDeleted;

  const ProfileManagerSheet({
    super.key,
    required this.controller,
    required this.onSelectProfile,
    this.onProfileDeleted,
  });

  static Future<void> show(
    BuildContext context, {
    required StreamDeckController controller,
    required ValueChanged<DeckProfile> onSelectProfile,
    ValueChanged<String>? onProfileDeleted,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ProfileManagerSheet(
        controller: controller,
        onSelectProfile: onSelectProfile,
        onProfileDeleted: onProfileDeleted,
      ),
    );
  }

  @override
  State<ProfileManagerSheet> createState() => _ProfileManagerSheetState();
}

class _ProfileManagerSheetState extends State<ProfileManagerSheet> {
  Future<void> _createProfile() async {
    final result = await showNewProfileDialog(context);
    if (result == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final created = await widget.controller.createProfile(
      name: result.name,
      isFolder: result.isFolder,
    );
    if (!mounted) return;
    if (created == null) {
      final err = widget.controller.actionFailure.value;
      if (err != null) {
        messenger.showSnackBar(SnackBar(content: Text(err)));
      }
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          created.isFolder ? tr('Pasta criada.') : tr('Perfil criado.'),
        ),
      ),
    );
  }

  Future<void> _duplicateProfile(DeckProfile profile) async {
    final messenger = ScaffoldMessenger.of(context);
    final copy = await widget.controller.duplicateProfile(profile.id);
    if (!mounted) return;
    if (copy == null) {
      final err = widget.controller.actionFailure.value;
      if (err != null) {
        messenger.showSnackBar(SnackBar(content: Text(err)));
      }
      return;
    }
    messenger.showSnackBar(
      SnackBar(content: Text(tr('Perfil duplicado.'))),
    );
  }

  Future<void> _importShared() async {
    final messenger = ScaffoldMessenger.of(context);
    final imported = await ImportSharedProfileDialog.show(
      context,
      controller: widget.controller,
    );
    if (!mounted || imported == null) return;
    messenger.showSnackBar(
      SnackBar(content: Text(tr('Perfil importado.'))),
    );
  }

  Future<void> _confirmDelete(DeckProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          profile.isFolder ? tr('Excluir pasta?') : tr('Excluir perfil?'),
        ),
        content: Text(
          tr('Excluir "{name}"? Não dá para desfazer.', {'name': profile.name}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final err = await widget.controller.deleteProfile(profile.id);
    if (!mounted) return;
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
    } else {
      widget.onProfileDeleted?.call(profile.id);
    }
  }

  Future<void> _reorderTopLevel(
    List<DeckProfile> topLevel,
    List<DeckProfile> folders,
    int oldIndex,
    int newIndex,
  ) async {
    if (widget.controller.offline.value || widget.controller.isLoading.value) {
      return;
    }
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= topLevel.length ||
        newIndex < 0 ||
        newIndex >= topLevel.length) {
      return;
    }
    final reordered = List<DeckProfile>.from(topLevel);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);
    final orderedIds = [
      ...reordered.map((p) => p.id),
      ...folders.map((p) => p.id),
    ];
    final messenger = ScaffoldMessenger.of(context);
    final err = await widget.controller.reorderProfiles(orderedIds);
    if (!mounted || err == null) return;
    messenger.showSnackBar(SnackBar(content: Text(err)));
  }

  @override
  Widget build(BuildContext context) {
    final profiles = widget.controller.profiles.watch(context);
    final current = widget.controller.currentProfile.watch(context);
    final offline = widget.controller.offline.watch(context);
    final isLoading = widget.controller.isLoading.watch(context);
    final topLevel = profiles.where((p) => !p.isFolder).toList();
    final folders = profiles.where((p) => p.isFolder).toList();
    final scheme = Theme.of(context).colorScheme;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.78,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: AccessibleSectionHeader.sheet(
                    title: tr('Perfis e pastas'),
                    headingLevel: 2,
                    titleStyle: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.qr_code_scanner),
                  tooltip: tr('Importar perfil por código'),
                  onPressed: offline ? null : _importShared,
                ),
                const SizedBox(width: 4),
                FilledButton.tonalIcon(
                  onPressed: offline ? null : _createProfile,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('Novo perfil')),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Row(
                      children: [
                        AccessibleSectionHeader.section(
                          title: tr('Perfis principais'),
                          headingLevel: 3,
                          titleStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                        if (topLevel.length > 1 && !offline) ...[
                          const Spacer(),
                          Text(
                            tr('Arraste para reordenar'),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    itemCount: topLevel.length,
                    onReorderItem: (oldIndex, newIndex) =>
                        _reorderTopLevel(topLevel, folders, oldIndex, newIndex),
                    itemBuilder: (context, index) {
                      final profile = topLevel[index];
                      final isSelected = profile.id == current?.id;
                      final canDelete = !offline && topLevel.length > 1;
                      final showReorderControls = !offline && topLevel.length > 1;
                      final canDrag = showReorderControls && !isLoading;
                      final canMoveUp = showReorderControls && !isLoading && index > 0;
                      final canMoveDown = showReorderControls &&
                          !isLoading &&
                          index < topLevel.length - 1;
                      final dragTooltip = tr(
                        'Arrastar para reordenar perfil {name}',
                        {'name': profile.name},
                      );
                      return ListTile(
                        key: ValueKey('top_${profile.id}'),
                        selected: isSelected,
                        leading: showReorderControls
                            ? ReorderableDragStartListener(
                                index: index,
                                enabled: canDrag,
                                child: Tooltip(
                                  message: dragTooltip,
                                  child: Semantics(
                                    label: dragTooltip,
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.drag_handle,
                                        color: canDrag
                                            ? null
                                            : scheme.onSurface.withValues(alpha: 0.38),
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : const Icon(Icons.grid_view_outlined),
                        title: Text(
                          profile.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showReorderControls) ...[
                              AccessibleIconButton(
                                icon: const Icon(Icons.arrow_upward, size: 20),
                                tooltip: tr(
                                  'Mover perfil {name} para cima',
                                  {'name': profile.name},
                                ),
                                visualDensity: VisualDensity.compact,
                                onPressed: canMoveUp
                                    ? () => _reorderTopLevel(
                                          topLevel,
                                          folders,
                                          index,
                                          index - 1,
                                        )
                                    : null,
                              ),
                              AccessibleIconButton(
                                icon: const Icon(Icons.arrow_downward, size: 20),
                                tooltip: tr(
                                  'Mover perfil {name} para baixo',
                                  {'name': profile.name},
                                ),
                                visualDensity: VisualDensity.compact,
                                onPressed: canMoveDown
                                    ? () => _reorderTopLevel(
                                          topLevel,
                                          folders,
                                          index,
                                          index + 1,
                                        )
                                    : null,
                              ),
                            ],
                            PopupMenuButton<String>(
                              enabled: !offline,
                              tooltip: tr('Mais opções'),
                              onSelected: (choice) {
                                if (choice == 'duplicate') {
                                  _duplicateProfile(profile);
                                } else if (choice == 'share') {
                                  ShareProfileDialog.show(
                                    context,
                                    controller: widget.controller,
                                    profile: profile,
                                  );
                                }
                              },
                              itemBuilder: (context) => [
                                PopupMenuItem<String>(
                                  value: 'duplicate',
                                  child: Row(
                                    children: [
                                      const Icon(Icons.copy_outlined, size: 18),
                                      const SizedBox(width: 8),
                                      Text(tr('Duplicar perfil')),
                                    ],
                                  ),
                                ),
                                PopupMenuItem<String>(
                                  value: 'share',
                                  child: Row(
                                    children: [
                                      const Icon(Icons.share_outlined, size: 18),
                                      const SizedBox(width: 8),
                                      Text(tr('Compartilhar perfil')),
                                    ],
                                  ),
                                ),
                              ],
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.more_vert),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: canDelete
                                  ? tr('Excluir perfil')
                                  : tr('Mantenha pelo menos um perfil principal.'),
                              onPressed:
                                  canDelete ? () => _confirmDelete(profile) : null,
                            ),
                          ],
                        ),
                        onTap: () {
                          Navigator.pop(context);
                          widget.onSelectProfile(profile);
                        },
                      );
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: AccessibleSectionHeader.section(
                      title: tr('Pastas'),
                      headingLevel: 3,
                      titleStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  if (folders.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Text(
                        tr('Nenhuma pasta criada.'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    )
                  else
                    for (final folder in folders)
                      ListTile(
                        key: ValueKey('folder_${folder.id}'),
                        selected: folder.id == current?.id,
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(folder.name),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: tr('Excluir pasta'),
                          onPressed:
                              offline ? null : () => _confirmDelete(folder),
                        ),
                        onTap: () {
                          Navigator.pop(context);
                          widget.onSelectProfile(folder);
                        },
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
