import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:material_ui/material_ui.dart';
import '../home/friendly_pc_error.dart';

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
  WakeVerificationStatus _wakeStatus = WakeVerificationStatus.idle;
  int _wakeAttempt = 0;
  int _wakeMaxAttempts = WakeOnLanService.defaultMaxAttempts;
  String? _wakeSummary;
  List<String> _wakeSteps = const [];

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

  String get _effectivePcName =>
      widget.targetPc?.name ?? widget.targetPcName ?? tr('PC selecionado');

  WakeOnLanConfig? get _effectiveWolConfig {
    if (_localSavedConfig != null && _localSavedConfig!.isConfigured) {
      return _localSavedConfig;
    }
    final fromPc = widget.targetPc?.wolConfig;
    if (fromPc != null && fromPc.isConfigured) {
      return fromPc;
    }
    final legacyMac = widget.savedMacAddress?.trim();
    if (legacyMac != null && legacyMac.isNotEmpty) {
      return WakeOnLanConfig(
        macAddress: legacyMac,
        expectedLocalIp: widget.targetPc?.ip,
      );
    }
    return null;
  }

  bool get _isWakeActive =>
      _wakeStatus == WakeVerificationStatus.sending ||
      _wakeStatus == WakeVerificationStatus.sentWaiting;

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
      _wakeStatus = WakeVerificationStatus.idle;
      _wakeAttempt = 0;
      _wakeSummary = null;
      _wakeSteps = const [];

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
        _lidFetchError = tr('Não foi possível consultar a política da tampa: {e}', {'e': friendlyPcError(e)});
      });
    }
  }

  Future<void> _handlePowerAction(String action, String actionName) async {
    final endsSession = action == 'shutdown' || action == 'restart';
    final pcName = _effectivePcName;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final colors = CommandColors.of(ctx);
        return AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            endsSession ? actionName : tr('Confirmar Controle de Sessão'),
            style: TextStyle(color: colors.foreground, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('PC-alvo: {pcName}\nDeseja realmente executar "{actionName}"?', {'pcName': pcName, 'actionName': actionName}),
                style: TextStyle(
                  color: scheme.primary,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                endsSession
                    ? tr('A sessão será encerrada. A conexão com este PC cai e o trabalho não salvo pode ser perdido.')
                    : tr('Atenção: Ao bloquear ou suspender o PC, a captura de tela ficará indisponível até o desbloqueio local.'),
                style: TextStyle(color: colors.muted, fontSize: 13, height: 1.3),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Cancelar'), style: TextStyle(color: colors.muted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                endsSession
                    ? (action == 'restart' ? tr('Reiniciar agora') : tr('Desligar agora'))
                    : tr('Confirmar Agora'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true && widget.client != null && mounted) {
      final authorized = await _guard.confirmCriticalAction(
        context,
        actionTitle: actionName,
      );
      if (!authorized || !mounted) return;

      setState(() => _isProcessing = true);
      try {
        final result = await widget.client!.executePowerAction(
          action: action,
          confirmed: true,
        );

        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                result.success
                    ? tr('Ação "{actionName}" executada com sucesso!', {'actionName': actionName})
                    : tr('Falha: {status}', {'status': result.errorMessage ?? result.status}),
                style: TextStyle(color: result.success ? colors.onSuccess : colors.onDanger),
              ),
              backgroundColor: result.success ? colors.success : colors.danger,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr('Erro ao executar ação: {error}', {'error': friendlyPcError(e)}),
                style: TextStyle(color: colors.onDanger),
              ),
              backgroundColor: colors.danger,
            ),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _isProcessing = false);
        }
      }
    }
  }

  Future<void> _handleDisplayOff() async {
    final pcName = _effectivePcName;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final colors = CommandColors.of(ctx);
        return AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            tr('Desligar tela do PC'),
            style: TextStyle(color: colors.foreground, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('PC-alvo: {pcName}', {'pcName': pcName}),
                style: TextStyle(
                  color: scheme.primary,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                tr('Apaga as telas conectadas a este PC sem bloquear a sessão, suspender ou desligar. O Command e as tarefas em execução continuam ativos.'),
                style: TextStyle(color: colors.muted, fontSize: 13, height: 1.3),
              ),
              const SizedBox(height: 8),
              Text(
                tr('Aviso: mexer no mouse ou teclado pode acender a tela novamente, e nem todos os monitores confirmam o estado físico.'),
                style: TextStyle(color: colors.warning, fontSize: 12, height: 1.3),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Cancelar'), style: TextStyle(color: colors.muted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                tr('Desligar tela'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true && widget.client != null && mounted) {
      final authorized = await _guard.confirmCriticalAction(
        context,
        actionTitle: tr('Desligar tela do PC'),
      );
      if (!authorized || !mounted) return;

      setState(() => _isProcessing = true);
      try {
        final result = await widget.client!.executePowerAction(
          action: 'display_off',
          confirmed: true,
        );

        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                result.success
                    ? (result.message ?? tr('Comando para desligar a tela enviado.'))
                    : tr('Falha: {status}', {'status': result.errorMessage ?? result.status}),
                style: TextStyle(color: result.success ? colors.onSuccess : colors.onDanger),
              ),
              backgroundColor: result.success ? colors.success : colors.danger,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr('Não foi possível desligar a tela: {error}', {'error': friendlyPcError(e)}),
                style: TextStyle(color: colors.onDanger),
              ),
              backgroundColor: colors.danger,
            ),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _isProcessing = false);
        }
      }
    }
  }

  Future<void> _handleLidPolicyToggle(bool targetKeepAwake) async {
    final client = widget.client;
    final current = _lidStatus;
    if (client == null || current == null || !current.canModify) return;

    final pcName = _effectivePcName;
    final prevLabel = current.previousAcActionLabel ?? tr('política anterior');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final colors = CommandColors.of(ctx);
        return AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            targetKeepAwake
                ? tr('Manter PC ligado com a tampa fechada')
                : tr('Restaurar política da tampa'),
            style: TextStyle(color: colors.foreground, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('PC-alvo: {pcName}', {'pcName': pcName}),
                style: TextStyle(
                  color: scheme.primary,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                targetKeepAwake
                    ? tr('Configura "Não fazer nada" ao fechar a tampa somente na tomada, no plano de energia ativo. A configuração na bateria não será alterada.')
                    : tr('Restaura a política anterior na tomada ({prevLabel}) sem alterar a configuração na bateria.', {'prevLabel': prevLabel}),
                style: TextStyle(color: colors.muted, fontSize: 13, height: 1.3),
              ),
              if (targetKeepAwake) ...[
                const SizedBox(height: 8),
                Text(
                  tr('Aviso: não guarde o notebook ligado em bolsa ou mochila fechada (risco de superaquecimento).'),
                  style: TextStyle(color: colors.warning, fontSize: 12, height: 1.3),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Cancelar'), style: TextStyle(color: colors.muted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                targetKeepAwake ? tr('Ativar na tomada') : tr('Restaurar agora'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    final authorized = await _guard.confirmCriticalAction(
      context,
      actionTitle: targetKeepAwake
          ? tr('Manter PC ligado com a tampa fechada')
          : tr('Restaurar política da tampa'),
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
      final colors = CommandColors.of(context);
      if (updated.hasError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              updated.errorMessage ?? tr('Falha ao atualizar política da tampa.'),
              style: TextStyle(color: colors.onDanger),
            ),
            backgroundColor: colors.danger,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              updated.keepAwakeOnAc
                  ? tr('Tampa configurada para "Não fazer nada" na tomada.')
                  : tr('Política anterior da tampa restaurada na tomada.'),
              style: TextStyle(color: colors.onSuccess),
            ),
            backgroundColor: colors.success,
          ),
        );
      }
    } catch (e) {
      if (!mounted || generation != _lidGeneration) return;
      setState(() => _isLidUpdating = false);
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Não foi possível alterar a política da tampa: {error}', {'error': friendlyPcError(e)}),
            style: TextStyle(color: colors.onDanger),
          ),
          backgroundColor: colors.danger,
        ),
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
    final pcName = _effectivePcName;
    final existing = _effectiveWolConfig;

    NetworkWakeInfo? inspectedInfo;
    String? inspectError;
    if (widget.client != null) {
      try {
        inspectedInfo = await widget.client!.getWakeInfo();
      } catch (_) {
        inspectError =
            tr('PC offline ou inacessível agora. Informe manualmente o MAC salvo da placa de rede deste PC.');
      }
    }

    if (!mounted) return;

    final initialMac = (existing?.macAddress.isNotEmpty == true)
        ? existing!.macAddress
        : (inspectedInfo?.macAddress ?? '');
    final initialBroadcast = (existing?.broadcastIp.isNotEmpty == true)
        ? existing!.broadcastIp
        : (inspectedInfo?.broadcastIp.isNotEmpty == true
            ? inspectedInfo!.broadcastIp
            : '255.255.255.255');
    final initialPort = existing?.wolPort ?? inspectedInfo?.wolPort ?? 9;

    final result = await showDialog<({WakeOnLanConfig config, bool wakeNow})>(
      context: context,
      builder: (_) => _WakeConfigDialog(
        pcName: pcName,
        initialMac: initialMac,
        initialBroadcast: initialBroadcast,
        initialPort: initialPort,
        inspectedInfo: inspectedInfo,
        inspectError: inspectError,
        sendAfterSave: sendAfterSave,
        validateInputs: ({
          required String macText,
          required String broadcastText,
          required String portText,
        }) =>
            _validateConfigInputs(
              macText: macText,
              broadcastText: broadcastText,
              portText: portText,
              info: inspectedInfo,
            ),
      ),
    );

    if (result == null || !mounted) return;

    await _persistWakeConfig(result.config);
    if (result.wakeNow && mounted) {
      await _sendWolAndVerify(result.config);
    }
  }

  ({WakeOnLanConfig? config, String? error}) _validateConfigInputs({
    required String macText,
    required String broadcastText,
    required String portText,
    NetworkWakeInfo? info,
  }) {
    final trimmedMac = macText.trim();
    if (!WakeOnLanService.isValidMacAddress(trimmedMac)) {
      return (
        config: null,
        error: tr('MAC inválido. Use 6 octetos hexadecimais válidos (ex.: 02:1A:2B:3C:4D:5E).'),
      );
    }

    final port = int.tryParse(portText.trim());
    if (port == null || port < 1 || port > 65535) {
      return (config: null, error: tr('Porta UDP inválida (use 1 a 65535, padrão 9).'));
    }

    final broadcast = broadcastText.trim().isEmpty
        ? '255.255.255.255'
        : broadcastText.trim();

    return (
      config: WakeOnLanConfig(
        macAddress: WakeOnLanService.normalizeMacAddress(trimmedMac),
        broadcastIp: broadcast,
        wolPort: port,
        interfaceName: info?.interfaceName.isNotEmpty == true
            ? info!.interfaceName
            : _effectiveWolConfig?.interfaceName,
        interfaceType: info?.interfaceType.isNotEmpty == true
            ? info!.interfaceType
            : _effectiveWolConfig?.interfaceType,
        expectedLocalIp: info?.localIp.isNotEmpty == true
            ? info!.localIp
            : (widget.targetPc?.ip.isNotEmpty == true
                ? widget.targetPc!.ip
                : _effectiveWolConfig?.expectedLocalIp),
        confirmedAt: DateTime.now(),
      ),
      error: null,
    );
  }

  Future<void> _persistWakeConfig(WakeOnLanConfig config) async {
    if (widget.targetPc != null) {
      try {
        await PcStore.setWakeOnLanConfig(widget.targetPc!.id, config);
      } catch (_) {
        // Testes de widget podem rodar sem SharedPreferences configurado
      }
    }
    if (mounted) {
      setState(() => _localSavedConfig = config);
    }
    widget.onWakeConfigSaved?.call(config);
  }

  Future<bool> _defaultPingProbe() async {
    final client = widget.client;
    if (client == null) return false;
    try {
      await client.ping();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _cancelActiveWake() {
    _wakeGeneration++;
    if (mounted) {
      setState(() {
        _wakeStatus = WakeVerificationStatus.idle;
        _wakeAttempt = 0;
        _wakeSummary = null;
        _wakeSteps = const [];
      });
    }
  }

  Future<void> _sendWolAndVerify(WakeOnLanConfig config) async {
    final generation = ++_wakeGeneration;
    final pcName = _effectivePcName;

    String? currentClientIp;
    if (widget.localIpProvider != null) {
      try {
        currentClientIp = await widget.localIpProvider!();
      } catch (_) {}
    } else if (widget.wolSender == null) {
      currentClientIp = await WakeOnLanService.detectLocalIpv4();
    }

    if (!mounted || generation != _wakeGeneration) return;

    final probe = widget.wolProbe ??
        (widget.client != null ? _defaultPingProbe : null);

    setState(() {
      _wakeStatus = WakeVerificationStatus.sending;
      _wakeAttempt = 0;
      _wakeMaxAttempts = widget.wolMaxAttempts;
      _wakeSummary = tr('Enviando pedido Wake-on-LAN para {pcName}...', {'pcName': pcName});
      _wakeSteps = const [];
    });

    final result = await WakeOnLanService.wakeAndVerify(
      targetName: pcName,
      macAddress: config.macAddress,
      broadcastIp: config.broadcastIp,
      port: config.wolPort,
      targetIp: config.expectedLocalIp ?? widget.targetPc?.ip,
      interfaceType: config.interfaceType,
      currentClientIp: currentClientIp,
      sender: widget.wolSender,
      probeConnection: probe,
      maxAttempts: widget.wolMaxAttempts,
      pollInterval: widget.wolPollInterval,
      isCancelled: () => !mounted || generation != _wakeGeneration,
      onStatusChanged: (status, attempt, maxAttempts, message) {
        if (!mounted || generation != _wakeGeneration) return;
        setState(() {
          _wakeStatus = status;
          _wakeAttempt = attempt;
          _wakeMaxAttempts = maxAttempts;
          _wakeSummary = message;
        });
      },
    );

    if (!mounted || generation != _wakeGeneration || result.cancelled) return;

    setState(() {
      _wakeStatus = result.status;
      _wakeAttempt = result.attemptsUsed;
      _wakeMaxAttempts = result.maxAttempts;
      _wakeSummary = result.summary;
      _wakeSteps = result.troubleshootingSteps;
    });
  }

  Widget _buildWakeConfigSummary() {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final config = _effectiveWolConfig;
    final configured = config != null && config.isConfigured;
    final ifaceSuffix = (config?.interfaceType != null &&
            config!.interfaceType!.isNotEmpty &&
            config.interfaceType != 'unknown')
        ? ' · ${config.interfaceType!.toUpperCase()}'
        : '';

    return Container(
      key: const ValueKey('wol-config-summary'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: configured
            ? colors.elevated
            : colors.danger.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: configured
              ? colors.success.withValues(alpha: 0.35)
              : colors.danger.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                configured ? Icons.verified_outlined : Icons.warning_amber_rounded,
                size: 16,
                color: configured ? colors.success : colors.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  configured
                      ? tr('WoL configurado: {macAddress}{ifaceSuffix}', {'macAddress': config.macAddress, 'ifaceSuffix': ifaceSuffix})
                      : tr('WoL não configurado para {effectivePcName}', {'effectivePcName': _effectivePcName}),
                  style: TextStyle(
                    color: configured ? colors.foreground : colors.danger,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                key: const ValueKey('wol-configure-icon'),
                tooltip: tr('Configurar Wake-on-LAN'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(Icons.tune, size: 16, color: scheme.primary),
                onPressed: _isProcessing || _isWakeActive
                    ? null
                    : () => _openWakeConfigDialog(sendAfterSave: false),
              ),
            ],
          ),
          if (!configured) ...[
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const ValueKey('wol-configure-cta'),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.primary.withValues(alpha: 0.18),
                foregroundColor: scheme.primary,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.settings_ethernet, size: 16),
              label: Text(
                tr('Configurar Wake-on-LAN'),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              onPressed: _isProcessing || _isWakeActive
                  ? null
                  : () => _openWakeConfigDialog(sendAfterSave: false),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWakeStatusBanner() {
    if (_wakeStatus == WakeVerificationStatus.idle) {
      return const SizedBox.shrink();
    }

    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final (String title, Color color, IconData icon) = switch (_wakeStatus) {
      WakeVerificationStatus.sending => (
          tr('Enviando pedido'),
          scheme.primary,
          Icons.wifi_tethering,
        ),
      WakeVerificationStatus.sentWaiting => (
          tr('Pedido enviado'),
          scheme.primary,
          Icons.hourglass_top,
        ),
      WakeVerificationStatus.confirmed => (
          tr('PC voltou a responder'),
          colors.success,
          Icons.check_circle_outline,
        ),
      WakeVerificationStatus.unconfirmed => (
          tr('Sem confirmação'),
          colors.warning,
          Icons.warning_amber_rounded,
        ),
      WakeVerificationStatus.error => (
          tr('Falha no Wake-on-LAN'),
          colors.danger,
          Icons.error_outline,
        ),
      WakeVerificationStatus.idle => ('', Colors.transparent, Icons.info),
    };

    return Container(
      key: ValueKey('wol-status-${_wakeStatus.name}'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
              if (_isWakeActive)
                TextButton(
                  key: const ValueKey('wol-cancel-button'),
                  onPressed: _cancelActiveWake,
                  style: TextButton.styleFrom(
                    foregroundColor: colors.muted,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  child: Text(tr('Cancelar'), style: const TextStyle(fontSize: 12)),
                ),
            ],
          ),
          if (_wakeSummary != null) ...[
            const SizedBox(height: 6),
            Text(
              _wakeSummary!,
              style: TextStyle(color: colors.foreground, fontSize: 12, height: 1.3),
            ),
          ],
          if (_wakeStatus == WakeVerificationStatus.sentWaiting &&
              _wakeMaxAttempts > 0) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: _wakeAttempt > 0
                  ? (_wakeAttempt / _wakeMaxAttempts).clamp(0.0, 1.0)
                  : null,
              backgroundColor: colors.border,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ],
          if (_wakeSteps.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              tr('Passos de verificação:'),
              style: TextStyle(
                color: colors.foreground,
                fontWeight: FontWeight.w600,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: 4),
            for (final step in _wakeSteps)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '• $step',
                  style: TextStyle(
                    color: colors.muted,
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ),
          ],
          if (_wakeStatus == WakeVerificationStatus.unconfirmed ||
              _wakeStatus == WakeVerificationStatus.error) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('wol-retry-button'),
                onPressed: _isProcessing ? null : _handleWakeOnLan,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(tr('Tentar novamente')),
                style: TextButton.styleFrom(foregroundColor: scheme.primary),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLidPolicySection() {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final status = _lidStatus;

    Widget content;
    if (widget.client == null) {
      content = Text(
        tr('Conecte-se ao PC para consultar a política da tampa.'),
        style: TextStyle(color: colors.muted, fontSize: 11),
      );
    } else if (_lidLoading && status == null) {
      content = Text(
        tr('Consultando política da tampa...'),
        style: TextStyle(color: colors.muted, fontSize: 11),
      );
    } else if (_lidFetchError != null && status == null) {
      content = Row(
        children: [
          Icon(Icons.error_outline, size: 15, color: colors.danger),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _lidFetchError!,
              style: TextStyle(color: colors.danger, fontSize: 11),
            ),
          ),
          TextButton(
            onPressed: _loadLidPolicyStatus,
            child: Text(tr('Tentar novamente'), style: const TextStyle(fontSize: 11)),
          ),
        ],
      );
    } else if (status == null) {
      content = const SizedBox.shrink();
    } else if (status.state == 'unsupported_old_backend') {
      content = Text(
        status.errorMessage ??
            tr('Host desatualizado: atualize o Command no PC para controlar a tampa.'),
        style: TextStyle(color: colors.muted, fontSize: 11),
      );
    } else if (!status.lidPresent || status.state == 'unsupported_no_lid') {
      content = Text(
        tr('PC sem tampa (desktop ou hardware incompatível).'),
        style: TextStyle(color: colors.muted, fontSize: 11),
      );
    } else if (status.state == 'blocked_by_policy' ||
        status.state == 'permission_denied') {
      final msg = status.errorMessage ??
          (status.state == 'blocked_by_policy'
              ? tr('Bloqueado por política corporativa (GPO) no Windows.')
              : tr('Sem permissão nativa para alterar a política da tampa.'));
      content = Row(
        children: [
          Icon(Icons.gpp_maybe_outlined, size: 16, color: colors.warning),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              msg,
              style: TextStyle(color: colors.warning, fontSize: 11),
            ),
          ),
        ],
      );
    } else {
      final isSwitchEnabled =
          status.canModify &&
          !_isProcessing &&
          !_isLidUpdating &&
          status.state != 'configured_externally';
      final acLabel = status.acActionLabel ?? tr('Desconhecido');
      final dcLabel = status.dcActionLabel ?? tr('Desconhecido');

      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Na tomada: $acLabel · Na bateria: $dcLabel',
                      style: TextStyle(color: colors.muted, fontSize: 11),
                    ),
                    if (status.state == 'active_by_command' &&
                        status.previousAcActionLabel != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'Ao desativar, restaura: ${status.previousAcActionLabel}',
                          style: TextStyle(color: colors.success, fontSize: 11),
                        ),
                      ),
                    if (status.state == 'configured_externally')
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          tr('Já configurado externamente no Windows (não gerenciado pelo Command).'),
                          style: TextStyle(color: colors.warning, fontSize: 11),
                        ),
                      ),
                  ],
                ),
              ),
              Switch(
                key: const ValueKey('lid-policy-switch'),
                value: status.keepAwakeOnAc,
                activeThumbColor: scheme.primary,
                onChanged: isSwitchEnabled
                    ? (val) => _handleLidPolicyToggle(val)
                    : null,
              ),
            ],
          ),
          if (status.requiresLocalIntervention)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Icon(Icons.error_outline, size: 15, color: colors.danger),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      status.errorMessage ??
                          tr('Intervenção local necessária: verifique as Opções de Energia no Windows.'),
                      style: TextStyle(color: colors.danger, fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
          if (status.warningMessage != null &&
              status.warningMessage!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                status.warningMessage!,
                style: TextStyle(color: colors.warning, fontSize: 11),
              ),
            ),
          if (status.keepAwakeOnAc)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                tr('Não guarde o notebook ligado em bolsa fechada.'),
                style: TextStyle(color: colors.warning, fontSize: 11),
              ),
            ),
        ],
      );
    }

    return Container(
      key: const ValueKey('lid-policy-section'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.laptop_windows, size: 16, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Ao fechar a tampa'),
                  style: TextStyle(
                    color: colors.foreground,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  tr('Somente na tomada'),
                  style: TextStyle(
                    color: scheme.primary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          content,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final accent = scheme.primary;
    final buttonBg = colors.elevated;

    return Card(
      elevation: 0,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.power_settings_new, color: accent, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Controle de Energia & Sessão'),
                        style: TextStyle(
                          color: colors.foreground,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        tr('Bloquear, suspender, desligar e reiniciar com confirmação'),
                        style: TextStyle(color: colors.muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildWakeConfigSummary(),
            const SizedBox(height: 12),

            // Botões de Ação
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.lock_outline, size: 18),
                    label: Text(tr('Bloquear PC')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: buttonBg,
                      foregroundColor: colors.foreground,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: colors.border),
                      ),
                    ),
                    onPressed: _isProcessing
                        ? null
                        : () => _handlePowerAction('lock', tr('Bloquear PC')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.bedtime_outlined, size: 18),
                    label: Text(tr('Suspender PC')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: buttonBg,
                      foregroundColor: colors.foreground,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: colors.border),
                      ),
                    ),
                    onPressed: _isProcessing
                        ? null
                        : () => _handlePowerAction('sleep', tr('Suspender PC')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    icon: Icon(
                      Icons.power_settings_new,
                      size: 18,
                      color: accent,
                    ),
                    label: Text(tr('Desligar PC')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: buttonBg,
                      foregroundColor: colors.foreground,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: accent.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                    onPressed: _isProcessing
                        ? null
                        : () => _handlePowerAction('shutdown', tr('Desligar PC')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    icon: Icon(
                      Icons.restart_alt,
                      size: 18,
                      color: accent,
                    ),
                    label: Text(tr('Reiniciar PC')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: buttonBg,
                      foregroundColor: colors.foreground,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: accent.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                    onPressed: _isProcessing
                        ? null
                        : () => _handlePowerAction('restart', tr('Reiniciar PC')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const ValueKey('power-display-off-button'),
                icon: Icon(
                  Icons.desktop_access_disabled_outlined,
                  size: 18,
                  color: accent,
                ),
                label: Text(tr('Desligar tela')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: buttonBg,
                  foregroundColor: colors.foreground,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: colors.border),
                  ),
                ),
                onPressed: (_isProcessing || _isLidUpdating)
                    ? null
                    : _handleDisplayOff,
              ),
            ),
            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: Icon(
                      Icons.wifi_tethering,
                      size: 18,
                      color: accent,
                    ),
                    label: Text(
                      tr('Wake-on-LAN (Ligar PC)'),
                      style: TextStyle(color: accent, fontSize: 12),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: accent),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed:
                        (_isProcessing || _isWakeActive) ? null : _handleWakeOnLan,
                  ),
                ),
                if (widget.onOpenDockMode != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: Icon(
                        Icons.dock_outlined,
                        size: 18,
                        color: accent,
                      ),
                      label: Text(
                        tr('Modo Dock (Mesa)'),
                        style: TextStyle(color: accent, fontSize: 12),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                          color: accent.withValues(alpha: 0.5),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: widget.onOpenDockMode,
                    ),
                  ),
                ],
              ],
            ),
            _buildLidPolicySection(),
            _buildWakeStatusBanner(),
          ],
        ),
      ),
    );
  }
}

class _WakeConfigDialog extends StatefulWidget {
  const _WakeConfigDialog({
    required this.pcName,
    required this.initialMac,
    required this.initialBroadcast,
    required this.initialPort,
    required this.inspectedInfo,
    required this.inspectError,
    required this.sendAfterSave,
    required this.validateInputs,
  });

  final String pcName;
  final String initialMac;
  final String initialBroadcast;
  final int initialPort;
  final NetworkWakeInfo? inspectedInfo;
  final String? inspectError;
  final bool sendAfterSave;
  final ({WakeOnLanConfig? config, String? error}) Function({
    required String macText,
    required String broadcastText,
    required String portText,
  }) validateInputs;

  @override
  State<_WakeConfigDialog> createState() => _WakeConfigDialogState();
}

class _WakeConfigDialogState extends State<_WakeConfigDialog> {
  late final TextEditingController _macController;
  late final TextEditingController _broadcastController;
  late final TextEditingController _portController;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _macController = TextEditingController(text: widget.initialMac);
    _broadcastController = TextEditingController(text: widget.initialBroadcast);
    _portController = TextEditingController(text: '${widget.initialPort}');
  }

  @override
  void dispose() {
    _macController.dispose();
    _broadcastController.dispose();
    _portController.dispose();
    super.dispose();
  }

  void _submit({required bool wakeNow}) {
    final validated = widget.validateInputs(
      macText: _macController.text,
      broadcastText: _broadcastController.text,
      portText: _portController.text,
    );
    if (validated.error != null) {
      setState(() => _validationError = validated.error);
      return;
    }
    Navigator.of(context).pop((config: validated.config!, wakeNow: wakeNow));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final info = widget.inspectedInfo;
    final diagColor = info == null
        ? colors.muted
        : info.readiness == 'ready'
            ? colors.success
            : info.readiness == 'warning'
                ? colors.warning
                : colors.danger;

    return AlertDialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        'Configurar Wake-on-LAN · ${widget.pcName}',
        style: TextStyle(
          color: colors.foreground,
          fontWeight: FontWeight.bold,
          fontSize: 16,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Os parâmetros ficam salvos separadamente para este PC. Valide a interface e confirme o MAC antes de salvar.'),
              style: TextStyle(color: colors.muted, fontSize: 12, height: 1.3),
            ),
            const SizedBox(height: 12),
            if (info != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: diagColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: diagColor.withValues(alpha: 0.4)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      info.interfaceName.isNotEmpty
                          ? 'Interface: ${info.interfaceName} (${info.interfaceType.toUpperCase()})'
                          : tr('Diagnóstico da interface'),
                      style: TextStyle(
                        color: diagColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    if (info.diagnosticMessage.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        info.diagnosticMessage,
                        style: TextStyle(
                          color: colors.muted,
                          fontSize: 11,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ] else if (widget.inspectError != null) ...[
              Text(
                widget.inspectError!,
                style: TextStyle(
                  color: colors.warning,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              key: const ValueKey('wol-mac-input'),
              controller: _macController,
              style: TextStyle(color: colors.foreground),
              decoration: InputDecoration(
                labelText: tr('MAC Address (ex.: 02:1A:2B:3C:4D:5E)'),
                labelStyle: TextStyle(color: colors.muted),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: const ValueKey('wol-broadcast-input'),
                    controller: _broadcastController,
                    style: TextStyle(color: colors.foreground, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: tr('Broadcast LAN'),
                      labelStyle: TextStyle(color: colors.muted, fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 1,
                  child: TextField(
                    key: const ValueKey('wol-port-input'),
                    controller: _portController,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: colors.foreground, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: tr('Porta'),
                      labelStyle: TextStyle(color: colors.muted, fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
            if (_validationError != null) ...[
              const SizedBox(height: 8),
              Text(
                _validationError!,
                style: TextStyle(
                  color: colors.danger,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancelar'), style: TextStyle(color: colors.muted)),
        ),
        TextButton(
          onPressed: () => _submit(wakeNow: false),
          child: Text(
            tr('Confirmar MAC'),
            style: TextStyle(color: scheme.primary),
          ),
        ),
        if (widget.sendAfterSave)
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
            ),
            onPressed: () => _submit(wakeNow: true),
            child: Text(tr('Salvar e Ligar')),
          ),
      ],
    );
  }
}
