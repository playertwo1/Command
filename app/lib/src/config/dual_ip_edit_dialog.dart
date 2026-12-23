import 'package:command/core/core.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:material_ui/material_ui.dart';

/// Dialog for editing or clearing the LAN and Tailscale IP addresses of a paired
/// PC before probing its pinned TLS certificate.
class DualIpEditDialog extends StatefulWidget {
  final String pcName;
  final String? initialLanIp;
  final String? initialTailscaleIp;

  const DualIpEditDialog({
    super.key,
    required this.pcName,
    required this.initialLanIp,
    required this.initialTailscaleIp,
  });

  @override
  State<DualIpEditDialog> createState() => _DualIpEditDialogState();
}

class _DualIpEditDialogState extends State<DualIpEditDialog> {
  late final TextEditingController _lanCtrl;
  late final TextEditingController _tailscaleCtrl;
  String? _lanError;
  String? _tailscaleError;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _lanCtrl = TextEditingController(text: widget.initialLanIp ?? '');
    _tailscaleCtrl = TextEditingController(
      text: widget.initialTailscaleIp ?? '',
    );
  }

  @override
  void dispose() {
    _lanCtrl.dispose();
    _tailscaleCtrl.dispose();
    super.dispose();
  }

  String _sanitizeIpInput(String raw) {
    var value = raw
        .trim()
        .replaceAll('http://', '')
        .replaceAll('https://', '');
    if (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    if (value.contains(':')) {
      value = value.substring(0, value.indexOf(':'));
    }
    return value.trim();
  }

  void _submit() {
    final lan = _sanitizeIpInput(_lanCtrl.text);
    final tailscale = _sanitizeIpInput(_tailscaleCtrl.text);

    String? lanError;
    String? tailscaleError;
    String? formError;

    if (lan.isEmpty && tailscale.isEmpty) {
      formError = tr('Informe pelo menos um endereço (LAN ou Tailscale).');
    } else {
      if (lan.isNotEmpty && ReconnectionFallbackService.isTailscaleIp(lan)) {
        lanError = tr(
          'Endereços Tailscale (100.64.0.0/10) devem ir no campo Tailscale.',
        );
      }
      if (tailscale.isNotEmpty &&
          !ReconnectionFallbackService.isTailscaleIp(tailscale)) {
        tailscaleError = tr(
          'Informe um endereço Tailscale válido (faixa 100.64.0.0/10).',
        );
      }
    }

    if (formError != null || lanError != null || tailscaleError != null) {
      setState(() {
        _formError = formError;
        _lanError = lanError;
        _tailscaleError = tailscaleError;
      });
      return;
    }

    Navigator.pop(context, (
      lanIp: lan.isEmpty ? null : lan,
      tailscaleIp: tailscale.isEmpty ? null : tailscale,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Atualizar IP')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Atualize ou limpe os endereços LAN e Tailscale de "{pcName}". Novos endereços têm o certificado fixado verificado antes de salvar.',
                {'pcName': widget.pcName},
              ),
            ),
            const SizedBox(height: 12),
            LabeledTextField(
              key: const Key('update_pc_lan_ip_field'),
              controller: _lanCtrl,
              autofocus: true,
              labelText: tr('IP LAN'),
              hintText: '192.168.x.x',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                errorText: _lanError,
                errorMaxLines: 2,
                suffixIcon: _lanCtrl.text.isEmpty
                    ? null
                    : AccessibleIconButton(
                        key: const Key('btn_clear_lan_ip'),
                        icon: const Icon(Icons.clear),
                        tooltip: tr('Limpar IP LAN'),
                        onPressed: () {
                          _lanCtrl.clear();
                          setState(() {
                            _lanError = null;
                            _formError = null;
                          });
                        },
                      ),
              ),
              onChanged: (_) => setState(() {
                _lanError = null;
                _formError = null;
              }),
            ),
            const SizedBox(height: 12),
            LabeledTextField(
              key: const Key('update_pc_tailscale_ip_field'),
              controller: _tailscaleCtrl,
              labelText: tr('IP Tailscale'),
              hintText: '100.64.x.x',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                errorText: _tailscaleError,
                errorMaxLines: 2,
                suffixIcon: _tailscaleCtrl.text.isEmpty
                    ? null
                    : AccessibleIconButton(
                        key: const Key('btn_clear_tailscale_ip'),
                        icon: const Icon(Icons.clear),
                        tooltip: tr('Limpar IP Tailscale'),
                        onPressed: () {
                          _tailscaleCtrl.clear();
                          setState(() {
                            _tailscaleError = null;
                            _formError = null;
                          });
                        },
                      ),
              ),
              onChanged: (_) => setState(() {
                _tailscaleError = null;
                _formError = null;
              }),
            ),
            if (_formError != null) ...[
              const SizedBox(height: 12),
              StatusBanner(
                key: const Key('dual_ip_form_error_banner'),
                tone: StatusBannerTone.error,
                icon: Icons.error_outline,
                liveRegion: true,
                announcement: _formError!,
                child: Text(_formError!),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          key: const Key('btn_confirm_update_pc_ip'),
          onPressed: _submit,
          child: Text(tr('Verificar e salvar')),
        ),
      ],
    );
  }
}
