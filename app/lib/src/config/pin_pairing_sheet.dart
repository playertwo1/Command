import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/control_pairing_credential.dart';
import 'package:command/src/config/pairing_flow.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/services/mdns_discovery_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the camera-free pairing modal sheet supporting both 6-digit PIN entry
/// (over HTTPS port 4788 with TLS certificate capture/verification) and pasted
/// `command://control-pair` URIs.
Future<bool> showPinPairingSheet(
  BuildContext context, {
  PairingFlow pairingFlow = const PairingFlow(),
  String? initialHost,
  int? initialHttpPort,
  String? pcName,
  List<DiscoveredCommandDevice> discoveredDevices = const [],
  Future<List<DiscoveredCommandDevice>> Function()? discoverDevices,
  Future<void> Function()? onUpdated,
}) async {
  final paired = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => PinPairingSheet(
      pairingFlow: pairingFlow,
      initialHost: initialHost,
      initialHttpPort: initialHttpPort,
      pcName: pcName,
      discoveredDevices: discoveredDevices,
      discoverDevices: discoverDevices,
      onUpdated: onUpdated,
    ),
  );
  return paired == true;
}

enum _PinPairingMode { pin, pasteUri }

class PinPairingSheet extends StatefulWidget {
  const PinPairingSheet({
    super.key,
    this.pairingFlow = const PairingFlow(),
    this.initialHost,
    this.initialHttpPort,
    this.pcName,
    this.discoveredDevices = const [],
    this.discoverDevices,
    this.onUpdated,
  });

  final PairingFlow pairingFlow;
  final String? initialHost;
  final int? initialHttpPort;
  final String? pcName;
  final List<DiscoveredCommandDevice> discoveredDevices;
  final Future<List<DiscoveredCommandDevice>> Function()? discoverDevices;
  final Future<void> Function()? onUpdated;

  @override
  State<PinPairingSheet> createState() => _PinPairingSheetState();
}

class _PinPairingSheetState extends State<PinPairingSheet> {
  late final TextEditingController _hostController;
  final _pinController = TextEditingController();
  final _checkCodeController = TextEditingController();
  final _uriController = TextEditingController();

  _PinPairingMode _mode = _PinPairingMode.pin;
  bool _submitting = false;
  bool _discovering = false;
  int _discoveryRequestId = 0;
  late List<DiscoveredCommandDevice> _discoveredDevices;
  String? _errorText;
  late int _httpPort;

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(text: widget.initialHost ?? '');
    _httpPort = widget.initialHttpPort ?? int.parse(Constants.defaultPort);
    _discoveredDevices = List<DiscoveredCommandDevice>.from(
      widget.discoveredDevices,
    );
    final hasInitialHost =
        widget.initialHost != null && widget.initialHost!.trim().isNotEmpty;
    final hasExplicitDiscoverer = widget.discoverDevices != null;
    final isWidgetTestBinding = WidgetsBinding.instance.runtimeType
        .toString()
        .contains('Test');
    if (!hasInitialHost &&
        _discoveredDevices.isEmpty &&
        (hasExplicitDiscoverer || (!kIsWeb && !isWidgetTestBinding))) {
      unawaited(_runDiscovery());
    }
  }

  @override
  void dispose() {
    _discoveryRequestId++;
    _hostController.dispose();
    _pinController.dispose();
    _checkCodeController.dispose();
    _uriController.dispose();
    super.dispose();
  }

  Future<void> _runDiscovery() async {
    if (_discovering) return;
    final requestId = ++_discoveryRequestId;
    setState(() => _discovering = true);
    try {
      final discover =
          widget.discoverDevices ??
          () => MdnsDiscoveryService().discoverDevices();
      final devices = await discover();
      if (!mounted || requestId != _discoveryRequestId) return;
      setState(() {
        _discoveredDevices = List<DiscoveredCommandDevice>.from(devices);
        _discovering = false;
      });
    } catch (_) {
      if (!mounted || requestId != _discoveryRequestId) return;
      setState(() => _discovering = false);
    }
  }

  ({String host, int httpsPort})? _parseHostAndHttpsPort(String raw) {
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    cleaned = cleaned
        .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
        .replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isEmpty) return null;

    var host = cleaned;
    var httpsPort = int.parse(Constants.defaultControlPort);

    final colonIndex = cleaned.lastIndexOf(':');
    if (colonIndex > 0 && !cleaned.contains(']')) {
      final candidateHost = cleaned.substring(0, colonIndex).trim();
      final candidatePort = int.tryParse(cleaned.substring(colonIndex + 1));
      if (candidateHost.isNotEmpty &&
          candidatePort != null &&
          candidatePort >= 1 &&
          candidatePort <= 65535) {
        host = candidateHost;
        // Never downgrade PIN exchange to plain HTTP port 4787.
        if (candidatePort != int.parse(Constants.defaultPort)) {
          httpsPort = candidatePort;
        }
      }
    }

    if (host.isEmpty || host.length > 253) return null;
    return (host: host, httpsPort: httpsPort);
  }

  Future<void> _submitPin() async {
    final parsedHost = _parseHostAndHttpsPort(_hostController.text);
    if (parsedHost == null) {
      setState(() => _errorText = tr('Informe o IP do PC (LAN ou Tailscale).'));
      return;
    }

    final normalizedPin = _pinController.text
        .replaceAll(RegExp(r'[\s-]+'), '')
        .trim();
    if (!RegExp(r'^\d{6}$').hasMatch(normalizedPin)) {
      setState(
        () => _errorText = tr('Digite o PIN de 6 dígitos exibido no PC.'),
      );
      return;
    }

    final checkCode = _checkCodeController.text.trim();
    setState(() {
      _submitting = true;
      _errorText = null;
    });

    final request = ControlPairingPinRequest(
      host: parsedHost.host,
      port: parsedHost.httpsPort,
      httpPort: _httpPort,
      pin: normalizedPin,
      expectedCheckCode: checkCode.isEmpty ? null : checkCode,
    );

    final result = await widget.pairingFlow.pairWithPinDetailed(
      context,
      request,
      onUpdated: widget.onUpdated,
      showErrorSnackBar: false,
    );
    if (!mounted) return;
    if (result.succeeded) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } else {
      setState(() {
        _submitting = false;
        _errorText =
            result.errorMessage ??
            tr(
              'Não foi possível parear com o PIN. Verifique o IP e se o código ainda está ativo no PC.',
            );
      });
    }
  }

  Future<void> _submitPastedUri() async {
    final rawUri = _uriController.text.trim();
    if (rawUri.isEmpty) {
      setState(
        () => _errorText = tr(
          'Cole o código copiado da janela de pareamento do PC.',
        ),
      );
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    final result = await widget.pairingFlow.handleScannedQrDetailed(
      context,
      rawUri,
      onUpdated: widget.onUpdated,
      showErrorSnackBar: false,
    );
    if (!mounted) return;
    if (result.succeeded) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } else {
      setState(() {
        _submitting = false;
        _errorText =
            result.errorMessage ??
            tr(
              'Não foi possível autorizar o controle remoto. O QR pode ter expirado ou o certificado não corresponde.',
            );
      });
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    setState(() {
      _uriController.text = text;
      _errorText = null;
    });
  }

  Widget _buildInlineErrorBanner() {
    if (_errorText == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: StatusBanner(
        key: const ValueKey('pin_sheet_error_banner'),
        tone: StatusBannerTone.error,
        icon: Icons.error_outline,
        liveRegion: true,
        announcement: _errorText!,
        child: Text(_errorText!),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final canScanLan = widget.discoverDevices != null || !kIsWeb;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AccessibleSectionHeader.sheet(
              title: widget.pcName != null && widget.pcName!.isNotEmpty
                  ? tr('Parear {pc} sem câmera', {'pc': widget.pcName!})
                  : tr('Parear sem câmera'),
              headingLevel: 2,
              titleStyle: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              tr(
                'Abra "Parear dispositivo" na bandeja do PC e digite o PIN de 6 dígitos ou cole o código copiado.',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            SegmentedButton<_PinPairingMode>(
              segments: [
                ButtonSegment(
                  value: _PinPairingMode.pin,
                  icon: const Icon(Icons.pin_outlined, size: 18),
                  label: Text(tr('PIN (6 dígitos)')),
                ),
                ButtonSegment(
                  value: _PinPairingMode.pasteUri,
                  icon: const Icon(Icons.content_paste, size: 18),
                  label: Text(tr('Colar código')),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: _submitting
                  ? null
                  : (selection) => setState(() {
                      _mode = selection.first;
                      _errorText = null;
                    }),
            ),
            const SizedBox(height: 12),
            if (_mode == _PinPairingMode.pin) ...[
              if (_discoveredDevices.isNotEmpty || _discovering) ...[
                AccessibleSectionHeader.section(
                  title: tr('PCs encontrados na rede:'),
                  headingLevel: 3,
                  titleStyle: theme.textTheme.labelMedium,
                  trailing: canScanLan
                      ? AccessibleIconButton(
                          key: const ValueKey('pin_sheet_rescan_button'),
                          tooltip: tr('Buscar PCs na rede'),
                          iconSize: 18,
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: _discovering
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    semanticsLabel: tr(
                                      'Buscando PCs na rede...',
                                    ),
                                  ),
                                )
                              : const Icon(Icons.refresh),
                          onPressed: (_submitting || _discovering)
                              ? null
                              : _runDiscovery,
                        )
                      : null,
                ),
                if (_discovering) ...[
                  const SizedBox(height: 6),
                  AccessibleStatusRegion(
                    announcement: tr('Buscando PCs na rede...'),
                    assertiveness: Assertiveness.polite,
                    child: Row(
                      key: const ValueKey('pin_sheet_scanning_indicator'),
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: tr('Buscando PCs na rede...'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('Buscando PCs na rede...'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_discoveredDevices.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final dev in _discoveredDevices)
                        ActionChip(
                          avatar: const Icon(Icons.computer, size: 16),
                          label: Text('${dev.name} (${dev.ip})'),
                          visualDensity: VisualDensity.compact,
                          onPressed: _submitting
                              ? null
                              : () => setState(() {
                                  _hostController.text = dev.ip;
                                  _httpPort = dev.port;
                                  _errorText = null;
                                }),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
              ],
              TextField(
                key: const ValueKey('pin_sheet_host_field'),
                controller: _hostController,
                enabled: !_submitting,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: tr('IP do PC (LAN ou Tailscale)'),
                  hintText: '192.168.1.42',
                  prefixIcon: const Icon(Icons.computer),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('pin_sheet_pin_field'),
                controller: _pinController,
                enabled: !_submitting,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                maxLength: 7,
                decoration: InputDecoration(
                  labelText: tr('PIN de 6 dígitos'),
                  hintText: '123 456',
                  prefixIcon: const Icon(Icons.dialpad),
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('pin_sheet_check_code_field'),
                controller: _checkCodeController,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitting ? null : _submitPin(),
                decoration: InputDecoration(
                  labelText: tr('Código de verificação (opcional)'),
                  hintText: 'A1B2-C3D4',
                  helperText: tr(
                    'Opcional: confira o código exibido no PC para validar o certificado antes do envio.',
                  ),
                  prefixIcon: const Icon(Icons.verified_user_outlined),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              _buildInlineErrorBanner(),
              FilledButton.icon(
                key: const ValueKey('pin_sheet_submit_button'),
                onPressed: _submitting ? null : _submitPin,
                icon: _submitting
                    ? const ExcludeSemantics(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : const Icon(Icons.lock_open),
                label: Text(tr('Parear com PIN')),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ] else ...[
              TextField(
                key: const ValueKey('pin_sheet_uri_field'),
                controller: _uriController,
                enabled: !_submitting,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: tr(
                    'Código de pareamento (command://control-pair)',
                  ),
                  hintText: 'command://control-pair?ip=...',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: tr('Colar'),
                    onPressed: _submitting ? null : _pasteFromClipboard,
                    icon: const Icon(Icons.content_paste),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _buildInlineErrorBanner(),
              FilledButton.icon(
                key: const ValueKey('pin_sheet_submit_uri_button'),
                onPressed: _submitting ? null : _submitPastedUri,
                icon: _submitting
                    ? const ExcludeSemantics(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : const Icon(Icons.link),
                label: Text(tr('Parear com código')),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
