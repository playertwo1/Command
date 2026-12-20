import 'dart:ui';

/// Representa a geometria física de um monitor do host Windows (U3.1).
class RemoteMonitorBounds {
  final int index;
  final String deviceName;
  final int x;
  final int y;
  final int width;
  final int height;
  final bool isPrimary;
  final double scaleFactor;

  const RemoteMonitorBounds({
    required this.index,
    required this.deviceName,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.isPrimary,
    this.scaleFactor = 1.0,
  });

  double get aspectRatio => height <= 0 ? 16 / 9 : width / height;

  /// Converte coordenadas normalizadas [0..1] para pixels físicos do monitor,
  /// preservando origens negativas (ex.: monitor secundário à esquerda do primário).
  Offset toPhysicalPixel(double nx, double ny) {
    final clampedX = nx.clamp(0.0, 1.0);
    final clampedY = ny.clamp(0.0, 1.0);
    return Offset(
      x + clampedX * (width - 1).clamp(0, width),
      y + clampedY * (height - 1).clamp(0, height),
    );
  }
}

/// Transformação única e determinística entre área exibida (Flutter) e quadro remoto [0..1].
/// Rejeita toques nas margens (letterbox/pillarbox), considera zoom/pan e invalida
/// coordenadas quando monitor, DPI ou orientação mudam (U3.1 / U3.2).
class ViewportCoordinateMapper {
  final Size viewportSize;
  final Size frameSize;
  final double zoom;
  final Offset panOffset;
  final int generation;

  const ViewportCoordinateMapper({
    required this.viewportSize,
    required this.frameSize,
    this.zoom = 1.0,
    this.panOffset = Offset.zero,
    this.generation = 0,
  });

  /// Calcula o retângulo real do quadro (equivalente a BoxFit.contain) dentro do viewport.
  Rect get containedFrameRect {
    if (viewportSize.width <= 0 ||
        viewportSize.height <= 0 ||
        frameSize.width <= 0 ||
        frameSize.height <= 0) {
      return Rect.zero;
    }

    final viewportAspect = viewportSize.width / viewportSize.height;
    final frameAspect = frameSize.width / frameSize.height;

    double drawW;
    double drawH;
    if (viewportAspect > frameAspect) {
      drawH = viewportSize.height;
      drawW = drawH * frameAspect;
    } else {
      drawW = viewportSize.width;
      drawH = drawW / frameAspect;
    }

    final left = (viewportSize.width - drawW) / 2.0;
    final top = (viewportSize.height - drawH) / 2.0;
    return Rect.fromLTWH(left, top, drawW, drawH);
  }

  /// Mapeia um toque na tela exibida para coordenadas normalizadas [0..1].
  /// Retorna `null` se o toque cair fora do quadro (margem), se o zoom for inválido
  /// ou se a geração esperada não coincidir com a geração atual.
  Offset? mapTapToNormalized(Offset localPoint, {int? expectedGeneration}) {
    if (expectedGeneration != null && expectedGeneration != generation) {
      return null;
    }
    if (zoom <= 0 || !zoom.isFinite) {
      return null;
    }

    final rect = containedFrameRect;
    if (rect.isEmpty) {
      return null;
    }

    // Desfaz zoom e pan centrados no meio do viewport
    final center = Offset(viewportSize.width / 2.0, viewportSize.height / 2.0);
    final unpanned = localPoint - panOffset;
    final framePoint = Offset(
      center.dx + (unpanned.dx - center.dx) / zoom,
      center.dy + (unpanned.dy - center.dy) / zoom,
    );

    if (!rect.contains(framePoint)) {
      return null;
    }

    final nx = (framePoint.dx - rect.left) / rect.width;
    final ny = (framePoint.dy - rect.top) / rect.height;
    return Offset(nx.clamp(0.0, 1.0), ny.clamp(0.0, 1.0));
  }

  /// Verifica se o deslocamento acumulado deve preservar deltas relativos sem perda.
  static List<Offset> splitRelativeDelta(double dx, double dy, {double maxPerAxis = 1000.0}) {
    if (dx == 0 && dy == 0) return const [];
    final steps = <Offset>[];
    var remX = dx;
    var remY = dy;
    while (remX.abs() > 0.0001 || remY.abs() > 0.0001) {
      final stepX = remX.clamp(-maxPerAxis, maxPerAxis);
      final stepY = remY.clamp(-maxPerAxis, maxPerAxis);
      steps.add(Offset(stepX, stepY));
      remX -= stepX;
      remY -= stepY;
    }
    return steps;
  }
}
