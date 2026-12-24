import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/buttons/button_look.dart';
import 'package:command/src/stream_deck/buttons/colors.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

class ProfileBackdrop extends StatelessWidget {
  final DeckProfile? profile;

  const ProfileBackdrop({super.key, required this.profile});

  Widget _backdropImage(String image) {
    final bytes = Base64ImageCache.decode(image);
    if (bytes == null) return const SizedBox.shrink();
    if (buttonImageKind(bytes) == ButtonImageKind.svg) {
      return SvgPicture.memory(bytes, fit: BoxFit.cover);
    }
    return AccessibleImage.memory(
      bytes,
      decorative: true,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = profile;
    if (current == null) return const SizedBox.expand();
    final start = parseHexColor(current.backgroundColor);
    final end = parseHexColor(current.backgroundColorEnd);
    final decoration = start == null
        ? null
        : (end != null && end.toARGB32() != start.toARGB32()
              ? BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [start, end],
                  ),
                )
              : BoxDecoration(color: start));
    final image = current.backgroundImageBase64;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (decoration != null) DecoratedBox(decoration: decoration),
        if (image != null && image.isNotEmpty) _backdropImage(image),
      ],
    );
  }
}
