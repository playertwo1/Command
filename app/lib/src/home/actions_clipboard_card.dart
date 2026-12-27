import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../remote_input/clipboard_history_sheet.dart';
import '../services/signalr_service.dart';
import '../transfers/android_share_upload_helper.dart';

/// Self-contained clipboard synchronization card for the Actions tab.
class ActionsClipboardCard extends StatefulWidget {
  const ActionsClipboardCard({
    super.key,
    required this.client,
    required this.signalR,
  });

  final CommandClient? client;
  final SignalRService? signalR;

  @override
  State<ActionsClipboardCard> createState() => _ActionsClipboardCardState();
}

class _ActionsClipboardCardState extends State<ActionsClipboardCard> {
  bool _clipboardBusy = false;
  bool _autoClipboardSyncEnabled = false;

  @override
  void initState() {
    super.initState();
    _loadAutoClipboardSyncPreference();
  }

  @override
  void didUpdateWidget(covariant ActionsClipboardCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signalR != widget.signalR) {
      _loadAutoClipboardSyncPreference();
    }
  }

  Future<void> _loadAutoClipboardSyncPreference() async {
    if (kIsWeb) return;
    final signalR = widget.signalR;
    bool enabled;
    if (signalR != null) {
      enabled = await signalR.loadAutoClipboardSyncPreference();
    } else {
      final prefs = await SharedPreferences.getInstance();
      enabled =
          prefs.getBool(SignalRService.autoClipboardSyncPrefsKey) ?? false;
    }
    if (mounted && _autoClipboardSyncEnabled != enabled) {
      setState(() => _autoClipboardSyncEnabled = enabled);
    }
  }

  Future<void> _toggleAutoClipboardSync(bool enabled) async {
    if (kIsWeb) return;
    setState(() => _autoClipboardSyncEnabled = enabled);
    final signalR = widget.signalR;
    if (signalR != null) {
      await signalR.setAutoClipboardSyncEnabled(enabled);
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(SignalRService.autoClipboardSyncPrefsKey, enabled);
    }
  }

  String _clipboardPreview(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.length <= 48) return compact;
    return '${compact.substring(0, 48)}…';
  }

  Future<void> _sendClipboardToPc() async {
    if (_clipboardBusy) return;
    final client = widget.client;
    if (client == null) {
      showShareErrorSnackBar(
        context,
        tr(
          'Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.',
        ),
      );
      return;
    }

    setState(() => _clipboardBusy = true);
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (text == null || text.isEmpty) {
        if (mounted) {
          showShareErrorSnackBar(
            context,
            tr('A área de transferência deste dispositivo está vazia.'),
          );
        }
        return;
      }
      if (utf8.encode(text).length > kMaxClipboardUtf8Bytes) {
        if (mounted) {
          showShareErrorSnackBar(
            context,
            tr('O texto excede o limite de 64 KiB.'),
          );
        }
        return;
      }
      await client.setClipboardText(text);
      if (mounted) {
        final colors = CommandColors.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'Área de transferência enviada para o PC ({chars} caracteres).',
                {'chars': '${text.length}'},
              ),
              style: TextStyle(color: colors.onSuccess),
            ),
            backgroundColor: colors.success,
          ),
        );
      }
    } on ClipboardTooLargeException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('O texto excede o limite de 64 KiB.'),
        );
      }
    } on ClipboardUnauthorizedException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Permissão expirada. Confira o pareamento com o PC.'),
        );
      }
    } catch (_) {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Não foi possível enviar o texto para o PC. Confira a conexão.'),
        );
      }
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Future<void> _pullPcClipboard() async {
    if (_clipboardBusy) return;
    final client = widget.client;
    if (client == null) {
      showShareErrorSnackBar(
        context,
        tr(
          'Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.',
        ),
      );
      return;
    }

    setState(() => _clipboardBusy = true);
    try {
      final payload = await client.getClipboardText();
      if (!payload.hasText || payload.text == null || payload.text!.isEmpty) {
        if (mounted) {
          showShareErrorSnackBar(
            context,
            tr('A área de transferência do PC não contém texto.'),
          );
        }
        return;
      }
      await Clipboard.setData(ClipboardData(text: payload.text!));
      if (mounted) {
        final colors = CommandColors.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Texto do PC copiado: "{preview}"', {
                'preview': _clipboardPreview(payload.text!),
              }),
              style: TextStyle(color: colors.onSuccess),
            ),
            backgroundColor: colors.success,
          ),
        );
      }
    } on ClipboardTooLargeException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('A área de transferência do PC excede o limite de 64 KiB.'),
        );
      }
    } on ClipboardUnauthorizedException {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Permissão expirada. Confira o pareamento com o PC.'),
        );
      }
    } catch (_) {
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr(
            'Não foi possível ler a área de transferência do PC. Confira a conexão.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _clipboardBusy = false);
    }
  }

  Future<void> _openClipboardHistory() async {
    if (_clipboardBusy) return;
    final client = widget.client;
    if (client == null) {
      showShareErrorSnackBar(
        context,
        tr(
          'Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.',
        ),
      );
      return;
    }
    await ClipboardHistorySheet.show(context, client: client);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusTheme.of(context);
    final ctaBg = theme.colorScheme.primary;
    final ctaFg = theme.colorScheme.onPrimary;
    return Card(
      key: const Key('clipboard-sync-card'),
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.content_paste_rounded,
                  size: 20,
                  color: status.accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Área de Transferência'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        tr('Envie ou traga texto sob demanda (até 64 KiB)'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_clipboardBusy)
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: AccessibleProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: tr('Processando...'),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    key: const Key('home-send-clipboard-button'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ctaBg,
                      foregroundColor: ctaFg,
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.upload_rounded, size: 16),
                    label: Text(
                      tr('Enviar área de transferência'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    onPressed: _clipboardBusy ? null : _sendClipboardToPc,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('home-pull-clipboard-button'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text(
                      tr('Trazer do PC'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    onPressed: _clipboardBusy ? null : _pullPcClipboard,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('home-clipboard-history-button'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.history_rounded, size: 16),
                label: Text(
                  tr('Histórico'),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
                onPressed: (_clipboardBusy || widget.client == null)
                    ? null
                    : _openClipboardHistory,
              ),
            ),
            if (!kIsWeb) ...[
              const SizedBox(height: 8),
              Divider(
                height: 1,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
              ),
              SwitchListTile(
                key: const Key('home-auto-clipboard-sync-switch'),
                contentPadding: EdgeInsets.zero,
                value: _autoClipboardSyncEnabled,
                onChanged: _toggleAutoClipboardSync,
                title: Text(
                  tr('Sincronização automática do PC'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  tr(
                    'Copia textos do PC automaticamente (senhas e textos > 64 KiB são ignorados)',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
