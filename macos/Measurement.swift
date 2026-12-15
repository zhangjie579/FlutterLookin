import AppKit
import SwiftUI

/// All values are in Flutter logical pixels. Projection only affects the guides.
struct Gap {
  let name: String
  let start: CGPoint
  let end: CGPoint
  var value: CGFloat { hypot(end.x - start.x, end.y - start.y) }
  static func format(_ value: CGFloat) -> String {
    String(format: "%.2f", value).replacingOccurrences(
      of: "\\.?0+$", with: "", options: .regularExpression)
  }
  var label: String {
    Self.format(value)
  }
  private static func hasStraightSides(_ node: WidgetNode, _ rect: CGRect) -> Bool {
    guard let projection = node.projection, projection.complex else { return true }
    guard projection.contours.count == 1, let points = projection.contours.first,
      points.count >= 4, rect.width > 0, rect.height > 0
    else { return false }
    let tolerance: CGFloat = 0.01
    var twiceArea: CGFloat = 0
    for i in points.indices {
      let p = points[i], q = points[(i + 1) % points.count]
      let onVerticalEdge =
        abs(p.x - rect.minX) < tolerance || abs(p.x - rect.maxX) < tolerance
      let onHorizontalEdge =
        abs(p.y - rect.minY) < tolerance || abs(p.y - rect.maxY) < tolerance
      if !(onVerticalEdge || onHorizontalEdge) ||
        !(abs(p.x - q.x) < tolerance || abs(p.y - q.y) < tolerance) {
        // A rounded clip still has four long, straight sides. At their centers
        // the bounding-box insets represent the visible spacing.
        func side(_ vertical: Bool, _ coordinate: CGFloat, _ midpoint: CGFloat,
                  _ minimumLength: CGFloat) -> Bool {
          points.indices.contains { index in
            let a = points[index], b = points[(index + 1) % points.count]
            let fixedA = vertical ? a.x : a.y
            let fixedB = vertical ? b.x : b.y
            let variableA = vertical ? a.y : a.x
            let variableB = vertical ? b.y : b.x
            return abs(fixedA - coordinate) < tolerance &&
              abs(fixedB - coordinate) < tolerance &&
              abs(variableA - variableB) >= minimumLength &&
              min(variableA, variableB) <= midpoint && midpoint <= max(variableA, variableB)
          }
        }
        return side(true, rect.minX, rect.midY, rect.height * 0.1) &&
          side(true, rect.maxX, rect.midY, rect.height * 0.1) &&
          side(false, rect.minY, rect.midX, rect.width * 0.1) &&
          side(false, rect.maxY, rect.midX, rect.width * 0.1)
      }
      twiceArea += p.x * q.y - q.x * p.y
    }
    return abs(abs(twiceArea) / 2 - rect.width * rect.height) <
      max(0.01, rect.width * rect.height * 0.0001)
  }
  // For non-rectangular surfaces measure between the actual two outlines.
  // Containment yields the narrowest inset, crossing edges have zero distance.
  static func between(_ first: WidgetNode, _ second: WidgetNode) -> [Gap] {
    guard let a = first.rect, let b = second.rect else { return [] }
    guard !hasStraightSides(first, a) || !hasStraightSides(second, b) else {
      return between(a, b)
    }
    func edges(_ node: WidgetNode, _ rect: CGRect) -> [(CGPoint, CGPoint)] {
      let fallback = [
        CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
        CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
      ]
      var result = [(CGPoint, CGPoint)]()
      for loop in node.projection?.contours ?? [fallback] {
        for i in loop.indices { result.append((loop[i], loop[(i + 1) % loop.count])) }
      }
      return result
    }
    let left = edges(first, a)
    let right = edges(second, b)
    var best = Gap(name: "轮廓间距", start: left[0].0, end: right[0].0)
    func consider(_ p: CGPoint, _ start: CGPoint, _ end: CGPoint) {
      let x = end.x - start.x
      let y = end.y - start.y
      let length = x * x + y * y
      guard length > 0 else { return }
      let t = max(0, min(1, ((p.x - start.x) * x + (p.y - start.y) * y) / length))
      let candidate = Gap(
        name: best.name, start: p, end: CGPoint(x: start.x + x * t, y: start.y + y * t))
      if candidate.value < best.value { best = candidate }
    }
    for (p, q) in left {
      let dx = q.x - p.x
      let dy = q.y - p.y
      for (r, s) in right {
        let ex = s.x - r.x
        let ey = s.y - r.y
        let det = dx * ey - dy * ex
        if abs(det) > 1e-10 {
          let t = ((r.x - p.x) * ey - (r.y - p.y) * ex) / det
          let u = ((r.x - p.x) * dy - (r.y - p.y) * dx) / det
          if t >= 0 && t <= 1 && u >= 0 && u <= 1 {
            let hit = CGPoint(x: p.x + t * dx, y: p.y + t * dy)
            return [Gap(name: best.name, start: hit, end: hit)]
          }
        }
        consider(p, r, s)
        consider(r, p, q)
      }
    }
    return [best]
  }
  static func between(_ a: CGRect, _ b: CGRect) -> [Gap] {
    func horizontal(_ name: String, _ x: CGFloat, _ right: CGFloat, _ y: CGFloat) -> Gap {
      Gap(name: name, start: CGPoint(x: x, y: y), end: CGPoint(x: right, y: y))
    }
    func vertical(_ name: String, _ y: CGFloat, _ bottom: CGFloat, _ x: CGFloat) -> Gap {
      Gap(name: name, start: CGPoint(x: x, y: y), end: CGPoint(x: x, y: bottom))
    }
    if a.contains(b) || b.contains(a) {
      let outer = a.contains(b) ? a : b
      let inner = a.contains(b) ? b : a
      return [
        horizontal("左", outer.minX, inner.minX, inner.midY),
        horizontal("右", inner.maxX, outer.maxX, inner.midY),
        vertical("上", outer.minY, inner.minY, inner.midX),
        vertical("下", inner.maxY, outer.maxY, inner.midX),
      ]
    }
    // Overlapping projections compare corresponding edges. For a contained
    // interval both edges matter even when the other axis is disjoint.
    func spans(
      _ lo: CGFloat, _ hi: CGFloat, _ otherLo: CGFloat, _ otherHi: CGFloat,
      _ axis: String, _ leading: String, _ trailing: String
    ) -> [(String, CGFloat, CGFloat)] {
      if hi <= otherLo { return [(axis, hi, otherLo)] }
      if otherHi <= lo { return [(axis, lo, otherHi)] }
      var result = [(String, CGFloat, CGFloat)]()
      if lo != otherLo {
        result.append((leading, lo, otherLo))
      }
      if hi != otherHi {
        result.append((trailing, hi, otherHi))
      }
      if result.isEmpty { return [(axis, lo, lo)] }
      return result
    }
    let horizontalGaps = spans(a.minX, a.maxX, b.minX, b.maxX, "水平", "左", "右")
    let verticalGaps = spans(a.minY, a.maxY, b.minY, b.maxY, "垂直", "上", "下")
    let guideY = (max(a.minY, b.minY) + min(a.maxY, b.maxY)) / 2
    let guideX = (max(a.minX, b.minX) + min(a.maxX, b.maxX)) / 2
    return horizontalGaps.map { horizontal($0.0, $0.1, $0.2, guideY) }
      + verticalGaps.map { vertical($0.0, $0.1, $0.2, guideX) }
  }
}

extension Inspector {
  func canMeasure(_ id: Int) -> Bool {
    guard let s = snapshot, s.nodes.indices.contains(id), s.nodes[id].rect != nil,
      visible.contains(id), !isHidden(id)
    else { return false }
    return !s.path(id).dropLast().contains { displayedFolded.contains($0) && visible.contains($0) }
  }
  func validateMeasurement() {
    guard measure else { return }
    if let anchor, !canMeasure(anchor) {
      self.anchor = nil
      locked = nil
    }
    if let locked, !canMeasure(locked) { self.locked = nil }
  }
  var target: Int? {
    guard measure, let anchor else { return nil }
    if let locked { return locked }
    guard let hovered, hovered != anchor, canMeasure(hovered) else { return nil }
    return hovered
  }
  var gaps: [Gap] {
    guard let s = snapshot, let anchor, let target, s.nodes.indices.contains(anchor),
      s.nodes.indices.contains(target)
    else { return [] }
    return Gap.between(s.nodes[anchor], s.nodes[target])
  }
  func toggleMeasure() {
    if measure {
      temporaryMeasure = false
      measure = false
      anchor = nil
      locked = nil
    } else {
      anchor = selected.flatMap { canMeasure($0) ? $0 : nil }
      locked = nil
      measure = true
    }
  }
  func measureFrom(_ id: Int) {
    guard canMeasure(id) else { return }
    if !measure { toggleMeasure() }
    anchor = id
    locked = nil
    selected = id
  }
}

final class Rulers: CALayer {
  override init() {
    super.init()
    zPosition = 100000
  }
  override init(layer: Any) { super.init(layer: layer) }
  required init?(coder: NSCoder) { fatalError() }
  func show(
    _ gaps: [Gap], from first: WidgetNode, to second: WidgetNode, transform: CGAffineTransform,
    viewport: CGRect
  ) {
    sublayers = nil
    guard let a = first.rect, let b = second.rect else { return }
    let orange = NSColor.systemOrange.cgColor
    let cyan = NSColor.systemTeal.cgColor
    for (node, color) in [(first, orange), (second, cyan)] {
      guard let rect = node.rect else { continue }
      var t = transform
      let box = CAShapeLayer()
      box.path =
        node.projection?.outline.copy(using: &t)
        ?? CGPath(rect: rect.applying(transform), transform: nil)
      box.fillRule = .evenOdd
      box.strokeColor = color
      box.lineWidth = 1.6
      box.fillColor = color.copy(alpha: 0.13)
      addSublayer(box)
    }
    let union = a.union(b).applying(transform)
    let guides = CGMutablePath()
    for gap in gaps where gap.value > 0 {
      let start = gap.start.applying(transform)
      let end = gap.end.applying(transform)
      let horizontal = gap.start.y == gap.end.y
      let color = horizontal ? NSColor.systemPink : NSColor.systemBlue
      let line = CAShapeLayer()
      let path = CGMutablePath()
      path.move(to: start)
      path.addLine(to: end)
      for p in [start, end] {
        let length = max(0.001, hypot(end.x - start.x, end.y - start.y))
        let dx = 4 * (start.y - end.y) / length
        let dy = 4 * (end.x - start.x) / length
        path.move(to: CGPoint(x: p.x - dx, y: p.y - dy))
        path.addLine(to: CGPoint(x: p.x + dx, y: p.y + dy))
        if gap.name == "轮廓间距" { continue }
        guides.move(
          to: horizontal ? CGPoint(x: p.x, y: union.minY - 5) : CGPoint(x: union.minX - 5, y: p.y))
        guides.addLine(
          to: horizontal ? CGPoint(x: p.x, y: union.maxY + 5) : CGPoint(x: union.maxX + 5, y: p.y))
      }
      line.path = path
      line.strokeColor = color.cgColor
      line.lineWidth = 1.5
      line.fillColor = nil
      addSublayer(line)
      let label = CATextLayer()
      label.string = gap.label
      label.fontSize = 12
      label.contentsScale = 2
      label.alignmentMode = .center
      label.foregroundColor = NSColor.white.cgColor
      label.backgroundColor = color.cgColor
      label.cornerRadius = 4
      label.zPosition = 1
      let width = CGFloat(gap.label.count * 8 + 12)
      var x = (start.x + end.x - width) / 2
      var y = (start.y + end.y) / 2 - 9
      switch gap.name {
      case "左": x = union.minX - width - 6
      case "右": x = union.maxX + 6
      case "上": y = union.minY - 24
      case "下": y = union.maxY + 6
      default: if horizontal { y -= 15 } else { x += width / 2 + 6 }
      }
      label.frame = CGRect(
        x: max(2, min(viewport.width - width - 2, x)), y: max(2, min(viewport.height - 21, y)),
        width: width, height: 18)
      addSublayer(label)
    }
    let dashed = CAShapeLayer()
    dashed.path = guides
    dashed.lineWidth = 1
    dashed.lineDashPattern = [3, 3]
    dashed.fillColor = nil
    dashed.strokeColor = NSColor.systemPink.withAlphaComponent(0.65).cgColor
    insertSublayer(dashed, at: 0)
  }
}

// The detail diagram works in logical Flutter coordinates, independent of
// the scene's camera, layer spacing and current rotation.
struct MeasureDiagram: NSViewRepresentable {
  let frame: Snapshot
  let first: Int
  let second: Int
  let hidden: Set<Int>
  func makeNSView(context: Context) -> DiagramView { DiagramView() }
  func updateNSView(_ view: DiagramView, context: Context) {
    view.configure(frame, first, second, hidden)
  }
}
final class DiagramView: NSView {
  override var isFlipped: Bool { true }
  private let guides = Rulers()
  private var pair: [(CGRect, CALayer)] = []
  private weak var snapshot: Snapshot?
  private var ids = [Int]()
  private var excluded = Set<Int>()
  func configure(_ s: Snapshot, _ first: Int, _ second: Int, _ hidden: Set<Int>) {
    if snapshot === s && ids == [first, second] && excluded == hidden { return }
    excluded = hidden
    snapshot = s
    ids = [first, second]
    wantsLayer = true
    layer?.masksToBounds = true
    layer?.sublayers = nil
    pair = ids.compactMap { id in
      guard let r = s.nodes[id].rect else { return nil }
      let tile = CALayer()
      tile.contents = s.groupImage(id, hiding: hidden)
      return (r, tile)
    }
    for (_, tile) in pair { layer?.addSublayer(tile) }
    layer?.addSublayer(guides)
    needsLayout = true
  }
  override func layout() {
    super.layout()
    guard pair.count == 2, bounds.width > 1, bounds.height > 1 else { return }
    let a = pair[0].0
    let b = pair[1].0
    let union = a.union(b)
    let pad: CGFloat = a.contains(b) || b.contains(a) ? 55 : 12
    let scale = min(
      max(1, bounds.width - 2 * pad) / union.width, max(1, bounds.height - 60) / union.height)
    let t = CGAffineTransform(
      a: scale, b: 0, c: 0, d: scale, tx: bounds.midX - scale * union.midX,
      ty: bounds.midY - scale * union.midY)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (rect, tile) in pair { tile.frame = rect.applying(t) }
    guides.frame = bounds
    if let s = snapshot {
      let first = s.nodes[ids[0]]
      let second = s.nodes[ids[1]]
      guides.show(
        Gap.between(first, second), from: first, to: second, transform: t, viewport: bounds)
    }
    CATransaction.commit()
  }
}
