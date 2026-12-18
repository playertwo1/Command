import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Até 60°C verde, até 80°C âmbar, acima disso vermelho.
Color thermalColor(double? celsius, {CommandColors? colors}) {
  final c = colors ?? CommandColors.darkDefault;
  if (celsius == null) return c.neutral;
  if (celsius <= 60) return c.success;
  if (celsius <= 80) return c.warning;
  return c.danger;
}
