import 'package:command/core/i18n/i18n.dart';
import 'package:material_ui/material_ui.dart';

/// Shared mini FloatingActionButton for toggling fullscreen mode with
/// localized enter/exit tooltips and toggled semantics.
class FullscreenFab extends StatelessWidget {
  final bool isFullscreen;
  final VoidCallback onToggle;
  final String? enterTooltip;
  final String? exitTooltip;

  const FullscreenFab({
    super.key,
    required this.isFullscreen,
    required this.onToggle,
    this.enterTooltip,
    this.exitTooltip,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final tooltip = isFullscreen
        ? (exitTooltip ?? tr('Sair de tela cheia'))
        : (enterTooltip ?? tr('Entrar em tela cheia'));

    return MergeSemantics(
      child: Semantics(
        label: tooltip,
        toggled: isFullscreen,
        child: FloatingActionButton(
          onPressed: onToggle,
          mini: true,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          tooltip: tooltip,
          backgroundColor:
              colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
          foregroundColor: colorScheme.onSurface,
          child: Icon(
            isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
          ),
        ),
      ),
    );
  }
}
