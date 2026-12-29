import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class UndoDeckIntent extends Intent {
  const UndoDeckIntent();
}

class RedoDeckIntent extends Intent {
  const RedoDeckIntent();
}

class CopyButtonIntent extends Intent {
  const CopyButtonIntent();
}

class CutButtonIntent extends Intent {
  const CutButtonIntent();
}

class PasteButtonIntent extends Intent {
  const PasteButtonIntent();
}

class DeleteButtonIntent extends Intent {
  const DeleteButtonIntent();
}

/// Returns true when keyboard shortcuts should be ignored because the route is
/// obscured by a dialog/push route or an [EditableText] currently owns focus.
bool shouldIgnoreDeckShortcut(BuildContext context, {required bool mounted}) {
  if (!mounted) return true;
  final route = ModalRoute.of(context);
  if (route != null && !route.isCurrent) return true;
  final focusContext = FocusManager.instance.primaryFocus?.context;
  if (focusContext != null) {
    if (focusContext.widget is EditableText ||
        focusContext.findAncestorWidgetOfExactType<EditableText>() != null) {
      return true;
    }
  }
  return false;
}

const Map<ShortcutActivator, Intent>
deckDesktopShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.keyZ, control: true): UndoDeckIntent(),
  SingleActivator(LogicalKeyboardKey.keyZ, meta: true): UndoDeckIntent(),
  SingleActivator(LogicalKeyboardKey.keyY, control: true): RedoDeckIntent(),
  SingleActivator(LogicalKeyboardKey.keyY, meta: true): RedoDeckIntent(),
  SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true):
      RedoDeckIntent(),
  SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
      RedoDeckIntent(),
  SingleActivator(LogicalKeyboardKey.keyC, control: true): CopyButtonIntent(),
  SingleActivator(LogicalKeyboardKey.keyC, meta: true): CopyButtonIntent(),
  SingleActivator(LogicalKeyboardKey.keyX, control: true): CutButtonIntent(),
  SingleActivator(LogicalKeyboardKey.keyX, meta: true): CutButtonIntent(),
  SingleActivator(LogicalKeyboardKey.keyV, control: true): PasteButtonIntent(),
  SingleActivator(LogicalKeyboardKey.keyV, meta: true): PasteButtonIntent(),
  SingleActivator(LogicalKeyboardKey.delete): DeleteButtonIntent(),
  SingleActivator(LogicalKeyboardKey.backspace): DeleteButtonIntent(),
};

Map<Type, Action<Intent>> buildDeckDesktopActions({
  required bool Function() shouldIgnore,
  required VoidCallback onUndo,
  required VoidCallback onRedo,
  required VoidCallback onCopy,
  required VoidCallback onCut,
  required VoidCallback onPaste,
  required VoidCallback onDelete,
}) {
  return <Type, Action<Intent>>{
    UndoDeckIntent: GuardedDeckAction<UndoDeckIntent>(
      shouldIgnore: shouldIgnore,
      onInvoke: onUndo,
    ),
    RedoDeckIntent: GuardedDeckAction<RedoDeckIntent>(
      shouldIgnore: shouldIgnore,
      onInvoke: onRedo,
    ),
    CopyButtonIntent: GuardedDeckAction<CopyButtonIntent>(
      shouldIgnore: shouldIgnore,
      onInvoke: onCopy,
    ),
    CutButtonIntent: GuardedDeckAction<CutButtonIntent>(
      shouldIgnore: shouldIgnore,
      onInvoke: onCut,
    ),
    PasteButtonIntent: GuardedDeckAction<PasteButtonIntent>(
      shouldIgnore: shouldIgnore,
      onInvoke: onPaste,
    ),
    DeleteButtonIntent: GuardedDeckAction<DeleteButtonIntent>(
      shouldIgnore: shouldIgnore,
      onInvoke: onDelete,
    ),
  };
}

class GuardedDeckAction<T extends Intent> extends Action<T> {
  final bool Function() shouldIgnore;
  final VoidCallback onInvoke;

  GuardedDeckAction({required this.shouldIgnore, required this.onInvoke});

  @override
  bool isEnabled(T intent) => !shouldIgnore();

  @override
  bool consumesKey(T intent) => !shouldIgnore();

  @override
  Object? invoke(T intent) {
    if (shouldIgnore()) return null;
    onInvoke();
    return null;
  }
}
