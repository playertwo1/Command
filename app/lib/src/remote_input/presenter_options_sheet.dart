import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the modal options sheet for [PresenterPage].
Future<void> showPresenterOptionsSheet({
  required BuildContext context,
  required bool isAndroid,
  required bool motionPointerEnabled,
  required bool volumeKeysNavigateSlides,
  bool slidePreviewEnabled = true,
  required ValueChanged<bool> onMotionPointerChanged,
  required ValueChanged<bool> onVolumeKeysChanged,
  ValueChanged<bool>? onSlidePreviewChanged,
}) {
  final colors = CommandColors.of(context);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: colors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetContext) {
      return PresenterOptionsSheet(
        isAndroid: isAndroid,
        motionPointerEnabled: motionPointerEnabled,
        volumeKeysNavigateSlides: volumeKeysNavigateSlides,
        slidePreviewEnabled: slidePreviewEnabled,
        onMotionPointerChanged: onMotionPointerChanged,
        onVolumeKeysChanged: onVolumeKeysChanged,
        onSlidePreviewChanged: onSlidePreviewChanged,
        onClose: () => Navigator.of(sheetContext).pop(),
      );
    },
  );
}

/// Modal options sheet controlling live slide preview, gyroscope motion pointer,
/// and Android volume-key slide navigation for Presenter mode.
class PresenterOptionsSheet extends StatefulWidget {
  final bool isAndroid;
  final bool motionPointerEnabled;
  final bool volumeKeysNavigateSlides;
  final bool slidePreviewEnabled;
  final ValueChanged<bool> onMotionPointerChanged;
  final ValueChanged<bool> onVolumeKeysChanged;
  final ValueChanged<bool>? onSlidePreviewChanged;
  final VoidCallback onClose;

  const PresenterOptionsSheet({
    super.key,
    required this.isAndroid,
    required this.motionPointerEnabled,
    required this.volumeKeysNavigateSlides,
    this.slidePreviewEnabled = true,
    required this.onMotionPointerChanged,
    required this.onVolumeKeysChanged,
    this.onSlidePreviewChanged,
    required this.onClose,
  });

  @override
  State<PresenterOptionsSheet> createState() => _PresenterOptionsSheetState();
}

class _PresenterOptionsSheetState extends State<PresenterOptionsSheet> {
  late bool _motionPointerEnabled;
  late bool _volumeKeysNavigateSlides;
  late bool _slidePreviewEnabled;

  @override
  void initState() {
    super.initState();
    _motionPointerEnabled = widget.motionPointerEnabled;
    _volumeKeysNavigateSlides = widget.volumeKeysNavigateSlides;
    _slidePreviewEnabled = widget.slidePreviewEnabled;
  }

  @override
  void didUpdateWidget(covariant PresenterOptionsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.motionPointerEnabled != widget.motionPointerEnabled) {
      _motionPointerEnabled = widget.motionPointerEnabled;
    }
    if (oldWidget.volumeKeysNavigateSlides != widget.volumeKeysNavigateSlides) {
      _volumeKeysNavigateSlides = widget.volumeKeysNavigateSlides;
    }
    if (oldWidget.slidePreviewEnabled != widget.slidePreviewEnabled) {
      _slidePreviewEnabled = widget.slidePreviewEnabled;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = CommandColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Opções do apresentador'),
                    style: TextStyle(
                      color: colors.foreground,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                AccessibleIconButton(
                  key: const Key('presenter-options-close'),
                  tooltip: tr('Fechar opções do apresentador'),
                  icon: Icon(Icons.close_rounded, color: colors.muted),
                  onPressed: widget.onClose,
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (widget.onSlidePreviewChanged != null) ...[
              LabeledSwitchRow(
                switchKey: const Key('presenter-option-slide-preview-switch'),
                label: tr('Prévia ao vivo do slide'),
                labelStyle: TextStyle(
                  color: colors.foreground,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                subtitle: Text(
                  tr(
                    'Mostra uma prévia de baixo consumo da tela do PC acima dos controles.',
                  ),
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
                activeThumbColor: accent,
                value: _slidePreviewEnabled,
                padding: const EdgeInsets.symmetric(vertical: 8),
                onChanged: (value) {
                  setState(() {
                    _slidePreviewEnabled = value;
                  });
                  widget.onSlidePreviewChanged?.call(value);
                },
              ),
              Divider(color: colors.border, height: 16),
            ],
            LabeledSwitchRow(
              switchKey: const Key('presenter-option-motion-switch'),
              label: tr('Ponteiro por movimento (giroscópio)'),
              labelStyle: TextStyle(
                color: colors.foreground,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
              subtitle: Text(
                tr(
                  'Permite apontar movendo o celular. Desative para usar apenas os botões direcionais.',
                ),
                style: TextStyle(color: colors.muted, fontSize: 12),
              ),
              activeThumbColor: accent,
              value: _motionPointerEnabled,
              padding: const EdgeInsets.symmetric(vertical: 8),
              onChanged: (value) {
                setState(() {
                  _motionPointerEnabled = value;
                });
                widget.onMotionPointerChanged(value);
              },
            ),
            if (widget.isAndroid) ...[
              Divider(color: colors.border, height: 16),
              LabeledSwitchRow(
                switchKey: const Key('presenter-option-volume-switch'),
                label: tr('Botões de volume navegam os slides'),
                labelStyle: TextStyle(
                  color: colors.foreground,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                subtitle: Text(
                  tr(
                    'Desative para usar as teclas de volume no volume do sistema e do TalkBack.',
                  ),
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
                activeThumbColor: accent,
                value: _volumeKeysNavigateSlides,
                padding: const EdgeInsets.symmetric(vertical: 8),
                onChanged: (value) {
                  setState(() {
                    _volumeKeysNavigateSlides = value;
                  });
                  widget.onVolumeKeysChanged(value);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
