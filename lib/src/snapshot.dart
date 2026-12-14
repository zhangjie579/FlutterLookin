import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'layers.dart';
import 'geometry.dart';

// Expando keeps identity across captures without retaining unmounted Elements.
final _elementIds = Expando<int>('FlutterLookin element');
int _nextElementId = 0;
final _session = DateTime.now().microsecondsSinceEpoch;

String _elementIdentity(Element element) {
  final id = _elementIds[element] ??= ++_nextElementId;
  return '$_session-$id';
}

Map<String, String> _properties(Diagnosticable item) {
  if (kReleaseMode) return const {};
  final result = <String, String>{};
  try {
    for (final p in item.toDiagnosticsNode().getProperties()) {
      if (p.isFiltered(DiagnosticLevel.info)) continue;
      final value = p.toDescription();
      result[p.name ?? 'value'] = value.length > 400
          ? '${value.substring(0, 400)}…'
          : value;
    }
  } catch (_) {
    result['diagnostics'] = '无法读取自定义属性';
  }
  return result;
}

Map<String, String> _details(Widget w) {
  final result = <String, String>{};
  void put(String key, Object? value) {
    if (value != null) result[key] = value.toString();
  }

  if (w is Container) {
    put('padding', w.padding);
    put('margin', w.margin);
    put('constraints', w.constraints);
    put('alignment', w.alignment);
  }
  if (w is Flex) {
    put('direction', w.direction);
    put('mainAxisAlignment', w.mainAxisAlignment);
    put('crossAxisAlignment', w.crossAxisAlignment);
    put('mainAxisSize', w.mainAxisSize);
    put('spacing', w.spacing);
  }
  final decoration = w is Container
      ? w.decoration
      : w is DecoratedBox
      ? w.decoration
      : null;
  if (decoration is BoxDecoration) {
    put('shape', decoration.shape);
    put('borderRadius', decoration.borderRadius);
    put('border', decoration.border);
    put('gradient', decoration.gradient?.runtimeType);
    put('color', decoration.color);
  }
  final image = decoration is BoxDecoration
      ? decoration.image
      : decoration is ShapeDecoration
      ? decoration.image
      : null;
  if (image != null) {
    put('decorationImage', image.image.runtimeType);
    put('fit', image.fit);
    put('alignment', image.alignment);
    put('opacity', image.opacity);
    put('repeat', image.repeat);
  }
  if (w is Image) {
    put('provider', w.image.runtimeType);
    put('fit', w.fit);
    put('alignment', w.alignment);
    put('repeat', w.repeat);
    put('filterQuality', w.filterQuality);
  }
  return result;
}

// FlutterBoost may consume the initial lifecycle event. A live frame also
// covers visible, inactive views without reading a cached background layer.
Future<void> waitForSnapshotFrame() async {
  final binding = WidgetsBinding.instance;
  void checkVisible() {
    final state = binding.lifecycleState;
    if (!binding.framesEnabled ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      throw StateError('请将 Flutter 页面切回前台（${state?.name ?? "尚未开始绘制"}）');
    }
  }

  checkVisible();
  await binding.endOfFrame.timeout(
    const Duration(seconds: 4),
    onTimeout: () => throw StateError('Flutter 未绘制新帧，请确认页面可见且调试器未暂停'),
  );
  checkVisible();
}

Future<Map<String, Object?>> capture({
  bool includeImage = true,
  bool includeLayers = false,
  String? rootName,
  RenderObject? screenshotBoundary,
}) async {
  final binding = WidgetsBinding.instance;
  final view = binding.renderViews.first;
  if (view.size.isEmpty) throw StateError('Flutter 尚未绘制首帧');
  final boundary = screenshotBoundary;
  final useBoundary =
      boundary is RenderRepaintBoundary &&
      boundary.attached &&
      boundary.owner == view.owner &&
      boundary.hasSize &&
      boundary.size == view.size;
  final layer = kDebugMode && includeImage && !useBoundary
      ? view.debugLayer
      : null;
  if (includeImage && !useBoundary && layer is! OffsetLayer) {
    throw StateError(
      '无法获取截图，请确认首帧已绘制；Profile 和 Release 需要全屏 RepaintBoundary 的 screenshotKey',
    );
  }
  final delegate = kReleaseMode
      ? null
      : InspectorSerializationDelegate(
          service: WidgetInspectorService.instance,
        );
  final atlas = includeLayers
      ? LayerAtlas(view.flutterView.devicePixelRatio)
      : null;
  final nodes = <Map<String, Object?>>[];
  final renderIds = Map<RenderObject, int>.identity();
  final captureGeometry = GeometryCapture(view);
  final geometry = Map<RenderObject, PaintGeometry?>.identity();
  final renderInfo = <RenderObject, Map<String, String>>{};
  void visit(Element element, int parent) {
    // Inactive Navigator and FlutterBoost overlay entries can remain mounted
    // (maintainState). Skip their entire branch, including text and keys.
    if (element is RenderObjectElement) {
      final render = element.renderObject;
      final ancestor = render.parent;
      if (ancestor != null && !ancestor.paintsChild(render)) return;
    }
    final id = nodes.length;
    final widget = element.widget;
    final meta = delegate?.additionalNodeProperties(
      element.toDiagnosticsNode(),
    );
    final node = <String, Object?>{
      'parent': parent,
      'elementId': _elementIdentity(element),
      'name': widget.runtimeType.toString(),
      'key': widget.key?.toString(),
      'element': element.runtimeType.toString(),
      'source': meta?['creationLocation'],
      'local': meta?['createdByLocalProject'] == true,
      'props': _properties(widget),
      if (widget is Text) 'text': widget.data ?? widget.textSpan?.toPlainText(),
    };
    nodes.add(node);
    try {
      final details = _details(widget);
      if (details.isNotEmpty) node['details'] = details;
      final render = element.findRenderObject();
      if (render != null && render.owner == view.owner) {
        node['renderId'] = renderIds.putIfAbsent(
          render,
          () => renderIds.length,
        );
        node['render'] = render.runtimeType.toString();
        final rect = geometry.putIfAbsent(
          render,
          () => captureGeometry.read(render),
        );
        if (rect != null) {
          node.addAll(rect.fields);
          if (element is RenderObjectElement) atlas?.add(element, node, rect);
          node['layout'] = renderInfo.putIfAbsent(
            render,
            () => _properties(render),
          );
        }
      }
    } catch (_) {
      // Some custom render objects have no usable layout during transitions.
    }
    element.debugVisitOnstageChildren((child) => visit(child, id));
  }

  final root = binding.rootElement!;
  final name = rootName?.trim();
  Element? top(Element e) {
    final children = <Element>[];
    e.debugVisitOnstageChildren(children.add);
    if (children.isEmpty) return null;
    if (e.widget.runtimeType.toString().split('<').first == name)
      return children.last;
    for (final child in children.reversed) {
      final found = top(child);
      if (found != null) return found;
    }
    return null;
  }

  final start = name == null || name.isEmpty ? root : top(root) ?? root;
  visit(start, -1);
  final size = view.size;
  final result = <String, Object?>{
    'buildMode': kReleaseMode
        ? 'release'
        : (kProfileMode ? 'profile' : 'debug'),
    'width': size.width,
    'height': size.height,
    'nodes': nodes,
  };
  final screen = switch ((includeImage, useBoundary)) {
    (true, true) => (boundary as RenderRepaintBoundary).toImage(),
    (true, false) => (layer as OffsetLayer).toImage(view.paintBounds),
    _ => null,
  };
  if (atlas != null) {
    try {
      final png = await atlas.finish();
      if (png != null) result['atlas'] = png;
    } catch (_) {
      // A failed optional texture must not discard the hierarchy.
    }
  }
  if (screen == null) return result;
  final image = await screen;
  try {
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    result['image'] = base64Encode(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
    return result;
  } finally {
    image.dispose();
  }
}
