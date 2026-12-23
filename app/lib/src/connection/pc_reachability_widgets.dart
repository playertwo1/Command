import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_reachability_controller.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/power/wake_on_lan_flow.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:material_ui/material_ui.dart';

/// Safely resolves [PcReachabilityController] from [Injector], returning null
/// in isolated widget tests where it is not registered.
PcReachabilityController? tryResolvePcReachabilityController() {
  try {
    return Injector.get<PcReachabilityController>();
  } catch (_) {
    return null;
  }
}

/// Localized label for a [PcReachabilityStatus].
String pcReachabilityLabel(PcReachabilityStatus status) => switch (status) {
  PcReachabilityStatus.online => tr('Online'),
  PcReachabilityStatus.offline => tr('Offline'),
  PcReachabilityStatus.revoked => tr('Revogado'),
  PcReachabilityStatus.checking => tr('Verificando'),
  PcReachabilityStatus.waking => tr('Acordando...'),
};

/// Compact semantic badge displaying live reachability status for a paired PC.
class PcReachabilityBadge extends StatelessWidget {
  const PcReachabilityBadge({
    super.key,
    required this.status,
    this.compact = false,
  });

  final PcReachabilityStatus status;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final label = pcReachabilityLabel(status);
    final padding = EdgeInsets.symmetric(
      horizontal: compact ? 6 : 8,
      vertical: compact ? 2 : 3,
    );

    return switch (status) {
      PcReachabilityStatus.online => AccessibleBadge(
        label: label,
        tintColor: colors.success,
        leadingIcon: Icons.check_circle,
        leadingIconSize: compact ? 12 : 13,
        padding: padding,
      ),
      PcReachabilityStatus.revoked => AccessibleBadge(
        label: label,
        tintColor: colors.danger,
        leadingDot: true,
        padding: padding,
      ),
      PcReachabilityStatus.offline => AccessibleBadge(
        label: label,
        tintColor: colors.danger,
        leadingDot: true,
        padding: padding,
      ),
      PcReachabilityStatus.checking => AccessibleBadge(
        label: label,
        tintColor: scheme.onSurfaceVariant,
        showSpinner: true,
        spinnerSize: compact ? 10 : 12,
        padding: padding,
      ),
      PcReachabilityStatus.waking => AccessibleBadge(
        label: label,
        tintColor: scheme.primary,
        usePrimaryToken: true,
        showSpinner: true,
        spinnerSize: compact ? 10 : 12,
        padding: padding,
      ),
    };
  }
}

/// Opens [inspectAndShowWakeConfigDialog] for [pc], persists the config via
/// [PcStore.setWakeOnLanConfig], notifies [onPcUpdated], and optionally starts
/// [PcReachabilityController.wakePc] if the user chose to wake immediately.
Future<SavedPc?> configureAndOptionallyWakePc({
  required BuildContext context,
  required SavedPc pc,
  PcReachabilityController? reachabilityController,
  FutureOr<void> Function(SavedPc updatedPc)? onPcUpdated,
  bool sendAfterSave = true,
}) async {
  final dialogResult = await inspectAndShowWakeConfigDialog(
    context: context,
    client: null,
    pcName: pc.name,
    existingConfig: pc.wolConfig,
    targetPcIp: pc.ip,
    sendAfterSave: sendAfterSave,
  );
  if (dialogResult == null) return null;

  await persistWakeOnLanConfig(
    targetPc: pc,
    config: dialogResult.config,
  );
  final updatedPc = pc.copyWith(wolConfig: dialogResult.config);
  await onPcUpdated?.call(updatedPc);

  if (dialogResult.wakeNow && context.mounted) {
    final controller =
        reachabilityController ?? tryResolvePcReachabilityController();
    if (controller != null) {
      unawaited(_wakeAndShowFeedback(context, controller, updatedPc));
    }
  }
  return updatedPc;
}

/// Triggers [PcReachabilityController.wakePc] and shows a localized SnackBar
/// summary when the wake cycle finishes (if [context] is still mounted).
Future<WakeUiState?> wakePcWithFeedback({
  required BuildContext context,
  required SavedPc pc,
  PcReachabilityController? reachabilityController,
}) async {
  final controller =
      reachabilityController ?? tryResolvePcReachabilityController();
  if (controller == null) return null;
  return _wakeAndShowFeedback(context, controller, pc);
}

Future<WakeUiState?> _wakeAndShowFeedback(
  BuildContext context,
  PcReachabilityController controller,
  SavedPc pc,
) async {
  final result = await controller.wakePc(pc);
  if (result == null || !context.mounted) return result;
  final summary = result.summary;
  if (summary != null && summary.isNotEmpty) {
    final colors = CommandColors.of(context);
    final isSuccess = result.status == WakeVerificationStatus.confirmed;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          summary,
          style: TextStyle(
            color: isSuccess ? colors.onSuccess : colors.onDanger,
          ),
        ),
        backgroundColor: isSuccess ? colors.success : colors.danger,
      ),
    );
  }
  return result;
}
