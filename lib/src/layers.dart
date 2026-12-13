import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'geometry.dart';

// Keep the live decoration painter (including its resolved image stream).
// Never ask Flutter to paint descendants into the parent's texture.
class _SoloContext extends PaintingContext {
  _SoloContext(this.canvas, Rect bounds) : super(ContainerLayer(), bounds);
  @override
  final Canvas canvas;
  @override
  void paintChild(RenderObject child, Offset offset) {}
  @override
  void setIsComplexHint() {}
  @override
  void setWillChangeHint() {}
}

class _Effect {
  _Effect(this.paint);
  final Paint paint;
  final children = <_Tile>[];
  Map<String, Object?>? node;
  Rect? area;
}

class _Tile {
  _Tile(
    this.node,
    this.area,
    this.picture,
    this.effects, {
    this.backdrop = false,
    this.group = false,
  });
  final List<_Effect> effects;
  final bool backdrop, group;
  final Map<String, Object?> node;
  final Rect area;
  final ui.Picture picture;
}

/// Paint a widget's own decoration or glyphs without invoking its child's paint.
/// Pack the results into a single transparent image per snapshot. Avoid a GPU
/// readback for each label and bound memory even on a very long scrolling page.
class LayerAtlas {
  LayerAtlas(double pixelRatio) : scale = pixelRatio.clamp(1, 3).toDouble();
  final double scale;
  static const _width = 2048, _height = 4096;
  final _entries = <_Tile>[];
  final _effects = Map<Element, _Effect?>.identity();

  _Effect? _effect(Element element) => _effects.putIfAbsent(element, () {
    final widget = element.widget;
    if (widget is ColorFiltered)
      return _Effect(Paint()..colorFilter = widget.colorFilter);
    if (widget is ImageFiltered && widget.enabled)
      return _Effect(Paint()..imageFilter = widget.imageFilter);
    if (element is RenderObjectElement) {
      final alpha = switch (element.renderObject) {
        RenderOpacity r => r.opacity,
        RenderAnimatedOpacity r => r.opacity.value,
        _ => 1.0,
      };
      if (alpha < 1)
        return _Effect(
          Paint()..color = Color.fromRGBO(255, 255, 255, alpha.clamp(0, 1)),
        );
    }
    return null;
  });

  // Consecutive siblings sharing an opacity or filter must be composited
  // before applying it. Applying opacity to each overlapping layer gives
  // the wrong alpha for a folded group.
  void _compose(Canvas canvas, Iterable<_Tile> tiles) {
    final base = canvas.getSaveCount();
    var active = const <_Effect>[];
    for (final tile in tiles) {
      final next = tile.effects;
      var common = 0;
      while (common < active.length &&
          common < next.length &&
          active[common] == next[common]) {
        common++;
      }
      canvas.restoreToCount(base + common);
      for (var i = common; i < next.length; i++) {
        canvas.saveLayer(null, next[i].paint);
      }
      canvas.drawPicture(tile.picture);
      active = next;
    }
    canvas.restoreToCount(base);
  }

  final _recorder = ui.PictureRecorder();
  late final _canvas = Canvas(_recorder);
  int _x = 0, _y = 0, _row = 0, _usedWidth = 0;

  void add(
    RenderObjectElement element,
    Map<String, Object?> node,
    PaintGeometry geometry,
  ) {
    final r = element.renderObject;
    if (r is! RenderBox || !r.hasSize || r.size.isEmpty) return;
    final own = _effect(element);
    if (own != null) {
      own.node = node;
      own.area = geometry.rect;
    }
    final widget = element.widget;
    final fill = widget is ColoredBox ? widget.color : null;
    if (fill == null &&
        r is! RenderBackdropFilter &&
        r is! RenderDecoratedBox &&
        r is! RenderCustomPaint &&
        r is! RenderPhysicalModel &&
        r is! RenderPhysicalShape &&
        r is! RenderImage &&
        r is! RenderParagraph)
      return;
    if (r is RenderParagraph && r.childCount != 0) return;
    if (r is RenderCustomPaint &&
        r.painter == null &&
        r.foregroundPainter == null)
      return;
    if (r is RenderImage && r.image == null) return;
    if (r is RenderBackdropFilter && !r.enabled) return;
    final effects = <_Effect>[];
    element.visitAncestorElements((parent) {
      final effect = _effect(parent);
      if (effect != null) effects.add(effect);
      return true;
    });
    final area = geometry.rect;
    if (fill != null &&
        geometry.axisAligned &&
        geometry.clip == null &&
        effects.isEmpty) {
      node['fill'] = fill.toARGB32();
      // A backdrop filter needs the paint history, including solid fills.
    }
    final recording = ui.PictureRecorder();
    final canvas = Canvas(recording);
    try {
      if (geometry.clip != null) canvas.clipPath(geometry.clip!);
      if (r is RenderBackdropFilter) {
        canvas.clipPath(Path()..addPolygon(geometry.corners, true));
        canvas.saveLayer(
          null,
          Paint()
            ..imageFilter = r.filter
            ..blendMode = r.blendMode,
        );
        // Exclude previous blur replays to avoid recursive picture growth.
        _compose(canvas, _entries.where((tile) => !tile.backdrop));
        canvas.restore();
      } else {
        canvas.transform(geometry.matrix.storage);
        if (fill != null) {
          canvas.drawRect(geometry.local, Paint()..color = fill);
        } else {
          _paint(canvas, r);
        }
      }
      canvas.restoreToCount(1);
      final tile = _Tile(
        node,
        area,
        recording.endRecording(),
        effects.reversed.toList(),
        backdrop: r is RenderBackdropFilter,
      );
      _entries.add(tile);
      for (final effect in effects) {
        effect.children.add(tile);
      }
    } catch (_) {
      if (recording.isRecording) recording.endRecording().dispose();
      rethrow;
    }
  }

  // Plan the whole atlas before painting. Large early layers must not evict
  // later images. Keep small labels sharp by reducing large tiles first.
  bool _pack(double limit, {bool draw = false}) {
    _x = _y = _row = _usedWidth = 0;
    for (final entry in _entries) {
      if (entry.node.containsKey('fill')) continue;
      final size = entry.area.size;
      final ratio = math.min(
        scale,
        math.min(
          limit / size.longestSide,
          math.min((_width - 2) / size.width, (_height - 2) / size.height),
        ),
      );
      final w = (size.width * ratio).ceil().clamp(1, _width - 2);
      final h = (size.height * ratio).ceil().clamp(1, _height - 2);
      if (_x + w + 2 > _width) {
        _x = 0;
        _y += _row;
        _row = 0;
      }
      if (_y + h + 2 > _height) return false;
      final x = _x + 1, y = _y + 1;
      _x += w + 2;
      _row = math.max(_row, h + 2);
      _usedWidth = math.max(_usedWidth, _x);
      if (draw) {
        final canvas = _canvas;
        canvas.save();
        canvas.translate(x.toDouble(), y.toDouble());
        canvas.scale(w / size.width, h / size.height);
        canvas.translate(-entry.area.left, -entry.area.top);
        canvas.clipRect(entry.area);
        _compose(canvas, [entry]);
        canvas.restore();
        entry.node[entry.group ? 'group' : 'solo'] = [x, y, w, h];
      }
    }
    return true;
  }

  void _paint(Canvas canvas, RenderBox r) {
    final size = r.size;
    final box = Offset.zero & size;
    canvas.save();
    canvas.clipRect(box);
    try {
      if (r is RenderImage) {
        final image = r.image;
        if (image == null) return;
        final color = r.color;
        paintImage(
          canvas: canvas,
          rect: box,
          image: image,
          scale: r.scale,
          opacity: r.opacity?.value ?? 1,
          colorFilter: color == null
              ? null
              : ColorFilter.mode(color, r.colorBlendMode ?? BlendMode.srcIn),
          fit: r.fit,
          alignment: r.alignment.resolve(r.textDirection),
          centerSlice: r.centerSlice,
          repeat: r.repeat,
          flipHorizontally:
              r.matchTextDirection && r.textDirection == TextDirection.rtl,
          invertColors: r.invertColors,
          filterQuality: r.filterQuality,
          isAntiAlias: r.isAntiAlias,
        );
      } else if (r is RenderDecoratedBox || r is RenderCustomPaint) {
        // Record separately so a painter's blend modes and save stack cannot
        // affect neighbouring entries in the atlas.
        final recorder = ui.PictureRecorder();
        final context = _SoloContext(Canvas(recorder), box);
        try {
          r.paint(context, Offset.zero);
        } catch (_) {
          recorder.endRecording().dispose();
          return;
        }
        final picture = recorder.endRecording();
        canvas.drawPicture(picture);
        picture.dispose();
      } else if (r is RenderPhysicalModel) {
        final paint = Paint()..color = r.color;
        if (r.shape == BoxShape.circle) {
          canvas.drawCircle(box.center, size.shortestSide / 2, paint);
        } else {
          canvas.drawRRect(
            (r.borderRadius ?? BorderRadius.zero).toRRect(box),
            paint,
          );
        }
      } else if (r is RenderPhysicalShape) {
        final path = r.clipper?.getClip(size) ?? (Path()..addRect(box));
        canvas.drawPath(path, Paint()..color = r.color);
      } else if (r is RenderParagraph) {
        final painter = TextPainter(
          text: r.text,
          textAlign: r.textAlign,
          textDirection: r.textDirection,
          textScaler: r.textScaler,
          locale: r.locale,
          strutStyle: r.strutStyle,
          maxLines: r.maxLines,
          textHeightBehavior: r.textHeightBehavior,
          textWidthBasis: r.textWidthBasis,
          ellipsis: r.overflow == TextOverflow.ellipsis ? '…' : null,
        );
        try {
          painter.layout(
            minWidth: size.width,
            maxWidth: r.softWrap || r.overflow == TextOverflow.ellipsis
                ? size.width
                : double.infinity,
          );
          painter.paint(canvas, Offset.zero);
        } finally {
          painter.dispose();
        }
      }
    } finally {
      canvas.restore();
    }
  }

  Future<String?> finish() async {
    if (_entries.isEmpty) return null;
    try {
      for (final effect in _effects.values.whereType<_Effect>()) {
        if (effect.node == null || effect.children.length < 2) continue;
        final recorder = ui.PictureRecorder();
        _compose(Canvas(recorder), effect.children);
        _entries.add(
          _Tile(
            effect.node!,
            effect.area!,
            recorder.endRecording(),
            const [],
            group: true,
          ),
        );
      }
      _entries.sort((a, b) => b.area.height.compareTo(a.area.height));
      double limit = _height.toDouble();
      while (!_pack(limit)) {
        if (limit <= 1) return null;
        limit = math.max(1.0, limit * 0.8);
      }
      _pack(limit, draw: true);
    } finally {
      for (final entry in _entries) {
        entry.picture.dispose();
      }
      _entries.clear();
      _effects.clear();
    }
    if (!_recorder.isRecording) return null;
    final picture = _recorder.endRecording();
    try {
      final image = await picture.toImage(_usedWidth, _y + _row);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) return null;
        return base64Encode(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
}
