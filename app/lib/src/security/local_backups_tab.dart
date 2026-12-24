import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/stream_deck/backup/backup_import_flow.dart';
import 'package:command/src/stream_deck/backup/backup_restore_preview_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Aba de Backups Locais do EncryptedBackupSheet:
/// agenda backups automáticos, configura retenção ("Manter últimos"),
/// exibe histórico de snapshots, restaura com prévia e permite rollback rápido.
class LocalBackupsTab extends StatefulWidget {
  final CommandClient client;

  const LocalBackupsTab({super.key, required this.client});

  @override
  State<LocalBackupsTab> createState() => _LocalBackupsTabState();
}

class _LocalBackupsTabState extends State<LocalBackupsTab> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _statusMessage;
  LocalBackupCatalogModel? _catalog;

  String _cadence = 'disabled';
  int _keepLatest = 10;
  bool _runOnStartup = false;

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  Future<void> _loadCatalog({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final catalog = await widget.client.getLocalBackupCatalog();
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _cadence = catalog.settings.cadence;
        _keepLatest = catalog.settings.keepLatest;
        _runOnStartup = catalog.settings.runOnStartup;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyPcError(e);
        _loading = false;
      });
    }
  }

  Future<void> _saveSettings() async {
    setState(() {
      _busy = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      await widget.client.updateLocalBackupSettings(
        LocalBackupScheduleSettingsModel(
          cadence: _cadence,
          keepLatest: _keepLatest,
          runOnStartup: _runOnStartup,
        ),
      );
      await _loadCatalog(silent: true);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = tr('Configurações de backup local salvas.');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyPcError(e);
      });
    }
  }

  Future<void> _triggerManualBackup() async {
    setState(() {
      _busy = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      await widget.client.triggerLocalBackup();
      await _loadCatalog(silent: true);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = tr('Backup local criado com sucesso.');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyPcError(e);
      });
    }
  }

  Future<void> _togglePin(LocalBackupSnapshotModel snap) async {
    setState(() {
      _busy = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      await widget.client.setLocalBackupPinned(snap.id, !snap.isPinned);
      await _loadCatalog(silent: true);
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyPcError(e);
        });
      }
    }
  }

  Future<void> _deleteSnapshot(LocalBackupSnapshotModel snap) async {
    final cmd = CommandTheme.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('delete_local_snapshot_dialog'),
        title: Text(tr('Excluir snapshot?')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('{kind} · {date} · {size}', {
                'kind': _kindLabel(snap.kind),
                'date': _formatDate(snap.createdAtUtc),
                'size': _formatSize(snap.sizeBytes),
              }),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              tr('{p} perfis · {r} rotinas · {d} permissões', {
                'p': snap.profileCount,
                'r': snap.routineCount,
                'd': snap.permissionCount,
              }),
              style: TextStyle(color: cmd.muted, fontSize: 13),
            ),
            if (snap.isPinned) ...[
              const SizedBox(height: 10),
              StatusBanner(
                tone: StatusBannerTone.warning,
                icon: Icons.push_pin,
                child: Text(
                  tr('Este snapshot está fixado e deixará de ser protegido.'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const Key('btn_cancel_delete_snapshot'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: const Key('btn_confirm_delete_snapshot'),
            style: FilledButton.styleFrom(
              backgroundColor: cmd.danger,
              foregroundColor: bestForegroundColor(cmd.danger),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Excluir snapshot')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      await widget.client.deleteLocalBackup(snap.id);
      await _loadCatalog(silent: true);
      if (mounted) {
        setState(() {
          _busy = false;
          _statusMessage = tr('Snapshot excluído com sucesso.');
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyPcError(e);
        });
      }
    }
  }

  Future<void> _restoreSnapshot(LocalBackupSnapshotModel snap) async {
    setState(() {
      _busy = true;
      _error = null;
      _statusMessage = null;
    });

    try {
      final preview = await widget.client.previewLocalBackupRestore(snap.id);
      if (!mounted) return;
      setState(() => _busy = false);

      if (!preview.success) {
        setState(() {
          _error =
              preview.errorMessage ??
              tr('Não foi possível pré-visualizar o snapshot.');
        });
        return;
      }

      final confirmed = await showBackupRestorePreviewDialog(
        context,
        preview: preview,
        title: tr('Restaurar backup local?'),
        confirmButtonKey: const Key('btn_confirm_local_snapshot_restore'),
      );
      if (confirmed != true || !mounted) return;

      setState(() => _busy = true);
      var result = await widget.client.restoreLocalBackup(snap.id);
      if (!result.success &&
          result.errorCode == 'PRIVILEGED_ACTIONS_BLOCKED' &&
          result.canStripPrivileged &&
          mounted) {
        setState(() => _busy = false);
        final stripSafe = await showPrivilegedBackupWarningDialog(
          context,
          privilegedCount: result.privilegedCount,
          safeButtonCount: result.safeButtonCount,
          privilegedButtons: result.privilegedButtons,
        );
        if (stripSafe != true || !mounted) return;
        setState(() => _busy = true);
        result = await widget.client.restoreLocalBackup(
          snap.id,
          stripPrivileged: true,
        );
      }

      await _loadCatalog(silent: true);
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (result.success) {
          _statusMessage = tr('Snapshot restaurado com sucesso.');
        } else {
          _error = result.errorMessage ?? tr('Falha ao restaurar snapshot.');
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyPcError(e);
      });
    }
  }

  Future<bool?> _confirmPlainRollbackDialog() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('rollback_confirm_dialog'),
        title: Text(tr('Reverter para o ponto de segurança?')),
        content: Text(
          tr(
            'As configurações atuais do PC serão substituídas pelo último ponto de segurança salvo.',
          ),
        ),
        actions: [
          TextButton(
            key: const Key('btn_cancel_rollback_safety'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            key: const Key('btn_confirm_rollback_safety'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Reverter')),
          ),
        ],
      ),
    );
  }

  Future<void> _rollback({String? snapshotId}) async {
    setState(() {
      _busy = true;
      _error = null;
      _statusMessage = null;
    });

    BackupRestorePreviewModel? preview;
    if (snapshotId != null && snapshotId.isNotEmpty) {
      try {
        final candidate = await widget.client.previewLocalBackupRestore(
          snapshotId,
        );
        if (candidate.success) {
          preview = candidate;
        }
      } catch (_) {
        // Fallback para diálogo de confirmação simples quando a prévia falhar.
      }
    }

    if (!mounted) return;
    setState(() => _busy = false);

    final bool? confirmed;
    if (preview != null) {
      confirmed = await showBackupRestorePreviewDialog(
        context,
        preview: preview,
        title: tr('Reverter para o ponto de segurança?'),
        confirmLabel: tr('Reverter'),
        confirmButtonKey: const Key('btn_confirm_rollback_safety'),
      );
    } else {
      confirmed = await _confirmPlainRollbackDialog();
    }
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      var result = await widget.client.rollbackLocalBackup(
        snapshotId: snapshotId,
      );
      if (!result.success &&
          result.errorCode == 'PRIVILEGED_ACTIONS_BLOCKED' &&
          result.canStripPrivileged &&
          mounted) {
        setState(() => _busy = false);
        final stripSafe = await showPrivilegedBackupWarningDialog(
          context,
          privilegedCount: result.privilegedCount,
          safeButtonCount: result.safeButtonCount,
          privilegedButtons: result.privilegedButtons,
        );
        if (stripSafe != true || !mounted) return;
        setState(() => _busy = true);
        result = await widget.client.rollbackLocalBackup(
          snapshotId: snapshotId,
          stripPrivileged: true,
        );
      }

      await _loadCatalog(silent: true);
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (result.success) {
          _statusMessage = tr(
            'Configuração revertida para o ponto de segurança.',
          );
        } else {
          _error =
              result.errorMessage ??
              tr('Falha ao reverter para o ponto de segurança.');
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyPcError(e);
      });
    }
  }

  String _kindLabel(String kind) {
    switch (kind) {
      case 'scheduled':
        return tr('Agendado');
      case 'startup':
        return tr('Inicialização');
      case 'pre_restore':
        return tr('Segurança');
      default:
        return tr('Manual');
    }
  }

  String _formatDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)}/${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cmd = CommandTheme.of(context);

    if (_loading && _catalog == null) {
      return SectionStateView(
        kind: SectionStateKind.loading,
        title: tr('Carregando backups locais...'),
      );
    }

    if (_catalog == null && _error != null) {
      return SectionStateView(
        key: const Key('local_backups_load_error'),
        kind: SectionStateKind.error,
        title: tr('Não foi possível carregar os backups locais'),
        message: _error,
        actionLabel: tr('Tentar novamente'),
        onAction: () => _loadCatalog(),
      );
    }

    final snapshots = _catalog?.snapshots ?? const <LocalBackupSnapshotModel>[];
    final latestSafetyId = _catalog?.latestSafetySnapshotId;

    return Column(
      children: [
        if (_busy)
          LinearProgressIndicator(
            minHeight: 2,
            semanticsLabel: tr('Atualizando backups locais...'),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr(
                    'Agende backups automáticos no PC, controle quantos snapshots manter e reverta restaurações com segurança.',
                  ),
                  style: TextStyle(
                    color: cmd.muted,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cmd.elevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cmd.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AccessibleSectionHeader.section(
                        title: tr('Agendamento e retenção'),
                        headingLevel: 3,
                        titleStyle: TextStyle(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            key: const Key('chip_cadence_disabled'),
                            label: Text(tr('Desativado')),
                            selected: _cadence == 'disabled',
                            onSelected: _busy
                                ? null
                                : (_) => setState(() => _cadence = 'disabled'),
                          ),
                          ChoiceChip(
                            key: const Key('chip_cadence_daily'),
                            label: Text(tr('Diário')),
                            selected: _cadence == 'daily',
                            onSelected: _busy
                                ? null
                                : (_) => setState(() => _cadence = 'daily'),
                          ),
                          ChoiceChip(
                            key: const Key('chip_cadence_weekly'),
                            label: Text(tr('Semanal')),
                            selected: _cadence == 'weekly',
                            onSelected: _busy
                                ? null
                                : (_) => setState(() => _cadence = 'weekly'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tr('Manter últimos snapshots: {n}', {
                                'n': _keepLatest,
                              }),
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          AccessibleIconButton(
                            key: const Key('btn_keep_latest_dec'),
                            tooltip: tr('Diminuir retenção'),
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: _busy || _keepLatest <= 1
                                ? null
                                : () => setState(() => _keepLatest -= 1),
                          ),
                          AccessibleIconButton(
                            key: const Key('btn_keep_latest_inc'),
                            tooltip: tr('Aumentar retenção'),
                            icon: const Icon(Icons.add_circle_outline),
                            onPressed: _busy || _keepLatest >= 100
                                ? null
                                : () => setState(() => _keepLatest += 1),
                          ),
                        ],
                      ),
                      LabeledSwitchRow(
                        switchKey: const Key('switch_backup_on_startup'),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        label: tr('Backup ao iniciar o PC'),
                        labelStyle: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 13,
                        ),
                        value: _runOnStartup,
                        onChanged: _busy
                            ? null
                            : (val) => setState(() => _runOnStartup = val),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              key: const Key('btn_save_local_backup_settings'),
                              onPressed: _busy ? null : _saveSettings,
                              child: Text(tr('Salvar agenda')),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const Key('btn_trigger_local_backup'),
                              onPressed: _busy ? null : _triggerManualBackup,
                              icon: const Icon(Icons.backup_outlined, size: 18),
                              label: Text(tr('Backup agora')),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (latestSafetyId != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('latest_safety_rollback_banner'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cmd.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: cmd.warning.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.history_rounded,
                          color: cmd.warning,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('Último ponto de segurança disponível'),
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TextButton(
                          key: const Key('btn_rollback_latest_safety'),
                          onPressed: _busy
                              ? null
                              : () => _rollback(snapshotId: latestSafetyId),
                          child: Text(tr('Reverter')),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  StatusBanner(
                    tone: StatusBannerTone.error,
                    icon: Icons.error_outline,
                    surfaceColor: cmd.surface,
                    liveRegion: true,
                    announcement: _error,
                    child: Text(
                      _error!,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
                if (_statusMessage != null) ...[
                  const SizedBox(height: 10),
                  StatusBanner(
                    tone: StatusBannerTone.success,
                    icon: Icons.check_circle_outline,
                    surfaceColor: cmd.surface,
                    liveRegion: true,
                    announcement: _statusMessage,
                    child: Text(
                      _statusMessage!,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                AccessibleSectionHeader.section(
                  title: tr('Histórico de snapshots ({n})', {
                    'n': snapshots.length,
                  }),
                  headingLevel: 3,
                  titleStyle: TextStyle(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                if (snapshots.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      tr('Nenhum backup local salvo ainda.'),
                      style: TextStyle(color: cmd.muted, fontSize: 13),
                    ),
                  )
                else
                  for (final snap in snapshots)
                    Container(
                      key: Key('local_snapshot_${snap.id}'),
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cmd.elevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: cmd.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              AccessibleBadge(
                                label: _kindLabel(snap.kind),
                                tintColor: scheme.primary,
                                usePrimaryToken: true,
                                surfaceColor: cmd.elevated,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _formatDate(snap.createdAtUtc),
                                  style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              Text(
                                _formatSize(snap.sizeBytes),
                                style: TextStyle(
                                  color: cmd.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            tr('{p} perfis · {r} rotinas · {d} permissões', {
                              'p': snap.profileCount,
                              'r': snap.routineCount,
                              'd': snap.permissionCount,
                            }),
                            style: TextStyle(color: cmd.muted, fontSize: 12),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              AccessibleIconButton(
                                tooltip: snap.isPinned
                                    ? tr('Desafixar snapshot')
                                    : tr('Fixar snapshot'),
                                toggled: snap.isPinned,
                                icon: Icon(
                                  snap.isPinned
                                      ? Icons.push_pin
                                      : Icons.push_pin_outlined,
                                  size: 18,
                                  color: snap.isPinned
                                      ? scheme.primary
                                      : cmd.muted,
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _togglePin(snap),
                              ),
                              AccessibleIconButton(
                                tooltip: tr('Excluir snapshot'),
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: cmd.muted,
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _deleteSnapshot(snap),
                              ),
                              const SizedBox(width: 4),
                              OutlinedButton(
                                key: Key('btn_restore_snapshot_${snap.id}'),
                                onPressed: _busy
                                    ? null
                                    : () => _restoreSnapshot(snap),
                                child: Text(tr('Restaurar')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
