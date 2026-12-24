import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'integration_settings_widgets.dart';

/// Um campo da tela de uma integração com conta.
class IntegrationField {
  final String key;
  final String label;
  final String? hint;
  final bool secret;

  const IntegrationField(
    this.key,
    this.label, {
    this.hint,
    this.secret = false,
  });
}

/// Descrição de uma integração com conta (Home Assistant, Spotify, Twitch, YouTube).
/// Os textos ficam em português e são traduzidos com [tr] na tela.
/// O fluxo é o mesmo para todas, no PC: GET/POST/DELETE /api/integrations/{name}.
class AccountIntegrationSpec {
  final String name;
  final String title;
  final IconData icon;
  final String stateEvent;
  final List<IntegrationField> fields;

  /// Passo a passo para criar o app/token no serviço.
  final List<String> steps;

  /// Texto do botão principal (ex.: "Entrar com o Spotify").
  final String connectLabel;

  /// O login abre no navegador do PC (OAuth).
  final bool browserLogin;

  /// Resumo do estado ao vivo, mostrado quando conectado.
  final String? Function(Map<String, dynamic> state)? summary;

  const AccountIntegrationSpec({
    required this.name,
    required this.title,
    required this.icon,
    required this.stateEvent,
    required this.fields,
    required this.steps,
    this.connectLabel = 'Conectar',
    this.browserLogin = false,
    this.summary,
  });
}

String? _liveSummary(Map<String, dynamic> s) => s['live'] == true
    ? s['viewers'] != null
          ? tr('ao vivo, {count} assistindo', {'count': s['viewers']})
          : tr('ao vivo')
    : tr('fora do ar');

String? _spotifySummary(Map<String, dynamic> s) => s['track'] != null
    ? '${s['playing'] == true ? tr('tocando') : tr('pausado')}: ${s['track']}'
    : null;

const homeAssistantSpec = AccountIntegrationSpec(
  name: 'homeassistant',
  title: 'Home Assistant',
  icon: Icons.home_outlined,
  stateEvent: 'ReceiveHomeAssistantState',
  fields: [
    IntegrationField(
      'url',
      'Endereço',
      hint: 'http://homeassistant.local:8123',
    ),
    IntegrationField('token', 'Token de acesso de longa duração', secret: true),
  ],
  steps: [
    'No Home Assistant, abra o seu perfil (canto inferior esquerdo) → aba Segurança.',
    'Em "Tokens de acesso de longa duração", crie um token com o nome Command.',
    'Copie o token (ele só aparece uma vez) e cole aqui, com o endereço do Home Assistant.',
  ],
);

const spotifySpec = AccountIntegrationSpec(
  name: 'spotify',
  title: 'Spotify',
  icon: Icons.music_note,
  stateEvent: 'ReceiveSpotifyState',
  connectLabel: 'Entrar com o Spotify',
  summary: _spotifySummary,
  browserLogin: true,
  fields: [IntegrationField('clientId', 'Client ID')],
  steps: [
    'Entre em developer.spotify.com/dashboard e crie um app (Create app).',
    'Em "Redirect URIs", cadastre exatamente o endereço de retorno mostrado abaixo.',
    'Marque "Web API", salve e copie o Client ID para cá.',
    'Controlar a reprodução exige Spotify Premium.',
  ],
);

const twitchSpec = AccountIntegrationSpec(
  name: 'twitch',
  title: 'Twitch',
  icon: Icons.sensors,
  stateEvent: 'ReceiveTwitchState',
  connectLabel: 'Entrar com a Twitch',
  summary: _liveSummary,
  fields: [IntegrationField('clientId', 'Client ID')],
  steps: [
    'Entre em dev.twitch.tv/console/apps e registre um aplicativo.',
    'Em "URLs de redirecionamento OAuth" use http://localhost (não é usado).',
    'Em "Tipo de cliente", escolha Público. Copie o Client ID para cá.',
    'Ao conectar, a Twitch mostra um código: confirme em twitch.tv/activate.',
  ],
);

const youTubeSpec = AccountIntegrationSpec(
  name: 'youtube',
  title: 'YouTube',
  icon: Icons.smart_display_outlined,
  stateEvent: 'ReceiveYouTubeState',
  connectLabel: 'Entrar com o Google',
  summary: _liveSummary,
  browserLogin: true,
  fields: [
    IntegrationField(
      'clientId',
      'Client ID',
      hint: '….apps.googleusercontent.com',
    ),
    IntegrationField('clientSecret', 'Client Secret', secret: true),
  ],
  steps: [
    'No console.cloud.google.com, crie um projeto e ative a "YouTube Data API v3".',
    'Em "Tela de permissão OAuth", escolha Externo e adicione o seu e-mail como usuário de teste.',
    'Em Credenciais → Criar credenciais → ID do cliente OAuth → "App para computador".',
    'Copie o Client ID e o Client Secret para cá.',
  ],
);

/// Tela de configuração de uma integração com conta.
class AccountIntegrationPage extends StatefulWidget {
  final AccountIntegrationSpec spec;

  const AccountIntegrationPage({super.key, required this.spec});

  @override
  State<AccountIntegrationPage> createState() => _AccountIntegrationPageState();
}

class _AccountIntegrationPageState extends State<AccountIntegrationPage> {
  final Map<String, TextEditingController> _ctrls = {};
  AccountIntegrationStatus _status = const AccountIntegrationStatus();
  bool _loading = true;
  String? _loadError;
  bool _busy = false;
  Timer? _poll;

  AccountIntegrationSpec get spec => widget.spec;
  CommandClient get _client => Injector.get<CommandClient>();

  @override
  void initState() {
    super.initState();
    for (final f in spec.fields) {
      _ctrls[f.key] = TextEditingController();
    }
    Injector.get<SignalRService>().listenState(spec.stateEvent);
    _load(fillFields: true, initial: true);
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load({bool fillFields = false, bool initial = false}) async {
    if (initial && mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final s = await _client.integrations.getAccountIntegration(spec.name);
      if (!mounted) return;
      setState(() {
        _status = s;
        _loading = false;
        _loadError = null;
      });
      if (fillFields) {
        s.fields.forEach((k, v) {
          if (v.isNotEmpty) _ctrls[k]?.text = v;
        });
      }
      _watchLogin();
    } catch (e) {
      if (initial && mounted) {
        setState(() {
          _loading = false;
          _loadError = friendlyPcError(e);
        });
      }
    }
  }

  /// Enquanto o login está no navegador do PC, consulta até ele terminar.
  void _watchLogin() {
    final pending = _status.loginPending;
    if (pending && _poll == null) {
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => _load());
    } else if (!pending) {
      _poll?.cancel();
      _poll = null;
    }
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      final body = <String, String>{
        for (final f in spec.fields)
          if (_ctrls[f.key]!.text.trim().isNotEmpty)
            f.key: _ctrls[f.key]!.text.trim(),
      };
      final s = await _client.integrations.configureAccountIntegration(
        spec.name,
        body,
      );
      if (!mounted) return;
      setState(() => _status = s);
      _watchLogin();
      if (s.message != null) {
        _snack(s.message!);
      } else if (spec.browserLogin && s.loginPending) {
        _snack(tr('Continue o login no navegador do PC.'));
      }
    } catch (e) {
      _snack(friendlyPcError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    setState(() => _busy = true);
    try {
      final s = await _client.integrations.logoutAccountIntegration(spec.name);
      if (mounted) setState(() => _status = s);
    } catch (e) {
      _snack(friendlyPcError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final connected = _status.connected;
    final redirect = _status.redirectUri;
    return IntegrationSettingsScaffold(
      title: tr(spec.title),
      loading: _loading,
      errorMessage: _loadError,
      onRetry: () => _load(fillFields: true, initial: true),
      children: [
        _statusCard(),
        if (_status.userCode != null) ...[
          const SizedBox(height: 12),
          _deviceCodeCard(),
        ],
        const SizedBox(height: 16),
        IntegrationGuideCard(
          title: tr('Como configurar'),
          initiallyExpanded: !_status.configured,
          steps: [for (final step in spec.steps) tr(step)],
        ),
        if (redirect != null) ...[
          const SizedBox(height: 12),
          Text(tr('Endereço de retorno (Redirect URI)'), style: muted),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  redirect,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                ),
              ),
              IconButton(
                tooltip: tr('Copiar'),
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: redirect));
                  _snack(tr('Copiado.'));
                },
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        for (final f in spec.fields) ...[
          if (f.secret)
            IntegrationSecretField(
              controller: _ctrls[f.key]!,
              labelText: tr(f.label),
              hintText: _status.configured
                  ? tr('Guardado no PC (deixe vazio para manter)')
                  : (f.hint == null ? null : tr(f.hint!)),
            )
          else
            LabeledTextField(
              controller: _ctrls[f.key]!,
              labelText: tr(f.label),
              hintText: f.hint == null ? null : tr(f.hint!),
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
          const SizedBox(height: 12),
        ],
        IntegrationActionRow(
          busy: _busy,
          secondaryLabel: (connected || _status.configured)
              ? (connected ? tr('Desconectar') : tr('Esquecer'))
              : null,
          secondaryIcon: (connected || _status.configured)
              ? Icons.logout
              : null,
          onSecondaryPressed: (connected || _status.configured)
              ? _logout
              : null,
          primaryLabel: connected
              ? tr('Conectar de novo')
              : tr(spec.connectLabel),
          primaryIcon: spec.icon,
          onPrimaryPressed: _connect,
        ),
        if (spec.browserLogin) ...[
          const SizedBox(height: 8),
          Text(
            tr(
              'O login abre no navegador do PC, mesmo quando você toca aqui no celular.',
            ),
            style: muted,
          ),
        ],
      ],
    );
  }

  Widget _statusCard() {
    return Watch((context) {
      final live = Injector.get<SignalRService>().stateOf(spec.stateEvent);
      final connected = live['connected'] == true || _status.connected;
      final pending = _status.loginPending;
      final tone = connected
          ? StatusBannerTone.success
          : (pending ? StatusBannerTone.warning : StatusBannerTone.neutral);
      final account = (live['account'] as String?) ?? _status.account;
      final extra = connected ? spec.summary?.call(live) : null;
      final text = connected
          ? '${tr('Conectado')}${account != null ? ' — $account' : ''}${extra != null ? ' · $extra' : ''}'
          : pending
          ? tr('Aguardando o login…')
          : (_status.message ?? tr('Desconectado.'));
      return IntegrationStatusCard(
        tone: tone,
        icon: connected
            ? Icons.check_circle
            : (pending ? Icons.hourglass_top : Icons.link_off),
        text: text,
      );
    });
  }

  Widget _deviceCodeCard() {
    final code = _status.userCode ?? '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(tr('Confirme este código na página que abriu no PC:')),
            const SizedBox(height: 8),
            SelectableText(
              code,
              style: const TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.bold,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _status.verificationUri ?? '',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
