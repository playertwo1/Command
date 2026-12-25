import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Image wrapper that enforces WCAG 2.2 SC 1.1.1 (Non-text Content) by
/// requiring either a non-empty [semanticLabel] for informative images or
/// [decorative] set to `true` so assistive technology skips the image.
class AccessibleImage extends StatelessWidget {
  final String? _assetName;
  final Uint8List? _bytes;
  final String? semanticLabel;
  final bool decorative;
  final double? width;
  final double? height;
  final int? cacheWidth;
  final int? cacheHeight;
  final BoxFit? fit;
  final bool gaplessPlayback;
  final ImageErrorWidgetBuilder? errorBuilder;

  const AccessibleImage.asset(
    String name, {
    super.key,
    this.semanticLabel,
    this.decorative = false,
    this.width,
    this.height,
    this.cacheWidth,
    this.cacheHeight,
    this.fit,
    this.gaplessPlayback = false,
    this.errorBuilder,
  }) : _assetName = name,
       _bytes = null,
       assert(
         decorative
             ? semanticLabel == null
             : (semanticLabel != null && semanticLabel != ''),
         'AccessibleImage requires either a non-empty semanticLabel or decorative: true (never both).',
       );

  const AccessibleImage.memory(
    Uint8List bytes, {
    super.key,
    this.semanticLabel,
    this.decorative = false,
    this.width,
    this.height,
    this.cacheWidth,
    this.cacheHeight,
    this.fit,
    this.gaplessPlayback = false,
    this.errorBuilder,
  }) : _assetName = null,
       _bytes = bytes,
       assert(
         decorative
             ? semanticLabel == null
             : (semanticLabel != null && semanticLabel != ''),
         'AccessibleImage requires either a non-empty semanticLabel or decorative: true (never both).',
       );

  @override
  Widget build(BuildContext context) {
    assert(
      decorative || (semanticLabel != null && semanticLabel!.trim().isNotEmpty),
      'AccessibleImage requires a non-empty semanticLabel when decorative is false.',
    );

    if (_assetName != null) {
      return Image.asset(
        _assetName,
        width: width,
        height: height,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
        fit: fit,
        gaplessPlayback: gaplessPlayback,
        errorBuilder: errorBuilder,
        semanticLabel: decorative ? null : semanticLabel,
        excludeFromSemantics: decorative,
      );
    }

    return Image.memory(
      _bytes!,
      width: width,
      height: height,
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
      fit: fit,
      gaplessPlayback: gaplessPlayback,
      errorBuilder: errorBuilder,
      semanticLabel: decorative ? null : semanticLabel,
      excludeFromSemantics: decorative,
    );
  }
}
