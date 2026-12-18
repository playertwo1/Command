import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Card for restricted outbound downloads and inbound file uploads.
class StatusTransferCard extends StatelessWidget {
  final String? targetPcName;
  final List<TransferItem> outboundFiles;
  final bool loading;
  final String? error;
  final Set<String> pendingDownloads;
  final bool uploadingInbound;
  final VoidCallback onOpenRemoteFileManager;
  final VoidCallback onRefresh;
  final void Function(TransferItem file) onDownloadFile;
  final VoidCallback onPickAndSendFile;

  const StatusTransferCard({
    super.key,
    required this.targetPcName,
    required this.outboundFiles,
    required this.loading,
    required this.error,
    required this.pendingDownloads,
    required this.uploadingInbound,
    required this.onOpenRemoteFileManager,
    required this.onRefresh,
    required this.onDownloadFile,
    required this.onPickAndSendFile,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final errorFg = StatusTheme.onTintedSurface(
      status.error,
      theme.colorScheme.surface,
      tintAlpha: 0.12,
    );
    final tintedAccentFg = StatusTheme.onTintedSurface(
      status.accent,
      theme.colorScheme.surface,
      tintAlpha: 0.2,
    );
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.swap_vert_rounded,
                        size: 20,
                        color: status.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Transferência de Arquivos'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.folder_open,
                    size: 20,
                    color: status.accent,
                  ),
                  tooltip: tr('Explorador de Arquivos Remoto'),
                  onPressed: onOpenRemoteFileManager,
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 18),
                  tooltip: tr('Atualizar lista'),
                  onPressed: loading ? null : onRefresh,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tr(
                'Pastas restritas: outbound (PC ➔ Celular) & inbound (Celular ➔ PC)',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            Text(
              tr('PC-alvo: {name}', {
                'name': targetPcName ?? tr('Selecione um PC'),
              }),
              style: theme.textTheme.bodySmall?.copyWith(
                color: status.accent,
              ),
            ),
            const SizedBox(height: 12),

            if (error != null) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: status.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: status.error.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: errorFg,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: errorFg,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],

            Text(
              tr('Disponíveis para Download (PC Outbound)'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: status.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),

            if (loading && outboundFiles.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (outboundFiles.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  tr('Nenhum arquivo disponível na pasta outbound do PC.'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: outboundFiles.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 8, thickness: 0.3),
                itemBuilder: (context, index) {
                  final file = outboundFiles[index];
                  final isDownloading = pendingDownloads.contains(
                    file.fileName,
                  );
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.insert_drive_file_outlined,
                        size: 20,
                        color: status.accent,
                      ),
                    ),
                    title: Text(
                      file.fileName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(
                      '${file.formattedSize} · SHA: ${file.checksumSha256.length > 8 ? file.checksumSha256.substring(0, 8) : file.checksumSha256}...',
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: SizedBox(
                      height: 32,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: isDownloading
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download, size: 16),
                        label: Text(
                          isDownloading ? tr('Baixando...') : tr('Baixar'),
                        ),
                        onPressed: isDownloading
                            ? null
                            : () => onDownloadFile(file),
                      ),
                    ),
                  );
                },
              ),

            const SizedBox(height: 14),
            const Divider(height: 1, thickness: 0.5),
            const SizedBox(height: 14),

            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: status.accent.withValues(alpha: 0.2),
                  foregroundColor: tintedAccentFg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: status.accent, width: 1),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: uploadingInbound
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tintedAccentFg,
                        ),
                      )
                    : const Icon(Icons.upload_file, size: 18),
                label: Text(
                  uploadingInbound
                      ? tr('Enviando para o PC...')
                      : tr('Enviar Arquivo para o PC'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onPressed: uploadingInbound ? null : onPickAndSendFile,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
