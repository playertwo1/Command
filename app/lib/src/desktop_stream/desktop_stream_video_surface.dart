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
            final width = (frame.videoWidth ?? 1280).toDouble();
            final height = (frame.videoHeight ?? 720).toDouble();
            final textureChild = Semantics(
              image: true,
              label: semanticLabel,
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: width,
                  height: height,
                  child: Texture(textureId: textureId),
                ),
              ),
            );
            final sizedTexture = expand
                ? SizedBox.expand(child: textureChild)
                : textureChild;
            final sessionMessage = frame.sessionStateMessage;
            if (sessionMessage != null && sessionMessage.isNotEmpty) {
              final colors = CommandColors.of(context);
              return Stack(
                fit: expand ? StackFit.expand : StackFit.passthrough,
                alignment: Alignment.center,
                children: [
                  sizedTexture,
                  AccessibleStatusRegion(
                    announcement: sessionMessage,
                    assertiveness: Assertiveness.assertive,
                    child: Container(
                      color: colors.scrim,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.lock_outline,
                            color: colors.onScrim,
                            size: 28,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            sessionMessage,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: colors.onScrim,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }
            return sizedTexture;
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
