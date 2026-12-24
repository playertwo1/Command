import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';

import 'integration_settings_widgets.dart';

/// Configuração do plugin Tuya / Smart Life — cobre também as marcas que são rebrand
/// da Tuya (Nova Digital, Positivo, RSmart, Elgin, Geonav...).
///
/// O pareamento é por QR e não exige conta de desenvolvedor: o usuário informa o
/// "Código de usuário" do app e escaneia. A ressalva importante está no aviso da tela —
/// só os apps **Smart Life** e **Tuya Smart** aceitam o scan; apps de marca recusam.
class TuyaSettingsPage extends StatefulWidget {
  const TuyaSettingsPage({super.key});

  @override
  State<TuyaSettingsPage> createState() => _TuyaSettingsPageState();
}

class _TuyaSettingsPageState extends State<TuyaSettingsPage> {
  final _userCodeCtrl = TextEditingController();

  bool _loading = true;
  String? _loadError;
  bool _busy = false;
  String? _qrBase64;
  int _secondsLeft = 0;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final s = await Injector.get<CommandClient>().getTuyaState(
        throwOnError: true,
      );
      if (!mounted) return;
      if (s != null) {
        Injector.get<SignalRService>().tuyaState.value =
            Map<String, dynamic>.from(s);
        _userCodeCtrl.text = (s['userCode'] ?? '') as String;
      }
      setState(() {
        _loading = false;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = friendlyPcError(e);
      });
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _userCodeCtrl.dispose();
    super.dispose();
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> _startPairing() async {
    final code = _userCodeCtrl.text.trim();
    if (code.isEmpty) {
      _snack(tr('Informe o código de usuário primeiro.'));
      return;
    }

    setState(() => _busy = true);
    try {
      final r = await Injector.get<CommandClient>().startTuyaPairing(code);
      setState(() {
        _qrBase64 = r['qrPng'] as String?;
        _secondsLeft = (r['expiresInSeconds'] as num?)?.toInt() ?? 120;
      });
      _startPolling();
    } catch (e) {
      _snack(friendlyPcError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Consulta a cada 3s se o usuário já escaneou, e conta o tempo restante do QR.
  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (!mounted) {
        timer.cancel();
        return;
      }

      setState(() => _secondsLeft = (_secondsLeft - 3).clamp(0, 999));

      try {
        final scanned = await Injector.get<CommandClient>().pollTuyaPairing();
        if (!scanned) return;

        timer.cancel();
        final state = await Injector.get<CommandClient>().getTuyaState();
        if (state != null && mounted) {
          Injector.get<SignalRService>().tuyaState.value =
              Map<String, dynamic>.from(state);
        }
        if (mounted) setState(() => _qrBase64 = null);
        _snack(tr('Conta vinculada!'));
      } catch (e) {
        // 410 = QR expirado: para o laço e deixa o usuário gerar outro.
        timer.cancel();
        if (mounted) setState(() => _qrBase64 = null);
        _snack(friendlyPcError(e));
      }
    });
  }

  Future<void> _refreshDevices() async {
    setState(() => _busy = true);
    try {
      final state = await Injector.get<CommandClient>().refreshTuyaDevices();
      Injector.get<SignalRService>().tuyaState.value =
          Map<String, dynamic>.from(state);
      _snack(tr('Dispositivos atualizados.'));
    } catch (e) {
      _snack(friendlyPcError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revokeAccount() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Desvincular conta Tuya')),
        content: Text(
          tr(
            'Remove a sessão salva neste PC. Seus aparelhos continuam pareados no Smart Life.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Desvincular')),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final state = await Injector.get<CommandClient>().revokeTuyaAccount();
      Injector.get<SignalRService>().tuyaState.value =
          Map<String, dynamic>.from(state);
      setState(() {
        _qrBase64 = null;
        _userCodeCtrl.clear();
      });
      _snack(tr('Conta desvinculada.'));
    } catch (e) {
      _snack(friendlyPcError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = Injector.get<SignalRService>().tuyaState.watch(context);
    final paired = state['paired'] == true;
    final pushOn = state['push'] == true;
    final devices = (state['devices'] as List? ?? const []);

    return IntegrationSettingsScaffold(
      title: 'Tuya / Smart Life',
      loading: _loading,
      errorMessage: _loadError,
      onRetry: _loadState,
      children: [
        _statusCard(paired, pushOn, devices.length),
        const SizedBox(height: 16),
        if (!paired || _qrBase64 != null) ...[
          _guideCard(),
          const SizedBox(height: 16),
          LabeledTextField(
            controller: _userCodeCtrl,
            labelText: tr('Código de usuário'),
            hintText: tr('ex.: BxYZNPJ'),
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _busy ? null : _startPairing,
            icon: const Icon(Icons.qr_code_2),
            label: Text(
              _qrBase64 == null ? tr('Gerar QR') : tr('Gerar outro QR'),
            ),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
          ),
        ],
        if (_qrBase64 != null) ...[const SizedBox(height: 16), _qrCard()],
        if (paired) ...[
          const SizedBox(height: 16),
          _devicesCard(devices),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _revokeAccount,
            icon: const Icon(Icons.link_off),
            label: Text(tr('Desvincular conta')),
          ),
        ],
        const SizedBox(height: 16),
        _oemWarningCard(),
      ],
    );
  }

  Widget _statusCard(bool paired, bool pushOn, int deviceCount) {
    final colors = CommandColors.of(context);
    return Card(
      child: ListTile(
        leading: Icon(
          paired ? Icons.cloud_done : Icons.cloud_off,
          color: paired ? colors.success : colors.neutral,
        ),
        title: Text(paired ? tr('Conta vinculada') : tr('Não vinculado')),
        subtitle: Text(
          paired
              ? tr('{count} dispositivo(s) · estado ao vivo {state}', {
                  'count': deviceCount,
                  'state': pushOn ? tr('ativo') : tr('reconectando...'),
                })
              : tr(
                  'Vincule sua conta Smart Life para usar botões de casa inteligente.',
                ),
        ),
      ),
    );
  }

  Widget _guideCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Onde achar o código de usuário'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'No app Smart Life (ou Tuya Smart):\n'
                '1. Aba "Eu" (canto inferior direito)\n'
                '2. Ícone de engrenagem (canto superior direito)\n'
                '3. "Conta e segurança"\n'
                '4. Role até o fim: "Código de usuário"',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _qrCard() {
    final colors = CommandColors.of(context);
    final qrBytes = Base64ImageCache.decode(_qrBase64);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              tr('Escaneie com o app Smart Life'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              tr('Aba "Home" → ícone de scan no topo direito.'),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            // O PNG vem pronto do backend (QRCoder): o app não tem lib de gerar QR.
            if (qrBytes != null)
              AccessibleImage.memory(
                qrBytes,
                semanticLabel: tr('QR code de pareamento da conta Tuya'),
                width: 240,
                height: 240,
                gaplessPlayback: true,
              )
            else
              const SizedBox(
                width: 240,
                height: 240,
                child: Icon(Icons.broken_image),
              ),
            const SizedBox(height: 8),
            Text(
              _secondsLeft > 0
                  ? tr('Expira em {seconds}s', {'seconds': _secondsLeft})
                  : tr('Expirado — gere outro'),
              style: TextStyle(
                fontSize: 12,
                color: _secondsLeft > 20 ? colors.muted : colors.warning,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _devicesCard(List<dynamic> devices) {
    return Card(
      child: Column(
        children: [
          ListTile(
            title: Text(tr('Dispositivos')),
            trailing: IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: tr('Buscar novos dispositivos na conta'),
              onPressed: _busy ? null : _refreshDevices,
            ),
          ),
          if (devices.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Text(
                tr(
                  'Nenhum dispositivo. Se acabou de adicionar um no app, toque em atualizar.',
                ),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ...devices.map((d) {
            final colors = CommandColors.of(context);
            final device = d as Map;
            final online = device['online'] == true;
            final room = (device['roomName'] as String?)?.trim();
            final roomPart = (room != null && room.isNotEmpty)
                ? '$room · '
                : '';
            return ListTile(
              dense: true,
              leading: Icon(
                online ? Icons.lightbulb : Icons.lightbulb_outline,
                color: online ? colors.warning : colors.neutral,
              ),
              title: Text('${device['name']}'),
              subtitle: Text(
                '$roomPart${device['productName'] ?? device['category']} · '
                '${online ? "online" : "offline"}',
                style: const TextStyle(fontSize: 12),
              ),
            );
          }),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              tr(
                'Atualizar consome cota da API da Tuya — use só ao adicionar aparelhos.',
              ),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _oemWarningCard() {
    return Card(
      color: CommandColors.of(context).warningContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Usa app de marca?'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'O scan só funciona nos apps Smart Life e Tuya Smart. Apps de marca '
                '(Nova Digital, Positivo, RSmart...) recusam com "please use the '
                'designated app to scan the code".\n\n'
                'Solução: remova o aparelho do app da marca e pareie de novo pelo '
                'Smart Life — é o mesmo hardware, funciona igual. Compartilhar o '
                'dispositivo não resolve.',
              ),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
