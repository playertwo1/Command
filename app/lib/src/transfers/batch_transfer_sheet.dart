import 'dart:async';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'share_push_handler.dart';

/// Shows a modal bottom sheet tracking a resumable multi-file batch transfer.
Future<SharePushActionResult?> showBatchTransferSheet({
  required BuildContext context,
  required BatchTransferSession session,
}) {
  return showModalBottomSheet<SharePushActionResult>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (_) => BatchTransferSheet(session: session),
  );
}

class BatchTransferSheet extends StatefulWidget {
  const BatchTransferSheet({super.key, required this.session});

  final BatchTransferSession session;

  @override
  State<BatchTransferSheet> createState() => _BatchTransferSheetState();
}

class _BatchTransferSheetState extends State<BatchTransferSheet> {
  bool _autoSharing = false;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onSessionChanged);
    final hasPending = widget.session.items.any(
      (e) => e.status == BatchFileStatus.pending,
    );
    if (hasPending &&
        !widget.session.isRunning &&
        !widget.session.isCancelled &&
        !widget.session.isCompleted) {
      unawaited(_runDownloads());
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _runDownloads() async {
    await widget.session.startOrRetryFailed();
    if (!mounted) return;
    if (widget.session.allVerified && !_autoSharing) {
      await _shareVerified();
    }
  }

  Future<void> _shareVerified() async {
    if (_autoSharing) return;
    setState(() => _autoSharing = true);
    final result = await widget.session.shareVerified();
    if (!mounted) return;
    Navigator.of(context).pop(result);
  }

  Future<void> _cancelTransfer() async {
    await widget.session.cancel();
    if (!mounted) return;
    Navigator.of(context).pop(
      SharePushActionResult(
        success: false,
        message: tr('Transferência em lote cancelada.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cmd = CommandTheme.of(context);
    final status = StatusTheme.of(context);
    final session = widget.session;

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cmd.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: cmd.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AccessibleSectionHeader.sheet(
              title: tr('Recebendo arquivos do PC'),
              subtitle: tr('{verified} de {total} arquivos verificados', {
                'verified': '${session.verifiedCount}',
                'total': '${session.totalCount}',
              }),
              trailing: Text(
                '${(session.progress * 100).round()}%',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: session.isRunning && session.verifiedCount == 0
                    ? null
                    : session.progress,
                minHeight: 6,
                semanticsLabel: tr('Baixando...'),
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                color: session.hasFailedFiles
                    ? status.warning
                    : theme.colorScheme.primary,
              ),
            ),
            if (session.hasFailedFiles && !session.isRunning) ...[
              const SizedBox(height: 12),
              StatusBanner(
                tone: StatusBannerTone.warning,
                liveRegion: true,
                icon: Icons.warning_amber_rounded,
                child: Text(
                  tr(
                    '{failed} arquivo(s) falharam. Os {verified} arquivo(s) já verificados foram preservados.',
                    {
                      'failed': '${session.failedCount}',
                      'verified': '${session.verifiedCount}',
                    },
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: session.items.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.2,
                  ),
                ),
                itemBuilder: (context, index) {
                  final entry = session.items[index];
                  return _buildFileRow(entry, theme, cmd, status);
                },
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  key: const ValueKey('batch_transfer_cancel_button'),
                  onPressed: _autoSharing ? null : _cancelTransfer,
                  child: Text(tr('Cancelar')),
                ),
                if (!session.isRunning &&
                    session.hasFailedFiles &&
                    session.hasVerifiedFiles)
                  OutlinedButton.icon(
                    key: const ValueKey('batch_transfer_share_partial_button'),
                    onPressed: _autoSharing ? null : _shareVerified,
                    icon: const Icon(Icons.share_outlined, size: 16),
                    label: Text(
                      tr('Compartilhar {count} verificados', {
                        'count': '${session.verifiedCount}',
                      }),
                    ),
                  ),
                if (!session.isRunning && session.hasFailedFiles)
                  ElevatedButton.icon(
                    key: const ValueKey('batch_transfer_retry_button'),
                    onPressed: _autoSharing ? null : _runDownloads,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text(
                      tr('Tentar novamente ({count})', {
                        'count': '${session.failedCount}',
                      }),
                    ),
                  ),
                if (!session.isRunning && session.allVerified)
                  ElevatedButton.icon(
                    key: const ValueKey('batch_transfer_share_all_button'),
                    onPressed: _autoSharing ? null : _shareVerified,
                    icon: const Icon(Icons.share_outlined, size: 16),
                    label: Text(tr('Compartilhar arquivos')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileRow(
    BatchFileItemState entry,
    ThemeData theme,
    CommandTheme cmd,
    StatusTheme status,
  ) {
    final (IconData icon, Color color, String label) = switch (entry.status) {
      BatchFileStatus.pending => (Icons.schedule, cmd.muted, tr('Aguardando')),
      BatchFileStatus.downloading => (
        Icons.downloading_rounded,
        theme.colorScheme.primary,
        tr('Baixando...'),
      ),
      BatchFileStatus.verified => (
        Icons.check_circle_outline,
        status.success,
        tr('Verificado'),
      ),
      BatchFileStatus.failed => (
        Icons.error_outline,
        status.error,
        entry.errorMessage ?? tr('Falha no download'),
      ),
      BatchFileStatus.cancelled => (
        Icons.cancel_outlined,
        cmd.muted,
        tr('Cancelado'),
      ),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.item.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
