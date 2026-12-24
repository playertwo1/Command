import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Feature-local modal bottom sheet frame shared by routine sheets.
class RoutineSheetFrame extends StatelessWidget {
  final List<Widget> children;

  const RoutineSheetFrame({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return SafeArea(
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: colors.border, width: 1.5),
            left: BorderSide(color: colors.border, width: 1.5),
            right: BorderSide(color: colors.border, width: 1.5),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// Feature-local elevated container for displaying routine step lists.
class RoutineStepsContainer extends StatelessWidget {
  final Widget child;

  const RoutineStepsContainer({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.elevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border),
      ),
      padding: const EdgeInsets.all(12),
      child: child,
    );
  }
}
