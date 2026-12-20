import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:material_ui/material_ui.dart';

import '../home/friendly_pc_error.dart';
import 'lid_policy_section.dart';
import 'power_action_confirmation.dart';
import 'power_action_grid.dart';
import 'power_card_colors.dart';
import 'wake_on_lan_flow.dart';
import 'wake_on_lan_section.dart';

/// Card interativo para controle seguro de energia, sessão e Wake-on-LAN (Onda v0.6 - W0/W1).
class PowerControlCard extends StatefulWidget {
  final CommandClient? client;
  final SavedPc? targetPc;
  final String? targetPcName;
  final String? savedMacAddress;
  final VoidCallback? onOpenDockMode;
  final ValueChanged<WakeOnLanConfig>? onWakeConfigSaved;
  final WakePacketSender? wolSender;
  final WakeConnectionProbe? wolProbe;
  final Future<String?> Function()? localIpProvider;
  final int wolMaxAttempts;
  final Duration wolPollInterval;
  final BiometricGuardService? guardService;

  const PowerControlCard({
    super.key,
    this.client,
    this.targetPc,
    this.targetPcName,
    this.savedMacAddress,
    this.onOpenDockMode,
    this.onWakeConfigSaved,
    this.wolSender,
    this.wolProbe,
    this.localIpProvider,
    this.wolMaxAttempts = WakeOnLanService.defaultMaxAttempts,
    this.wolPollInterval = WakeOnLanService.defaultPollInterval,
    this.guardService,
  });

  @override
  State<PowerControlCard> createState() => PowerControlCardState();
}

class PowerControlCardState extends State<PowerControlCard> {
  bool _isProcessing = false;
  int _wakeGeneration = 0;

  LidPowerPolicyStatus? _lidStatus;
  bool _lidLoading = false;
  String? _lidFetchError;
  bool _isLidUpdating = false;
  int _lidGeneration = 0;

  WakeOnLanConfig? _localSavedConfig;
  WakeUiState _wakeState = const WakeUiState();

  static const Color cardBackground = PowerCardColors.cardBackground;
  static const Color buttonBg = PowerCardColors.buttonBg;

  static Color accentOf(BuildContext context) => PowerCardColors.accentOf(context);
  static Color successOf(BuildContext context) => PowerCardColors.successOf(context);
  static Color warningOf(BuildContext context) => PowerCardColors.warningOf(context);
  static Color errorOf(BuildContext context) => PowerCardColors.errorOf(context);

  Color get amethystAccent => accentOf(context);
  Color get successGreen => successOf(context);
  Color get warningAmber => warningOf(context);
  Color get errorRed => errorOf(context);

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

  String get _effectivePcName =>
      widget.targetPc?.name ?? widget.targetPcName ?? tr('PC selecionado');

  WakeOnLanConfig? get _effectiveWolConfig => resolveEffectiveWolConfig(
    localSavedConfig: _localSavedConfig,
    targetPc: widget.targetPc,
    savedMacAddress: widget.savedMacAddress,
  );

  @override
  void initState() {
    super.initState();
    _loadLidPolicyStatus();
  }

  @override
  void didUpdateWidget(covariant PowerControlCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final targetChanged =
        widget.targetPc?.id != oldWidget.targetPc?.id ||
        widget.targetPcName != oldWidget.targetPcName;
    final clientChanged = widget.client != oldWidget.client;
    if (targetChanged || clientChanged) {
      // Troca de PC-alvo ou reconexão cancela verificação em andamento e limpa estado anterior.
      _wakeGeneration++;
      _localSavedConfig = null;
      _wakeState = const WakeUiState();

      _lidGeneration++;
      _lidStatus = null;
      _lidFetchError = null;
      _lidLoading = false;
      _isLidUpdating = false;
      _loadLidPolicyStatus();
    } else if (widget.targetPc?.wolConfig != oldWidget.targetPc?.wolConfig &&
        widget.targetPc?.wolConfig != null) {
      _localSavedConfig = null;
    }
  }

  @override
  void dispose() {
    _wakeGeneration++;
    _lidGeneration++;
    super.dispose();
  }

  void _showFeedback(String message, {required bool isSuccess}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isSuccess ? const Color(0xFF2E7D32) : Colors.redAccent,
      ),
    );
  }

  Future<void> _loadLidPolicyStatus() async {
    final client = widget.client;
    if (client == null) {
      if (mounted) {
        setState(() {
          _lidStatus = null;
          _lidLoading = false;
          _lidFetchError = null;
        });
      }
      return;
    }

    final generation = ++_lidGeneration;
    if (mounted) {
      setState(() {
        _lidLoading = true;
        _lidFetchError = null;
      });
    }

    try {
      final status = await client.getLidPolicyStatus();
      if (!mounted || generation != _lidGeneration) return;
      setState(() {
        _lidStatus = status;
        _lidLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _lidGeneration) return;
      setState(() {
        _lidStatus = null;
        _lidLoading = false;
        _lidFetchError = tr(
          'Não foi possível consultar a política da tampa: {e}',
          {'e': friendlyPcError(e)},
        );
      });
    }
  }

  Future<void> _executePowerCommand({
    required String action,
    required String Function(PowerActionResult result) successMessage,
    required String Function(Object error) errorMessage,
  }) async {
    final client = widget.client;
    if (client == null || !mounted) return;

    setState(() => _isProcessing = true);
    try {
      final result = await client.executePowerAction(action: action, confirmed: true);
      _showFeedback(
        result.success
            ? successMessage(result)
            : tr('Falha: {status}', {'status': result.errorMessage ?? result.status}),
        isSuccess: result.success,
      );
    } catch (e) {
      _showFeedback(errorMessage(e), isSuccess: false);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handlePowerAction(String action, String actionName) async {
    final authorized = await confirmHostPowerAction(
      context: context,
      guard: _guard,
      pcName: _effectivePcName,
      action: action,
      actionName: actionName,
      canExecute: widget.client != null,
    );
    if (!authorized || !mounted) return;

    await _executePowerCommand(
      action: action,
      successMessage: (_) =>
          tr('Ação "{actionName}" executada com sucesso!', {'actionName': actionName}),
      errorMessage: (e) =>
          tr('Erro ao executar ação: {error}', {'error': friendlyPcError(e)}),
    );
  }

  Future<void> _handleDisplayOff() async {
    final authorized = await confirmDisplayOffAction(
      context: context,
      guard: _guard,
      pcName: _effectivePcName,
      canExecute: widget.client != null,
    );
    if (!authorized || !mounted) return;

    await _executePowerCommand(
      action: 'display_off',
      successMessage: (result) =>
          result.message ?? tr('Comando para desligar a tela enviado.'),
      errorMessage: (e) =>
          tr('Não foi possível desligar a tela: {error}', {'error': friendlyPcError(e)}),
    );
  }

  Future<void> _handleLidPolicyToggle(bool targetKeepAwake) async {
    final client = widget.client;
    final current = _lidStatus;
    if (client == null || current == null || !current.canModify) return;

    final authorized = await confirmLidPolicyAction(
      context: context,
      guard: _guard,
      pcName: _effectivePcName,
      targetKeepAwake: targetKeepAwake,
      prevLabel: current.previousAcActionLabel ?? tr('política anterior'),
    );
    if (!authorized || !mounted) return;

    final generation = _lidGeneration;
    setState(() => _isLidUpdating = true);
    try {
      final updated = await client.setLidPolicy(
        keepAwakeOnAc: targetKeepAwake,
        confirmed: true,
      );
      if (!mounted || generation != _lidGeneration) return;
      setState(() {
        _lidStatus = updated;
        _isLidUpdating = false;
      });
      _showFeedback(
        updated.hasError
            ? (updated.errorMessage ?? tr('Falha ao atualizar política da tampa.'))
            : updated.keepAwakeOnAc
                ? tr('Tampa configurada para "Não fazer nada" na tomada.')
                : tr('Política anterior da tampa restaurada na tomada.'),
        isSuccess: !updated.hasError,
      );
    } catch (e) {
      if (!mounted || generation != _lidGeneration) return;
      setState(() => _isLidUpdating = false);
      _showFeedback(
        tr('Não foi possível alterar a política da tampa: {error}', {
          'error': friendlyPcError(e),
        }),
        isSuccess: false,
      );
    }
  }

  Future<void> _handleWakeOnLan() async {
    final config = _effectiveWolConfig;
    if (config == null || !config.isConfigured) {
      await _openWakeConfigDialog(sendAfterSave: true);
      return;
    }
    await _sendWolAndVerify(config);
  }

  /// Abre o modal de configuração do Wake-on-LAN (usado por atalho `wol_setup` e botões do card).
  Future<void> openWakeConfigDialog({bool sendAfterSave = false}) =>
      _openWakeConfigDialog(sendAfterSave: sendAfterSave);

  Future<void> _openWakeConfigDialog({required bool sendAfterSave}) async {
    final result = await inspectAndShowWakeConfigDialog(
      context: context,
      client: widget.client,
      pcName: _effectivePcName,
      existingConfig: _effectiveWolConfig,
      targetPcIp: widget.targetPc?.ip,
      sendAfterSave: sendAfterSave,
    );
    if (result == null || !mounted) return;

    await persistWakeOnLanConfig(targetPc: widget.targetPc, config: result.config);
    if (mounted) setState(() => _localSavedConfig = result.config);
    widget.onWakeConfigSaved?.call(result.config);
    if (result.wakeNow && mounted) await _sendWolAndVerify(result.config);
  }

  void _cancelActiveWake() {
    _wakeGeneration++;
    if (mounted) setState(() => _wakeState = const WakeUiState());
  }

  Future<void> _sendWolAndVerify(WakeOnLanConfig config) async {
    final generation = ++_wakeGeneration;
    final nextState = await runWakeAndVerify(
      pcName: _effectivePcName,
      config: config,
      client: widget.client,
      targetPc: widget.targetPc,
      wolSender: widget.wolSender,
      wolProbe: widget.wolProbe,
      localIpProvider: widget.localIpProvider,
      wolMaxAttempts: widget.wolMaxAttempts,
      wolPollInterval: widget.wolPollInterval,
      isCancelled: () => !mounted || generation != _wakeGeneration,
      onStateUpdate: (state) => setState(() => _wakeState = state),
    );
    if (nextState != null && mounted && generation == _wakeGeneration) {
      setState(() => _wakeState = nextState);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: cardBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: amethystAccent.withValues(alpha: 0.2)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PowerCardHeader(),
            const SizedBox(height: 12),
            WakeConfigSummaryCard(
              config: _effectiveWolConfig,
              effectivePcName: _effectivePcName,
              isDisabled: _isProcessing || _wakeState.isActive,
              onConfigure: () => _openWakeConfigDialog(sendAfterSave: false),
            ),
            const SizedBox(height: 12),
            PowerActionGrid(
              isProcessing: _isProcessing,
              isLidUpdating: _isLidUpdating,
              isWakeActive: _wakeState.isActive,
              onPowerAction: _handlePowerAction,
              onDisplayOff: _handleDisplayOff,
              onWakeOnLan: _handleWakeOnLan,
              onOpenDockMode: widget.onOpenDockMode,
            ),
            LidPolicySection(
              isConnected: widget.client != null,
              status: _lidStatus,
              isLoading: _lidLoading,
              fetchError: _lidFetchError,
              isProcessing: _isProcessing,
              isUpdating: _isLidUpdating,
              onRetryLoad: _loadLidPolicyStatus,
              onToggle: _handleLidPolicyToggle,
            ),
            WakeStatusBanner(
              status: _wakeState.status,
              attempt: _wakeState.attempt,
              maxAttempts: _wakeState.maxAttempts,
              summary: _wakeState.summary,
              steps: _wakeState.steps,
              isProcessing: _isProcessing,
              onCancel: _cancelActiveWake,
              onRetry: _handleWakeOnLan,
            ),
          ],
        ),
      ),
    );
  }
}
