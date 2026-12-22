import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../connection/pc_reachability_controller.dart';
import '../connection/pc_reachability_widgets.dart';
import '../connection/pc_store.dart';

/// Displays the modal bottom sheet for switching between paired PCs.
Future<void> showPcSwitcherModal({
  required BuildContext context,
  required List<SavedPc> savedPcs,
  required SavedPc? currentPc,
  required Future<void> Function(SavedPc pc) onSelectPc,
  required VoidCallback onManagePcs,
  PcReachabilityController? reachabilityController,
  Future<void> Function(SavedPc pc)? onWakePc,
  Future<void> Function(SavedPc updatedPc)? onPcUpdated,
}) {
  final theme = Theme.of(context);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: theme.colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => PcSwitcherModal(
      savedPcs: savedPcs,
      currentPc: currentPc,
      reachabilityController: reachabilityController,
      onWakePc: onWakePc,
      onPcUpdated: onPcUpdated,
      onClose: () => Navigator.of(ctx).pop(),
      onSelectPc: (pc) async {
        Navigator.of(ctx).pop();
        if (pc.id != currentPc?.id) {
          await onSelectPc(pc);
        }
      },
      onManagePcs: () {
        Navigator.of(ctx).pop();
        onManagePcs();
      },
    ),
  );
}

/// Modal bottom sheet content listing paired PCs with live reachability status
/// badges, inline Wake-on-LAN actions, and active PC switching.
class PcSwitcherModal extends StatefulWidget {
  final List<SavedPc> savedPcs;
  final SavedPc? currentPc;
  final VoidCallback onClose;
  final Future<void> Function(SavedPc pc) onSelectPc;
  final VoidCallback onManagePcs;
  final PcReachabilityController? reachabilityController;
  final Future<void> Function(SavedPc pc)? onWakePc;
  final Future<void> Function(SavedPc updatedPc)? onPcUpdated;

  const PcSwitcherModal({
    super.key,
    required this.savedPcs,
    required this.currentPc,
    required this.onClose,
    required this.onSelectPc,
    required this.onManagePcs,
    this.reachabilityController,
    this.onWakePc,
    this.onPcUpdated,
  });

  @override
  State<PcSwitcherModal> createState() => _PcSwitcherModalState();
}

class _PcSwitcherModalState extends State<PcSwitcherModal> {
  late List<SavedPc> _pcs;

  PcReachabilityController? get _reachability =>
      widget.reachabilityController ?? tryResolvePcReachabilityController();

  @override
  void initState() {
    super.initState();
    _pcs = List<SavedPc>.from(widget.savedPcs);
    unawaited(_reachability?.refresh(_pcs));
  }

  @override
  void didUpdateWidget(covariant PcSwitcherModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.savedPcs != widget.savedPcs) {
      _pcs = List<SavedPc>.from(widget.savedPcs);
    }
  }

  void _replacePc(SavedPc updatedPc) {
    if (!mounted) return;
    setState(() {
      _pcs = [
        for (final item in _pcs) item.id == updatedPc.id ? updatedPc : item,
      ];
    });
    unawaited(widget.onPcUpdated?.call(updatedPc));
  }

  Future<void> _handleWake(SavedPc pc) async {
    if (widget.onWakePc != null) {
      await widget.onWakePc!(pc);
      return;
    }
    await wakePcWithFeedback(
      context: context,
      pc: pc,
      reachabilityController: _reachability,
    );
  }

  Future<void> _handleConfigureWol(SavedPc pc) async {
    await configureAndOptionallyWakePc(
      context: context,
      pc: pc,
      reachabilityController: _reachability,
      onPcUpdated: _replacePc,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final reachability = _reachability;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AccessibleSectionHeader.sheet(
              leading: Icon(
                Icons.computer,
                color: primary,
                size: 22,
              ),
              title: tr('Computadores Pareados'),
              trailing: AccessibleIconButton(
                icon: const Icon(Icons.close, size: 20),
                tooltip: tr('Fechar'),
                onPressed: widget.onClose,
              ),
            ),
            const SizedBox(height: 12),
            for (final pc in _pcs) ...[
              Watch((context) {
                final isCurrent = pc.id == widget.currentPc?.id;
                final isLegacy = !kIsWeb && !pc.hasPinnedControl;
                final status = reachability?.statusFor(pc);
                final isWaking = status == PcReachabilityStatus.waking;
                final canWakeOrConfigure =
                    !isLegacy && status == PcReachabilityStatus.offline;

                Widget? trailingAction;
                if (isWaking) {
                  trailingAction = Semantics(
                    label: tr('Acordando...'),
                    child: SizedBox(
                      key: ValueKey('pc-switcher-waking-${pc.id}'),
                      width: 24,
                      height: 24,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: primary,
                        ),
                      ),
                    ),
                  );
                } else if (canWakeOrConfigure && pc.hasWakeOnLan) {
                  trailingAction = AccessibleIconButton(
                    key: ValueKey('pc-switcher-wake-${pc.id}'),
                    icon: Icon(
                      Icons.power_settings_new,
                      size: 20,
                      color: primary,
                    ),
                    tooltip: tr('Acordar'),
                    onPressed: () => _handleWake(pc),
                  );
                } else if (canWakeOrConfigure && !pc.hasWakeOnLan) {
                  trailingAction = AccessibleIconButton(
                    key: ValueKey('pc-switcher-config-wol-${pc.id}'),
                    icon: Icon(
                      Icons.settings_power,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    tooltip: tr('Configurar WoL'),
                    onPressed: () => _handleConfigureWol(pc),
                  );
                }

                Widget? trailing;
                if (isCurrent || trailingAction != null) {
                  trailing = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isCurrent)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: primary.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            tr('Ativo'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: primary,
                            ),
                          ),
                        ),
                      if (isCurrent && trailingAction != null)
                        const SizedBox(width: 4),
                      if (trailingAction != null) trailingAction,
                    ],
                  );
                }

                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    isCurrent
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: isCurrent
                        ? primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        pc.name,
                        style: TextStyle(
                          fontWeight:
                              isCurrent ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      if (status != null)
                        PcReachabilityBadge(
                          key: ValueKey('pc-switcher-status-${pc.id}'),
                          status: status,
                          compact: true,
                        ),
                    ],
                  ),
                  subtitle: Text(
                    '${pc.ip}:${pc.port}${pc.lastConnectedAt != null ? tr(' · Visto às {v}:{v2}', {'v': pc.lastConnectedAt!.hour.toString().padLeft(2, '0'), 'v2': pc.lastConnectedAt!.minute.toString().padLeft(2, '0')}) : ''}',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  trailing: trailing,
                  onTap: () => widget.onSelectPc(pc),
                );
              }),
              const Divider(height: 1),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: widget.onManagePcs,
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: Text(tr('Gerenciar PCs e Novo Pareamento')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
