import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Modal do configurador web para exibir um QR temporário de pareamento,
/// acompanhar o status em tempo real via polling e gerar novos códigos.
class PairingQrDialog extends StatefulWidget {
  final CommandClient? client;
  final Duration pollInterval;
  final Duration countdownInterval;
  final DateTime Function()? nowProvider;

  const PairingQrDialog({
    super.key,
    this.client,
    this.pollInterval = const Duration(seconds: 2),
    this.countdownInterval = const Duration(seconds: 1),
    this.nowProvider,
  });

  static Future<void> show(
    BuildContext context, {
    CommandClient? client,
    Duration pollInterval = const Duration(seconds: 2),
    Duration countdownInterval = const Duration(seconds: 1),
    DateTime Function()? nowProvider,
  }) =>
      showDialog<void>(
        context: context,
        builder: (_) => PairingQrDialog(
          client: client,
          pollInterval: pollInterval,
          countdownInterval: countdownInterval,
          nowProvider: nowProvider,
        ),
      );

  @override
  State<PairingQrDialog> createState() => _PairingQrDialogState();
}

enum _PairingUiState { loading, pending, paired, expired, error }

class _PairingQrDialogState extends State<PairingQrDialog> {
  PairingSession? _session;
  Uint8List? _qrBytes;
  _PairingUiState _uiState = _PairingUiState.loading;
  String? _errorMessage;
  Duration _remaining = Duration.zero;
  Timer? _countdownTimer;
  Timer? _pollTimer;
  bool _pollInFlight = false;
  int _generation = 0;

  CommandClient get _client => widget.client ?? Injector.get<CommandClient>();
  DateTime _nowUtc() => (widget.nowProvider?.call() ?? DateTime.now()).toUtc();

  @override
  void initState() {
    super.initState();
    _startSession();
  }

  @override
  void dispose() {
    _stopTimers();
    super.dispose();
  }

  void _stopTimers() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _startSession() async {
    final generation = ++_generation;
    _stopTimers();
    _pollInFlight = false;

    setState(() {
      _uiState = _PairingUiState.loading;
      _errorMessage = null;
    });

    try {
      final session = await _client.createPairingSession();
      if (!mounted || generation != _generation) return;

      final bytes = base64Decode(session.qrPngBase64);
      final remaining = session.expiresAtUtc.difference(_nowUtc());
      final expired = remaining <= Duration.zero;

      setState(() {
        _session = session;
        _qrBytes = bytes;
        _remaining = expired ? Duration.zero : remaining;
        _uiState = expired ? _PairingUiState.expired : _PairingUiState.pending;
      });

      if (!expired) {
        _startTimers(generation);
      }
    } catch (error) {
      if (!mounted || generation != _generation) return;
      final isForbidden =
          error is DioException && error.response?.statusCode == 403;
      setState(() {
        _uiState = _PairingUiState.error;
        _errorMessage = isForbidden
            ? tr('O pareamento por QR só está disponível no navegador aberto no próprio PC.')
            : tr('Não foi possível gerar o QR de pareamento.');
      });
    }
  }

  void _startTimers(int generation) {
    _countdownTimer = Timer.periodic(widget.countdownInterval, (_) {
      if (!mounted ||
          generation != _generation ||
          _uiState != _PairingUiState.pending) {
        return;
      }
      final session = _session;
      if (session == null) return;

      final remaining = session.expiresAtUtc.difference(_nowUtc());
      if (remaining <= Duration.zero) {
        _stopTimers();
        setState(() {
          _remaining = Duration.zero;
          _uiState = _PairingUiState.expired;
        });
      } else {
        setState(() => _remaining = remaining);
      }
    });

    _pollTimer = Timer.periodic(widget.pollInterval, (_) {
      _pollSessionStatus(generation);
    });
  }

  Future<void> _pollSessionStatus(int generation) async {
    if (_pollInFlight ||
        !mounted ||
        generation != _generation ||
        _uiState != _PairingUiState.pending) {
      return;
    }
    final session = _session;
    if (session == null || session.sessionId.isEmpty) return;

    _pollInFlight = true;
    try {
      final status = await _client.getPairingSessionStatus(session.sessionId);
      if (!mounted ||
          generation != _generation ||
          _uiState != _PairingUiState.pending) {
        return;
      }

      if (status.isPaired) {
        _stopTimers();
        setState(() => _uiState = _PairingUiState.paired);
      } else if (status.isExpired) {
        _stopTimers();
        setState(() {
          _remaining = Duration.zero;
          _uiState = _PairingUiState.expired;
        });
      }
    } catch (_) {
      // Transient polling errors are retried on the next tick.
    } finally {
      _pollInFlight = false;
    }
  }

  String _formatRemaining(Duration remaining) {
    final totalSeconds = (remaining.inMilliseconds / 1000).ceil().clamp(0, 3600);
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.qr_code_2, color: colors.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(tr('Parear dispositivo (QR)'))),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr('Escaneie este QR no app Command para parear deck, telemetria e controle remoto.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              _buildBody(context),
              if (_session != null && _session!.lanIp.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  tr('HTTPS: {ip}:{httpsPort}  ·  HTTP: {httpPort}', {
                    'ip': _session!.lanIp,
                    'httpsPort': _session!.httpsPort,
                    'httpPort': _session!.httpPort,
                  }),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_uiState == _PairingUiState.error)
          FilledButton.icon(
            onPressed: _startSession,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(tr('Tentar novamente')),
          )
        else
          OutlinedButton.icon(
            onPressed: _uiState == _PairingUiState.loading ? null : _startSession,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(tr('Atualizar QR')),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Fechar')),
        ),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    if (_uiState == _PairingUiState.loading) {
      final loadingLabel = tr('Gerando código QR de pareamento…');
      return AccessibleStatusRegion(
        announcement: loadingLabel,
        semanticLabel: loadingLabel,
        assertiveness: Assertiveness.polite,
        child: const SizedBox(
          height: 260,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    if (_uiState == _PairingUiState.error) {
      final errorText =
          _errorMessage ?? tr('Não foi possível gerar o QR de pareamento.');
      return AccessibleStatusRegion(
        announcement: errorText,
        assertiveness: Assertiveness.assertive,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 48, color: colors.error),
              const SizedBox(height: 12),
              Text(
                errorText,
                textAlign: TextAlign.center,
                style:
                    theme.textTheme.bodyMedium?.copyWith(color: colors.error),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_qrBytes != null)
          Opacity(
            opacity: _uiState == _PairingUiState.expired ? 0.35 : 1.0,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: AccessibleImage.memory(
                _qrBytes!,
                semanticLabel: tr('Código QR de pareamento'),
                width: 224,
                height: 224,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
          ),
        const SizedBox(height: 16),
        _buildStatusBanner(context),
      ],
    );
  }

  Widget _buildStatusBanner(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    switch (_uiState) {
      case _PairingUiState.paired:
        const green = Color(0xFF2E9E6B);
        final pairedText = tr('Dispositivo pareado com sucesso!');
        return AccessibleStatusRegion(
          announcement: pairedText,
          assertiveness: Assertiveness.polite,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: green.withValues(alpha: 0.14),
              border: Border.all(color: green.withValues(alpha: 0.45)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.check_circle_outline, color: green, size: 20),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    pairedText,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: green,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      case _PairingUiState.expired:
        final expiredText = tr(
          'QR expirado. Clique em Atualizar QR para gerar um novo código.',
        );
        return AccessibleStatusRegion(
          announcement: expiredText,
          assertiveness: Assertiveness.assertive,
          child: Text(
            expiredText,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      case _PairingUiState.pending:
        return AccessibleStatusRegion(
          announcement: tr('Código QR de pareamento pronto para leitura.'),
          assertiveness: Assertiveness.polite,
          child: Text(
            tr('Expira em {remaining}', {
              'remaining': _formatRemaining(_remaining),
            }),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      case _PairingUiState.loading:
      case _PairingUiState.error:
        return const SizedBox.shrink();
    }
  }
}
