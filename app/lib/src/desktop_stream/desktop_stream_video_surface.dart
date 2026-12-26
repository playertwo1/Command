import 'package:material_ui/material_ui.dart';
import 'package:command/core/core.dart';
import 'desktop_stream_controller.dart';

/// Shared video frame surface used by both the inline preview card and the
/// fullscreen viewer. Isolates frame repaints inside a [RepaintBoundary] and
/// listens only to [DesktopStreamController.frameListenable].
class DesktopStreamVideoSurface extends StatelessWidget {
  const DesktopStreamVideoSurface({
    super.key,
    required this.controller,
    this.expand = false,
    this.canMarkRendered,
  });

  final DesktopStreamController controller;
  final bool expand;
  final bool Function()? canMarkRendered;

  @override
  Widget build(BuildContext context) {
    final semanticLabel = tr('Transmissão ao vivo da tela do PC');
    return RepaintBoundary(
      child: ValueListenableBuilder<DesktopStreamFrame>(
        valueListenable: controller.frameListenable,
        builder: (context, frame, _) {
          final textureId = frame.textureId;
          if (textureId != null) {
            return Semantics(
              image: true,
              label: semanticLabel,
              child: AspectRatio(
                aspectRatio: controller.aspectRatio > 0
                    ? controller.aspectRatio
                    : 16.0 / 9.0,
                child: Texture(textureId: textureId),
              ),
            );
          }

          final preview = frame.previewImage;
          if (preview != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (canMarkRendered == null || canMarkRendered!()) {
                controller.markRendered(preview);
              }
            });
            return Semantics(
              image: true,
              label: semanticLabel,
              child: RawImage(
                image: preview,
                fit: BoxFit.contain,
                width: expand ? double.infinity : null,
                height: expand ? double.infinity : null,
              ),
            );
          }

          final rawBytes = frame.rawBytes;
          if (rawBytes != null) {
            return AccessibleImage.memory(
              rawBytes,
              semanticLabel: semanticLabel,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              width: expand ? double.infinity : null,
              height: expand ? double.infinity : null,
            );
          }

          return const SizedBox.shrink();
        },
      ),
    );
  }
}
