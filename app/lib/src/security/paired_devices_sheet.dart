import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:material_ui/material_ui.dart';

/// Modal BottomSheet para auditar dispositivos pareados, alterar papéis e revogar acesso.
class PairedDevicesSheet extends StatefulWidget {
  final CommandClient client;
  final String? currentDeviceId;

  const PairedDevicesSheet({
    super.key,
    required this.client,
    this.currentDeviceId,
  });

  static Future<void> show(
    BuildContext context,
    CommandClient client, {
    String? currentDeviceId,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => PairedDevicesSheet(
        client: client,
        currentDeviceId: currentDeviceId,
      ),
    );
  }

  @override
  State<PairedDevicesSheet> createState() => _PairedDevicesSheetState();
}

class _PairedDevicesSheetState extends State<PairedDevicesSheet> {
  bool _isLoading = true;
  String? _error;
  List<PairedDeviceModel> _devices = const [];
  final Set<String> _busyDeviceIds = <String>{};

  @override
  void initState() {
    super.initState();
    _loadDevices();
  }

  bool _isCurrentDevice(PairedDeviceModel device) {
    final current = widget.currentDeviceId?.trim();
    if (current == null || current.isEmpty) return false;
    return device.deviceId.toLowerCase() == current.toLowerCase();
  }

  Future<void> _loadDevices() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final devices = await widget.client.getPairedDevices();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyPcError(e);
        _isLoading = false;
      });
    }
  }

  Future<void> _handleChangeRole(
    PairedDeviceModel device,
    String newRole,
  ) async {
    if (device.role.toLowerCase() == newRole.toLowerCase()) return;

    setState(() {
      _busyDeviceIds.add(device.deviceId);
      _error = null;
    });

    try {
      final updated = await widget.client.setDeviceRole(
        device.deviceId,
        newRole,
      );
      if (!mounted) return;
      setState(() {
        _devices = _devices
            .map(
              (d) => d.deviceId == device.deviceId
                  ? d.copyWith(role: updated.role)
                  : d,
            )
            .toList();
        _busyDeviceIds.remove(device.deviceId);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyPcError(e);
        _busyDeviceIds.remove(device.deviceId);
      });
    }
  }

  Future<void> _handleRevoke(PairedDeviceModel device) async {
    final isSelf = _isCurrentDevice(device);
    final displayName = _deviceDisplayName(device);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) {
        final colors = CommandColors.of(dialogCtx);
        return AlertDialog(
          backgroundColor: colors.shell,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colors.border),
          ),
          title: Text(
            isSelf
                ? tr('Revogar este dispositivo?')
                : tr('Revogar dispositivo pareado?'),
            style: TextStyle(
              color: colors.foreground,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'O dispositivo "{name}" perderá imediatamente a autorização e qualquer sessão de controle remoto ativa será encerrada.',
                  {'name': displayName},
                ),
                style: TextStyle(color: colors.muted, fontSize: 13),
              ),
              if (isSelf) ...[
                const SizedBox(height: 12),
                Container(
                  key: const Key('self_revoke_warning_banner'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.warningContainer,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: colors.warning.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: colors.warning,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr(
                            'Atenção: este é o dispositivo atualmente em uso. Ao revogá-lo, você perderá o controle remoto deste PC até parear novamente via QR.',
                          ),
                          style: TextStyle(
                            color: colors.warning,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text(
                tr('Cancelar'),
                style: TextStyle(color: colors.muted),
              ),
            ),
            ElevatedButton(
              key: const Key('btn_confirm_revoke_device'),
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.danger,
                foregroundColor: colors.onDanger,
              ),
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text(tr('Revogar')),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _busyDeviceIds.add(device.deviceId);
      _error = null;
    });

    try {
      await widget.client.revokePairedDevice(device.deviceId);
      if (!mounted) return;
      final colors = CommandColors.of(context);
      setState(() {
        _devices = _devices
            .where((d) => d.deviceId != device.deviceId)
            .toList();
        _busyDeviceIds.remove(device.deviceId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Dispositivo "{name}" revogado.', {'name': displayName}),
            style: TextStyle(color: colors.onSuccess),
          ),
          backgroundColor: colors.success,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyPcError(e);
        _busyDeviceIds.remove(device.deviceId);
      });
    }
  }

  String _deviceDisplayName(PairedDeviceModel device) {
    if (device.deviceName != null && device.deviceName!.trim().isNotEmpty) {
      return device.deviceName!.trim();
    }
    final shortId = device.deviceId.length > 8
        ? device.deviceId.substring(0, 8)
        : device.deviceId;
    final parsed = DateTime.tryParse(device.createdAtUtc)?.toLocal();
    if (parsed != null) {
      final yyyy = parsed.year.toString().padLeft(4, '0');
      final mm = parsed.month.toString().padLeft(2, '0');
      final dd = parsed.day.toString().padLeft(2, '0');
      return tr('Dispositivo {id} ({date})', {
        'id': shortId,
        'date': '$yyyy-$mm-$dd',
      });
    }
    return tr('Dispositivo {id}', {'id': shortId});
  }

  IconData _platformIcon(String? platform) {
    final normalized = (platform ?? '').toLowerCase();
    if (normalized.contains('android')) return Icons.android;
    if (normalized.contains('ios')) return Icons.phone_iphone;
    if (normalized.contains('windows') ||
        normalized.contains('linux') ||
        normalized.contains('mac')) {
      return Icons.laptop_outlined;
    }
    return Icons.smartphone_outlined;
  }

  String _formatTimestamp(String? iso) {
    if (iso == null || iso.isEmpty) return tr('Nunca');
    final parsed = DateTime.tryParse(iso)?.toLocal();
    if (parsed == null) return iso;
    final yyyy = parsed.year.toString().padLeft(4, '0');
    final mm = parsed.month.toString().padLeft(2, '0');
    final dd = parsed.day.toString().padLeft(2, '0');
    final hh = parsed.hour.toString().padLeft(2, '0');
    final min = parsed.minute.toString().padLeft(2, '0');
    return '$yyyy-$mm-$dd $hh:$min';
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final colors = CommandColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      decoration: BoxDecoration(
        color: colors.shell,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: colors.border, width: 1.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: colors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          AccessibleSectionHeader.sheet(
            leading: Icon(
              Icons.devices_outlined,
              color: primary,
              size: 24,
            ),
            leadingSpacing: 10,
            title: tr('Dispositivos Pareados'),
            titleStyle: TextStyle(
              color: colors.foreground,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
            trailing: IconButton(
              key: const Key('btn_refresh_paired_devices'),
              onPressed: _isLoading ? null : _loadDevices,
              icon: Icon(Icons.refresh, color: colors.muted),
              tooltip: tr('Atualizar'),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'Audite os aparelhos com acesso a este PC, ajuste o papel de controle ou revogue dispositivos perdidos.',
            ),
            style: TextStyle(color: colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (_error != null) ...[
            Container(
              key: const Key('paired_devices_error_banner'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.dangerContainer,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colors.danger.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline,
                    color: colors.danger,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: colors.danger,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_isLoading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: SectionStateView(
                kind: SectionStateKind.loading,
                title: tr('Carregando...'),
              ),
            )
          else if (_devices.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  Icon(Icons.devices_other, color: colors.muted, size: 32),
                  const SizedBox(height: 8),
                  Text(
                    tr('Nenhum dispositivo pareado encontrado.'),
                    style: TextStyle(
                      color: colors.muted,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _devices.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final device = _devices[index];
                  final isBusy = _busyDeviceIds.contains(device.deviceId);
                  final isSelf = _isCurrentDevice(device);
                  final normalizedRole =
                      device.role.toLowerCase() == 'vieweronly'
                          ? 'ViewerOnly'
                          : 'FullControl';
                  final displayName = _deviceDisplayName(device);
                  final platformLabel =
                      device.platform ?? tr('Plataforma desconhecida');

                  return Container(
                    key: Key('paired_device_tile_${device.deviceId}'),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelf
                            ? primary.withValues(alpha: 0.6)
                            : colors.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: isSelf
                                    ? primary.withValues(alpha: 0.14)
                                    : colors.elevated,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                _platformIcon(device.platform),
                                color: isSelf ? primary : colors.muted,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        displayName,
                                        style: TextStyle(
                                          color: colors.foreground,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                        ),
                                      ),
                                      if (isSelf)
                                        _buildBadge(
                                          tr('Este dispositivo'),
                                          primary,
                                        ),
                                      if (device.isSessionActive)
                                        _buildBadge(
                                          tr('Sessão ativa'),
                                          colors.success,
                                          showDot: true,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '$platformLabel  ·  '
                                    '${tr('Pareado: {time}', {'time': _formatTimestamp(device.createdAtUtc)})}',
                                    style: TextStyle(
                                      color: colors.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    tr('Último acesso: {time}', {
                                      'time': _formatTimestamp(
                                        device.lastSeenAtUtc,
                                      ),
                                    }),
                                    style: TextStyle(
                                      color: colors.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _buildRoleSelector(
                          device: device,
                          normalizedRole: normalizedRole,
                          isBusy: isBusy,
                          amethystAccent: primary,
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton.icon(
                            key: Key('btn_revoke_device_${device.deviceId}'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: colors.danger,
                              side: BorderSide(
                                color: colors.danger.withValues(alpha: 0.5),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 36),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: isBusy
                                ? null
                                : () => _handleRevoke(device),
                            icon: isBusy
                                ? ExcludeSemantics(
                                    child: SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: colors.danger,
                                      ),
                                    ),
                                  )
                                : const Icon(Icons.link_off, size: 16),
                            label: Text(
                              tr('Revogar'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 12),
          Text(
            tr(
              'Revogar um dispositivo invalida sua credencial e encerra sua sessão ativa sem desconectar outros aparelhos pareados.',
            ),
            style: TextStyle(color: colors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildRoleSelector({
    required PairedDeviceModel device,
    required String normalizedRole,
    required bool isBusy,
    required Color amethystAccent,
  }) {
    final colors = CommandColors.of(context);
    return Semantics(
      container: true,
      label: tr(
        'Permissão do dispositivo {device}',
        {'device': _deviceDisplayName(device)},
      ),
      child: Container(
        key: Key('role_selector_${device.deviceId}'),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: colors.shell,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: _buildRoleOption(
                device: device,
                wireValue: 'FullControl',
                label: tr('Controle total'),
                selected: normalizedRole == 'FullControl',
                isBusy: isBusy,
                activeBg: amethystAccent.withValues(alpha: 0.22),
                activeBorder: amethystAccent.withValues(alpha: 0.55),
                activeFg: amethystAccent,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _buildRoleOption(
                device: device,
                wireValue: 'ViewerOnly',
                label: tr('Somente leitura'),
                selected: normalizedRole == 'ViewerOnly',
                isBusy: isBusy,
                activeBg: colors.elevated,
                activeBorder: colors.border,
                activeFg: colors.foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoleOption({
    required PairedDeviceModel device,
    required String wireValue,
    required String label,
    required bool selected,
    required bool isBusy,
    required Color activeBg,
    required Color activeBorder,
    required Color activeFg,
  }) {
    final colors = CommandColors.of(context);
    return AccessibleSurface(
      key: Key('role_option_${device.deviceId}_$wireValue'),
      semanticLabel: label,
      selected: selected,
      excludeSemantics: true,
      enableInkSplash: true,
      borderRadius: BorderRadius.circular(7),
      focusBackgroundColor: colors.elevated,
      onTap: isBusy ? null : () => _handleChangeRole(device, wireValue),
      child: AnimatedContainer(
        width: double.infinity,
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? activeBg : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: selected ? activeBorder : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: selected
                ? activeFg
                : colors.muted.withValues(alpha: isBusy ? 0.5 : 1.0),
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildBadge(String label, Color color, {bool showDot = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
