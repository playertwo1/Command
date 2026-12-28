import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Caixa de entrada SMS sob demanda (web/desktop) e controle opt-in no Android.
/// Nenhuma mensagem ou número é persistido em disco.
class SmsInboxPage extends StatefulWidget {
  final CommandClient? client;

  const SmsInboxPage({super.key, this.client});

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
  bool _togglingBridge = false;
  bool _bridgeConnected = false;
  bool _androidBridgeEnabled = false;
  String? _pageError;
  String? _threadError;
  String? _recipientError;
  String? _messageError;
  int _threadLoadSeq = 0;
  List<SmsThread> _threads = const [];
  SmsThread? _selectedThread;
  List<SmsMessage> _messages = const [];

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _canSend =>
      !_sending &&
      _recipientController.text.trim().isNotEmpty &&
      _messageController.text.trim().isNotEmpty;

  CommandClient? get _client {
    if (widget.client != null) return widget.client;
    try {
      return Injector.get<CommandClient>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _recipientController.addListener(_handleRecipientChanged);
    _messageController.addListener(_handleMessageChanged);
    unawaited(_refreshAll());
  }

  @override
  void dispose() {
    _recipientController.removeListener(_handleRecipientChanged);
    _messageController.removeListener(_handleMessageChanged);
    _recipientController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  void _handleRecipientChanged() {
    if (!mounted) return;
    if (_recipientError != null &&
        _recipientController.text.trim().isNotEmpty) {
      setState(() => _recipientError = null);
    } else {
      setState(() {});
    }
  }

  void _handleMessageChanged() {
    if (!mounted) return;
    if (_messageError != null && _messageController.text.trim().isNotEmpty) {
      setState(() => _messageError = null);
    } else {
      setState(() {});
    }
  }

  Future<void> _refreshAll() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _pageError = null;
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
          _pageError = tr('Conecte-se ao PC para acessar as mensagens SMS.');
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
        final currentSelected = _selectedThread;
        setState(() {
          _threads = threads;
          _loading = false;
          _pageError = null;
        });
        if (currentSelected != null &&
            _selectedThread?.threadId == currentSelected.threadId) {
          await _selectThread(currentSelected);
        }
      } else {
        _threadLoadSeq++;
        setState(() {
          _threads = const [];
          _messages = const [];
          _selectedThread = null;
          _threadError = null;
          _loadingMessages = false;
          _loading = false;
          _pageError = null;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _pageError = tr('Não foi possível carregar as mensagens SMS.');
      });
    }
  }

  Future<void> _toggleAndroidBridge(bool enabled) async {
    if (_togglingBridge) return;
    setState(() => _togglingBridge = true);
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
    } finally {
      if (mounted) {
        setState(() => _togglingBridge = false);
      }
    }
  }

  Future<void> _selectThread(SmsThread thread) async {
    final client = _client;
    if (client == null) return;
    final seq = ++_threadLoadSeq;
    setState(() {
      _selectedThread = thread;
      _recipientController.text = thread.address;
      _recipientError = null;
      _messages = const [];
      _threadError = null;
      _loadingMessages = true;
    });
    try {
      final msgs = await client.sms.getMessages(thread.threadId);
      if (!mounted ||
          seq != _threadLoadSeq ||
          _selectedThread?.threadId != thread.threadId) {
        return;
      }
      setState(() {
        _messages = msgs;
        _loadingMessages = false;
      });
    } catch (_) {
      if (!mounted ||
          seq != _threadLoadSeq ||
          _selectedThread?.threadId != thread.threadId) {
        return;
      }
      setState(() {
        _loadingMessages = false;
        _threadError = tr(
          'Não foi possível carregar as mensagens desta conversa.',
        );
      });
    }
  }

  void _clearSelectedThreadOnNarrowBack() {
    final previous = _selectedThread;
    _threadLoadSeq++;
    setState(() {
      _selectedThread = null;
      _messages = const [];
      _threadError = null;
      _loadingMessages = false;
      if (previous != null &&
          _recipientController.text.trim() == previous.address.trim()) {
        _recipientController.clear();
        _recipientError = null;
      }
    });
  }

  Future<void> _sendMessage() async {
    if (_sending) return;
    final client = _client;
    final address = _recipientController.text.trim();
    final body = _messageController.text.trim();
    if (address.isEmpty || body.isEmpty) {
      setState(() {
        _recipientError = address.isEmpty
            ? tr('Informe um número de destino.')
            : null;
        _messageError = body.isEmpty ? tr('Digite uma mensagem SMS.') : null;
      });
      return;
    }
    if (client == null) return;

    setState(() {
      _sending = true;
      _recipientError = null;
      _messageError = null;
    });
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

  String _formatThreadSemanticLabel(SmsThread thread) {
    final parts = <String>[thread.displayName];
    final snippet = thread.snippet.trim();
    if (snippet.isNotEmpty) {
      parts.add(snippet);
    }
    if (thread.unreadCount == 1) {
      parts.add(tr('1 mensagem não lida'));
    } else if (thread.unreadCount > 1) {
      parts.add(
        tr('{count} mensagens não lidas', {'count': '${thread.unreadCount}'}),
      );
    }
    return parts.join(', ');
  }

  String _senderLabelForMessage(SmsMessage msg) {
    if (!msg.isIncoming) {
      return tr('Você');
    }
    final threadName = _selectedThread?.displayName.trim() ?? '';
    if (threadName.isNotEmpty) return threadName;
    final address = msg.address.trim();
    if (address.isNotEmpty) return address;
    return tr('Contato');
  }

  String _messageSemanticLabel(SmsMessage msg, String sender) {
    if (msg.isIncoming) {
      return tr('Recebida de {sender}: {body}', {
        'sender': sender,
        'body': msg.body,
      });
    }
    return tr('Enviada por {sender}: {body}', {
      'sender': sender,
      'body': msg.body,
    });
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
              onChanged: _togglingBridge
                  ? null
                  : (v) => unawaited(_toggleAndroidBridge(v)),
            ),
          if (_pageError != null && _bridgeConnected)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: StatusBanner(
                tone: StatusBannerTone.error,
                icon: Icons.error_outline,
                liveRegion: true,
                announcement: _pageError!,
                child: Text(_pageError!),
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
                : _pageError != null && !_bridgeConnected
                ? Center(
                    child: SectionStateView(
                      kind: SectionStateKind.error,
                      title: _pageError!,
                      actionLabel: tr('Tentar novamente'),
                      actionIcon: Icons.refresh,
                      onAction: () => unawaited(_refreshAll()),
                    ),
                  )
                : !_bridgeConnected
                ? Center(
                    child: SectionStateView(
                      kind: SectionStateKind.offline,
                      icon: Icons.sms_failed_outlined,
                      title: tr('Ponte SMS offline'),
                      message: tr(
                        'Ative a ponte SMS no app Android pareado para visualizar e responder mensagens aqui.',
                      ),
                      actionLabel: tr('Tentar novamente'),
                      actionIcon: Icons.refresh,
                      onAction: () => unawaited(_refreshAll()),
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
                  onPressed: _clearSelectedThreadOnNarrowBack,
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
          selected: selected,
          excludeSemantics: true,
          semanticLabel: _formatThreadSemanticLabel(thread),
          onTap: () => unawaited(_selectThread(thread)),
          child: Container(
            decoration: BoxDecoration(
              color: selected ? scheme.secondaryContainer : scheme.surface,
              border: Border(
                left: BorderSide(
                  color: selected ? scheme.primary : Colors.transparent,
                  width: 3,
                ),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        thread.displayName,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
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
              : _threadError != null
              ? Center(
                  child: SectionStateView(
                    kind: SectionStateKind.error,
                    title: _threadError!,
                    actionLabel: tr('Tentar novamente'),
                    actionIcon: Icons.refresh,
                    onAction: _selectedThread != null
                        ? () => unawaited(_selectThread(_selectedThread!))
                        : null,
                  ),
                )
              : _messages.isEmpty
              ? Center(
                  child: Text(
                    _selectedThread != null
                        ? tr('Nenhuma mensagem nesta conversa ainda.')
                        : tr(
                            'Selecione uma conversa ou digite um número abaixo.',
                          ),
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
                    final sender = _senderLabelForMessage(msg);
                    final fgColor = msg.isIncoming
                        ? scheme.onSurface
                        : scheme.onPrimaryContainer;
                    return Align(
                      alignment: msg.isIncoming
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      child: Semantics(
                        container: true,
                        excludeSemantics: true,
                        label: _messageSemanticLabel(msg, sender),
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
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                sender,
                                style: textTheme.labelSmall?.copyWith(
                                  color: fgColor.withValues(alpha: 0.8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                msg.body,
                                style: textTheme.bodyMedium?.copyWith(
                                  color: fgColor,
                                ),
                              ),
                            ],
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
                errorText: _recipientError,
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
                      errorText: _messageError,
                      isDense: true,
                    ),
                    onSubmitted: (_) => unawaited(_sendMessage()),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: tr('Enviar SMS'),
                  onPressed: _canSend ? () => unawaited(_sendMessage()) : null,
                  icon: _sending
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: AccessibleProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: tr('Enviando SMS'),
                          ),
                        )
                      : Icon(
                          Icons.send,
                          color: _canSend
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
