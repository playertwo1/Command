import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

import 'desktop_stream_controller.dart';

/// Feature-local quality preset popup menu shared by embedded and fullscreen
/// desktop stream viewers.
class StreamQualityPresetMenu extends StatelessWidget {
  final StreamQualityPreset selectedPreset;
  final ValueChanged<StreamQualityPreset> onSelected;
  final String tooltip;
  final Color? iconColor;
  final double iconSize;

  const StreamQualityPresetMenu({
    super.key,
    required this.selectedPreset,
    required this.onSelected,
    required this.tooltip,
    this.iconColor,
    this.iconSize = 20,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return PopupMenuButton<StreamQualityPreset>(
      tooltip: tooltip,
      icon: Icon(Icons.tune, color: iconColor, size: iconSize),
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final preset in StreamQualityPreset.values)
          PopupMenuItem(
            value: preset,
            child: Row(
              children: [
                if (preset == selectedPreset)
                  Icon(Icons.check, size: 16, color: primary)
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                Text(tr(preset.label)),
              ],
            ),
          ),
      ],
    );
  }
}
