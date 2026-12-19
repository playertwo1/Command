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
              ? 'Revogar este dispositivo?'
              : 'Revogar dispositivo pareado?',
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
              'O dispositivo "${device.displayName}" perderá imediatamente a autorização e qualquer sessão de controle remoto ativa será encerrada.',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            if (isSelf) ...[
              const SizedBox(height: 12),
              Container(
                key: const Key('self_revoke_warning_banner'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.amberAccent.withValues(alpha: 0.45),
                  ),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.amberAccent,
                      size: 18,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Atenção: este é o dispositivo atualmente em uso. Ao revogá-lo, você perderá o controle remoto deste PC até parear novamente via QR.',
                        style: TextStyle(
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
            child: const Text(
              'Cancelar',
              style: TextStyle(color: Colors.white70),
            ),
          ),
          ElevatedButton(
            key: const Key('btn_confirm_revoke_device'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Revogar'),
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
          content: Text('Dispositivo "${device.displayName}" revogado.'),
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
    if (iso == null || iso.isEmpty) return 'Nunca';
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
              const Expanded(
                child: Text(
                  'Dispositivos Pareados',
                  style: TextStyle(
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
                tooltip: 'Atualizar',
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Audite os aparelhos com acesso a este PC, ajuste o papel de controle ou revogue dispositivos perdidos.',
            style: TextStyle(color: Colors.white60, fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (_error != null) ...[
            Container(
              key: const Key('paired_devices_error_banner'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.15),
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
              child: const Column(
                children: [
                  Icon(Icons.devices_other, color: Colors.white38, size: 32),
                  SizedBox(height: 8),
                  Text(
                    'Nenhum dispositivo pareado encontrado.',
                    style: TextStyle(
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
                                color: amethystAccent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                _platformIcon(device.platform),
                                color: amethystAccent,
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
                                        device.displayName,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14,
                                        ),
                                      ),
                                      if (isSelf)
                                        _buildBadge(
                                          'Este dispositivo',
                                          amethystAccent,
                                        ),
                                      if (device.isSessionActive)
                                        _buildBadge(
                                          'Sessão ativa',
                                          Colors.greenAccent,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${device.platform ?? 'Plataforma desconhecida'}  ·  '
                                    'Pareado: ${_formatTimestamp(device.createdAtUtc)}',
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Último acesso: ${_formatTimestamp(device.lastSeenAtUtc)}',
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
                        Row(
                          children: [
                            Expanded(
                              child: LabeledDropdownFormField<String>(
                                fieldKey: Key('role_dropdown_${device.deviceId}'),
                                initialValue: normalizedRole,
                                labelText: tr('Permissão do dispositivo'),
                                semanticLabel: tr(
                                  'Permissão do dispositivo {device}',
                                  {'device': device.displayName},
                                ),
                                dropdownColor: sheetBg,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                ),
                                decoration: InputDecoration(
                                  labelStyle: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                  floatingLabelStyle: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  filled: true,
                                  fillColor: sheetBg,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        const BorderSide(color: borderColor),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        const BorderSide(color: borderColor),
                                  ),
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'FullControl',
                                    child: Text('FullControl (Controle total)'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'ViewerOnly',
                                    child: Text('ViewerOnly (Somente leitura)'),
                                  ),
                                ],
                                onChanged: isBusy
                                    ? null
                                    : (val) {
                                        if (val != null) {
                                          _handleChangeRole(device, val);
                                        }
                                      },
                              ),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton.icon(
                              key: Key('btn_revoke_device_${device.deviceId}'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFFFB4AB),
                                side: BorderSide(
                                  color: Colors.redAccent.withValues(alpha: 0.5),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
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
                              label: const Text(
                                'Revogar',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 12),
          const Text(
            'Revogar um dispositivo invalida sua credencial e encerra sua sessão ativa sem desconectar outros aparelhos pareados.',
            style: TextStyle(color: Colors.white38, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
