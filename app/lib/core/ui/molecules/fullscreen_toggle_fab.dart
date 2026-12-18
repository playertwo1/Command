import 'package:command/core/i18n/i18n.dart';
import 'package:command/core/ui/atoms/fullscreen_fab.dart';
import 'package:material_ui/material_ui.dart';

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
    return FullscreenFab(
      isFullscreen: isFullscreen,
      onToggle: onPressed,
      enterTooltip: tr('Tela cheia'),
      exitTooltip: tr('Sair da tela cheia'),
    );
  }
}
