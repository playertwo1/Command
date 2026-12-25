import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class ViewportZoomInIntent extends Intent {
  const ViewportZoomInIntent();
}

class ViewportZoomOutIntent extends Intent {
  const ViewportZoomOutIntent();
}

class ViewportZoomResetIntent extends Intent {
  const ViewportZoomResetIntent();
}

/// Modifier-gated keyboard shortcut scope for zoomable viewports.
///
/// Binds `Ctrl/Cmd + =`, `Ctrl/Cmd + Shift + =`, `Ctrl/Cmd + +`,
/// `Ctrl/Cmd + Numpad+`, `Ctrl/Cmd + -`, `Ctrl/Cmd + Numpad-`,
/// `Ctrl/Cmd + 0`, and `Ctrl/Cmd + Numpad0` per WCAG 2.2 SC 2.1.1 (G202/G90)
/// and SC 2.1.4 (no single-character shortcuts).
class ViewportZoomShortcuts extends StatelessWidget {
  static const Map<ShortcutActivator, Intent> shortcuts = {
    SingleActivator(LogicalKeyboardKey.equal, control: true):
        ViewportZoomInIntent(),
    SingleActivator(LogicalKeyboardKey.equal, meta: true):
        ViewportZoomInIntent(),
    SingleActivator(LogicalKeyboardKey.equal, control: true, shift: true):
        ViewportZoomInIntent(),
    SingleActivator(LogicalKeyboardKey.equal, meta: true, shift: true):
        ViewportZoomInIntent(),
    SingleActivator(LogicalKeyboardKey.add, control: true):
        ViewportZoomInIntent(),
    SingleActivator(LogicalKeyboardKey.add, meta: true): ViewportZoomInIntent(),
    SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
        ViewportZoomInIntent(),
    SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true):
        ViewportZoomInIntent(),
    SingleActivator(LogicalKeyboardKey.minus, control: true):
        ViewportZoomOutIntent(),
    SingleActivator(LogicalKeyboardKey.minus, meta: true):
        ViewportZoomOutIntent(),
    SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
        ViewportZoomOutIntent(),
    SingleActivator(LogicalKeyboardKey.numpadSubtract, meta: true):
        ViewportZoomOutIntent(),
    SingleActivator(LogicalKeyboardKey.digit0, control: true):
        ViewportZoomResetIntent(),
    SingleActivator(LogicalKeyboardKey.digit0, meta: true):
        ViewportZoomResetIntent(),
    SingleActivator(LogicalKeyboardKey.numpad0, control: true):
        ViewportZoomResetIntent(),
    SingleActivator(LogicalKeyboardKey.numpad0, meta: true):
        ViewportZoomResetIntent(),
  };

  const ViewportZoomShortcuts({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onZoomReset,
    required this.child,
    this.enabled = true,
    this.autofocus = false,
    this.wrapWithFocus = true,
    this.focusNode,
  });

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomReset;
  final Widget child;
  final bool enabled;
  final bool autofocus;
  final bool wrapWithFocus;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final effectiveChild = wrapWithFocus
        ? Focus(
            focusNode: focusNode,
            autofocus: autofocus,
            skipTraversal: true,
            child: child,
          )
        : child;

    if (!enabled) {
      return effectiveChild;
    }

    return Shortcuts(
      shortcuts: shortcuts,
      child: Actions(
        actions: <Type, Action<Intent>>{
          ViewportZoomInIntent: CallbackAction<ViewportZoomInIntent>(
            onInvoke: (_) {
              onZoomIn();
              return null;
            },
          ),
          ViewportZoomOutIntent: CallbackAction<ViewportZoomOutIntent>(
            onInvoke: (_) {
              onZoomOut();
              return null;
            },
          ),
          ViewportZoomResetIntent: CallbackAction<ViewportZoomResetIntent>(
            onInvoke: (_) {
              onZoomReset();
              return null;
            },
          ),
        },
        child: effectiveChild,
      ),
    );
  }
}
