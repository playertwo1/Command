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
  static const Color sheetBg = Color(0xFF161424);
  static const Color surfaceBg = Color(0xFF1E1B2E);
  static const Color borderColor = Color(0xFF2E2A4A);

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
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: sheetBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: borderColor),
        ),
        title: Text(
          isSelf
              ? tr('Revogar este dispositivo?')
              : tr('Revogar dispositivo pareado?'),
          style: const TextStyle(
            color: Colors.white,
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
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            if (isSelf) ...[
              const SizedBox(height: 12),
              Container(
                key: const Key('self_revoke_warning_banner'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: StatusTheme.of(context).warning.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.amberAccent.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.amberAccent,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr(
                          'Atenção: este é o dispositivo atualmente em uso. Ao revogá-lo, você perderá o controle remoto deste PC até parear novamente via QR.',
                        ),
                        style: const TextStyle(
                          color: Colors.amberAccent,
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
              style: const TextStyle(color: Colors.white70),
            ),
          ),
          ElevatedButton(
            key: const Key('btn_confirm_revoke_device'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(tr('Revogar')),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _busyDeviceIds.add(device.deviceId);
      _error = null;
    });

    try {
      await widget.client.revokePairedDevice(device.deviceId);
      if (!mounted) return;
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
          ),
          backgroundColor: const Color(0xFF2E7D32),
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
    final amethystAccent = ensureMinContrast(
      StatusTheme.of(context).accent,
      surfaceBg,
      minRatio: kWcagMinNormalTextContrast,
    );

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      decoration: const BoxDecoration(
        color: sheetBg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: borderColor, width: 1.5)),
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
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(Icons.devices_outlined, color: amethystAccent, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr('Dispositivos Pareados'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                key: const Key('btn_refresh_paired_devices'),
                onPressed: _isLoading ? null : _loadDevices,
                icon: const Icon(Icons.refresh, color: Colors.white70),
                tooltip: tr('Atualizar'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'Audite os aparelhos com acesso a este PC, ajuste o papel de controle ou revogue dispositivos perdidos.',
            ),
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (_error != null) ...[
            Container(
              key: const Key('paired_devices_error_banner'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: StatusTheme.of(context).error.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Colors.redAccent.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline,
                    color: Color(0xFFFFB4AB),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: Color(0xFFFFB4AB),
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
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: CircularProgressIndicator(color: amethystAccent),
              ),
            )
          else if (_devices.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: surfaceBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                children: [
                  const Icon(
                    Icons.devices_other,
                    color: Colors.white38,
                    size: 32,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tr('Nenhum dispositivo pareado encontrado.'),
                    style: const TextStyle(
                      color: Colors.white70,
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
                      color: surfaceBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelf
                            ? amethystAccent.withValues(alpha: 0.6)
                            : borderColor,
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
                                    ? amethystAccent.withValues(alpha: 0.14)
                                    : Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                _platformIcon(device.platform),
                                color: isSelf ? amethystAccent : Colors.white70,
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
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                        ),
                                      ),
                                      if (isSelf)
                                        _buildBadge(
                                          tr('Este dispositivo'),
                                          amethystAccent,
                                        ),
                                      if (device.isSessionActive)
                                        _buildBadge(
                                          tr('Sessão ativa'),
                                          const Color(0xFF4EDEA3),
                                          showDot: true,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '$platformLabel  ·  '
                                    '${tr('Pareado: {time}', {'time': _formatTimestamp(device.createdAtUtc)})}',
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    tr('Último acesso: {time}', {
                                      'time': _formatTimestamp(
                                        device.lastSeenAtUtc,
                                      ),
                                    }),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 11,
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
                          amethystAccent: amethystAccent,
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton.icon(
                            key: Key('btn_revoke_device_${device.deviceId}'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFFFB4AB),
                              side: BorderSide(
                                color: Colors.redAccent.withValues(alpha: 0.5),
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
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Color(0xFFFFB4AB),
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
            style: const TextStyle(color: Colors.white54, fontSize: 11),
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
          color: sheetBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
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
                activeBg: const Color(0xFF2B2938),
                activeBorder: Colors.white24,
                activeFg: Colors.white,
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
    return Semantics(
      button: true,
      selected: selected,
      enabled: !isBusy,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('role_option_${device.deviceId}_$wireValue'),
          borderRadius: BorderRadius.circular(7),
          onTap: isBusy ? null : () => _handleChangeRole(device, wireValue),
          child: AnimatedContainer(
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
                    : Colors.white.withValues(alpha: isBusy ? 0.35 : 0.65),
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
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
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
