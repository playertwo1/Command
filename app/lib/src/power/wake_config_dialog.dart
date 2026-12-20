import 'package:command/core/core.dart';
import 'package:command/src/services/wake_on_lan_service.dart';
import 'package:material_ui/material_ui.dart';

import 'power_card_colors.dart';

({WakeOnLanConfig? config, String? error}) validateWakeConfigInputs({
  required String macText,
  required String broadcastText,
  required String portText,
  NetworkWakeInfo? info,
  WakeOnLanConfig? existingConfig,
  String? targetPcIp,
}) {
  final trimmedMac = macText.trim();
  if (!WakeOnLanService.isValidMacAddress(trimmedMac)) {
    return (
      config: null,
      error: tr(
        'MAC inválido. Use 6 octetos hexadecimais válidos (ex.: 02:1A:2B:3C:4D:5E).',
      ),
    );
  }

  final port = int.tryParse(portText.trim());
  if (port == null || port < 1 || port > 65535) {
    return (
      config: null,
      error: tr('Porta UDP inválida (use 1 a 65535, padrão 9).'),
    );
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
          : existingConfig?.interfaceName,
      interfaceType: info?.interfaceType.isNotEmpty == true
          ? info!.interfaceType
          : existingConfig?.interfaceType,
      expectedLocalIp: info?.localIp.isNotEmpty == true
          ? info!.localIp
          : (targetPcIp != null && targetPcIp.isNotEmpty
                ? targetPcIp
                : existingConfig?.expectedLocalIp),
      confirmedAt: DateTime.now(),
    ),
    error: null,
  );
}

class WakeConfigDialog extends StatefulWidget {
  const WakeConfigDialog({
    super.key,
    required this.pcName,
    required this.initialMac,
    required this.initialBroadcast,
    required this.initialPort,
    required this.inspectedInfo,
    required this.inspectError,
    required this.sendAfterSave,
    this.existingConfig,
    this.targetPcIp,
  });

  final String pcName;
  final String initialMac;
  final String initialBroadcast;
  final int initialPort;
  final NetworkWakeInfo? inspectedInfo;
  final String? inspectError;
  final bool sendAfterSave;
  final WakeOnLanConfig? existingConfig;
  final String? targetPcIp;

  @override
  State<WakeConfigDialog> createState() => _WakeConfigDialogState();
}

class _WakeConfigDialogState extends State<WakeConfigDialog> {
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
    final validated = validateWakeConfigInputs(
      macText: _macController.text,
      broadcastText: _broadcastController.text,
      portText: _portController.text,
      info: widget.inspectedInfo,
      existingConfig: widget.existingConfig,
      targetPcIp: widget.targetPcIp,
    );
    if (validated.error != null) {
      setState(() => _validationError = validated.error);
      return;
    }
    Navigator.of(context).pop((config: validated.config!, wakeNow: wakeNow));
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.inspectedInfo;
    final diagColor = info == null
        ? Colors.white60
        : info.readiness == 'ready'
            ? PowerCardColors.successOf(context)
            : info.readiness == 'warning'
                ? PowerCardColors.warningOf(context)
                : PowerCardColors.errorOf(context);

    return AlertDialog(
      backgroundColor: PowerCardColors.dialogBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        'Configurar Wake-on-LAN · ${widget.pcName}',
        style: const TextStyle(
          color: Colors.white,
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
              tr(
                'Os parâmetros ficam salvos separadamente para este PC. Valide a interface e confirme o MAC antes de salvar.',
              ),
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                height: 1.3,
              ),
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
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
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
                  color: PowerCardColors.warningOf(context),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              key: const ValueKey('wol-mac-input'),
              controller: _macController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: tr('MAC Address (ex.: 02:1A:2B:3C:4D:5E)'),
                labelStyle: const TextStyle(color: Colors.white70),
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
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: tr('Broadcast LAN'),
                      labelStyle: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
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
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: tr('Porta'),
                      labelStyle: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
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
                  color: PowerCardColors.errorOf(context),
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
          child: Text(
            tr('Cancelar'),
            style: const TextStyle(color: Colors.white60),
          ),
        ),
        TextButton(
          onPressed: () => _submit(wakeNow: false),
          child: Text(
            tr('Confirmar MAC'),
            style: TextStyle(color: PowerCardColors.accentOf(context)),
          ),
        ),
        if (widget.sendAfterSave)
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: PowerCardColors.accentOf(context),
              foregroundColor: Colors.black,
            ),
            onPressed: () => _submit(wakeNow: true),
            child: Text(tr('Salvar e Ligar')),
          ),
      ],
    );
  }
}
