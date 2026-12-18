import 'package:material_ui/material_ui.dart';

/// Switch row wrapper that requires a non-empty visible [label], merges label,
/// optional [subtitle], and [Switch] state into a single accessible toggle node
/// (WCAG 2.2 SC 1.3.1 / SC 4.1.2), and enforces accessible minimum target heights.
class LabeledSwitchRow extends StatelessWidget {
  final Key? switchKey;
  final String label;
  final String? semanticLabel;
  final TextStyle? labelStyle;
  final Widget? subtitle;
  final Widget? leading;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeThumbColor;
  final Color? activeTrackColor;
  final EdgeInsetsGeometry? padding;

  const LabeledSwitchRow({
    super.key,
    this.switchKey,
    required this.label,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.labelStyle,
    this.subtitle,
    this.leading,
    this.activeThumbColor,
    this.activeTrackColor,
    this.padding,
  }) : assert(label != '', 'LabeledSwitchRow requires a non-empty label.');

  static bool _isMobile(TargetPlatform platform) =>
      platform == TargetPlatform.android || platform == TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    assert(
      label.trim().isNotEmpty,
      'LabeledSwitchRow requires a non-empty label.',
    );

    final effectiveLabel = (semanticLabel ?? label).trim();
    assert(
      effectiveLabel.isNotEmpty,
      'LabeledSwitchRow requires a non-empty semantic label.',
    );

    final minHeight = _isMobile(Theme.of(context).platform) ? 48.0 : 24.0;

    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: onChanged != null,
        label: effectiveLabel,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: padding ?? EdgeInsets.zero,
            child: Row(
              children: [
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ExcludeSemantics(
                        child: Text(label, style: labelStyle),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        subtitle!,
                      ],
                    ],
                  ),
                ),
                Switch(
                  key: switchKey,
                  value: value,
                  activeThumbColor: activeThumbColor,
                  activeTrackColor: activeTrackColor,
                  onChanged: onChanged,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
