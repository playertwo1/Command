import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'remote_file_manager_controller.dart';

/// Maps a server destination icon identifier to a Material icon.
IconData destinationIconFor(String icon) => switch (icon) {
  'tv' => Icons.tv,
  'movie' => Icons.movie,
  'doc' => Icons.description,
  'music' => Icons.music_note,
  'image' => Icons.image,
  _ => Icons.folder_outlined,
};

/// Maps a file extension to a Material icon.
IconData fileIconFor(String ext) => switch (ext.toLowerCase()) {
  '.pdf' => Icons.picture_as_pdf,
  '.csv' || '.xlsx' => Icons.table_chart_outlined,
  '.png' || '.jpg' || '.jpeg' || '.gif' || '.webp' => Icons.image_outlined,
  '.txt' || '.md' || '.json' => Icons.description_outlined,
  '.mp3' || '.wav' => Icons.audio_file_outlined,
  '.mp4' => Icons.video_file_outlined,
  _ => Icons.insert_drive_file_outlined,
};

/// Maps a file extension to a semantic accent color.
Color fileColorFor(String ext, CommandColors colors, ColorScheme scheme) =>
    switch (ext.toLowerCase()) {
      '.pdf' => colors.danger,
      '.csv' || '.xlsx' => colors.success,
      '.png' || '.jpg' || '.jpeg' || '.gif' || '.webp' => colors.info,
      '.txt' || '.md' || '.json' => scheme.primary,
      '.mp3' || '.wav' => colors.warning,
      '.mp4' => scheme.tertiary,
      _ => colors.muted,
    };

/// Overflow popup menu for remote file/folder actions.
class RemoteFileItemActionsMenu extends StatelessWidget {
  const RemoteFileItemActionsMenu({
    super.key,
    this.onOpenOnPc,
    this.onCopy,
    this.onCut,
    this.onDownloadZip,
    this.onShare,
    this.onRename,
    this.onDelete,
    this.enabled = true,
  });

  final VoidCallback? onOpenOnPc;
  final VoidCallback? onCopy;
  final VoidCallback? onCut;
  final VoidCallback? onDownloadZip;
  final VoidCallback? onShare;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return PopupMenuButton<String>(
      enabled: enabled,
      tooltip: tr('Mais ações'),
      icon: const Icon(Icons.more_vert, size: 20),
      onSelected: (action) {
        if (action == 'open_on_pc') {
          onOpenOnPc?.call();
        } else if (action == 'copy') {
          onCopy?.call();
        } else if (action == 'cut') {
          onCut?.call();
        } else if (action == 'download_zip') {
          onDownloadZip?.call();
        } else if (action == 'share') {
          onShare?.call();
        } else if (action == 'rename') {
          onRename?.call();
        } else if (action == 'delete') {
          onDelete?.call();
        }
      },
      itemBuilder: (_) => [
        if (onOpenOnPc != null)
          PopupMenuItem<String>(
            value: 'open_on_pc',
            child: Row(
              children: [
                const Icon(Icons.open_in_new, size: 18),
                const SizedBox(width: 8),
                Text(tr('Abrir no PC')),
              ],
            ),
          ),
        if (onCopy != null)
          PopupMenuItem<String>(
            value: 'copy',
            child: Row(
              children: [
                const Icon(Icons.content_copy_outlined, size: 18),
                const SizedBox(width: 8),
                Text(tr('Copiar')),
              ],
            ),
          ),
        if (onCut != null)
          PopupMenuItem<String>(
            value: 'cut',
            child: Row(
              children: [
                const Icon(Icons.content_cut_outlined, size: 18),
                const SizedBox(width: 8),
                Text(tr('Recortar')),
              ],
            ),
          ),
        if (onDownloadZip != null)
          PopupMenuItem<String>(
            value: 'download_zip',
            child: Row(
              children: [
                const Icon(Icons.folder_zip_outlined, size: 18),
                const SizedBox(width: 8),
                Text(tr('Baixar pasta como ZIP')),
              ],
            ),
          ),
        if (onShare != null)
          PopupMenuItem<String>(
            value: 'share',
            child: Row(
              children: [
                const Icon(Icons.share_outlined, size: 18),
                const SizedBox(width: 8),
                Text(tr('Compartilhar')),
              ],
            ),
          ),
        if (onRename != null)
          PopupMenuItem<String>(
            value: 'rename',
            child: Row(
              children: [
                const Icon(Icons.drive_file_rename_outline, size: 18),
                const SizedBox(width: 8),
                Text(tr('Renomear')),
              ],
            ),
          ),
        if (onDelete != null)
          PopupMenuItem<String>(
            value: 'delete',
            child: Row(
              children: [
                Icon(Icons.delete_outline, size: 18, color: colors.danger),
                const SizedBox(width: 8),
                Text(tr('Excluir'), style: TextStyle(color: colors.danger)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Indeterminate progress banner for active batch operations (ZIP/delete/paste).
class RemoteFileBatchBanner extends StatelessWidget {
  const RemoteFileBatchBanner({
    super.key,
    required this.operation,
    required this.itemCount,
  });

  final RemoteBatchOperation operation;
  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = switch (operation) {
      RemoteBatchOperation.downloadingZip => tr(
        'Compactando ZIP ({count})...',
        {'count': '$itemCount'},
      ),
      RemoteBatchOperation.deleting => tr('Excluindo {count} item(ns)...', {
        'count': '$itemCount',
      }),
      RemoteBatchOperation.pasting => tr('Colando {count} item(ns)...', {
        'count': '$itemCount',
      }),
    };

    return AccessibleStatusRegion(
      announcement: label,
      assertiveness: Assertiveness.polite,
      child: Container(
        key: const ValueKey('remote_file_batch_banner'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.45,
          ),
          border: Border(
            bottom: BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              minHeight: 4,
              borderRadius: BorderRadius.circular(4),
              semanticsLabel: label,
            ),
          ],
        ),
      ),
    );
  }
}

/// Banner shown when items are copied or cut and ready to paste.
class RemoteFileClipboardBanner extends StatelessWidget {
  const RemoteFileClipboardBanner({
    super.key,
    required this.mode,
    required this.itemCount,
    required this.canPaste,
    required this.onPaste,
    required this.onClear,
  });

  final RemoteFileClipboardMode mode;
  final int itemCount;
  final bool canPaste;
  final VoidCallback onPaste;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = CommandColors.of(context);
    final label = mode == RemoteFileClipboardMode.cut
        ? tr('{count} item(ns) pronto(s) para mover', {'count': '$itemCount'})
        : tr('{count} item(ns) pronto(s) para copiar', {'count': '$itemCount'});

    return Container(
      key: const ValueKey('remote_file_clipboard_banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.35),
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            mode == RemoteFileClipboardMode.cut
                ? Icons.content_cut_outlined
                : Icons.content_copy_outlined,
            size: 18,
            color: scheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: colors.foreground,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            key: const ValueKey('remote_file_paste_button'),
            onPressed: canPaste ? onPaste : null,
            icon: const Icon(Icons.content_paste_outlined, size: 18),
            label: Text(tr('Colar aqui')),
          ),
          IconButton(
            key: const ValueKey('remote_file_clear_clipboard_button'),
            icon: const Icon(Icons.close, size: 18),
            tooltip: tr('Limpar área de transferência'),
            onPressed: onClear,
          ),
        ],
      ),
    );
  }
}

/// Active upload progress banner with cancel button.
class RemoteFileUploadBanner extends StatelessWidget {
  const RemoteFileUploadBanner({
    super.key,
    required this.uploadingFileName,
    required this.progress,
    this.phase,
    required this.onCancel,
  });

  final String? uploadingFileName;
  final TransferProgressState? progress;
  final UploadPhase? phase;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CommandColors.of(context);
    final pct = progress?.percent;
    final speed = TransferProgressState.formatSpeed(progress?.bytesPerSecond);
    final statusParts = <String>[
      if (pct != null) '$pct%',
      if (speed.isNotEmpty) speed,
    ];
    final statusText = switch (phase) {
      UploadPhase.connecting => tr('Conectando ao PC…'),
      UploadPhase.resuming => tr('Preparando retomada…'),
      UploadPhase.legacyPreparing => tr('Preparando arquivo para envio…'),
      UploadPhase.validating => tr('Validando integridade no PC…'),
      UploadPhase.done => tr('Concluído'),
      UploadPhase.sending ||
      null => statusParts.isEmpty ? tr('Enviando...') : statusParts.join(' · '),
    };
    final double? progressValue = switch (phase) {
      UploadPhase.connecting ||
      UploadPhase.resuming ||
      UploadPhase.legacyPreparing ||
      UploadPhase.validating => null,
      UploadPhase.done => 1.0,
      UploadPhase.sending || null => progress?.fraction,
    };
    final bannerTitle = uploadingFileName ?? tr('Enviando arquivos...');
    final milestoneAnnouncement = switch (phase) {
      UploadPhase.connecting => '$bannerTitle — ${tr('Conectando ao PC…')}',
      UploadPhase.resuming => '$bannerTitle — ${tr('Preparando retomada…')}',
      UploadPhase.legacyPreparing =>
        '$bannerTitle — ${tr('Preparando arquivo para envio…')}',
      UploadPhase.validating =>
        '$bannerTitle — ${tr('Validando integridade no PC…')}',
      UploadPhase.done => '$bannerTitle — ${tr('Concluído')}',
      UploadPhase.sending || null =>
        uploadingFileName != null
            ? tr('Enviando {name}', {'name': uploadingFileName!})
            : tr('Enviando arquivos...'),
    };
    final uploadLabel = uploadingFileName != null
        ? tr('Progresso do envio de {name}', {'name': uploadingFileName!})
        : tr('Progresso do envio');

    return AccessibleStatusRegion(
      announcement: milestoneAnnouncement,
      assertiveness: Assertiveness.polite,
      child: Container(
        key: const ValueKey('active_upload_banner'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.45,
          ),
          border: Border(
            bottom: BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.upload_file_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bannerTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        statusText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('cancel_upload_button'),
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: tr('Cancelar envio'),
                  onPressed: onCancel,
                ),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: progressValue,
              minHeight: 4,
              borderRadius: BorderRadius.circular(4),
              semanticsLabel: uploadLabel,
              semanticsValue: pct != null ? '$pct%' : statusText,
            ),
          ],
        ),
      ),
    );
  }
}

/// Wrapping breadcrumb navigation bar with optional up-level action.
class RemoteFileBreadcrumbsBar extends StatelessWidget {
  const RemoteFileBreadcrumbsBar({
    super.key,
    required this.rootLabel,
    required this.crumbs,
    required this.onNavigateUp,
    required this.onNavigateToCrumbIndex,
  });

  final String rootLabel;
  final List<String> crumbs;
  final VoidCallback onNavigateUp;
  final ValueChanged<int> onNavigateToCrumbIndex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = CommandColors.of(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 160),
      child: SingleChildScrollView(
        child: Container(
          width: double.infinity,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.2,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (crumbs.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.arrow_upward, size: 20),
                  tooltip: tr('Subir Nível'),
                  onPressed: onNavigateUp,
                ),
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 4,
                  children: [
                    AccessibleSurface(
                      key: const ValueKey('breadcrumb_root'),
                      minWidth: 24,
                      minHeight: 32,
                      borderRadius: BorderRadius.circular(6),
                      semanticLabel: '${tr('Pasta')}: $rootLabel',
                      excludeSemantics: true,
                      onTap: () => onNavigateToCrumbIndex(-1),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Text(
                          rootLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.primary,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                    for (int i = 0; i < crumbs.length; i++) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Text('/', style: TextStyle(color: colors.muted)),
                      ),
                      AccessibleSurface(
                        key: ValueKey('breadcrumb_crumb_$i'),
                        minWidth: 24,
                        minHeight: 32,
                        borderRadius: BorderRadius.circular(6),
                        semanticLabel: '${tr('Pasta')}: ${crumbs[i]}',
                        excludeSemantics: true,
                        onTap: () => onNavigateToCrumbIndex(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Text(
                            crumbs[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: i == crumbs.length - 1
                                  ? colors.foreground
                                  : scheme.primary,
                              fontWeight: i == crumbs.length - 1
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ],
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

/// Compact search input and sort picker bar for the remote file manager.
class RemoteFileSearchSortBar extends StatelessWidget {
  const RemoteFileSearchSortBar({
    super.key,
    required this.searchController,
    required this.searchQuery,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.sortField,
    required this.sortAscending,
    required this.onSelectSortField,
  });

  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final RemoteFileSortField sortField;
  final bool sortAscending;
  final ValueChanged<RemoteFileSortField> onSelectSortField;

  static String _shortLabelFor(RemoteFileSortField field) => switch (field) {
    RemoteFileSortField.name => tr('Nome'),
    RemoteFileSortField.type => tr('Tipo'),
    RemoteFileSortField.modified => tr('Modificado'),
    RemoteFileSortField.size => tr('Tamanho'),
  };

  static String _menuLabelFor(RemoteFileSortField field) => switch (field) {
    RemoteFileSortField.name => tr('Nome'),
    RemoteFileSortField.type => tr('Tipo'),
    RemoteFileSortField.modified => tr('Data de modificação'),
    RemoteFileSortField.size => tr('Tamanho'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = CommandColors.of(context);
    final directionIcon = sortAscending
        ? Icons.arrow_upward_rounded
        : Icons.arrow_downward_rounded;
    final directionLabel = sortAscending ? tr('Crescente') : tr('Decrescente');

    return Container(
      key: const ValueKey('remote_file_search_sort_bar'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: LabeledTextField(
              fieldKey: const ValueKey('remote_file_search_field'),
              controller: searchController,
              labelText: tr('Buscar arquivos'),
              hintText: tr('Filtrar por nome...'),
              textInputAction: TextInputAction.search,
              onChanged: onSearchChanged,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: searchQuery.isNotEmpty
                    ? IconButton(
                        key: const ValueKey('remote_file_search_clear'),
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: tr('Limpar filtro'),
                        onPressed: onClearSearch,
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: tr('Ordenar arquivos'),
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              label:
                  '${tr('Ordenar arquivos')}: ${_menuLabelFor(sortField)}, $directionLabel',
              child: PopupMenuButton<RemoteFileSortField>(
                key: const ValueKey('remote_file_sort_button'),
                tooltip: '',
                onSelected: onSelectSortField,
                itemBuilder: (_) => [
                  for (final field in RemoteFileSortField.values)
                    PopupMenuItem<RemoteFileSortField>(
                      key: ValueKey('remote_file_sort_option_${field.name}'),
                      value: field,
                      child: Semantics(
                        selected: field == sortField,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: field == sortField
                              ? BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                )
                              : null,
                          child: Row(
                            children: [
                              Icon(
                                field == sortField ? directionIcon : Icons.sort,
                                size: 18,
                                color: field == sortField
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _menuLabelFor(field),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: field == sortField
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: field == sortField
                                        ? scheme.onSurface
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (field == sortField) ...[
                                const SizedBox(width: 8),
                                Text(
                                  directionLabel,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
                child: ExcludeSemantics(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: 44,
                      minWidth: 48,
                      maxWidth: 148,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withValues(
                          alpha: 0.45,
                        ),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: scheme.outlineVariant.withValues(alpha: 0.6),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(directionIcon, size: 16, color: scheme.primary),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              _shortLabelFor(sortField),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: colors.foreground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Directory or file row tile with download progress, share/download controls,
/// and optional rename/delete actions.
class RemoteFileRowTile extends StatelessWidget {
  const RemoteFileRowTile({
    super.key,
    required this.item,
    required this.canUpload,
    required this.isDownloaded,
    required this.isDownloading,
    this.isBusy = false,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.isCutPending = false,
    this.thumbnailBytes,
    this.onToggleSelect,
    this.onOpenOnPc,
    this.onCopy,
    this.onCut,
    this.onDownloadZip,
    required this.downloadProgress,
    required this.onOpenFolder,
    required this.onDownload,
    required this.onCancelDownload,
    required this.onShare,
    required this.onRename,
    required this.onDelete,
  });

  final DirectoryBrowseItem item;
  final bool canUpload;
  final bool isDownloaded;
  final bool isDownloading;
  final bool isBusy;
  final bool isSelectionMode;
  final bool isSelected;
  final bool isCutPending;
  final Uint8List? thumbnailBytes;
  final VoidCallback? onToggleSelect;
  final VoidCallback? onOpenOnPc;
  final VoidCallback? onCopy;
  final VoidCallback? onCut;
  final VoidCallback? onDownloadZip;
  final TransferProgressState? downloadProgress;
  final VoidCallback onOpenFolder;
  final VoidCallback onDownload;
  final VoidCallback onCancelDownload;
  final VoidCallback onShare;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  Widget _buildSelectionCheckbox() => ExcludeSemantics(
    child: ExcludeFocus(
      child: IgnorePointer(
        child: Checkbox(
          value: isSelected,
          onChanged: isBusy ? null : (_) => onToggleSelect?.call(),
        ),
      ),
    ),
  );

  Widget _wrapSelectionSemantics(Widget tile) {
    final content = isCutPending ? Opacity(opacity: 0.55, child: tile) : tile;
    if (!isSelectionMode) return content;
    return MergeSemantics(
      child: Semantics(checked: isSelected, enabled: !isBusy, child: content),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final isCompactMobile = MediaQuery.sizeOf(context).width < 600;

    if (item.isDirectory) {
      return _wrapSelectionSemantics(
        ListTile(
          enabled: !isBusy,
          selected: isSelected,
          leading: isSelectionMode
              ? _buildSelectionCheckbox()
              : CircleAvatar(
                  backgroundColor: scheme.primary.withValues(alpha: 0.14),
                  child: Icon(Icons.folder, color: scheme.primary),
                ),
          title: Text(
            item.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            isBusy ? tr('Executando...') : tr('Pasta de arquivos'),
            style: TextStyle(
              fontSize: 12,
              color: isBusy ? scheme.primary : colors.muted,
              fontWeight: isBusy ? FontWeight.w500 : FontWeight.normal,
            ),
          ),
          trailing: isSelectionMode
              ? null
              : isBusy
              ? SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: AccessibleProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: tr('Processando...'),
                      ),
                    ),
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onDownloadZip != null ||
                        onCopy != null ||
                        onCut != null ||
                        canUpload)
                      RemoteFileItemActionsMenu(
                        onCopy: onCopy,
                        onCut: canUpload ? onCut : null,
                        onDownloadZip: onDownloadZip,
                        onRename: canUpload ? onRename : null,
                        onDelete: canUpload ? onDelete : null,
                        enabled: !isBusy,
                      ),
                    Icon(Icons.chevron_right, color: colors.muted),
                  ],
                ),
          onTap: isBusy
              ? null
              : (isSelectionMode ? onToggleSelect : onOpenFolder),
          onLongPress: isBusy ? null : onToggleSelect,
        ),
      );
    }

    final iconData = fileIconFor(item.extension);
    final iconColor = fileColorFor(item.extension, colors, scheme);
    final dlPct = downloadProgress?.percent;
    final dlSpeed = TransferProgressState.formatSpeed(
      downloadProgress?.bytesPerSecond,
    );

    final Widget trailing;
    if (isBusy) {
      trailing = SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: AccessibleProgressIndicator(
              strokeWidth: 2,
              semanticsLabel: tr('Processando...'),
            ),
          ),
        ),
      );
    } else if (isDownloading) {
      trailing = IconButton(
        icon: const Icon(Icons.close, size: 20),
        tooltip: tr('Cancelar download'),
        onPressed: onCancelDownload,
      );
    } else if (isDownloaded && isCompactMobile) {
      // Consolidate downloaded row trailing actions into a single <= 48dp overflow menu on narrow phones.
      trailing = RemoteFileItemActionsMenu(
        key: ValueKey('downloaded_row_overflow_${item.relativePath}'),
        onOpenOnPc: onOpenOnPc,
        onCopy: onCopy,
        onCut: canUpload ? onCut : null,
        onShare: onShare,
        onRename: canUpload ? onRename : null,
        onDelete: canUpload ? onDelete : null,
      );
    } else {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isDownloaded) ...[
            IconButton(
              icon: Icon(Icons.share_outlined, color: scheme.primary),
              tooltip: tr('Compartilhar'),
              onPressed: onShare,
            ),
            Tooltip(
              message: tr('Baixado'),
              excludeFromSemantics: true,
              child: Icon(
                Icons.check_circle,
                color: colors.success,
                size: 20,
                semanticLabel: tr('Baixado'),
              ),
            ),
          ] else
            IconButton(
              icon: const Icon(Icons.download_outlined),
              tooltip: tr('Baixar'),
              onPressed: onDownload,
            ),
          if (onOpenOnPc != null || onCopy != null || canUpload)
            RemoteFileItemActionsMenu(
              onOpenOnPc: onOpenOnPc,
              onCopy: onCopy,
              onCut: canUpload ? onCut : null,
              onRename: canUpload ? onRename : null,
              onDelete: canUpload ? onDelete : null,
            ),
        ],
      );
    }

    final Widget leadingWidget;
    if (isSelectionMode) {
      leadingWidget = _buildSelectionCheckbox();
    } else if (thumbnailBytes != null && thumbnailBytes!.isNotEmpty) {
      leadingWidget = ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: AccessibleImage.memory(
          thumbnailBytes!,
          decorative: true,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => CircleAvatar(
            backgroundColor: iconColor.withValues(alpha: 0.15),
            child: Icon(iconData, color: iconColor),
          ),
        ),
      );
    } else {
      leadingWidget = CircleAvatar(
        backgroundColor: iconColor.withValues(alpha: 0.15),
        child: Icon(iconData, color: iconColor),
      );
    }

    return _wrapSelectionSemantics(
      ListTile(
        enabled: !isBusy,
        selected: isSelected,
        leading: leadingWidget,
        title: Text(
          item.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        subtitle: isBusy
            ? Text(
                tr('Executando...'),
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              )
            : isDownloading
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: downloadProgress?.fraction,
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(4),
                    semanticsLabel: tr('Progresso do download de {name}', {
                      'name': item.name,
                    }),
                    semanticsValue: dlPct != null
                        ? '$dlPct%'
                        : tr('Baixando...'),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (dlPct != null) '$dlPct%',
                      if (dlSpeed.isNotEmpty) dlSpeed,
                      if (dlPct == null && dlSpeed.isEmpty) tr('Baixando...'),
                    ].join(' · '),
                    style: TextStyle(fontSize: 12, color: colors.muted),
                  ),
                ],
              )
            : isDownloaded && isCompactMobile
            ? Row(
                children: [
                  Flexible(
                    child: Text(
                      '${item.formattedSize} · ${item.modifiedAtUtc.toLocal().toString().substring(0, 16)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: colors.muted),
                    ),
                  ),
                  Text(
                    ' · ',
                    style: TextStyle(fontSize: 12, color: colors.muted),
                  ),
                  Icon(Icons.check_circle, color: colors.success, size: 14),
                  const SizedBox(width: 4),
                  Text(
                    tr('Baixado'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: colors.success,
                    ),
                  ),
                ],
              )
            : Text(
                '${item.formattedSize} · ${item.modifiedAtUtc.toLocal().toString().substring(0, 16)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: colors.muted),
              ),
        trailing: isSelectionMode ? null : trailing,
        onTap: isBusy ? null : (isSelectionMode ? onToggleSelect : onOpenOnPc),
        onLongPress: isBusy ? null : onToggleSelect,
      ),
    );
  }
}
