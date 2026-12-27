import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/pc_store.dart';
import '../dock/dock_dashboard_page.dart';
import '../power/power_control_card.dart';
import '../remote_input/presenter_page.dart';
import '../remote_input/remote_input_card.dart';
import '../remote_input/trackpad_page.dart';
import '../services/biometric_guard_service.dart';
import '../services/signalr_service.dart';
import 'local_quick_command_bar.dart';
import 'pc_overview_controller.dart';

export '../power/power_control_card.dart' show PowerControlCardState;

/// Section header shared across operational groups on [ActionsPage].
class ActionsSectionHeader extends StatelessWidget {
  const ActionsSectionHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          title.toUpperCase(),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Quick controls operational section for [ActionsPage], grouping quick
/// commands, power controls, and remote input cards.
class ActionsQuickControlsSection extends StatelessWidget {
  const ActionsQuickControlsSection({
    super.key,
    required this.controller,
    required this.targetPc,
    required this.activePc,
    required this.signalR,
    required this.powerCardKey,
    this.guardService,
  });

  final PcOverviewController controller;
  final SavedPc? targetPc;
  final SavedPc? activePc;
  final SignalRService? signalR;
  final GlobalKey<PowerControlCardState> powerCardKey;
  final BiometricGuardService? guardService;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ActionsSectionHeader(
          key: const Key('actions_section_quick_controls'),
          title: tr('Controles rápidos'),
        ),
        const SizedBox(height: 8),
        LocalQuickCommandBar(
          targetPcName: targetPc?.name ?? tr('Nenhum PC selecionado'),
          onTriggerAction: controller.executeConfirmedQuickCommand,
        ),
        const SizedBox(height: 12),
        PowerControlCard(
          key: powerCardKey,
          client: controller.targetClient,
          targetPc: targetPc,
          targetPcName: targetPc?.name,
          savedMacAddress: targetPc?.wolConfig?.macAddress,
          guardService: guardService,
          onWakeConfigSaved: (_) => controller.loadPc(),
          onOpenDockMode: () {
            final hasTargetClient = controller.targetClient != null;
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => DockDashboardPage(
                  initialStats: signalR?.systemStats.value,
                  signalRService: signalR,
                  pcName: targetPc?.name ?? activePc?.name ?? 'Command PC',
                  onLockPc: hasTargetClient ? controller.lockTargetPc : null,
                  onCaptureScreen: hasTargetClient
                      ? () => controller.captureScreenshot(rethrowOnError: true)
                      : null,
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        RemoteInputCard(
          client: controller.targetClient,
          targetPc: targetPc,
          onOpenTrackpad: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => TrackpadPage(
                  client: controller.targetClient,
                  initialPc: targetPc,
                  availablePcs: controller.activityPcs,
                  clientForPc: controller.clientForPc,
                ),
              ),
            );
          },
          onOpenPresenter: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PresenterPage(
                  client: controller.targetClient,
                  initialPc: targetPc,
                  availablePcs: controller.activityPcs,
                  clientForPc: controller.clientForPc,
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
