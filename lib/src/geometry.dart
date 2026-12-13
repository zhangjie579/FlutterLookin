import 'dart:math' as math;
import 'package:flutter/rendering.dart';

/// Geometry in Flutter logical screen coordinates. The raster is projected
/// here once. The desktop camera never needs to re-interpret a Flutter Matrix4.
class PaintGeometry {
  PaintGeometry(this.local, this.matrix, this.corners, this.rect, this.clip);
  final Rect local;
  final Matrix4 matrix;
  final List<Offset> corners;
  final Rect rect;
  final Path? clip;

  bool get axisAligned =>
      matrix.storage[1] == 0 &&
      matrix.storage[4] == 0 &&
      matrix.storage[3] == 0 &&
      matrix.storage[7] == 0;
  late final Map<String, Object> fields = {
    'rect': [rect.left, rect.top, rect.width, rect.height],
    'matrix4': matrix.storage.toList(),
    'localBounds': [local.left, local.top, local.width, local.height],
    'corners': [
      for (final p in corners) [p.dx, p.dy],
    ],
    if (clip != null) 'contours': _contours(clip!),
  };
}

// Only the outline sent to AppKit is sampled. Canvas uses the original Path.
List<List<List<double>>> _contours(Path path) {
  final result = <List<List<double>>>[];
  for (final metric in path.computeMetrics(forceClosed: true)) {
    final count = (metric.length / 3).ceil().clamp(12, 384);
    final points = <Offset>[];
    for (int i = 0; i < count; i++) {
      final p = metric.getTangentForOffset(metric.length * i / count)?.position;
      if (p == null || !p.isFinite) continue;
      if (points.length > 1) {
        final a = points[points.length - 2], b = points.last;
        final d = b - a, e = p - b;
        if ((d.dx * e.dy - d.dy * e.dx).abs() < 0.0001 &&
            d.dx * e.dx + d.dy * e.dy > 0)
          points.removeLast();
      }
      points.add(p);
    }
    if (points.length >= 3)
      result.add([
        for (final p in points) [p.dx, p.dy],
      ]);
  }
  return result;
}

class GeometryCapture {
  GeometryCapture(this.view);
  final RenderView view;
  final _clips = Map<RenderObject, Path?>.identity();
  Path? _shape(RenderObject r) {
    if (r is! RenderBox || !r.hasSize) return null;
    final box = Offset.zero & r.size;
    if (r is RenderClipRect && r.clipBehavior != Clip.none)
      return Path()..addRect(r.clipper?.getClip(r.size) ?? box);
    if (r is RenderClipRRect && r.clipBehavior != Clip.none)
      return Path()..addRRect(
        r.clipper?.getClip(r.size) ??
            r.borderRadius.resolve(r.textDirection).toRRect(box),
      );
    if (r is RenderClipOval && r.clipBehavior != Clip.none)
      return Path()..addOval(r.clipper?.getClip(r.size) ?? box);
    if (r is RenderClipPath && r.clipBehavior != Clip.none)
      return r.clipper?.getClip(r.size) ?? (Path()..addRect(box));
    if (r is RenderPhysicalShape && r.clipBehavior != Clip.none)
      return r.clipper?.getClip(r.size) ?? (Path()..addRect(box));
    if (r is RenderPhysicalModel && r.clipBehavior != Clip.none) {
      if (r.shape == BoxShape.circle)
        return Path()..addOval(
          Rect.fromCircle(center: box.center, radius: box.shortestSide / 2),
        );
      return Path()
        ..addRRect((r.borderRadius ?? BorderRadius.zero).toRRect(box));
    }
    if ((r is RenderFittedBox && r.clipBehavior != Clip.none) ||
        (r is RenderViewportBase && r.clipBehavior != Clip.none))
      return Path()..addRect(box);
    return null;
  }

  Path? _clip(RenderObject r) => _clips.putIfAbsent(r, () {
    final ancestor = r.parent;
    final inherited = ancestor == null ? null : _clip(ancestor);
    final shape = _shape(r);
    if (shape == null) return inherited;
    final path = shape.transform(r.getTransformTo(null).storage);
    return inherited == null
        ? path
        : Path.combine(PathOperation.intersect, inherited, path);
  });

  PaintGeometry? read(RenderObject render) {
    if (!render.attached || render.owner != view.owner || render == view)
      return null;
    if (render is RenderBox && !render.hasSize) return null;
    for (var child = render; child.parent != null; child = child.parent!) {
      if (!child.parent!.paintsChild(child)) return null;
    }
    // Proxy transforms are applied by the parent when painting its child.
    // Include the resolved origin, alignment and direction exactly once.
    final source = switch (render) {
      RenderTransform r => r.child ?? r,
      RenderRotatedBox r => r.child ?? r,
      RenderFittedBox r => r.child ?? r,
      _ => render,
    };
    final local = source is RenderBox
        ? Offset.zero & source.size
        : source.paintBounds;
    if (!local.isFinite || local.width < 0 || local.height < 0) return null;
    final matrix = source.getTransformTo(null);
    if (matrix.storage.any((v) => !v.isFinite)) return null;
    final corners = [
      for (final p in [
        local.topLeft,
        local.topRight,
        local.bottomRight,
        local.bottomLeft,
      ])
        MatrixUtils.transformPoint(matrix, p),
    ];
    if (corners.any((p) => !p.isFinite)) return null;
    final xs = corners.map((p) => p.dx), ys = corners.map((p) => p.dy);
    final box = Rect.fromLTRB(
      xs.reduce(math.min),
      ys.reduce(math.min),
      xs.reduce(math.max),
      ys.reduce(math.max),
    );
    if (!box.isFinite) return null;
    final viewport = Offset.zero & view.size;
    final clip = _clip(render);
    if (local.isEmpty || box.isEmpty) {
      // A spacer has layout coordinates even when there are no pixels to paint.
      final markerBounds = box.inflate(0.001);
      if (!markerBounds.overlaps(viewport)) return null;
      if (clip != null) {
        final start = corners.first;
        final end = corners.firstWhere((p) => p != start, orElse: () => start);
        final delta = end - start;
        final length = delta.distance;
        final marker = Path();
        if (length == 0) {
          marker.addRect(markerBounds);
        } else {
          final normal = Offset(-delta.dy, delta.dx) * (0.001 / length);
          marker.addPolygon([
            start + normal,
            end + normal,
            end - normal,
            start - normal,
          ], true);
        }
        if (Path.combine(
          PathOperation.intersect,
          marker,
          clip,
        ).getBounds().isEmpty) {
          return null;
        }
      }
      return PaintGeometry(local, matrix, corners, box, null);
    }
    if (!box.overlaps(viewport)) return null;
    if (clip == null) return PaintGeometry(local, matrix, corners, box, null);
    final polygon = Path()..addPolygon(corners, true);
    if (Path.combine(
      PathOperation.difference,
      polygon,
      clip,
    ).getBounds().isEmpty)
      return PaintGeometry(local, matrix, corners, box, null);
    final visible = Path.combine(PathOperation.intersect, polygon, clip);
    final rect = visible.getBounds().intersect(box);
    if (rect.isEmpty ||
        !rect.isFinite ||
        !rect.overlaps(Offset.zero & view.size))
      return null;
    return PaintGeometry(local, matrix, corners, rect, visible);
  }
}
