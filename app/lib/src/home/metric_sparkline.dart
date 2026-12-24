import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Componente visual leve de sparkline (60s) para métricas de hardware (Command v0.2 - S5).
class MetricSparkline extends StatelessWidget {
  static const double _trendDeadband = 1.0;

  final List<double> values;
  final Color? lineColor;
  final double strokeWidth;
  final double minY;
  final double maxY;
  final double height;
  final double? width;
  final bool showLastDot;
  final String? metricLabel;
  final String unit;
  final int fractionDigits;
  final String? semanticLabel;

  const MetricSparkline({
    super.key,
    required this.values,
    this.lineColor,
    this.strokeWidth = 2.0,
    this.minY = 0.0,
    this.maxY = 100.0,
    this.height = 36.0,
    this.width,
    this.showLastDot = true,
    this.metricLabel,
    this.unit = '',
    this.fractionDigits = 1,
    this.semanticLabel,
  });

  String _formatValue(double value) =>
      '${value.toStringAsFixed(fractionDigits)}$unit';

  String _resolveSemanticLabel() {
    if (semanticLabel != null) {
      return semanticLabel!;
    }

    final trimmedMetric = metricLabel?.trim();
    final hasMetric = trimmedMetric != null && trimmedMetric.isNotEmpty;

    if (values.isEmpty) {
      return hasMetric
          ? tr('Gráfico de {metric} (60s): sem dados', {
              'metric': trimmedMetric,
            })
          : tr('Gráfico (60s): sem dados');
    }

    double minValue = values.first;
    double maxValue = values.first;
    for (int i = 1; i < values.length; i++) {
      final value = values[i];
      if (value < minValue) minValue = value;
      if (value > maxValue) maxValue = value;
    }

    final latestValue = values.last;
    final delta = latestValue - values.first;
    final String trend;
    if (values.length < 2 || delta.abs() <= _trendDeadband) {
      trend = tr('estável');
    } else if (delta > _trendDeadband) {
      trend = tr('em alta');
    } else {
      trend = tr('em queda');
    }

    final args = <String, Object?>{
      if (hasMetric) 'metric': trimmedMetric,
      'latest': _formatValue(latestValue),
      'min': _formatValue(minValue),
      'max': _formatValue(maxValue),
      'trend': trend,
    };

    return hasMetric
        ? tr(
            'Gráfico de {metric} (60s): atual {latest}, mín {min}, máx {max}, tendência {trend}',
            args,
          )
        : tr(
            'Gráfico (60s): atual {latest}, mín {min}, máx {max}, tendência {trend}',
            args,
          );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveLineColor = lineColor ?? StatusTheme.of(context).accent;
    final resolvedLabel = _resolveSemanticLabel();
    return Semantics(
      container: true,
      image: true,
      label: resolvedLabel,
      child: SizedBox(
        height: height,
        width: width ?? double.infinity,
        child: CustomPaint(
          painter: _SparklinePainter(
            values: values,
            lineColor: effectiveLineColor,
            strokeWidth: strokeWidth,
            minY: minY,
            maxY: maxY,
            showLastDot: showLastDot,
          ),
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final Color lineColor;
  final double strokeWidth;
  final double minY;
  final double maxY;
  final bool showLastDot;

  _SparklinePainter({
    required this.values,
    required this.lineColor,
    required this.strokeWidth,
    required this.minY,
    required this.maxY,
    required this.showLastDot,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;

    final double range = (maxY - minY) > 0 ? (maxY - minY) : 1.0;

    double getY(double val) {
      final clamped = val.clamp(minY, maxY);
      final normalized = (clamped - minY) / range;
      // Inverte o eixo Y: 100% no topo (y=0), 0% na base (y=size.height)
      return size.height -
          (normalized * (size.height - strokeWidth)) -
          (strokeWidth / 2);
    }

    if (values.length == 1) {
      final y = getY(values.first);
      final p1 = Offset(0, y);
      final p2 = Offset(size.width, y);
      final paint = Paint()
        ..color = lineColor
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke;
      canvas.drawLine(p1, p2, paint);
      return;
    }

    final double stepX = size.width / (values.length - 1);

    final linePath = Path();
    final fillPath = Path();

    final firstY = getY(values.first);
    linePath.moveTo(0, firstY);
    fillPath.moveTo(0, size.height);
    fillPath.lineTo(0, firstY);

    for (int i = 1; i < values.length; i++) {
      final x = i * stepX;
      final y = getY(values[i]);
      linePath.lineTo(x, y);
      fillPath.lineTo(x, y);
    }

    fillPath.lineTo(size.width, size.height);
    fillPath.close();

    // 1. Pinta o gradiente translúcido abaixo da curva
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          lineColor.withValues(alpha: 0.35),
          lineColor.withValues(alpha: 0.02),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill;

    canvas.drawPath(fillPath, fillPaint);

    // 2. Pinta a linha da métrica
    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    canvas.drawPath(linePath, strokePaint);

    // 3. Ponto no valor mais recente (última amostra)
    if (showLastDot) {
      final lastX = size.width;
      final lastY = getY(values.last);

      final dotGlow = Paint()
        ..color = lineColor.withValues(alpha: 0.4)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(lastX, lastY), 4.5, dotGlow);

      final dotSolid = Paint()
        ..color = lineColor
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(lastX, lastY), 2.5, dotSolid);
    }
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    if (oldDelegate.values.length != values.length) return true;
    for (int i = 0; i < values.length; i++) {
      if (oldDelegate.values[i] != values[i]) return true;
    }
    return oldDelegate.lineColor != lineColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.minY != minY ||
        oldDelegate.maxY != maxY;
  }
}
