import 'package:command/core/i18n/i18n.dart';
import 'package:flutter/material.dart';

/// Shared fullscreen toggle floating action button with localized tooltip and
/// guaranteed 48x48dp minimum touch target.
class FullscreenToggleFab extends StatelessWidget {
  const FullscreenToggleFab({
    super.key,
    required this.isFullscreen,
    required this.onPressed,
  });

  final bool isFullscreen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return FloatingActionButton(
      onPressed: onPressed,
      mini: true,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      tooltip: isFullscreen ? tr('Sair da tela cheia') : tr('Tela cheia'),
      backgroundColor:
          colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
      foregroundColor: colorScheme.onSurface,
      child: Icon(
        isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
      ),
    );
  }
}
