import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import 'friendly_pc_error.dart';

class QuickCommandAction {
  final String actionType;
  final String targetId;
  final String title;
  final String reason;
  final bool requiresConfirmation;

  const QuickCommandAction({
    required this.actionType,
    required this.targetId,
    required this.title,
    required this.reason,
    this.requiresConfirmation = true,
  });
}

/// Interpretador determinístico offline dos comandos rápidos locais.
class QuickCommandParser {
  static QuickCommandAction? parseLocalIntent(String input) {
    final clean = input.trim().toLowerCase();

    if (clean == 'abrir obsidian') {
      return QuickCommandAction(
        actionType: 'app.launch',
        targetId: 'obsidian',
        title: tr('Abrir Obsidian'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
      );
    }

    if (clean == 'abrir orbit') {
      return QuickCommandAction(
        actionType: 'app.launch',
        targetId: 'orbit',
        title: tr('Abrir Orbit'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
      );
    }

    if (clean == 'abrir bloco de notas' || clean == 'abrir notepad') {
      return QuickCommandAction(
        actionType: 'app.launch',
        targetId: 'test_notepad',
        title: tr('Abrir Bloco de Notas'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
      );
    }

    if (clean == 'fechar bloco de notas' ||
        clean == 'encerrar notepad' ||
        clean == 'fechar notepad' ||
        clean == 'encerrar bloco de notas') {
      return QuickCommandAction(
        actionType: 'app.kill',
        targetId: 'test_notepad',
        title: tr('Encerrar Bloco de Notas'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
      );
    }

    if (clean == 'capturar tela' || clean == 'print' || clean == 'tirar print') {
      return QuickCommandAction(
        actionType: 'screenshot.capture',
        targetId: 'primary_monitor',
        title: tr('Capturar Tela'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
      );
    }

    return null;
  }
}

/// Barra de comandos locais com ações tipadas e confirmação explícita.
class LocalQuickCommandBar extends StatefulWidget {
  final String targetPcName;
  final Future<void> Function(QuickCommandAction action)? onTriggerAction;

  const LocalQuickCommandBar({
    super.key,
    required this.targetPcName,
    this.onTriggerAction,
  });

  @override
  State<LocalQuickCommandBar> createState() => _LocalQuickCommandBarState();
}

class _LocalQuickCommandBarState extends State<LocalQuickCommandBar> {
  final TextEditingController _controller = TextEditingController();
  bool _isProcessing = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleCommand(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _isProcessing) return;

    final action = QuickCommandParser.parseLocalIntent(text);

    if (action != null) {
      _controller.clear();
      await _confirmAndExecute(action);
    } else {
      if (mounted) {
        final colors = CommandColors.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Comando não reconhecido localmente: "{text}"', {'text': text}),
              style: TextStyle(color: colors.foreground),
            ),
            backgroundColor: colors.elevated,
          ),
        );
      }
    }
  }

  Future<void> _confirmAndExecute(QuickCommandAction action) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final colors = CommandColors.of(ctx);
        return AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            tr('Confirmar Ação Rápida'),
            style: TextStyle(color: colors.foreground, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                action.title,
                style: TextStyle(
                  color: scheme.primary,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                action.reason,
                style: TextStyle(color: colors.muted, fontSize: 14),
              ),
              const SizedBox(height: 12),
              Text(
                tr('PC-alvo: {targetPcName}', {'targetPcName': widget.targetPcName}),
                style: TextStyle(color: colors.muted, fontSize: 13),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colors.shell,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.border),
                ),
                child: Text(
                  tr('Ação: {actionType} | Alvo: {targetId}', {'actionType': action.actionType, 'targetId': action.targetId}),
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Cancelar'), style: TextStyle(color: colors.muted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('Executar Agora'), style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (confirmed == true && widget.onTriggerAction != null) {
      setState(() => _isProcessing = true);
      try {
        await widget.onTriggerAction!(action);
        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr('Ação "{title}" executada com sucesso!', {'title': action.title}),
                style: TextStyle(color: colors.onSuccess),
              ),
              backgroundColor: colors.success,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          final colors = CommandColors.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr('Falha ao executar ação: {error}', {'error': friendlyPcError(e)}),
                style: TextStyle(color: colors.onDanger),
              ),
              backgroundColor: colors.danger,
            ),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _isProcessing = false);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = CommandColors.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Icon(Icons.flash_on_outlined, color: scheme.primary, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _controller,
              style: TextStyle(color: colors.foreground, fontSize: 14),
              decoration: InputDecoration(
                hintText: tr('Comando rápido (ex: abrir obsidian, capturar tela)...'),
                hintStyle: TextStyle(
                  color: ensureMinContrast(
                    colors.muted,
                    colors.surface,
                    minRatio: kWcagMinNormalTextContrast,
                  ),
                  fontSize: 13,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
              onSubmitted: _handleCommand,
            ),
          ),
          if (_isProcessing)
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary),
            )
          else
            AccessibleIconButton(
              icon: Icon(Icons.arrow_forward_rounded, color: scheme.primary, size: 20),
              tooltip: tr('Executar comando rápido'),
              splashRadius: 20,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => _handleCommand(_controller.text),
            ),
        ],
      ),
    );
  }
}
