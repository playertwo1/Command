import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Até 60°C verde, até 80°C âmbar, acima disso vermelho.
Color thermalColor(double? celsius, StatusTheme status) {
  if (celsius == null) return status.neutral;
  if (celsius <= 60) return status.success;
  if (celsius <= 80) return status.warning;
  return status.error;
}
