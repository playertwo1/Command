import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import 'package:command/src/security/pin_guard_prompts.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'friendly_pc_error.dart';

class QuickCommandAction {
  final String actionType;
  final String targetId;
  final String title;
  final String reason;
  final bool requiresConfirmation;
  final bool isDestructive;

  const QuickCommandAction({
    required this.actionType,
    required this.targetId,
    required this.title,
    required this.reason,
    this.requiresConfirmation = true,
    this.isDestructive = false,
  });
}

/// Interpretador determinístico offline dos comandos rápidos locais.
class QuickCommandParser {
  static const Set<String> _obsidianCommands = {
    'abrir obsidian',
    'open obsidian',
    'launch obsidian',
  };

  static const Set<String> _orbitCommands = {
    'abrir orbit',
    'open orbit',
    'launch orbit',
  };

  static const Set<String> _openNotepadCommands = {
    'abrir bloco de notas',
    'abrir notepad',
    'open notepad',
    'launch notepad',
  };

  static const Set<String> _closeNotepadCommands = {
    'fechar bloco de notas',
    'encerrar notepad',
    'fechar notepad',
    'encerrar bloco de notas',
    'close notepad',
    'kill notepad',
    'stop notepad',
  };

  static const Set<String> _screenshotCommands = {
    'capturar tela',
    'print',
    'tirar print',
    'take screenshot',
    'screenshot',
    'capture screen',
    'take a screenshot',
  };

  /// Sugestões localizadas exibidas como chips tocáveis abaixo da barra.
  static List<String> localizedSuggestions() => [
        tr('abrir obsidian'),
        tr('capturar tela'),
        tr('abrir bloco de notas'),
        tr('fechar bloco de notas'),
        tr('abrir orbit'),
      ];

  static QuickCommandAction? parseLocalIntent(String input) {
    final clean = input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

    if (_obsidianCommands.contains(clean)) {
      return QuickCommandAction(
        actionType: 'app.launch',
        targetId: 'obsidian',
        title: tr('Abrir Obsidian'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
      );
    }

    if (_orbitCommands.contains(clean)) {
      return QuickCommandAction(
        actionType: 'app.launch',
        targetId: 'orbit',
        title: tr('Abrir Orbit'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
      );
    }

    if (_openNotepadCommands.contains(clean)) {
      return QuickCommandAction(
        actionType: 'app.launch',
        targetId: 'test_notepad',
        title: tr('Abrir Bloco de Notas'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
      );
    }

    if (_closeNotepadCommands.contains(clean)) {
      return QuickCommandAction(
        actionType: 'app.kill',
        targetId: 'test_notepad',
        title: tr('Encerrar Bloco de Notas'),
        reason: tr('Comando rápido local'),
        requiresConfirmation: true,
        isDestructive: true,
      );
    }

    if (_screenshotCommands.contains(clean)) {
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
  final BiometricGuardService? guardService;

  const LocalQuickCommandBar({
    super.key,
    required this.targetPcName,
    this.onTriggerAction,
    this.guardService,
  });

  @override
  State<LocalQuickCommandBar> createState() => _LocalQuickCommandBarState();
}

class _LocalQuickCommandBarState extends State<LocalQuickCommandBar> {
  final TextEditingController _controller = TextEditingController();
  bool _isProcessing = false;

  BiometricGuardService get _guard =>
      widget.guardService ?? BiometricGuardService.instance;
  static const Color barBackground = Color(0xFF161424);

  Color _accentOn(BuildContext context, Color bg) => ensureMinContrast(
        StatusTheme.of(context).accent,
        bg,
        minRatio: kWcagMinNormalTextContrast,
      );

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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Comando não reconhecido localmente: "{text}"', {'text': text})),
            backgroundColor: const Color(0xFF2E2A40),
          ),
        );
      }
    }
  }

  Future<void> _confirmAndExecute(QuickCommandAction action) async {
    Future<bool> showConfirmDialog(BuildContext dialogHostContext) async {
      final confirmed = await showDialog<bool>(
        context: dialogHostContext,
        builder: (ctx) {
          const dialogBg = Color(0xFF1A1829);
          final dialogAccent = _accentOn(ctx, dialogBg);
          final metadataBg = Color.alphaBlend(
            Colors.black.withValues(alpha: 0.3),
            dialogBg,
          );
          final metadataTextColor = ensureMinContrast(
            Colors.white38,
            metadataBg,
            minRatio: kWcagMinNormalTextContrast,
          );
          return AlertDialog(
            backgroundColor: dialogBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Text(
              tr('Confirmar Ação Rápida'),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  action.title,
                  style: TextStyle(
                    color: dialogAccent,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  action.reason,
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: 12),
                Text(
                  tr('PC-alvo: {targetPcName}', {
                    'targetPcName': widget.targetPcName,
                  }),
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: metadataBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    tr('Ação: {actionType} | Alvo: {targetId}', {
                      'actionType': action.actionType,
                      'targetId': action.targetId,
                    }),
                    style: TextStyle(color: metadataTextColor, fontSize: 12),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(
                  tr('Cancelar'),
                  style: const TextStyle(color: Colors.white60),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: dialogAccent,
                  foregroundColor: bestForegroundColor(dialogAccent),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(
                  tr('Executar Agora'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          );
        },
      );
      return confirmed == true;
    }

    final requiresPinGuard =
        action.isDestructive || action.actionType == 'app.kill';
    final authorized = requiresPinGuard
        ? await _guard.confirmAndAuthorizeCriticalAction(
            context,
            actionTitle: action.title,
            confirmDialog: showConfirmDialog,
          )
        : await showConfirmDialog(context);

    if (authorized && mounted && widget.onTriggerAction != null) {
      setState(() => _isProcessing = true);
      try {
        await widget.onTriggerAction!(action);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Ação "{title}" executada com sucesso!', {'title': action.title})),
              backgroundColor: const Color(0xFF2E7D32),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Falha ao executar ação: {error}', {'error': friendlyPcError(e)})),
              backgroundColor: Colors.redAccent,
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

  Future<void> _handleSuggestionTap(String command) async {
    if (_isProcessing) return;
    _controller.text = command;
    _controller.selection = TextSelection.collapsed(offset: command.length);
    await _handleCommand(command);
  }

  @override
  Widget build(BuildContext context) {
    final accent = _accentOn(context, barBackground);
    final suggestions = QuickCommandParser.localizedSuggestions();
    final chipLabelColor = ensureMinContrast(
      Theme.of(context).colorScheme.onSurfaceVariant,
      const Color(0xFF1E1B2E),
      minRatio: kWcagMinNormalTextContrast,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: barBackground,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent.withValues(alpha: 0.2)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              Icon(Icons.flash_on_outlined, color: accent, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: LabeledTextField(
                  controller: _controller,
                  labelText: tr('Comando rápido'),
                  hintText: tr('Comando rápido (ex: abrir obsidian, capturar tela)...'),
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    labelStyle: TextStyle(
                      color: ensureMinContrast(
                        Theme.of(context).colorScheme.onSurfaceVariant,
                        barBackground,
                        minRatio: kWcagMinNormalTextContrast,
                      ),
                      fontSize: 12,
                    ),
                    floatingLabelStyle: TextStyle(
                      color: accent,
                      fontSize: 11,
                    ),
                    hintStyle: TextStyle(
                      color: ensureMinContrast(
                        Theme.of(context).colorScheme.onSurfaceVariant,
                        barBackground,
                        minRatio: kWcagMinNormalTextContrast,
                      ),
                      fontSize: 13,
                    ),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  ),
                  onSubmitted: _handleCommand,
                ),
              ),
              if (_isProcessing)
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                )
              else
                AccessibleIconButton(
                  icon: Icon(Icons.arrow_forward_rounded, color: accent, size: 20),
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
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (int i = 0; i < suggestions.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Material(
                  color: const Color(0xFF1E1B2E),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: accent.withValues(alpha: 0.25),
                    ),
                  ),
                  child: InkWell(
                    key: Key('quick_command_chip_$i'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: _isProcessing
                        ? null
                        : () => _handleSuggestionTap(suggestions[i]),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        suggestions[i],
                        style: TextStyle(
                          color: chipLabelColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
