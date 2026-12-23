import 'package:command/core/core.dart';
import 'package:command/src/config/pc_switcher.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:material_ui/material_ui.dart';

/// Displays LAN-discovered Command PCs (with quick Use / PIN / QR actions)
/// or an actionable empty-scan diagnostic card.
class MdnsDiscoverySection extends StatelessWidget {
  final List<DiscoveredCommandDevice> discoveredDevices;
  final bool scanReturnedEmpty;
  final SavedPc? Function(DiscoveredCommandDevice dev) findPairedPc;
  final void Function({
    String? hintOverride,
    String? fallbackHost,
    int? fallbackHttpPort,
    String? fallbackPcName,
  }) onPairWithQr;
  final void Function({
    String? initialHost,
    int? initialHttpPort,
    String? pcName,
  }) onPairWithPin;
  final VoidCallback onOpenTroubleshooter;

  const MdnsDiscoverySection({
    super.key,
    required this.discoveredDevices,
    required this.scanReturnedEmpty,
    required this.findPairedPc,
    required this.onPairWithQr,
    required this.onPairWithPin,
    required this.onOpenTroubleshooter,
  });

  @override
  Widget build(BuildContext context) {
    if (discoveredDevices.isEmpty && !scanReturnedEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (discoveredDevices.isNotEmpty) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              tr('PCs Encontrados na Rede (mDNS)'),
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 8),
          for (final dev in discoveredDevices)
            Builder(
              builder: (context) {
                final pairedPc = findPairedPc(dev);
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    dense: true,
                    leading: Icon(
                      Icons.computer,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: Text(
                      dev.name,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      pairedPc != null
                          ? '${dev.ip}:${dev.port} · ${tr('Já pareado')}'
                          : '${dev.ip}:${dev.port} · ${tr('Escaneie o QR no PC para parear')}',
                    ),
                    onTap: () {
                      if (pairedPc != null) {
                        switchToPc(context, pairedPc);
                      } else {
                        onPairWithQr(
                          hintOverride: tr(
                            'Escaneie o QR de pareamento exibido em {pc}',
                            {'pc': dev.name},
                          ),
                          fallbackHost: dev.ip,
                          fallbackHttpPort: dev.port,
                          fallbackPcName: dev.name,
                        );
                      }
                    },
                    trailing: pairedPc != null
                        ? TextButton(
                            onPressed: () => switchToPc(context, pairedPc),
                            child: Text(tr('Usar')),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: ValueKey('mdns_pair_pin_${dev.ip}'),
                                onPressed: () => onPairWithPin(
                                  initialHost: dev.ip,
                                  initialHttpPort: dev.port,
                                  pcName: dev.name,
                                ),
                                child: Text(tr('PIN')),
                              ),
                              TextButton(
                                onPressed: () => onPairWithQr(
                                  hintOverride: tr(
                                    'Escaneie o QR de pareamento exibido em {pc}',
                                    {'pc': dev.name},
                                  ),
                                  fallbackHost: dev.ip,
                                  fallbackHttpPort: dev.port,
                                  fallbackPcName: dev.name,
                                ),
                                child: Text(tr('Parear (QR)')),
                              ),
                            ],
                          ),
                  ),
                );
              },
            ),
        ],
        if (scanReturnedEmpty && discoveredDevices.isEmpty) ...[
          const SizedBox(height: 12),
          Builder(
            builder: (context) {
              final cmdColors = CommandColors.of(context);
              return Card(
                key: const ValueKey('empty_lan_scan_card'),
                color: cmdColors.warning.withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: cmdColors.warning.withValues(alpha: 0.4),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.wifi_find,
                            color: cmdColors.warning,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              tr('Nenhum PC encontrado na rede local'),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tr(
                          'Execute o diagnóstico guiado para verificar Wi-Fi, sub-rede, mDNS (UDP 5353) e portas da Bridge.',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.tonalIcon(
                          key: const ValueKey(
                            'run_diagnostics_empty_scan_button',
                          ),
                          onPressed: onOpenTroubleshooter,
                          icon: const Icon(Icons.troubleshoot, size: 16),
                          label: Text(tr('Executar Diagnóstico')),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}
