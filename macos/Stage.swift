import AppKit
import SwiftUI
import simd

struct Preview: NSViewRepresentable {
  @ObservedObject var model: Inspector
  func makeNSView(context: Context) -> Stage { Stage() }
  func updateNSView(_ nsView: Stage, context: Context) { nsView.update(model) }
}

// The 3D camera projects each widget plane with a perspective transform.
// Hit testing solves the same transform back to local coordinates.
final class Stage: NSView {
  struct Plane {
    let id: Int
    let rect: CGRect
    let depth: Int
    let layer: CALayer
    let surface = CALayer()
    var layoutMarker = false
    var hasContent: Bool {
      surface.contents != nil || surface.backgroundColor != nil
        || !(surface.sublayers ?? []).isEmpty
    }
    var glyphs = false
    let tint = CALayer()
    let outline = CAShapeLayer()
    var shape: CGPath?
    var paints = [Int]()
    var expanded = false
    var collapsed = false
    var transform = CATransform3DIdentity

    var displayed: Plane {
      guard layer.animation(forKey: "fold.transform") != nil,
        let transform = layer.presentation()?.transform else { return self }
      var copy = self
      copy.transform = transform
      return copy
    }

    func project(_ point: CGPoint) -> CGPoint {
      let t = transform
      let w = point.x * t.m14 + point.y * t.m24 + t.m44
      return CGPoint(
        x: (point.x * t.m11 + point.y * t.m21 + t.m41) / w,
        y: (point.x * t.m12 + point.y * t.m22 + t.m42) / w)
    }

    func unproject(_ point: CGPoint) -> CGPoint? {
      let t = transform
      let a = t.m11 - point.x * t.m14
      let b = t.m21 - point.x * t.m24
      let c = t.m12 - point.y * t.m14
      let d = t.m22 - point.y * t.m24
      let x = point.x * t.m44 - t.m41
      let y = point.y * t.m44 - t.m42
      let determinant = a * d - b * c
      guard abs(determinant) > 1e-8 else { return nil }
      return CGPoint(x: (d * x - b * y) / determinant, y: (a * y - c * x) / determinant)
    }
  }
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  private weak var model: Inspector?
  private var snapshot: Snapshot?
  private var planes = [Plane]()
  private var planeAliases = [Int: Int]()
  private var mergeRenderObjects = false

  private func planeID(_ id: Int?) -> Int? {
    id.map { planeAliases[$0] ?? $0 }
  }
  private let textureQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.qualityOfService = .userInitiated
    queue.maxConcurrentOperationCount = 1
    return queue
  }()
  private var textureRender: Operation?
  private var departingPlanes = [Plane]()
  private var foldGeneration = 0
  private static let animatedPlaneLimit = 256
  private var ids = [Int](), hiddenIDs = Set<Int>()
  private var focus: Int?
  private var branches = Set<Int>()
  private var folded = Set<Int>()
  private var crop = CGRect.zero
  private var maxDepth = 0
  private var fitDepth = 0
  private var seed = -1
  private static let front = simd_quatd(angle: 0, axis: [0, 1, 0])
  private var orientation = Stage.front
  private var freeRotation = false
  private var pan = CGPoint.zero
  private var dragStart = CGPoint.zero, previous = CGPoint.zero
  private var didDrag = false, translating = false
  private var tracking: NSTrackingArea?
  private var pendingPick: Timer?
  private var commandTarget: Int?
  private var regionHit: Int?
  private var openedRegion = false
  private var lastCandidates = [Int]()
  private var active: Int?, hover: Int?, pinned: Int?
  private var spacing = 0.0, zoom = 0.0, spatial = false, borders = false
  private var textures = true
  private var scale = 1.0
  private var fitted = CGSize.zero
  private var contrast = 1
  private let selectionColor = NSColor(srgbRed: 110 / 255, green: 183 / 255, blue: 1, alpha: 1)
  private let selectionBorder = NSColor(
    srgbRed: 100 / 255, green: 146 / 255, blue: 199 / 255, alpha: 1
  ).cgColor
  private let rulers = Rulers()
  private var target: Int?
  private let back = CALayer()
  private(set) var drawnCount = 0

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.masksToBounds = true
    layer?.backgroundColor = NSColor(srgbRed: 0.073, green: 0.078, blue: 0.086, alpha: 1).cgColor
    layer?.addSublayer(rulers)
  }
  required init?(coder: NSCoder) { fatalError() }
  deinit { textureRender?.cancel() }
  override func layout() {
    super.layout()
    if fitted != bounds.size { project() }
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self)
    tracking = area
    addTrackingArea(area)
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    layer?.backgroundColor =
      effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor(white: 0.08, alpha: 1).cgColor : NSColor(white: 0.88, alpha: 1).cgColor
  }
  func update(_ m: Inspector) {
    model = m
    guard let frame = m.snapshot else { return }
    let merge = frame.buildMode == "release" && m.mergeReleaseRenderObjects
    let refresh =
      snapshot !== frame || ids != m.visible || hiddenIDs != m.hidden || focus != m.focus
      || folded != m.displayedFolded || spatial != m.spatial || mergeRenderObjects != merge
    let reset = seed != m.resetID || snapshot == nil
    let straighten = freeRotation && !m.freeRotation
    let geometry = refresh || spacing != m.spacing || zoom != m.zoom || reset || straighten
    let folding = snapshot === frame && spatial && m.spatial && !reset && !straighten
      && ids == m.visible && hiddenIDs == m.hidden && focus == m.focus && folded != m.displayedFolded
    let inPlaceFold = folding && m.inPlaceFoldRevision == m.treeRevision
    let animateFold = folding
      && planes.count + departingPlanes.count <= Self.animatedPlaneLimit
      && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let previousPlanes = animateFold ? planes + departingPlanes : []
    if geometry || m.measure || active != m.selected {
      pendingPick?.invalidate()
      pendingPick = nil
      commandTarget = nil
    }
    if reset { pan = .zero }
    if straighten || reset {
      orientation = m.freeRotation
        ? simd_quatd(angle: 0.13, axis: [1, 0, 0]) * simd_quatd(angle: 0.79, axis: [0, 1, 0])
        : Self.front
    }
    freeRotation = m.freeRotation
    seed = m.resetID
    spacing = m.spacing
    spatial = m.spatial
    zoom = m.zoom
    let repaint =
      geometry || contrast != m.contrast || active != m.selected || hover != m.hovered
      || pinned != m.anchor
      || target != m.target
      || borders != m.borders || textures != m.textures
    contrast = max(0, min(2, m.contrast))
    textures = m.textures
    active = m.selected
    hover = m.hovered
    pinned = m.anchor
    target = m.target
    borders = m.borders
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for plane in previousPlanes {
      // Only sample a presentation layer when interrupting real motion.
      // A newly attached layer may still present its initial identity transform.
      if let motion = plane.layer.animation(forKey: "fold.transform") as? CAKeyframeAnimation {
        let start = (motion.values?.first as? NSValue)?.caTransform3DValue
        let current = plane.layer.presentation()?.transform
        plane.layer.transform = current.flatMap { CATransform3DIsIdentity($0) ? nil : $0 }
          ?? start ?? plane.layer.transform
      }
      if plane.layer.animation(forKey: "fold.opacity") != nil,
        let displayed = plane.layer.presentation() { plane.layer.opacity = displayed.opacity }
      if plane.outline.animation(forKey: "fold.opacity") != nil,
        let displayed = plane.outline.presentation() { plane.outline.opacity = displayed.opacity }
      if plane.id >= 0 { plane.outline.path = outline(for: plane, transform: plane.layer.transform) }
    }
    if refresh {
      snapshot = frame
      ids = m.visible
      hiddenIDs = m.hidden
      focus = m.focus
      folded = m.displayedFolded
      mergeRenderObjects = merge
      build(frame)
    }
    // Folding changes the depth of the layers, not the preview camera's fit.
    if reset || (refresh && !folding) { fitDepth = maxDepth }
    if geometry { project(restyle: true) }
    // Full-tree transitions can otherwise send thousands of keyframes and
    // layers to Core Animation in the same event as the tree update.
    if animateFold && previousPlanes.count + planes.count <= Self.animatedPlaneLimit {
      animateFolding(from: previousPlanes, in: frame, inPlace: inPlaceFold)
    }
    if repaint && !geometry { style() }
    CATransaction.commit()
  }

  private func animateFolding(from previous: [Plane], in frame: Snapshot, inPlace: Bool) {
    func indexed(_ values: [Plane]) -> [Int: Plane] {
      var result = [Int: Plane]()
      for plane in values where plane.id >= 0 && result[plane.id] == nil {
        result[plane.id] = plane
      }
      return result
    }
    let old = indexed(previous)
    func ancestor(of plane: Plane, in candidates: [Int: Plane]) -> Plane? {
      var id = frame.nodes[plane.id].parent
      while id >= 0 {
        if let ancestor = candidates[id] { return ancestor }
        id = frame.nodes[id].parent
      }
      return nil
    }
    func onPlane(_ plane: Plane, of ancestor: Plane, transform: CATransform3D) -> CATransform3D {
      CATransform3DTranslate(
        transform, plane.rect.minX - ancestor.rect.minX, plane.rect.minY - ancestor.rect.minY, 0)
    }
    func animate(_ layer: CALayer, key: String, from: Any, to: Any) {
      let motion = CABasicAnimation(keyPath: key)
      motion.fromValue = from
      motion.toValue = to
      motion.duration = inPlace ? 0.30 : 0.22
      motion.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      layer.add(motion, forKey: "fold." + key)
    }
    if inPlace {
      for plane in planes where plane.id >= 0 && old[plane.id] == nil {
        animate(plane.layer, key: "opacity", from: 0.25, to: 1)
        animate(plane.outline, key: "opacity", from: 0.25, to: 1)
      }
      return
    }
    let new = indexed(planes)

    func move(_ layer: CALayer, from start: CATransform3D, to end: CATransform3D) {
      guard !CATransform3DEqualToTransform(start, end) else { return }
      // Interpolate the planar projection directly. Decomposing a perspective
      // matrix into rotation and scale can take a different route near edge-on.
      let motion = CAKeyframeAnimation(keyPath: "transform")
      motion.calculationMode = .discrete
      motion.duration = 0.22
      let steps = 32
      motion.values = (0...steps).map { step in
        let fraction = CGFloat(step) / CGFloat(steps)
        let eased = fraction * fraction * (3 - 2 * fraction)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * eased }
        return NSValue(caTransform3D: CATransform3D(
          m11: mix(start.m11, end.m11), m12: mix(start.m12, end.m12), m13: 0,
          m14: mix(start.m14, end.m14),
          m21: mix(start.m21, end.m21), m22: mix(start.m22, end.m22), m23: 0,
          m24: mix(start.m24, end.m24),
          m31: 0, m32: 0, m33: 1, m34: 0,
          m41: mix(start.m41, end.m41), m42: mix(start.m42, end.m42), m43: 0,
          m44: mix(start.m44, end.m44)))
      }
      layer.add(motion, forKey: "fold.transform")
    }

    for plane in planes where plane.id >= 0 {
      if let prior = old[plane.id] {
        let transform = prior.layer.transform
        move(plane.layer, from: transform, to: plane.transform)
        if !CATransform3DEqualToTransform(transform, plane.transform), let path = prior.outline.path,
          let destination = plane.outline.path
        {
          animate(plane.outline, key: "path", from: path, to: destination)
        }
        if prior.layer.opacity < 1 { animate(plane.layer, key: "opacity", from: prior.layer.opacity, to: 1) }
        if prior.outline.opacity < 1 { animate(plane.outline, key: "opacity", from: prior.outline.opacity, to: 1) }
      } else if let parent = ancestor(of: plane, in: old) {
        let start = onPlane(plane, of: parent, transform: parent.layer.transform)
        move(plane.layer, from: start, to: plane.transform)
        if let destination = plane.outline.path {
          animate(plane.outline, key: "path", from: outline(for: plane, transform: start), to: destination)
        }
        animate(plane.layer, key: "opacity", from: 0, to: 1)
        animate(plane.outline, key: "opacity", from: 0, to: 1)
      }
    }
    let leaving = previous.filter { $0.id >= 0 && new[$0.id] == nil }
    for plane in leaving {
      guard let parent = ancestor(of: plane, in: new) else { continue }
      let start = plane.layer.transform
      let end = onPlane(plane, of: parent, transform: parent.transform)
      let oldPath = plane.outline.path
      let endPath = outline(for: plane, transform: end)
      let opacity = plane.layer.opacity
      let outlineOpacity = plane.outline.opacity
      layer?.addSublayer(plane.layer)
      layer?.addSublayer(plane.outline)
      plane.layer.transform = end
      plane.outline.path = endPath
      plane.layer.opacity = 0
      plane.outline.opacity = 0
      move(plane.layer, from: start, to: end)
      if let oldPath { animate(plane.outline, key: "path", from: oldPath, to: endPath) }
      animate(plane.layer, key: "opacity", from: opacity, to: 0)
      animate(plane.outline, key: "opacity", from: outlineOpacity, to: 0)
      departingPlanes.append(plane)
    }
    guard !departingPlanes.isEmpty else { return }
    let generation = foldGeneration
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
      guard let self, self.foldGeneration == generation else { return }
      self.clearDepartures()
    }
  }

  private func clearDepartures() {
    foldGeneration += 1
    for plane in departingPlanes {
      plane.layer.removeFromSuperlayer()
      plane.outline.removeFromSuperlayer()
    }
    departingPlanes = []
  }

  private func build(_ frame: Snapshot) {
    textureRender?.cancel()
    textureRender = nil
    clearDepartures()
    for plane in planes {
      plane.layer.removeFromSuperlayer()
      plane.outline.removeFromSuperlayer()
    }
    planes = []
    planeAliases = [:]
    maxDepth = 0
    lastCandidates = []
    crop = focus.flatMap { frame.nodes[$0].rect?.intersection(frame.bounds) } ?? frame.bounds
    if crop.isEmpty { crop = frame.bounds }
    // Expanded nodes own only their decorations. A collapsed node owns the
    // complete group. Framework-only paint belongs to the nearest visible row.
    planes.append(Plane(id: -1, rect: crop, depth: 0, layer: back))
    let included = Set(ids)
    // Only rows with visible descendants can represent a collapsed group.
    branches.removeAll(keepingCapacity: true)
    for (id, next) in zip(ids, ids.dropFirst()) where next < frame.nodes[id].end {
      branches.insert(id)
    }
    var stack = [(end: Int, index: Int)]()
    var renderPlanes = [Int: Int]()
    // Only the highest intersecting rendered level matters. Keep disjoint
    // siblings on the same plane, even if their Widget paths differ.
    var levels = [[CGRect]]()
    func appendPlane(_ id: Int, _ rect: CGRect) -> Int {
      let depth =
        (levels.lastIndex { level in
          level.contains { !$0.intersection(rect).isEmpty }
        } ?? -1) + 1
      if levels.count == depth { levels.append([]) }
      levels[depth].append(rect)
      maxDepth = max(maxDepth, depth)
      planes.append(Plane(id: id, rect: rect, depth: depth, layer: CALayer()))
      return planes.count - 1
    }
    var skip =
      focus.map { frame.path($0).contains(where: hiddenIDs.contains) ? frame.nodes[$0].end : 0 }
      ?? 0
    for n in frame.nodes {
      let i = n.id
      if let focus, !(focus..<frame.nodes[focus].end).contains(i) { continue }
      if i < skip { continue }
      while let top = stack.last, top.end <= i { stack.removeLast() }
      let parent = stack.last?.index ?? 0
      if hiddenIDs.contains(i) {
        skip = n.end
        planes[parent].expanded = true
        continue
      }
      guard let raw = n.rect else { continue }
      let marker = n.isLayoutMarker
      let display = marker
        ? raw.insetBy(dx: raw.width == 0 ? -1 : 0, dy: raw.height == 0 ? -1 : 0) : raw
      let rect = display.intersection(crop)
      if rect.isNull || rect.isEmpty { continue }
      var owner = parent
      let renderID = mergeRenderObjects ? n.raw["renderId"] as? Int : nil
      if included.contains(i) {
        // Release has no creation locations to distinguish wrapper widgets.
        // Keep one visible plane for each shared RenderObject, while retaining
        // every Element in the tree and mapping its selection to that plane.
        if let renderID, let existing = renderPlanes[renderID] {
          owner = existing
          planeAliases[i] = planes[owner].id
        } else {
          planes[parent].expanded = true
          owner = appendPlane(i, rect)
          planes[owner].layoutMarker = marker
          if let renderID { renderPlanes[renderID] = owner }
        }
        stack.append((n.end, owner))
        planes[owner].glyphs = planes[owner].glyphs || isText(n)
        if branches.contains(i) && folded.contains(i) {
          planes[owner].collapsed = true
          skip = n.end
        }
      }
      if !marker && skip <= i && ((frame.atlas != nil && n.raw["solo"] != nil) || n.raw["fill"] != nil) {
        // Filtered framework painters may supply the visuals for a Text or
        // Container. Never assign their pixels to an arbitrary page or scope.
        if let renderID, let existing = renderPlanes[renderID] {
          owner = existing
        } else if !included.contains(i)
          && (parent == 0 || !acceptsPaint(n, on: frame.nodes[planes[parent].id]))
        {
          planes[parent].expanded = true
          owner = appendPlane(-2, rect)
        }
        planes[owner].paints.append(i)
      }
    }
    let flat = !spatial && hiddenIDs.isEmpty && focus == nil
    var textureRequests = [TextureRequest]()
    for index in planes.indices {
      let p = planes[index]
      let tile = p.layer
      tile.sublayers = nil
      tile.mask = nil
      tile.bounds = CGRect(origin: .zero, size: p.rect.size)
      tile.anchorPoint = .zero
      tile.position = .zero
      let surface = p.surface
      surface.frame = tile.bounds
      surface.masksToBounds = true
      if p.layoutMarker {
        let node = frame.nodes[p.id]
        let path = CGMutablePath()
        let origin = p.rect.origin
        let start = node.projection?.contours.first?.first ?? node.rect!.origin
        let end = node.projection?.contours.first?.dropFirst(2).first
          ?? CGPoint(x: node.rect!.maxX, y: node.rect!.maxY)
        if start != end {
          path.move(to: CGPoint(x: start.x - origin.x, y: start.y - origin.y))
          path.addLine(to: CGPoint(x: end.x - origin.x, y: end.y - origin.y))
        } else {
          path.addRect(tile.bounds)
        }
        planes[index].shape = path
        p.outline.lineCap = .round
      } else if flat {
        if p.id == -1 { group(surface, p.rect, frame) }
      } else if p.collapsed || (p.id >= 0 && frame.nodes[p.id].name == "Tab" && !p.expanded) {
        textureRequests.append(TextureRequest(id: p.id, surface: surface, group: true))
      } else if p.glyphs && p.paints.isEmpty && !p.expanded {
        textureRequests.append(TextureRequest(id: p.id, surface: surface, group: false))
      } else if (!p.expanded && p.paints.isEmpty && p.id >= 0 && canCropLeaf(frame.nodes[p.id]))
        || (p.id == -1 && planes.count == 1 && hiddenIDs.isEmpty)
      {
        group(surface, p.rect, frame)
      } else {
        for i in p.paints {
          paint(frame.nodes[i], in: surface, origin: p.rect.origin, frame: frame)
        }
        if frame.atlas == nil && p.id >= 0 && p.paints.isEmpty
          && ownsBackground(frame.nodes[p.id])
          && (frame.nodes[p.id].name != "Container" || !p.expanded || model?.local == true)
        {
          let node = frame.nodes[p.id]
          let props = node.fields("props")
          let decoration = props["bg"] ?? props["color"] ?? ""
          if let color = declaredBackground(decoration) {
            surface.backgroundColor = color
          }
          if let start = decoration.range(of: "BorderRadius.circular("),
            let radius = Double(decoration[start.upperBound...].prefix(while: { $0 != ")" }))
          {
            surface.cornerRadius = min(CGFloat(radius), p.rect.height / 2)
          }
        }
      }
      tile.addSublayer(surface)
      // Keep the tint at the selected plane's depth. Foreground siblings
      // occlude it just as they occlude the underlying widget.
      let tint = p.tint
      tint.frame = tile.bounds
      tile.addSublayer(tint)
      if !p.layoutMarker, p.id >= 0, let projection = frame.nodes[p.id].projection, projection.complex {
        var offset = CGAffineTransform(translationX: -p.rect.minX, y: -p.rect.minY)
        let path = projection.outline.copy(using: &offset)
        planes[index].shape = path
        if frame.atlas == nil && !flat && !p.collapsed {
          let outlineMask = CAShapeLayer()
          outlineMask.path = path
          outlineMask.fillRule = .evenOdd
          outlineMask.frame = surface.bounds
          surface.mask = outlineMask
        }
        let mask = CAShapeLayer()
        mask.path = path
        mask.fillRule = .evenOdd
        mask.frame = tint.bounds
        tint.mask = mask
      }
      if !frame.nativeMasks.isEmpty && !(flat && p.id == -1) {
        let path = CGMutablePath()
        path.addRect(tile.bounds)
        for mask in frame.nativeMasks {
          path.addRect(mask.offsetBy(dx: -p.rect.minX, dy: -p.rect.minY))
        }
        let mask = CAShapeLayer()
        mask.frame = tile.bounds
        mask.fillRule = .evenOdd
        mask.path = path
        tile.mask = mask
      }
      layer?.addSublayer(tile)
      if p.id >= 0 {
        p.outline.fillColor = nil
        p.outline.contentsScale = window?.backingScaleFactor ?? 2
        layer?.addSublayer(p.outline)
      }
    }
    layer?.addSublayer(rulers)
    drawnCount = planes.filter { $0.id >= 0 }.count
    loadTextures(textureRequests, from: frame, hiding: hiddenIDs)
  }

  private struct TextureRequest {
    let id: Int
    // The worker passes the destination through. Only the main queue mutates it.
    let surface: CALayer
    let group: Bool
  }

  private func loadTextures(_ requests: [TextureRequest], from frame: Snapshot, hiding hidden: Set<Int>) {
    guard !requests.isEmpty else { return }
    let operation = BlockOperation()
    operation.addExecutionBlock { [weak self, weak operation] in
      guard let operation else { return }
      for request in requests {
        guard !operation.isCancelled else { return }
        let image = request.group
          ? frame.groupImage(request.id, hiding: hidden)
          : frame.isolatedGlyphs(request.id)
        guard let image else { continue }
        DispatchQueue.main.async { [weak self] in
          guard let self, !operation.isCancelled else { return }
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          request.surface.contents = image
          if request.id == (self.target ?? self.hover) { self.style() }
          CATransaction.commit()
        }
      }
    }
    textureRender = operation
    textureQueue.addOperation(operation)
  }

  private func isText(_ n: WidgetNode) -> Bool {
    ["Text", "RichText", "EditableText", "SelectableText", "TextField"].contains(
      String(n.name.prefix(while: { $0 != "<" }))) || !n.text.isEmpty
  }
  private func ownsBackground(_ n: WidgetNode) -> Bool {
    if n.name == "Container" {
      let props = n.fields("props")
      return props["bg"] != nil || props["color"] != nil
    }
    return ["ColoredBox", "DecoratedBox", "PhysicalModel", "PhysicalShape", "Material"].contains(
      n.name)
  }
  private func canCropLeaf(_ node: WidgetNode) -> Bool {
    ["Icon", "CustomPaint", "Texture", "AndroidView", "UiKitView"].contains(
      node.name)
  }

  private func acceptsPaint(_ painter: WidgetNode, on owner: WidgetNode) -> Bool {
    if owner.name == "Tab" { return true }
    if owner.name == "TabBar" && painter.name == "CustomPaint" { return true }
    if owner.name == "Container" {
      // Only Flutter's own decoration wrappers can supply Container paint.
      // Descendant RawImage/Text layers must remain separate when filtered.
      let props = owner.fields("props")
      if painter.name == "ColoredBox" { return props["bg"] != nil || props["color"] != nil }
      if painter.name == "DecoratedBox" { return props["bg"] != nil || props["fg"] != nil }
      return false
    }
    if isText(owner) || owner.name == "Icon" { return isText(painter) }
    if painter.name == "RawImage" { return owner.name == "Image" }
    // RenderObject widgets already have their own paint. A descendant
    // (even with identical bounds) cannot contribute to their solo layer.
    if ["DecoratedBox", "ColoredBox", "CustomPaint", "PhysicalShape", "PhysicalModel"].contains(
      owner.name)
    {
      return false
    }
    return owner.name == "Material" && ["PhysicalModel", "PhysicalShape"].contains(painter.name)
  }
  func isTinted(_ id: Int) -> Bool {
    planes.first { $0.id == planeID(id) }?.tint.backgroundColor != nil
  }
  func hasContent(_ id: Int) -> Bool { planes.first { $0.id == planeID(id) }?.hasContent ?? false }
  private func group(_ tile: CALayer, _ r: CGRect, _ frame: Snapshot) {
    tile.contents = frame.image
    tile.contentsRect = CGRect(
      x: r.minX / frame.bounds.width, y: r.minY / frame.bounds.height,
      width: r.width / frame.bounds.width, height: r.height / frame.bounds.height)
  }
  private func paint(_ n: WidgetNode, in surface: CALayer, origin: CGPoint, frame: Snapshot) {
    guard let r = n.rect else { return }
    let tile = CALayer()
    tile.frame = r.offsetBy(dx: -origin.x, dy: -origin.y)
    if let argb = n.raw["fill"] as? Int {
      func channel(_ shift: Int) -> CGFloat { CGFloat((argb >> shift) & 255) / 255 }
      tile.backgroundColor =
        NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: channel(24))
        .cgColor
    } else if let atlas = frame.atlas, let rect = n.raw["solo"] as? [Double], rect.count == 4 {
      let width = CGFloat(atlas.width)
      let height = CGFloat(atlas.height)
      tile.contents = atlas
      tile.contentsRect = CGRect(
        x: rect[0] / width, y: rect[1] / height, width: rect[2] / width, height: rect[3] / height)
    } else {
      return
    }
    surface.addSublayer(tile)
  }
  private var styledDirection = 0
  private func style() {
    let outline = NSColor(srgbRed: 160 / 255, green: 168 / 255, blue: 189 / 255, alpha: 0.7).cgColor
    let selectedAlpha: [CGFloat] = [0.35, 0.60, 0.85]
    let hoveredAlpha: [CGFloat] = [0.18, 0.38, 0.60]
    let direction = spatial && orientation.act([0, 0, 1]).z < 0 ? -1 : 1
    styledDirection = direction
    for p in planes {
      let selected = p.id == planeID(active)
      let over = p.id == planeID(target ?? hover)
      let baseline = p.id == planeID(pinned)
      let emphasized = selected || over || baseline
      let l = p.layer
      l.sublayers?.first?.isHidden = !textures
      p.outline.strokeColor =
        baseline ? NSColor.systemOrange.cgColor : emphasized ? selectionBorder : outline
      p.outline.isHidden = !emphasized && !borders && textures
      p.outline.lineWidth = emphasized ? 1.8 : 0.9
      let alpha = selected ? selectedAlpha[contrast] : over ? hoveredAlpha[contrast] : 0
      let allowsHoverFill = over && p.id >= 0 && !p.glyphs && (!spatial || p.hasContent)
        && !(spatial && p.shape != nil)
        && !(spatial && ["Container", "DecoratedBox", "Image", "RawImage"].contains(
          snapshot?.nodes[p.id].name ?? ""))
      p.tint.backgroundColor =
        p.id >= 0 && !p.layoutMarker && alpha > 0 && (selected || allowsHoverFill)
        ? selectionColor.withAlphaComponent(alpha).cgColor : nil
      l.zPosition = CGFloat(direction * p.depth * 3) + (emphasized ? 1 : 0)
      p.outline.zPosition = l.zPosition + 0.1
    }
    showMeasure()
  }

  private func project(restyle: Bool = false) {
    guard !crop.isEmpty, bounds.width > 1, bounds.height > 1 else { return }
    fitted = bounds.size
    clearDepartures()
    for plane in planes {
      plane.layer.removeAnimation(forKey: "fold.transform")
      plane.outline.removeAnimation(forKey: "fold.path")
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let q = spatial ? orientation : Self.front
    let x = q.act([1, 0, 0])
    let y = q.act([0, 1, 0])
    let z = q.act([0, 0, 1])
    let gap = spatial ? spacing : 0
    let extent = CGFloat(fitDepth) * gap
    let width = max(crop.width, crop.width * 0.72 + extent * 0.72)
    scale = max(
      0.001,
      min((bounds.width - 72) / width, (bounds.height - 72) / (crop.height + extent * 0.15)) * zoom)
    // Keep the entire stack in front of the camera, even at maximum spacing.
    let farthest = max(extent / 2, CGFloat(maxDepth) * gap - extent / 2)
    let radius = hypot(hypot(crop.width, crop.height) / 2, farthest)
    let inverseDistance: CGFloat = spatial ? 1 / max(3400, radius * 3) : 0
    let center = CGPoint(x: bounds.midX + pan.x, y: bounds.midY + pan.y)
    let xW = -x.z * inverseDistance
    let yW = -y.z * inverseDistance
    for i in planes.indices {
      let p = planes[i]
      let delta = CGFloat(p.depth) * gap - extent / 2
      let origin = x * (p.rect.minX - crop.midX) + y * (p.rect.minY - crop.midY) + z * delta
      let w = 1 - origin.z * inverseDistance
      var t = CATransform3DIdentity
      t.m11 = x.x * scale + center.x * xW
      t.m12 = x.y * scale + center.y * xW
      t.m14 = xW
      t.m21 = y.x * scale + center.x * yW
      t.m22 = y.y * scale + center.y * yW
      t.m24 = yW
      t.m41 = origin.x * scale + center.x * w
      t.m42 = origin.y * scale + center.y * w
      t.m44 = w
      planes[i].transform = t
      p.layer.transform = t
      if p.id >= 0 {
        // Project the polygon before stroking so the line stays visible edge-on.
        p.outline.frame = bounds
        p.outline.path = outline(for: p, transform: t)
      }
    }
    // Camera motion changes depth order only when crossing the edge-on view.
    if restyle || styledDirection != (z.z < 0 ? -1 : 1) {
      style()
    } else if model?.measure == true {
      showMeasure()
    }
    CATransaction.commit()
  }

  private func outline(for plane: Plane, transform: CATransform3D) -> CGPath {
    var projected = plane
    projected.transform = transform
    let path = CGMutablePath()
    let local = plane.shape ?? CGPath(rect: plane.layer.bounds, transform: nil)
    local.applyWithBlock { element in
      switch element.pointee.type {
      case .moveToPoint: path.move(to: projected.project(element.pointee.points[0]))
      case .addLineToPoint: path.addLine(to: projected.project(element.pointee.points[0]))
      case .closeSubpath: path.closeSubpath()
      default: break  // Flutter capture exports contours as polygons.
      }
    }
    return path
  }

  private func showMeasure() {
    rulers.sublayers = nil
    guard !spatial, let model, let s = snapshot, let pinned, let target,
      s.nodes.indices.contains(pinned), s.nodes.indices.contains(target),
      let base = planes.first
    else { return }
    var transform = CATransform3DGetAffineTransform(base.transform)
    transform = transform.translatedBy(x: -crop.minX, y: -crop.minY)
    rulers.frame = bounds
    rulers.show(
      model.gaps, from: s.nodes[pinned], to: s.nodes[target], transform: transform, viewport: bounds
    )
  }

  func hits(_ point: CGPoint) -> [Int] {
    let matches = planes.filter { p in
      guard p.id >= 0 else { return false }
      let displayed = p.displayed
      guard let local = displayed.unproject(point) else { return false }
      let screen = CGPoint(x: local.x + p.rect.minX, y: local.y + p.rect.minY)
      if p.layoutMarker {
        guard !p.outline.isHidden,
          snapshot?.nativeMasks.contains(where: { $0.contains(screen) }) != true
        else { return false }
        return outline(for: displayed, transform: displayed.transform).copy(
          strokingWithWidth: 8, lineCap: .round, lineJoin: .round, miterLimit: 1
        ).contains(point)
      }
      return p.layer.bounds.contains(local) && snapshot?.nodes[p.id].contains(screen) == true
        && snapshot?.nativeMasks.contains(where: { $0.contains(screen) }) != true
    }
    let front = !spatial || orientation.act([0, 0, 1]).z >= 0
    return matches.sorted {
      if spatial && $0.depth != $1.depth {
        return front ? $0.depth > $1.depth : $0.depth < $1.depth
      }
      let a = $0.rect.width * $0.rect.height
      let b = $1.rect.width * $1.rect.height
      if a != b { return a < b }
      if let s = snapshot, s.nodes[$0.id].local != s.nodes[$1.id].local {
        return s.nodes[$0.id].local
      }
      return $0.id > $1.id
    }.map(\.id)
  }
  private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
  override func mouseMoved(with event: NSEvent) {
    let hit = hits(point(event)).first
    if model?.hovered != hit { model?.hovered = hit }
  }
  override func mouseExited(with event: NSEvent) { model?.hovered = nil }
  override func mouseDown(with event: NSEvent) {
    // Stop the single-click timer on the second press, even if release is delayed.
    pendingPick?.invalidate()
    pendingPick = nil
    if event.buttonNumber != 0 || !event.clickCount.isMultiple(of: 2) {
      commandTarget = nil
      regionHit = nil
      openedRegion = false
    }
    window?.makeFirstResponder(self)
    dragStart = point(event)
    previous = dragStart
    didDrag = false
    translating =
      model?.spaceDown == true || !spatial || event.modifierFlags.contains(.shift)
      || event.buttonNumber != 0
  }
  func rotate(_ dx: Double, _ dy: Double) {
    if dx == 0 && (dy == 0 || model?.freeRotation != true) { return }
    let yaw = simd_quatd(angle: dx * 0.009, axis: [0, 1, 0])
    let pitch = simd_quatd(angle: model?.freeRotation == false ? 0 : -dy * 0.009, axis: [1, 0, 0])
    orientation = (yaw * pitch * orientation).normalized
    project()
  }
  override func mouseDragged(with event: NSEvent) {
    let p = point(event)
    let threshold: CGFloat = event.modifierFlags.contains(.command) ? 5 : 3
    if !didDrag && hypot(p.x - dragStart.x, p.y - dragStart.y) < threshold { return }
    didDrag = true
    let dx = p.x - previous.x
    let dy = p.y - previous.y
    previous = p
    if translating {
      pan.x += dx
      pan.y += dy
      project()
    } else {
      rotate(dx, dy)
    }
  }
  private func descendant(at location: CGPoint, in group: Int, model: Inspector) -> Int? {
    guard let frame = snapshot, folded.contains(group),
      let plane = planes.first(where: { $0.id == group }),
      let local = plane.displayed.unproject(location) else { return nil }
    let source = CGPoint(x: local.x + plane.rect.minX, y: local.y + plane.rect.minY)
    return ids.last { id in
      id > group && id < frame.nodes[group].end && !model.isHidden(id)
        && frame.nodes[id].contains(source)
    }
  }

  // Keep the first hit while distinguishing a Command pick from a double-click.
  private func deferPick(_ id: Int, target: Int, region: Bool = false) {
    commandTarget = target
    regionHit = region ? id : nil
    pendingPick = Timer.scheduledTimer(
      withTimeInterval: NSEvent.doubleClickInterval, repeats: false
    ) { [weak self] _ in
      guard let self, let m = self.model else { return }
      self.pendingPick = nil
      self.commandTarget = nil
      self.regionHit = nil
      guard m.snapshot === self.snapshot, !m.measure, m.displayedFolded == self.folded,
        m.selected == self.active else { return }
      if region { m.revealRegion(id, in: target) } else { m.choose(id, fromStage: true) }
    }
  }

  override func mouseUp(with event: NSEvent) {
    guard !didDrag, let m = model else { return }
    if m.spaceDown { return }
    let location = point(event)
    let double = event.clickCount > 0 && event.clickCount.isMultiple(of: 2) && !m.measure
    let choices = hits(location)
    let command = event.modifierFlags.contains(.command) || commandTarget != nil
    if double && command {
      let target = commandTarget ?? choices.first(where: branches.contains) ?? choices.first
      let child = regionHit
      commandTarget = nil
      regionHit = nil
      openedRegion = false
      guard let target else { return }
      if folded.contains(target) && branches.contains(target) {
        m.revealRegion(child ?? descendant(at: location, in: target, model: m) ?? target, in: target)
      } else {
        m.commandDoubleClick(target)
      }
      return
    }
    if double && openedRegion {
      openedRegion = false
      return
    }
    // Resolve the pointer in the frontmost group's own coordinates. Never
    // drill into a collapsed plane behind an already visible foreground hit.
    if let group = choices.first, folded.contains(group), branches.contains(group) {
      let child = descendant(at: location, in: group, model: m)
      if double && !m.doubleFocus {
        // In padding, expose the group's direct children but no deeper branches.
        m.revealRegion(child ?? group, in: group)
        return
      }
      if let child, command {
        if m.measure {
          m.choose(child, fromStage: true)
        } else {
          deferPick(child, target: group, region: true)
        }
        return
      }
      if let child, !m.measure && !m.doubleFocus {
        m.revealRegion(child, in: group)
        openedRegion = true
        return
      }
    }
    if command && !m.measure {
      commandTarget = choices.first(where: branches.contains) ?? choices.first
    }
    guard var id = choices.first else {
      lastCandidates = []
      m.clearSelection()
      return
    }
    if !m.measure, choices == lastCandidates, let selected = active,
      let i = choices.firstIndex(of: selected)
    {
      id = choices[(i + 1) % choices.count]
    }
    lastCandidates = choices
    if let commandTarget {
      deferPick(id, target: commandTarget)
    } else if event.clickCount == 2 && !m.measure {
      m.doubleClick(active ?? id)
    } else {
      m.choose(id, fromStage: true)
    }
  }
  override func rightMouseDown(with event: NSEvent) { mouseDown(with: event) }
  override func rightMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
  override func rightMouseUp(with event: NSEvent) {
    if didDrag { return }
    let menu = NSMenu()
    for id in hits(point(event)) {
      let item = NSMenuItem(
        title: snapshot!.nodes[id].name, action: #selector(pick(_:)), keyEquivalent: "")
      item.tag = id
      item.target = self
      menu.addItem(item)
    }
    NSMenu.popUpContextMenu(menu, with: event, for: self)
  }
  @objc private func pick(_ item: NSMenuItem) { model?.choose(item.tag, fromStage: true) }
  private func magnify(_ factor: Double, at p: CGPoint) {
    let next = max(0.12, min(8, zoom * factor))
    let ratio = next / zoom
    pan.x += (p.x - bounds.midX - pan.x) * (1 - ratio)
    pan.y += (p.y - bounds.midY - pan.y) * (1 - ratio)
    model?.zoom = next
  }
  override func rotate(with event: NSEvent) {
    guard spatial, model?.freeRotation == true else { return }
    let roll = simd_quatd(angle: -Double(event.rotation) * Double.pi / 180, axis: [0, 0, 1])
    orientation = (roll * orientation).normalized
    project()
  }
  override func magnify(with event: NSEvent) { magnify(1 + event.magnification, at: point(event)) }
  override func scrollWheel(with event: NSEvent) {
    if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
      pan.x += event.scrollingDeltaX
      pan.y += event.scrollingDeltaY
      project()
    } else {
      magnify(exp(event.scrollingDeltaY * 0.05), at: point(event))
    }
  }
  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 53: if model?.measure == true { model?.toggleMeasure() } else { model?.isolate(nil) }
    case 123: rotate(-9, 0)
    case 124: rotate(9, 0)
    case 125: rotate(0, 9)
    case 126: rotate(0, -9)
    default: super.keyDown(with: event)
    }
  }
  func projectedCenter(_ id: Int) -> CGPoint? {
    guard let p = planes.first(where: { $0.id == planeID(id) }) else { return nil }
    return p.project(CGPoint(x: p.rect.width / 2, y: p.rect.height / 2))
  }
  func verifyRotation() -> Bool {
    guard let p = planes.last(where: { $0.id >= 0 }) else { return false }
    let center = CGPoint(x: p.rect.width / 2, y: p.rect.height / 2)
    let old = p.project(center)
    guard
      let down = NSEvent.mouseEvent(
        with: .leftMouseDown, location: NSPoint(x: 120, y: 200), modifierFlags: [], timestamp: 0,
        windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 1, clickCount: 1,
        pressure: 1),
      let drag = NSEvent.mouseEvent(
        with: .leftMouseDragged, location: NSPoint(x: 235, y: 158), modifierFlags: [],
        timestamp: 0.1, windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 2,
        clickCount: 1, pressure: 1)
    else { return false }
    mouseDown(with: down)
    mouseDragged(with: drag)
    guard let next = projectedCenter(p.id) else { return false }
    guard old != next && hits(next).contains(p.id), let model else { return false }
    model.toggleHidden(p.id)
    update(model)
    guard !hits(next).contains(p.id) else { return false }
    model.toggleHidden(p.id)
    model.spatial = false
    update(model)
    guard let flat = projectedCenter(p.id) else { return false }
    let result = hits(flat).contains(p.id) && flat != next
    model.spatial = true
    update(model)
    rotate(-115, 0)
    rotate(0, -42)
    return result
  }
}
