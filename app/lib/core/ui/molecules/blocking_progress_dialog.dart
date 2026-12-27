import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../atoms/accessible_progress_indicator.dart';

/// Runs [action] while displaying a non-dismissible modal progress dialog and
/// closes it safely when [action] completes or throws.
///
/// Checks mount state before dismissing so it never throws if the parent widget
/// unmounts while [action] is still in flight.
Future<T> runWithBlockingProgress<T>(
  BuildContext context, {
  required Future<T> Function() action,
  required String message,
  String? title,
  IconData icon = Icons.hourglass_top_rounded,
}) async {
  if (!context.mounted) {
    return action();
  }

  final rootNavigator = Navigator.of(context, rootNavigator: true);
  BuildContext? dialogContext;
  var dismissed = false;

  // Intentionally not awaited: showDialog resolves only after we pop it below.
  final dialogFuture = showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    builder: (ctx) {
      dialogContext = ctx;
      final theme = Theme.of(ctx);
      final accent = theme.colorScheme.primary;
      return PopScope(
        canPop: false,
        child: AlertDialog(
          title: title != null && title.isNotEmpty
              ? Row(
                  children: [
                    Icon(icon, size: 20, color: accent),
                    const SizedBox(width: 8),
                    Expanded(child: Text(title)),
                  ],
                )
              : null,
          content: Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: AccessibleProgressIndicator.decorative(
                  strokeWidth: 2.5,
                  color: accent,
                ),
              ),
              const SizedBox(width: 16),
              if (title == null || title.isEmpty) ...[
                Icon(icon, size: 18, color: accent),
                const SizedBox(width: 8),
              ],
              Expanded(child: Text(message, style: theme.textTheme.bodyMedium)),
            ],
          ),
        ),
      );
    },
  );
  unawaited(dialogFuture.whenComplete(() => dismissed = true));

  try {
    return await action();
  } finally {
    if (!dismissed) {
      if (dialogContext != null && dialogContext!.mounted) {
        Navigator.of(dialogContext!).pop();
      } else if (context.mounted &&
          rootNavigator.mounted &&
          rootNavigator.canPop()) {
        rootNavigator.pop();
      }
    }
  }
}
