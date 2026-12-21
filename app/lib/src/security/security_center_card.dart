import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/routines/routine_shortcut_store.dart';
import 'package:command/src/security/encrypted_backup_sheet.dart';
import 'package:command/src/security/paired_devices_sheet.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Card Amethyst para o Centro de Segurança, RBAC, Backups e Integridade do Sistema (Ondas P0, P1 e P2).
class SecurityCenterCard extends StatefulWidget {
  final CommandClient? client;
  final BiometricGuardService? guardService;
  final String? currentDeviceId;
  final bool showEncryptedBackupButton;

  const SecurityCenterCard({
    super.key,
    this.client,
    this.guardService,
    this.currentDeviceId,
    this.showEncryptedBackupButton = true,
  });

  @override
  State<SecurityCenterCard> createState() => _SecurityCenterCardState();
}

class _SecurityCenterCardState extends State<SecurityCenterCard> {
  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;

  String? _appVersion;
  bool _isCheckingSystem = false;
  UpdateStatusModel? _updateStatus;
  SystemStabilityModel? _stabilityStatus;
  String? _checkError;

  @override
  void initState() {
    super.initState();
    // NUNCA faça requisições de rede no initState de SecurityCenterCard!
    _loadAppVersion();
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted && info.version.isNotEmpty) {
        setState(() {
          _appVersion = info.version;
        });
      }
    } catch (_) {
      // Ambiente de teste sem mock de PackageInfo não deve falhar.
    }
  }

  Future<void> _handleTogglePinGuard(bool enable) async {
    if (enable) {
      if (!_guard.hasPin) {
        await _guard.promptSetupPinAndEnable(context);
      } else {
        await _guard.setGuardEnabled(true);
      }
    } else {
      await _guard.promptDisableGuard(context);
    }
    await RoutineShortcutStore.syncAndroidWidget(
      pinGuardEnabled: _guard.isGuardEnabled,
    );
  }

  Future<void> _handleChangePin() async {
    final changed = await _guard.promptChangePin(context);
    if (changed && mounted) {
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('PIN atualizado com sucesso.'),
            style: TextStyle(color: colors.onSuccess),
          ),
          backgroundColor: colors.success,
        ),
      );
    }
  }

  Future<void> _handleResetPinGuard() async {
    final wasReset = await _guard.promptRecoverOrResetGuard(context);
    if (wasReset) {
      await RoutineShortcutStore.syncAndroidWidget(
        pinGuardEnabled: _guard.isGuardEnabled,
      );
    }
    if (wasReset && mounted) {
      final colors = CommandColors.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Guardião de PIN redefinido. A proteção foi desativada.'),
            style: TextStyle(color: colors.onSuccess),
          ),
          backgroundColor: colors.success,
        ),
      );
    }
  }

  Future<void> _handleCheckUpdatesAndStability() async {
    if (widget.client == null) {
      setState(() {
        _checkError = tr('Bridge não conectada.');
      });
      return;
    }

    setState(() {
      _isCheckingSystem = true;
      _checkError = null;
    });

    try {
      final update = await widget.client!.getUpdateStatus();
      final stability = await widget.client!.getSystemStability();

      if (mounted) {
        setState(() {
          _updateStatus = update;
          _stabilityStatus = stability;
          _isCheckingSystem = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _checkError = friendlyPcError(e);
          _isCheckingSystem = false;
        });
      }
    }
  }

  Future<void> _handleOpenBackup() async {
    if (widget.client == null) {
      setState(() {
        _checkError = tr('Bridge não conectada.');
      });
      return;
    }

    final authorized = await _guard.confirmCriticalAction(
      context,
      actionTitle: tr('Acessar Backup Criptografado'),
    );

    if (authorized && mounted) {
      await EncryptedBackupSheet.show(context, widget.client!);
    }
  }

  Future<void> _handleOpenPairedDevices() async {
    if (widget.client == null) {
      setState(() {
        _checkError = tr('Bridge não conectada.');
      });
      return;
    }

    final authorized = await _guard.confirmCriticalAction(
      context,
      actionTitle: tr('Gerenciar Dispositivos Pareados'),
    );

    if (authorized && mounted) {
      await PairedDevicesSheet.show(
        context,
        widget.client!,
        currentDeviceId: widget.currentDeviceId,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);
    final accent = scheme.primary;
    final cardBg = colors.surface;
    final buttonBg = colors.elevated;
    final borderColor = colors.border;
    final versionLabel =
        _appVersion != null ? 'Command v$_appVersion' : 'Command';

    return Container(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.shield_outlined,
                  color: accent,
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Centro de Segurança e Integridade'),
                      style: TextStyle(
                        color: colors.foreground,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      versionLabel,
                      key: const Key('security_center_version_label'),
                      style: TextStyle(
                        color: accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Switch Guardião de PIN + linha inline Alterar PIN / Redefinir Guardião
          AnimatedBuilder(
            animation: _guard,
            builder: (context, _) {
              return Container(
                decoration: BoxDecoration(
                  color: buttonBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: LabeledSwitchRow(
                        switchKey: const Key('switch_biometric_guard'),
                        leading: Icon(
                          Icons.lock_outline,
                          color: accent,
                          size: 22,
                        ),
                        label: tr('Exigir PIN em Ações Críticas'),
                        labelStyle: TextStyle(
                          color: colors.foreground,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                        subtitle: Text(
                          tr('Protege comandos de sessão, backups e rotinas'),
                          style: TextStyle(
                            color: colors.muted,
                            fontSize: 12,
                          ),
                        ),
                        value: _guard.isGuardEnabled,
                        activeThumbColor: accent,
                        activeTrackColor: accent.withValues(alpha: 0.35),
                        onChanged: _handleTogglePinGuard,
                      ),
                    ),
                    if (_guard.isGuardEnabled) ...[
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: borderColor,
                        indent: 14,
                        endIndent: 14,
                      ),
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const Key('btn_change_pin'),
                          onTap: _handleChangePin,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.key_outlined,
                                  color: accent,
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        tr('Alterar PIN'),
                                        style: TextStyle(
                                          color: colors.foreground,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        tr(
                                          'PIN personalizado salvo com segurança',
                                        ),
                                        style: TextStyle(
                                          color: colors.muted,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right,
                                  color: colors.muted,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (_guard.isGuardEnabled || _guard.hasPin) ...[
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: borderColor,
                        indent: 14,
                        endIndent: 14,
                      ),
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const Key('btn_reset_pin_guard'),
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(12),
                          ),
                          onTap: _handleResetPinGuard,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.lock_reset_outlined,
                                  color: colors.danger,
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        tr('Redefinir Guardião de PIN'),
                                        style: TextStyle(
                                          color: colors.foreground,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        tr(
                                          'Recuperar com código ou redefinir sem PIN',
                                        ),
                                        style: TextStyle(
                                          color: colors.muted,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right,
                                  color: colors.muted,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),

          // Botão Dispositivos Pareados
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              key: const Key('btn_open_paired_devices'),
              style: ElevatedButton.styleFrom(
                backgroundColor: buttonBg,
                foregroundColor: colors.foreground,
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  vertical: 13,
                  horizontal: 16,
                ),
                alignment: Alignment.centerLeft,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: borderColor),
                ),
              ),
              onPressed: _handleOpenPairedDevices,
              icon: Icon(
                Icons.devices_outlined,
                color: accent,
                size: 20,
              ),
              label: Text(
                tr('Dispositivos Pareados'),
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
          ),
          const SizedBox(height: 10),

          if (widget.showEncryptedBackupButton) ...[
            // Botão Backup Criptografado
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const Key('btn_open_encrypted_backup'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: buttonBg,
                  foregroundColor: colors.foreground,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    vertical: 13,
                    horizontal: 16,
                  ),
                  alignment: Alignment.centerLeft,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: borderColor),
                  ),
                ),
                onPressed: _handleOpenBackup,
                icon: Icon(Icons.security, color: accent, size: 20),
                label: Text(
                  tr('Backup Criptografado (AES-256)'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],

          // Botão Verificar Atualizações e Estabilidade
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              key: const Key('btn_check_system_stability'),
              style: ElevatedButton.styleFrom(
                backgroundColor: buttonBg,
                foregroundColor: colors.foreground,
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  vertical: 13,
                  horizontal: 16,
                ),
                alignment: Alignment.centerLeft,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: borderColor),
                ),
              ),
              onPressed:
                  _isCheckingSystem ? null : _handleCheckUpdatesAndStability,
              icon: _isCheckingSystem
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      Icons.system_update_alt,
                      color: accent,
                      size: 20,
                    ),
              label: Text(
                _isCheckingSystem
                    ? tr('Consultando Bridge...')
                    : tr('Verificar Atualizações e Estabilidade'),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          ),

          if (_checkError != null) ...[
            const SizedBox(height: 12),
            Container(
              key: const Key('security_center_error_banner'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.dangerContainer,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colors.danger.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          Icons.info_outline,
                          color: colors.danger,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _checkError!,
                          style: TextStyle(
                            color: colors.danger,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      key: const Key('btn_retry_system_stability'),
                      style: TextButton.styleFrom(
                        foregroundColor: colors.danger,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _isCheckingSystem
                          ? null
                          : _handleCheckUpdatesAndStability,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: Text(tr('Tentar novamente')),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (_updateStatus != null || _stabilityStatus != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: buttonBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_updateStatus != null) ...[
                    Row(
                      children: [
                        Icon(
                          Icons.verified_user_outlined,
                          color: accent,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _updateStatus!.updateAvailable
                                ? tr('Atualização disponível: {version}', {
                                    'version': _updateStatus!.latestVersion,
                                  })
                                : tr('Bridge atualizada: {version} ({channel})', {
                                    'version': _updateStatus!.currentVersion,
                                    'channel': _updateStatus!.channel,
                                  }),
                            style: TextStyle(
                              color: _updateStatus!.updateAvailable
                                  ? colors.warning
                                  : colors.success,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                  if (_stabilityStatus != null) ...[
                    Row(
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          color: accent,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Status: ${_stabilityStatus!.healthStatus} | '
                            'Mem: ${_stabilityStatus!.workingSetMb.toStringAsFixed(1)} MB | '
                            'Threads: ${_stabilityStatus!.threadCount} | '
                            'Handles: ${_stabilityStatus!.handleCount}',
                            style: TextStyle(
                              color: colors.muted,
                              fontSize: 12,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
