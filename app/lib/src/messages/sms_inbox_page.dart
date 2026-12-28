import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Caixa de entrada SMS sob demanda (web/desktop) e controle opt-in no Android.
/// Nenhuma mensagem ou número é persistido em disco.
class SmsInboxPage extends StatefulWidget {
  const SmsInboxPage({super.key});

  @override
  State<SmsInboxPage> createState() => _SmsInboxPageState();
}

class _SmsInboxPageState extends State<SmsInboxPage> {
  static const _androidChannel = MethodChannel('command/sms_bridge');

  final _recipientController = TextEditingController();
  final _messageController = TextEditingController();

  bool _loading = true;
  bool _loadingMessages = false;
  bool _sending = false;
  bool _bridgeConnected = false;
  bool _androidBridgeEnabled = false;
  String? _error;
  List<SmsThread> _threads = const [];
  SmsThread? _selectedThread;
  List<SmsMessage> _messages = const [];

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  CommandClient? get _client {
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_refreshAll());
  }

  @override
  void dispose() {
    _recipientController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    if (_isAndroid) {
      try {
        final enabled = await _androidChannel.invokeMethod<bool>('isEnabled');
        if (mounted) {
          _androidBridgeEnabled = enabled == true;
        }
      } catch (_) {}
    }

    final client = _client;
    if (client == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _bridgeConnected = false;
          _error = tr('Conecte-se ao PC para acessar as mensagens SMS.');
        });
      }
      return;
    }

    try {
      final status = await client.sms.getStatus();
      if (!mounted) return;
      _bridgeConnected = status.connected;
      if (status.connected) {
        final threads = await client.sms.listThreads();
        if (!mounted) return;
        setState(() {
          _threads = threads;
          _loading = false;
        });
        if (_selectedThread != null) {
          await _selectThread(_selectedThread!);
        }
      } else {
        setState(() {
          _threads = const [];
          _messages = const [];
          _selectedThread = null;
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = tr('Não foi possível carregar as mensagens SMS.');
      });
    }
  }

  Future<void> _toggleAndroidBridge(bool enabled) async {
    try {
      if (enabled) {
        final granted = await _androidChannel.invokeMethod<bool>(
          'requestPermissions',
        );
        if (granted != true) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr(
                  'Permissões de SMS são necessárias para ativar a ponte no Android.',
                ),
              ),
            ),
          );
          return;
        }
      }
      final updated = await _androidChannel.invokeMethod<bool>('setEnabled', {
        'enabled': enabled,
      });
      if (!mounted) return;
      setState(() => _androidBridgeEnabled = updated == true);
      await _refreshAll();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Falha ao atualizar a configuração da ponte SMS.')),
        ),
      );
    }
  }

  Future<void> _selectThread(SmsThread thread) async {
    final client = _client;
    if (client == null) return;
    setState(() {
      _selectedThread = thread;
      _recipientController.text = thread.address;
      _loadingMessages = true;
      _error = null;
    });
    try {
      final msgs = await client.sms.getMessages(thread.threadId);
      if (!mounted) return;
      setState(() {
        _messages = msgs;
        _loadingMessages = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingMessages = false;
        _error = tr('Não foi possível carregar as mensagens desta conversa.');
      });
    }
  }

  Future<void> _sendMessage() async {
    final client = _client;
    final address = _recipientController.text.trim();
    final body = _messageController.text.trim();
    if (client == null || address.isEmpty || body.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      await client.sms.sendSms(address: address, body: body);
      if (!mounted) return;
      _messageController.clear();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('SMS enviado com sucesso.'))));
      if (_selectedThread != null) {
        await _selectThread(_selectedThread!);
      } else {
        await _refreshAll();
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Não foi possível enviar o SMS.'))),
      );
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Mensagens (SMS)')),
        actions: [
          IconButton(
            tooltip: tr('Atualizar conversas'),
            onPressed: _loading ? null : () => unawaited(_refreshAll()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_isAndroid)
            SwitchListTile(
              title: Text(tr('Ponte SMS sob demanda')),
              subtitle: Text(
                tr(
                  'Permite ler e responder SMS pelo Command no PC sem salvar mensagens em disco.',
                ),
              ),
              value: _androidBridgeEnabled,
              onChanged: (v) => unawaited(_toggleAndroidBridge(v)),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: StatusBanner(
                tone: StatusBannerTone.error,
                icon: Icons.error_outline,
                liveRegion: true,
                announcement: _error!,
                child: Text(_error!),
              ),
            ),
          Expanded(
            child: _loading
                ? Center(
                    child: AccessibleProgressIndicator(
                      strokeWidth: 2.5,
                      semanticsLabel: tr('Carregando mensagens SMS'),
                    ),
                  )
                : !_bridgeConnected
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.sms_failed_outlined,
                            size: 40,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            tr('Ponte SMS offline'),
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            tr(
                              'Ative a ponte SMS no app Android pareado para visualizar e responder mensagens aqui.',
                            ),
                            textAlign: TextAlign.center,
                            style: textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : _buildInboxBody(scheme, textTheme),
          ),
        ],
      ),
    );
  }

  Widget _buildInboxBody(ColorScheme scheme, TextTheme textTheme) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        final threadList = _buildThreadList(scheme, textTheme);
        final detailPane = _buildConversationPane(scheme, textTheme);
        if (wide) {
          return Row(
            children: [
              SizedBox(width: 300, child: threadList),
              const VerticalDivider(width: 1),
              Expanded(child: detailPane),
            ],
          );
        }
        if (_selectedThread == null) {
          return Column(
            children: [
              Expanded(child: threadList),
              const Divider(height: 1),
              _buildComposeBar(scheme),
            ],
          );
        }
        return Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: tr('Voltar para conversas'),
                  onPressed: () => setState(() => _selectedThread = null),
                  icon: const Icon(Icons.arrow_back),
                ),
                Expanded(
                  child: Text(
                    _selectedThread!.displayName,
                    style: textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(child: detailPane),
          ],
        );
      },
    );
  }

  Widget _buildThreadList(ColorScheme scheme, TextTheme textTheme) {
    if (_threads.isEmpty) {
      return Center(
        child: Text(
          tr('Nenhuma conversa SMS encontrada.'),
          style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return ListView.separated(
      itemCount: _threads.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final thread = _threads[index];
        final selected = _selectedThread?.threadId == thread.threadId;
        return AccessibleSurface(
          semanticLabel: '${thread.displayName}: ${thread.snippet}',
          onTap: () => unawaited(_selectThread(thread)),
          child: Container(
            color: selected ? scheme.secondaryContainer : scheme.surface,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        thread.displayName,
                        style: textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (thread.unreadCount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${thread.unreadCount}',
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.onPrimary,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  thread.snippet,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildConversationPane(ColorScheme scheme, TextTheme textTheme) {
    return Column(
      children: [
        Expanded(
          child: _loadingMessages
              ? Center(
                  child: AccessibleProgressIndicator(
                    strokeWidth: 2.5,
                    semanticsLabel: tr('Carregando conversa'),
                  ),
                )
              : _messages.isEmpty
              ? Center(
                  child: Text(
                    tr('Selecione uma conversa ou digite um número abaixo.'),
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final msg = _messages[index];
                    return Align(
                      alignment: msg.isIncoming
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        constraints: const BoxConstraints(maxWidth: 420),
                        decoration: BoxDecoration(
                          color: msg.isIncoming
                              ? scheme.surfaceContainerHighest
                              : scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          msg.body,
                          style: textTheme.bodyMedium?.copyWith(
                            color: msg.isIncoming
                                ? scheme.onSurface
                                : scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        const Divider(height: 1),
        _buildComposeBar(scheme),
      ],
    );
  }

  Widget _buildComposeBar(ColorScheme scheme) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _recipientController,
              decoration: InputDecoration(
                labelText: tr('Número de destino'),
                isDense: true,
              ),
              keyboardType: TextInputType.phone,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    decoration: InputDecoration(
                      labelText: tr('Mensagem SMS'),
                      isDense: true,
                    ),
                    onSubmitted: (_) => unawaited(_sendMessage()),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: tr('Enviar SMS'),
                  onPressed: _sending ? null : () => unawaited(_sendMessage()),
                  icon: _sending
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: AccessibleProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: tr('Enviando SMS'),
                          ),
                        )
                      : Icon(Icons.send, color: scheme.primary),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
