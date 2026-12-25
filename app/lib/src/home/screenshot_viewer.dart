import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';
import 'package:command/core/core.dart';

enum AnnotationMode { none, pen, rectangle }

class AnnotationItem {
  final AnnotationMode mode;
  final Color color;
  final double strokeWidth;
  final List<Offset> points;
  final Rect? rect;

  const AnnotationItem({
    required this.mode,
    required this.color,
    required this.strokeWidth,
    required this.points,
    this.rect,
  });
}

class AnnotationPainter extends CustomPainter {
  final List<AnnotationItem> items;
  final AnnotationItem? currentItem;

  const AnnotationPainter({required this.items, this.currentItem});

  @override
  void paint(Canvas canvas, Size size) {
    void drawItem(AnnotationItem item) {
      final paint = Paint()
        ..color = item.color
        ..strokeWidth = item.strokeWidth
        ..style = item.mode == AnnotationMode.rectangle
            ? PaintingStyle.stroke
            : PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      if (item.mode == AnnotationMode.rectangle && item.rect != null) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(item.rect!, const Radius.circular(6)),
          paint,
        );
      } else if (item.mode == AnnotationMode.pen && item.points.length > 1) {
        final path = Path()..moveTo(item.points.first.dx, item.points.first.dy);
        for (int i = 1; i < item.points.length; i++) {
          path.lineTo(item.points[i].dx, item.points[i].dy);
        }
        canvas.drawPath(path, paint);
      }
    }

    for (final item in items) {
      drawItem(item);
    }
    if (currentItem != null) {
      drawItem(currentItem!);
    }
  }

  @override
  bool shouldRepaint(covariant AnnotationPainter oldDelegate) => true;
}

class ScreenshotViewerPage extends StatefulWidget {
  final ScreenshotInfo info;
  final Uint8List imageBytes;

  const ScreenshotViewerPage({
    super.key,
    required this.info,
    required this.imageBytes,
  });

  @override
  State<ScreenshotViewerPage> createState() => _ScreenshotViewerPageState();
}

class _ScreenshotViewerPageState extends State<ScreenshotViewerPage> {
  static const double _minScale = 0.5;
  static const double _maxScale = 5.0;
  static const double _zoomStep = 0.25;

  final GlobalKey _repaintBoundaryKey = GlobalKey();
  final TransformationController _transformationController =
      TransformationController();
  late final InteractiveViewerZoomAdapter _zoomAdapter;
  Size _viewerViewportSize = Size.zero;
  AnnotationMode _activeMode = AnnotationMode.none;
  Color? _selectedColor;
  final List<AnnotationItem> _annotations = [];
  Offset? _dragStart;
  Offset? _dragCurrent;
  final List<Offset> _penPoints = [];
  bool _isExporting = false;

  @override
  void initState() {
    super.initState();
    _zoomAdapter = InteractiveViewerZoomAdapter(
      controller: _transformationController,
      minScale: _minScale,
      maxScale: _maxScale,
      step: _zoomStep,
    );
  }

  @override
  void dispose() {
    _transformationController.dispose();
    super.dispose();
  }

  void _zoomIn() {
    if (_activeMode != AnnotationMode.none) return;
    _zoomAdapter.zoomIn(_viewerViewportSize);
  }

  void _zoomOut() {
    if (_activeMode != AnnotationMode.none) return;
    _zoomAdapter.zoomOut(_viewerViewportSize);
  }

  void _resetZoom() {
    if (_activeMode != AnnotationMode.none) return;
    _zoomAdapter.reset();
  }

  void _undo() {
    if (_annotations.isNotEmpty) {
      setState(() {
        _annotations.removeLast();
      });
    }
  }

  void _clearAll() {
    setState(() {
      _annotations.clear();
      _activeMode = AnnotationMode.none;
    });
  }

  Future<void> _shareOriginal() async {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            widget.imageBytes,
            name: 'command_screenshot_${widget.info.id}.jpg',
            mimeType: 'image/jpeg',
          ),
        ],
        fileNameOverrides: ['command_screenshot_${widget.info.id}.jpg'],
        subject:
            'Command Screenshot (${widget.info.width}x${widget.info.height})',
      ),
    );
  }

  Future<void> _shareAnnotated() async {
    if (_annotations.isEmpty) {
      await _shareOriginal();
      return;
    }

    setState(() => _isExporting = true);

    try {
      final boundary =
          _repaintBoundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        await _shareOriginal();
        return;
      }

      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      final pngBytes = byteData?.buffer.asUint8List();

      if (pngBytes != null) {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                pngBytes,
                name: 'command_screenshot_${widget.info.id}_annotated.png',
                mimeType: 'image/png',
              ),
            ],
            fileNameOverrides: [
              'command_screenshot_${widget.info.id}_annotated.png',
            ],
            subject: tr('Command Screenshot Anotado ({width}x{height})', {
              'width': widget.info.width,
              'height': widget.info.height,
            }),
          ),
        );
      }
    } catch (_) {
      await _shareOriginal();
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cmdColors = CommandColors.of(context);
    final activeColor = _selectedColor ?? colors.primary;
    final hasAnnotations = _annotations.isNotEmpty;

    AnnotationItem? liveItem;
    if (_activeMode == AnnotationMode.rectangle &&
        _dragStart != null &&
        _dragCurrent != null) {
      liveItem = AnnotationItem(
        mode: AnnotationMode.rectangle,
        color: activeColor,
        strokeWidth: 3.5,
        points: const [],
        rect: Rect.fromPoints(_dragStart!, _dragCurrent!),
      );
    } else if (_activeMode == AnnotationMode.pen && _penPoints.length > 1) {
      liveItem = AnnotationItem(
        mode: AnnotationMode.pen,
        color: activeColor,
        strokeWidth: 3.0,
        points: List.from(_penPoints),
      );
    }

    return ViewportZoomShortcuts(
      autofocus: true,
      enabled: _activeMode == AnnotationMode.none,
      onZoomIn: _zoomIn,
      onZoomOut: _zoomOut,
      onZoomReset: _resetZoom,
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: colors.surface,
          foregroundColor: colors.onSurface,
          surfaceTintColor: Colors.transparent,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Captura de Tela'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                'Editor · ${widget.info.width}x${widget.info.height} · ${(widget.info.sizeBytes / 1024).toStringAsFixed(1)} KB',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          actions: [
            if (hasAnnotations) ...[
              IconButton(
                icon: const Icon(Icons.undo),
                tooltip: tr('Desfazer Anotação'),
                onPressed: _undo,
              ),
              IconButton(
                icon: const Icon(Icons.clear_all),
                tooltip: tr('Limpar Todas'),
                onPressed: _clearAll,
              ),
            ],
            IconButton(
              icon: _isExporting
                  ? const ExcludeSemantics(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : const Icon(Icons.share_outlined),
              tooltip: hasAnnotations
                  ? tr('Exportar captura anotada')
                  : tr('Exportar captura'),
              onPressed: _isExporting ? null : _shareAnnotated,
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: _activeMode == AnnotationMode.none
                        ? LayoutBuilder(
                            builder: (context, constraints) {
                              _viewerViewportSize = Size(
                                constraints.maxWidth,
                                constraints.maxHeight,
                              );
                              return Stack(
                                fit: StackFit.expand,
                                children: [
                                  Center(
                                    child: InteractiveViewer(
                                      key: const Key(
                                        'screenshot-interactive-viewer',
                                      ),
                                      transformationController:
                                          _transformationController,
                                      minScale: _minScale,
                                      maxScale: _maxScale,
                                      child: AccessibleImage.memory(
                                        widget.imageBytes,
                                        semanticLabel: tr(
                                          'Captura de tela do PC',
                                        ),
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: ValueListenableBuilder<Matrix4>(
                                      valueListenable:
                                          _transformationController,
                                      builder: (context, _, _) =>
                                          ViewportZoomControls(
                                            key: const Key(
                                              'screenshot-viewport-zoom-controls',
                                            ),
                                            zoomOutKey: const Key(
                                              'screenshot-zoom-out-button',
                                            ),
                                            resetKey: const Key(
                                              'screenshot-zoom-reset-button',
                                            ),
                                            zoomInKey: const Key(
                                              'screenshot-zoom-in-button',
                                            ),
                                            scale: _zoomAdapter.scale,
                                            canZoomIn: _zoomAdapter.canZoomIn,
                                            canZoomOut: _zoomAdapter.canZoomOut,
                                            canReset: _zoomAdapter.canReset,
                                            onZoomIn: _zoomIn,
                                            onZoomOut: _zoomOut,
                                            onReset: _resetZoom,
                                          ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          )
                        : GestureDetector(
                            key: const Key('annotation_canvas_gesture'),
                            behavior: HitTestBehavior.opaque,
                            onPanStart: (details) {
                              final localPos = details.localPosition;
                              if (_activeMode == AnnotationMode.rectangle) {
                                setState(() {
                                  _dragStart = localPos;
                                  _dragCurrent = localPos;
                                });
                              } else if (_activeMode == AnnotationMode.pen) {
                                setState(() {
                                  _penPoints.clear();
                                  _penPoints.add(localPos);
                                });
                              }
                            },
                            onPanUpdate: (details) {
                              final localPos = details.localPosition;
                              if (_activeMode == AnnotationMode.rectangle) {
                                setState(() {
                                  _dragCurrent = localPos;
                                });
                              } else if (_activeMode == AnnotationMode.pen) {
                                setState(() {
                                  _penPoints.add(localPos);
                                });
                              }
                            },
                            onPanEnd: (_) {
                              if (_activeMode == AnnotationMode.rectangle &&
                                  _dragStart != null &&
                                  _dragCurrent != null) {
                                final rect = Rect.fromPoints(
                                  _dragStart!,
                                  _dragCurrent!,
                                );
                                if (rect.width > 5 && rect.height > 5) {
                                  setState(() {
                                    _annotations.add(
                                      AnnotationItem(
                                        mode: AnnotationMode.rectangle,
                                        color: activeColor,
                                        strokeWidth: 3.5,
                                        points: const [],
                                        rect: rect,
                                      ),
                                    );
                                    _dragStart = null;
                                    _dragCurrent = null;
                                  });
                                }
                              } else if (_activeMode == AnnotationMode.pen &&
                                  _penPoints.length > 1) {
                                setState(() {
                                  _annotations.add(
                                    AnnotationItem(
                                      mode: AnnotationMode.pen,
                                      color: activeColor,
                                      strokeWidth: 3.0,
                                      points: List.from(_penPoints),
                                    ),
                                  );
                                  _penPoints.clear();
                                });
                              }
                            },
                            child: SizedBox.expand(
                              child: RepaintBoundary(
                                key: _repaintBoundaryKey,
                                child: CustomPaint(
                                  foregroundPainter: AnnotationPainter(
                                    items: _annotations,
                                    currentItem: liveItem,
                                  ),
                                  child: AccessibleImage.memory(
                                    widget.imageBytes,
                                    semanticLabel: tr(
                                      'Captura de tela do PC para anotação',
                                    ),
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
            Divider(height: 1, color: colors.outlineVariant),
            Material(
              color: colors.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AccessibleSectionHeader.section(
                        title: tr('Ferramentas'),
                        titleStyle: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<AnnotationMode>(
                        segments: [
                          ButtonSegment(
                            value: AnnotationMode.none,
                            icon: const Icon(Icons.pan_tool_outlined),
                            label: Text(tr('Mover')),
                          ),
                          ButtonSegment(
                            value: AnnotationMode.rectangle,
                            icon: const Icon(Icons.crop_square),
                            label: Text(tr('Retângulo')),
                          ),
                          ButtonSegment(
                            value: AnnotationMode.pen,
                            icon: const Icon(Icons.edit_outlined),
                            label: Text(tr('Caneta')),
                          ),
                        ],
                        selected: {_activeMode},
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          foregroundColor: colors.onSurfaceVariant,
                          selectedForegroundColor: colors.onPrimaryContainer,
                          selectedBackgroundColor: colors.primaryContainer,
                          side: BorderSide(color: colors.outlineVariant),
                        ),
                        onSelectionChanged: (selection) =>
                            setState(() => _activeMode = selection.first),
                      ),
                      const SizedBox(height: 12),
                      AccessibleSectionHeader.section(
                        title: tr('Cor do traço'),
                        titleStyle: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 4,
                        children: [
                          for (final swatch in [
                            (
                              label: 'Ametista',
                              color: colors.primary,
                              onColor: colors.onPrimary,
                            ),
                            (
                              label: 'Amarelo',
                              color: cmdColors.warning,
                              onColor: cmdColors.onWarning,
                            ),
                            (
                              label: 'Verde',
                              color: cmdColors.success,
                              onColor: cmdColors.onSuccess,
                            ),
                            (
                              label: 'Vermelho',
                              color: cmdColors.danger,
                              onColor: cmdColors.onDanger,
                            ),
                          ])
                            AccessibleSurface(
                              semanticLabel: tr(swatch.label),
                              tooltip: tr(swatch.label),
                              selected: activeColor == swatch.color,
                              excludeSemantics: true,
                              enableInkSplash: true,
                              shape: BoxShape.circle,
                              minWidth: 48,
                              minHeight: 48,
                              onTap: () =>
                                  setState(() => _selectedColor = swatch.color),
                              child: SizedBox.square(
                                dimension: 48,
                                child: Center(
                                  child: Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      color: swatch.color,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: activeColor == swatch.color
                                            ? colors.onSurface
                                            : colors.outline,
                                        width: activeColor == swatch.color
                                            ? 2
                                            : 1,
                                      ),
                                    ),
                                    child: activeColor == swatch.color
                                        ? Icon(
                                            Icons.check,
                                            size: 16,
                                            color: swatch.onColor,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
