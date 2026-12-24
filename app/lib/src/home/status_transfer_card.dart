import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'pc_overview_controller.dart';

/// Card for restricted outbound downloads and inbound file uploads.
class StatusTransferCard extends StatelessWidget {
  final String? targetPcName;
  final List<TransferItem> outboundFiles;
  final bool loading;
  final String? error;
  final Set<String> pendingDownloads;
  final Map<String, DownloadProgressInfo> downloadProgress;
  final bool uploadingInbound;
  final VoidCallback onOpenRemoteFileManager;
  final VoidCallback onRefresh;
  final void Function(TransferItem file) onDownloadFile;
  final void Function(String fileName)? onCancelDownload;
  final VoidCallback onPickAndSendFile;

  const StatusTransferCard({
    super.key,
    required this.targetPcName,
    required this.outboundFiles,
    required this.loading,
    required this.error,
    required this.pendingDownloads,
    this.downloadProgress = const {},
    required this.uploadingInbound,
    required this.onOpenRemoteFileManager,
    required this.onRefresh,
    required this.onDownloadFile,
    this.onCancelDownload,
    required this.onPickAndSendFile,
  });

  static String _formatSpeed(double? bps) {
    if (bps == null || bps <= 0) return '';
    if (bps >= 1024 * 1024) {
      return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bps >= 1024) {
      return '${(bps / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${bps.round()} B/s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cardSurface = Color.alphaBlend(
      scheme.surfaceContainerHighest.withValues(alpha: 0.3),
      scheme.surface,
    );
    final uploadForeground = CommandColors.onTintedPrimary(
      scheme,
      surfaceColor: cardSurface,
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
            AccessibleSectionHeader.card(
              title: tr('Transferência de Arquivos'),
              headingLevel: 3,
              leading: Icon(
                Icons.swap_vert_rounded,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              titleStyle: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.folder_open,
                      size: 20,
                      color: theme.colorScheme.primary,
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
            ),
            const SizedBox(height: 4),
            Text(
              tr(
                'Pastas restritas: Pasta de saída (PC ➔ Celular) & Pasta de entrada (Celular ➔ PC)',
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
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 12),

            if (error != null) ...[
              StatusBanner(
                tone: StatusBannerTone.error,
                icon: Icons.error_outline,
                iconSize: 18,
                padding: const EdgeInsets.all(10),
                liveRegion: true,
                announcement: error,
                child: Text(
                  error!,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(height: 10),
            ],

            AccessibleSectionHeader.card(
              title: tr('Disponíveis para Download (Pasta de saída)'),
              headingLevel: 4,
              titleStyle: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),

            if (loading && outboundFiles.isEmpty)
              AccessibleStatusRegion(
                announcement: tr('Carregando arquivos...'),
                assertiveness: Assertiveness.polite,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: tr('Carregando arquivos...'),
                    ),
                  ),
                ),
              )
            else if (outboundFiles.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  tr('Nenhum arquivo disponível na pasta de saída do PC.'),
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
                  final progress = downloadProgress[file.fileName];
                  final pct = progress?.percent;
                  final speed = _formatSpeed(progress?.bytesPerSecond);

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
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    title: Text(
                      file.fileName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: isDownloading
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 4),
                              LinearProgressIndicator(
                                value: progress?.fraction,
                                minHeight: 4,
                                borderRadius: BorderRadius.circular(4),
                                semanticsLabel: tr(
                                  'Progresso do download de {name}',
                                  {'name': file.fileName},
                                ),
                                semanticsValue:
                                    pct != null ? '$pct%' : tr('Baixando...'),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  if (pct != null) '$pct%',
                                  if (speed.isNotEmpty) speed,
                                  if (pct == null && speed.isEmpty)
                                    tr('Baixando...'),
                                ].join(' · '),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          )
                        : Text(
                            '${file.formattedSize} · SHA: ${file.checksumSha256.length > 8 ? file.checksumSha256.substring(0, 8) : file.checksumSha256}...',
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                    trailing: isDownloading && onCancelDownload != null
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            tooltip: tr('Cancelar download'),
                            onPressed: () => onCancelDownload!(file.fileName),
                          )
                        : SizedBox(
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
                                  ? const ExcludeSemantics(
                                      child: SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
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
                  backgroundColor: scheme.primary.withValues(
                    alpha: 0.2,
                  ),
                  foregroundColor: uploadForeground,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: scheme.primary, width: 1),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: uploadingInbound
                    ? ExcludeSemantics(
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: uploadForeground,
                          ),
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
