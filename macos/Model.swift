import Cocoa
import SwiftUI
import UniformTypeIdentifiers
import simd

let direct = "本机直连 · iOS / 已转发"
typealias JSON = [String: Any]

/// Flutter maps local z=0 through a 4x4 projection. Invert its planar
/// homography, not the entire 4x4 (which would require a depth value).
struct PaintProjection {
  let matrix: [Double]
  let local: CGRect
  let inverse: simd_double3x3
  let contours: [[CGPoint]]
  let outline: CGPath
  let complex: Bool

  init?(_ json: JSON) {
    guard let m = json["matrix4"] as? [Double], m.count == 16, m.allSatisfy({ $0.isFinite }),
      let b = json["localBounds"] as? [Double], b.count == 4, b.allSatisfy({ $0.isFinite }),
      b[2] >= 0, b[3] >= 0
    else { return nil }
    let h = simd_double3x3(
      columns: (SIMD3(m[0], m[1], m[3]), SIMD3(m[4], m[5], m[7]), SIMD3(m[12], m[13], m[15])))
    guard h.determinant.isFinite, abs(h.determinant) > 1e-12 else { return nil }
    matrix = m
    inverse = h.inverse
    local = CGRect(x: b[0], y: b[1], width: b[2], height: b[3])
    let clipped = json["contours"] as? [[[Double]]]
    guard let polygons = clipped ?? (json["corners"] as? [[Double]]).map({ [$0] }) else {
      return nil
    }
    let path = CGMutablePath()
    var result = [[CGPoint]]()
    for polygon in polygons {
      guard polygon.count >= 3,
        polygon.allSatisfy({ $0.count == 2 && $0[0].isFinite && $0[1].isFinite })
      else { return nil }
      let points = polygon.map { CGPoint(x: $0[0], y: $0[1]) }
      result.append(points)
      path.addLines(between: points)
      path.closeSubpath()
    }
    guard !result.isEmpty else { return nil }
    contours = result
    outline = path
    complex = clipped != nil || m[1] != 0 || m[4] != 0 || m[3] != 0 || m[7] != 0
  }

  func contains(_ point: CGPoint) -> Bool {
    let v = inverse * SIMD3(Double(point.x), Double(point.y), 1)
    guard abs(v.z) > 1e-12, local.contains(CGPoint(x: v.x / v.z, y: v.y / v.z)) else {
      return false
    }
    return !complex || outline.contains(point, using: .evenOdd)
  }
  var properties: [String: String] {
    let m = matrix
    func fmt(_ v: Double) -> String { String(format: "%.5g", v) }
    let sx = hypot(m[0], m[1])
    let sy = sx > 0 ? (m[0] * m[5] - m[1] * m[4]) / sx : hypot(m[4], m[5])
    var rows = [String]()
    for i in 0..<4 { rows.append((0..<4).map { fmt(m[i + 4 * $0]) }.joined(separator: "  ")) }
    return [
      "Matrix4": rows.joined(separator: "\n"), "全局偏移": "\(fmt(m[12])), \(fmt(m[13]))",
      "平面旋转": "\(fmt(atan2(m[1],m[0])*180 / .pi))°", "平面缩放": "\(fmt(sx)) × \(fmt(sy))",
      "局部尺寸": "\(fmt(local.width)) × \(fmt(local.height))",
      "透视": m[3] != 0 || m[7] != 0 ? "是" : "否",
    ]
  }
}

struct WidgetNode: Identifiable {
  let id: Int
  let parent: Int
  let name: String
  let text: String
  let key: String
  let projection: PaintProjection?
  func contains(_ point: CGPoint) -> Bool {
    rect?.contains(point) == true && (projection?.contains(point) ?? true)
  }
  var rect: CGRect?
  var isLayoutMarker: Bool {
    rect?.isEmpty == true || projection?.local.isEmpty == true
  }
  var estimated = false
  let local: Bool
  let raw: JSON
  var children: [Int] = []
  var end: Int
  var depth: Int = 0

  init(_ i: Int, _ item: JSON) throws {
    id = i
    end = i + 1
    raw = item
    projection = PaintProjection(item)
    parent = item["parent"] as? Int ?? -1
    guard (-1..<i).contains(parent) else { throw Failure("不正确的组件父节点") }
    name = item["name"] as? String ?? "Widget"
    text = item["text"] as? String ?? ""
    key = item["key"] as? String ?? ""
    local = item["local"] as? Bool ?? false
    if let box = item["rect"] as? [Double], box.count == 4, box.allSatisfy({ $0.isFinite }),
      box[2] >= 0, box[3] >= 0
    {
      rect = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
    } else {
      rect = nil
    }
  }
  func fields(_ field: String) -> [String: String] {
    (raw[field] as? JSON ?? [:]).mapValues { String(describing: $0) }
  }
  var source: String {
    let s = fields("source")
    guard let file = s["file"] else { return "" }
    return [file, s["line"], s["column"]].compactMap { $0 }.joined(separator: ":")
  }
  var signature: String { [name, key, source].joined(separator: "|") }
  var searchDetails: [String] { [text, key, source] }
}

extension String {
  func treeSearchRange(_ query: String, in range: Range<Index>? = nil) -> Range<Index>? {
    guard let hit = self.range(of: query, options: .caseInsensitive, range: range, locale: .current),
      !hit.isEmpty
    else { return nil }
    return hit
  }
}

final class Snapshot {
  let data: Data
  let image: CGImage
  let atlas: CGImage?
  let bounds: CGRect
  let nodes: [WidgetNode]
  let engines: [String]
  let engine: String
  let nativeMasks: [CGRect]
  let tracked: Bool
  let buildMode: String?
  let warning: String
  init(_ bytes: Data) throws {
    guard let obj = try JSONSerialization.jsonObject(with: bytes) as? JSON,
      let list = obj["nodes"] as? [JSON], !list.isEmpty,
      let w = obj["width"] as? Double, let h = obj["height"] as? Double, w > 0, h > 0,
      let png = obj["image"] as? String, let encoded = Data(base64Encoded: png),
      let provider = CGDataProvider(data: encoded as CFData),
      let img = CGImage(
        pngDataProviderSource: provider, decode: nil, shouldInterpolate: true,
        intent: .defaultIntent)
    else { throw Failure("快照格式错误或 Flutter 尚未绘制") }
    data = bytes
    buildMode = obj["buildMode"] as? String
    image = img
    atlas = (obj["atlas"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap {
      CGDataProvider(data: $0 as CFData)
    }.flatMap {
      CGImage(
        pngDataProviderSource: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    bounds = CGRect(x: 0, y: 0, width: w, height: h)
    nativeMasks = (obj["nativeMasks"] as? [[Double]] ?? []).compactMap { box in
      guard box.count == 4, box.allSatisfy({ $0.isFinite }), box[2] > 0, box[3] > 0 else {
        return nil
      }
      return CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
    }
    var tree = try list.enumerated().map { try WidgetNode($0.offset, $0.element) }
    for i in tree.indices {
      let p = tree[i].parent
      if p >= 0 {
        tree[p].children.append(i)
        tree[i].depth = tree[p].depth + 1
      }
    }
    for i in tree.indices.reversed() {
      let p = tree[i].parent
      if tree[i].rect == nil && tree[i].raw["occluded"] as? Bool != true {
        // Some inspector versions omit the shared RenderBox for scopes.
        let union = tree[i].children.compactMap { tree[$0].rect }.reduce(CGRect.null) {
          $0.union($1)
        }
        if !union.isNull {
          tree[i].rect = union
          tree[i].estimated = true
        }
      }
      if p >= 0 { tree[p].end = max(tree[p].end, tree[i].end) }
    }
    tracked = tree.contains(where: { $0.local })
    nodes = tree
    engines = obj["engines"] as? [String] ?? []
    engine = obj["engine"] as? String ?? ""
    warning = obj["warning"] as? String ?? ""
  }
  // Legacy captures only contain composited RGB. Infer coverage against a
  // uniform perimeter instead of putting a rectangular screenshot on Text.
  private let groupCache = NSCache<NSNumber, CGImage>()
  private let nodeImageCache = NSCache<NSNumber, CGImage>()
  private let glyphCache = NSCache<NSNumber, CGImage>()
  func isolatedGlyphs(_ id: Int) -> CGImage? {
    let key = NSNumber(value: id)
    if let cached = glyphCache.object(forKey: key) { return cached }
    guard let source = crop(id) else { return nil }
    let w = source.width
    let h = source.height
    guard w > 1, h > 1, w * h <= 4_000_000,
      let context = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let data = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
    func rgb(_ i: Int) -> SIMD3<Double> {
      SIMD3(Double(data[i]), Double(data[i + 1]), Double(data[i + 2]))
    }
    var border = [SIMD3<Double>: Int]()
    for x in 0..<w {
      border[rgb(4 * x), default: 0] += 1
      border[rgb(4 * ((h - 1) * w + x)), default: 0] += 1
    }
    for y in 0..<h {
      border[rgb(4 * w * y), default: 0] += 1
      border[rgb(4 * (w * y + w - 1)), default: 0] += 1
    }
    guard let (bg, count) = border.max(by: { $0.value < $1.value }), count >= (w + h) / 2 else {
      return nil
    }
    var ink = bg
    var peak = 0.0
    for i in stride(from: 0, to: 4 * w * h, by: 4) {
      let color = rgb(i)
      let delta = color - bg
      let distance = (delta * delta).sum()
      if distance > peak {
        peak = distance
        ink = color
      }
    }
    guard peak > 16 else { return nil }
    let axis = ink - bg
    for i in stride(from: 0, to: 4 * w * h, by: 4) {
      let alpha = max(0, min(1, ((rgb(i) - bg) * axis).sum() / peak))
      for c in 0..<3 { data[i + c] = UInt8((ink[c] * alpha).rounded()) }
      data[i + 3] = UInt8((255 * alpha).rounded())
    }
    guard let result = context.makeImage() else { return nil }
    glyphCache.totalCostLimit = 16 * 1024 * 1024
    glyphCache.setObject(result, forKey: key, cost: w * h * 4)
    return result
  }

  // Older captures have no persistent Element IDs. Resolve unique matches
  // inside the nearest keyed ancestor, never an unrelated row at the same index.
  func remap(from old: Snapshot, ids: Set<Int>) -> [Int: Int] {
    guard !ids.isEmpty else { return [:] }
    func keys(_ frame: Snapshot) -> [String] {
      var context = [String]()
      var keys = [String]()
      for n in frame.nodes {
        var scope = n.parent < 0 ? "" : context[n.parent]
        if !n.key.isEmpty { scope += "/" + n.signature }
        context.append(scope)
        if let token = n.raw["elementId"] as? String {
          keys.append("id:" + token)
        } else {
          keys.append("legacy:" + scope + "|" + n.signature + "|" + n.text)
        }
      }
      return keys
    }
    let prior = keys(old)
    let next = keys(self)
    var candidates = [String: Int]()
    for (i, key) in next.enumerated() { candidates[key] = candidates[key] == nil ? i : -1 }
    var mapping = [Int: Int]()
    for id in ids where prior.indices.contains(id) {
      let key = prior[id]
      if let i = candidates[key], i >= 0 {
        mapping[id] = i
      } else if key.hasPrefix("legacy:"), next.indices.contains(id), next[id] == key,
        old.nodes[id].parent == nodes[id].parent
      {
        mapping[id] = id
      }
    }
    return mapping
  }
  func path(_ id: Int) -> [Int] {
    var i = id
    var result = [Int]()
    while i >= 0 {
      result.append(i)
      i = nodes[i].parent
    }
    return result.reversed()
  }
  func crop(_ id: Int) -> CGImage? {
    guard !nodes[id].isLayoutMarker, let rect = nodes[id].rect?.intersection(bounds),
      !rect.isEmpty
    else { return nil }
    return image.cropping(
      to: rect.applying(
        CGAffineTransform(
          scaleX: CGFloat(image.width) / bounds.width, y: CGFloat(image.height) / bounds.height)
      ).integral)
  }
}

struct TreeRow: Identifiable {
  let id: Int, depth: Int
  var branch = false
  var matchesSearch = false
  var expandedForSearch = false
}

final class Inspector: ObservableObject {
  @Published var settings = false
  @Published var appearance = UserDefaults.standard.object(forKey: "appearance") as? Int ?? 0 {
    didSet {
      UserDefaults.standard.set(appearance, forKey: "appearance")
      applyAppearance()
    }
  }
  @Published var hex = UserDefaults.standard.object(forKey: "hex") as? Bool ?? false {
    didSet { UserDefaults.standard.set(hex, forKey: "hex") }
  }
  @Published var contrast = UserDefaults.standard.object(forKey: "contrast") as? Int ?? 1 {
    didSet { UserDefaults.standard.set(contrast, forKey: "contrast") }
  }
  @Published var mergeReleaseRenderObjects =
    UserDefaults.standard.object(forKey: "mergeReleaseRenderObjects") as? Bool ?? true {
    didSet { UserDefaults.standard.set(mergeReleaseRenderObjects, forKey: "mergeReleaseRenderObjects") }
  }
  @Published var doubleFocus = UserDefaults.standard.object(forKey: "doubleFocus") as? Bool ?? false
  { didSet { UserDefaults.standard.set(doubleFocus, forKey: "doubleFocus") } }
  @Published var hideNonUI = UserDefaults.standard.object(forKey: "hideNonUI") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(hideNonUI, forKey: "hideNonUI")
      rebuild()
    }
  }
  @Published var rootName = UserDefaults.standard.object(forKey: "rootName") as? String ?? "" {
    didSet { UserDefaults.standard.set(rootName, forKey: "rootName") }
  }
  @Published var relay = UserDefaults.standard.bool(forKey: "relay") {
    didSet {
      UserDefaults.standard.set(relay, forKey: "relay")
      if !relay && vmURL != nil {
        disconnect()
        status = "已断开 VM 中转"
      }
    }
  }
  @Published var analytics = UserDefaults.standard.object(forKey: "analytics") as? Bool ?? false {
    didSet {
      UserDefaults.standard.set(analytics, forKey: "analytics")
      if !analytics { captures = 0 }
    }
  }
  @Published var captures = UserDefaults.standard.object(forKey: "captures") as? Int ?? 0 {
    didSet { UserDefaults.standard.set(captures, forKey: "captures") }
  }
  private var vmURL: URL?
  var readVM: (URL, String) async throws -> Snapshot = vmSnapshot
  private var vmRequest: Task<Void, Never>?
  @Published var snapshot: Snapshot?
  @Published var devices = [String]()
  @Published private(set) var scanning = false
  @Published private(set) var retryCapture = false
  private var lastCapture: Date?
  var sourceProject: URL?
  private let iosDiscovery = IOSDiscovery()
  private var iosEndpoints = [String: IOSSession]()
  private var iosDevices = [String: IOSDevice]()
  private var iosForward: IOSForward?
  @Published private(set) var connectedIOSAppName: String?
  @Published private(set) var connectedAndroidAppName: String?
  private var androidMetadataRequest: Task<Void, Never>?
  private var androidDevices = [AndroidDevice]()
  func deviceLabel(_ id: String) -> String {
    if let android = androidDevices.first(where: { $0.serial == id }) {
      return id == device ? connectedAndroidAppName.map { $0 + " · " + android.label } ?? android.label : android.label
    }
    if let session = iosEndpoints[id] {
      let phone = session.device?.label ?? "模拟器 · iOS"
      return session.appName.map { $0 + " · " + phone } ?? phone
    }
    let label = iosDevices[id]?.label ?? id
    if id == device, let app = connectedIOSAppName { return app + " · " + label }
    if let phone = iosDevices[id] {
      let sessions = iosEndpoints.values.filter { $0.device?.udid == phone.udid }
      if sessions.count == 1, let app = sessions.first?.appName { return app + " · " + label }
    }
    return label
  }
  @Published var device = ""
  @Published var engine = ""
  @Published var status = "正在查找 Android 设备…"
  @Published var loading = false
  @Published var selected: Int?
  @Published var focus: Int? { didSet { rebuild() } }
  @Published var local = true { didSet { rebuild() } }
  @Published var search = "" {
    didSet {
      guard searchQuery != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
      searchIndex = nil
      rebuild()
    }
  }
  private(set) var searchIndex: Int?
  private(set) var matchIDs = [Int]()
  var searchQuery: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
  @Published var folded = Set<Int>() { didSet { rebuild() } }
  private(set) var displayedFolded = Set<Int>()
  @Published var hidden = Set<Int>()
  private(set) var treeRevision = 0
  private(set) var inPlaceFoldRevision: Int?

  func commandDoubleClick(_ id: Int) {
    guard !measure else { return }
    choose(id)
    toggleFold(id)
  }

  func toggleFold(_ id: Int) {
    guard rows.contains(where: { $0.id == id && $0.branch && !$0.expandedForSearch }) else {
      return
    }
    if folded.contains(id) { folded.remove(id) } else { folded.insert(id) }
  }

  @Published var rows = [TreeRow]()
  @Published var visible = [Int]()
  @Published var spatial = true
  @Published var borders = true
  @Published var textures = true
  @Published var freeRotation = false
  @Published var spacing = 40.0
  @Published var zoom = 1.0
  @Published var resetID = 0
  @Published var measure = false
  var temporaryMeasure = false
  var spaceDown = false
  private var beforeFocus: Set<Int>?
  func optionDown(_ down: Bool) {
    if down && !measure && node?.rect != nil {
      toggleMeasure()
      temporaryMeasure = true
    } else if !down && temporaryMeasure {
      temporaryMeasure = false
      if measure && locked == nil { toggleMeasure() }
    }
  }
  @Published var locked: Int?
  @Published var anchor: Int?
  @Published var hovered: Int?
  @Published var section = 0
  @Published var reveal = 0
  @Published var offline = false
  private var forward: Forward?
  private var request: URLSessionDataTask?
  private var generation = 0
  private let queue = DispatchQueue(label: "flutterlookin.load")
  var node: WidgetNode? { selected.flatMap { snapshot?.nodes[$0] } }
  var viewport: CGRect { focus.flatMap { snapshot?.nodes[$0].rect } ?? snapshot?.bounds ?? .zero }

  private var installing = false
  func rebuild() {
    if installing { return }
    treeRevision += 1
    guard let s = snapshot else {
      matchIDs = []
      searchIndex = nil
      displayedFolded = []
      rows = []
      visible = []
      return
    }
    var ids = [Int]()
    let range = focus.map { $0..<s.nodes[$0].end } ?? s.nodes.indices
    for i in range {
      let n = s.nodes[i]
      if i != focus && suppressed(n) { continue }
      if local && i != focus {
        if s.tracked {
          if !n.local { continue }
        } else {
          // No creation tracking (common on prebuilt iOS snapshots).
          // Suppress framework wrappers that reuse their child's box.
          guard let r = n.rect, !n.name.hasPrefix("_") else { continue }
          if !n.name.hasSuffix("Scope") && n.text.isEmpty && n.key.isEmpty && n.children.count == 1
            && s.nodes[n.children[0]].rect == r
          {
            continue
          }
        }
      }
      ids.append(i)
    }

    let currentMatch = searchIndex.map { matchIDs[$0] }
    var orderedMatches = [Int]()
    var matches = Set<Int>()
    var expanded = Set<Int>()
    let query = searchQuery
    if !query.isEmpty {
      var nextMatch = s.nodes.count
      for i in ids.reversed() {
        let n = s.nodes[i]
        if nextMatch < n.end { expanded.insert(i) }
        if n.name.treeSearchRange(query) != nil || n.searchDetails.contains(where: {
          $0.treeSearchRange(query) != nil
        }) {
          orderedMatches.append(i)
          matches.insert(i)
          nextMatch = i
        }
      }
    }

    matchIDs = orderedMatches.reversed()
    searchIndex = currentMatch.flatMap { matchIDs.firstIndex(of: $0) }
    displayedFolded = folded.subtracting(expanded)
    var result = [TreeRow]()
    var stack = [(end: Int, index: Int)]()
    var skip = 0
    for i in ids {
      let n = s.nodes[i]
      while let top = stack.last, top.end <= i { stack.removeLast() }
      if let p = stack.last { result[p.index].branch = true }
      if i < skip { continue }
      let index = result.count
      let expandedForSearch = expanded.contains(i)
      result.append(TreeRow(
        id: i, depth: stack.count, matchesSearch: matches.contains(i),
        expandedForSearch: expandedForSearch))
      stack.append((n.end, index))
      if displayedFolded.contains(i) { skip = n.end }
    }
    visible = ids
    rows = result
    validateMeasurement()
  }

  // Hide descendants behind a single boundary. Marking every descendant
  // folded would force the user to reopen each Flutter wrapper separately.
  func foldBranches(atDepth depth: Int) {
    folded = branches(atDepth: depth)
  }

  func setAllBranchesExpanded(_ expanded: Bool) {
    let next = expanded ? [] : branches(atDepth: 0)
    guard next != folded else { return }
    folded = next
    inPlaceFoldRevision = treeRevision
  }

  private func branches(atDepth depth: Int) -> Set<Int> {
    Set(rows.lazy.filter { $0.branch && $0.depth == depth }.map(\.id))
  }

  // The visible IDs are in preorder, with filtered wrappers omitted. Fold
  // only the first branch off each side of the hit path, leaving the state
  // below it and everything outside the original group untouched.
  func revealRegion(_ id: Int, in group: Int) {
    guard let frame = snapshot, displayedFolded.contains(group),
      let start = visible.firstIndex(of: group), id >= group, id < frame.nodes[group].end
    else { return }
    let ancestors = Set(frame.path(id).dropLast()).union([group])
    var next = folded
    var skip = group
    for i in start..<visible.count {
      let node = visible[i]
      if node >= frame.nodes[group].end { break }
      if node < skip { continue }
      if ancestors.contains(node) {
        next.remove(node)
      } else {
        skip = frame.nodes[node].end
        if i + 1 < visible.count && visible[i + 1] < skip { next.insert(node) }
      }
    }
    folded = next
    inPlaceFoldRevision = treeRevision
    choose(id, fromStage: true)
  }

  func clearSelection() {
    selected = nil
    hovered = nil
    anchor = nil
    locked = nil
    searchIndex = nil
  }

  func choose(_ id: Int, fromStage: Bool = false) {
    guard let s = snapshot, s.nodes.indices.contains(id) else { return }
    if measure {
      guard canMeasure(id) else { return }
      if anchor == nil || locked != nil {
        anchor = id
        locked = nil
      } else if id != anchor {
        locked = id
        return
      }
    }
    if !searchQuery.isEmpty {
      treeView?.discardSearchOrigin()
      if searchIndex.map({ matchIDs[$0] }) != id { searchIndex = matchIDs.firstIndex(of: id) }
    }
    selected = id
    if fromStage {
      if local && !visible.contains(id) { local = false }
      if let root = focus, !(root..<s.nodes[root].end).contains(id) { focus = nil }
      if !folded.isEmpty && !rows.contains(where: { $0.id == id }) {
        folded.subtract(s.path(id).dropLast())
      }
      reveal += 1
    }
  }
  func chooseNextSearchMatch() {
    guard !matchIDs.isEmpty else { return }
    let next = searchIndex.map { ($0 + 1) % matchIDs.count } ?? 0
    searchIndex = next
    choose(matchIDs[next])
    reveal += 1
  }
  func reset() {
    zoom = 1
    resetID += 1
  }
  func isolate(_ id: Int?) {
    if id != nil && focus == nil { beforeFocus = folded }
    focus = id
    search = ""
    if id != nil {
      folded = []
      foldBranches(atDepth: 2)
    } else if let previous = beforeFocus {
      folded = previous
      beforeFocus = nil
    }
    reset()
    if let id {
      selected = id
      reveal += 1
    }
  }
  func exportPNG(_ id: Int, includeDescendants: Bool = false) {
    guard let frame = snapshot, frame.nodes.indices.contains(id),
      let image = includeDescendants
        ? frame.groupImage(id, hiding: hidden) : frame.nodeImage(id, hiding: hidden),
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { return }
    save(data, includeDescendants ? "Widget-\(id)-subtree.png" : "Widget-\(id).png")
  }
  weak var treeView: TreeScroller?
  func isHidden(_ id: Int) -> Bool {
    guard !hidden.isEmpty, let s = snapshot, s.nodes.indices.contains(id) else { return false }
    return s.path(id).contains(where: hidden.contains)
  }
  func setVisible(_ show: Bool, _ id: Int) {
    guard let s = snapshot, s.nodes.indices.contains(id) else { return }
    if show { hidden.subtract(s.path(id)) } else { hidden.insert(id) }
    if let anchor, isHidden(anchor) {
      self.anchor = nil
      locked = nil
    }
    if let locked, isHidden(locked) { self.locked = nil }
  }
  func toggleHidden(_ id: Int) { setVisible(isHidden(id), id) }
  func navigateTree(_ key: UInt16) {
    if key == 53 && !search.isEmpty {
      search = ""
      return
    }
    if key == 53 && measure {
      toggleMeasure()
      return
    }
    guard let index = rows.firstIndex(where: { $0.id == selected }) else { return }
    let row = rows[index]
    var next = index
    switch key {
    case 125: next += 1
    case 126: next -= 1
    case 123:
      if row.branch && !row.expandedForSearch && !folded.contains(row.id) {
        folded.insert(row.id)
        return
      }
      guard let parent = rows[..<index].lastIndex(where: { $0.depth < row.depth }) else { return }
      next = parent
      if !rows[next].expandedForSearch { folded.insert(rows[next].id) }
    case 124:
      if row.branch && !row.expandedForSearch && folded.contains(row.id) {
        folded.remove(row.id)
        return
      }
      next += 1
    default: return
    }
    if rows.indices.contains(next) {
      choose(rows[next].id)
      reveal += 1
    }
  }
  func install(_ frame: Snapshot, offline: Bool = false) {
    let same = !offline && !self.offline && snapshot?.engine == frame.engine
    var tracked = hidden.union(folded).union(beforeFocus ?? [])
    tracked.formUnion([selected, focus, anchor, locked].compactMap { $0 })
    let mapping = same ? snapshot.map { frame.remap(from: $0, ids: tracked) } ?? [:] : [:]
    func mapped(_ ids: Set<Int>) -> Set<Int> { Set(ids.compactMap { mapping[$0] }) }
    beforeFocus = beforeFocus.map(mapped)
    let keepDeselected = same && selected == nil
    let previous = selected.flatMap { mapping[$0] }
    let oldFocus = rootName.isEmpty ? focus.flatMap { mapping[$0] } : nil
    let oldFolded = mapped(folded)
    let oldHidden = mapped(hidden)
    let oldAnchor = anchor.flatMap { mapping[$0] }
    let oldLocked = locked.flatMap { mapping[$0] }
    let oldSearch = same ? search : ""
    installing = true
    selected = nil
    hovered = nil
    locked = nil
    anchor = nil
    hidden = []
    focus = nil
    folded = []
    search = ""
    snapshot = frame
    focus = oldFocus ?? root(in: frame)
    hidden = oldHidden
    folded = oldFolded
    if analytics && !offline { captures += 1 }
    retryCapture = false
    lastCapture = offline ? nil : Date()
    self.offline = offline
    engine = frame.engine
    installing = false
    if !frame.tracked && !frame.nodes.contains(where: { $0.rect != nil }) { local = false }
    rebuild()
    if !same { foldBranches(atDepth: 2) }
    if !keepDeselected {
      selected = previous.flatMap { visible.contains($0) ? $0 : nil } ?? rows.first?.id
      if measure {
        anchor = oldAnchor
        locked = oldAnchor == nil ? nil : oldLocked
      }
      reveal += 1
    }
    validateMeasurement()
    if !oldSearch.isEmpty { search = oldSearch }
    status =
      frame.warning.isEmpty
      ? (offline ? "离线快照" : "已连接") + "  ·  \(frame.nodes.count) 个组件" : frame.warning
    loading = false
    if !same { reset() }
  }
  func disconnect() {
    if measure { toggleMeasure() }
    beforeFocus = nil
    generation += 1
    request?.cancel()
    request = nil
    vmRequest?.cancel()
    vmURL = nil
    iosForward = nil
    connectedIOSAppName = nil
    androidMetadataRequest?.cancel()
    androidMetadataRequest = nil
    connectedAndroidAppName = nil
    forward = nil
    selected = nil
    focus = nil
    hovered = nil
    locked = nil
    anchor = nil
    engine = ""
    snapshot = nil
    loading = false
    offline = false
    lastCapture = nil
    retryCapture = false
    sourceProject = nil
    rebuild()
  }
  func scan() {
    guard !scanning else { return }
    scanning = true
    let ticket = generation
    if device.isEmpty && snapshot == nil { status = "正在查找设备…" }
    DispatchQueue.global(qos: .userInitiated).async {
      let android = Result { try ADB.devices() }
      let phones = IOSDevice.devices()
      DispatchQueue.main.async {
        self.scanning = false
        self.androidDevices = (try? android.get()) ?? []
        let list = self.androidDevices.map(\.serial)
        let ready = self.androidDevices.filter { $0.state == .device }.map(\.serial)
        self.iosDevices = Dictionary(uniqueKeysWithValues: phones.map { ($0.id, $0) })
        self.iosEndpoints = [:]
        self.devices = list + self.iosDevices.keys.sorted() + [direct]
        if !self.device.isEmpty && !self.devices.contains(self.device) { self.devices.append(self.device) }
        self.iosDiscovery.physicalDevices = phones
        self.iosDiscovery.changed = { [weak self] endpoints in
          guard let self else { return }
          let selectedPhone = self.iosDevices[self.device]
          let oldSessions = self.iosEndpoints.values.filter {
            $0.device?.udid == selectedPhone?.udid
          }
          self.iosEndpoints = endpoints
          let groups = Dictionary(grouping: endpoints.values, by: { $0.device?.udid })
          let sessions = endpoints.keys.filter { key in
            guard let id = endpoints[key]?.device?.udid else { return true }
            return groups[id]?.count != 1
          }
          self.devices =
            list + self.iosDevices.keys.sorted() + sessions.sorted() + [direct]
          if self.snapshot != nil || self.forward != nil || self.vmURL != nil || self.loading && verificationDevice == nil {
            if !self.device.isEmpty && !self.devices.contains(self.device) { self.devices.append(self.device) }
            return
          }
          if let target = verificationDevice, target.hasPrefix("iOS · "), self.device == direct,
            endpoints[target] != nil
              || endpoints.values.contains(where: { $0.device?.label == target })
          {
            self.device = endpoints[target] != nil ? target
              : (endpoints.values.first { $0.device?.label == target }?.device?.id ?? target)
            self.connect()
            return
          }
          if let phone = selectedPhone, !self.offline {
            let current = groups[phone.udid] ?? []
            if current.count == 1 && current.first?.url != oldSessions.first?.url {
              self.connect()
            } else if current.isEmpty && !oldSessions.isEmpty {
              self.disconnect()
              self.status = "iPhone 调试会话已结束。Release 请点击“输入链接”连接 HTTP 服务"
            }
            return
          }
          if self.device != direct && !self.devices.contains(self.device) {
            self.disconnect()
            self.device = self.devices.first ?? direct
            self.status = "设备已离线，请重新选择"
          } else if self.device == direct && self.snapshot == nil && !self.loading
            && !endpoints.isEmpty
          {
            if endpoints.count == 1, let session = endpoints.values.first, session.url.scheme == "http" {
              self.device = session.device?.id ?? endpoints.keys.first!
              self.connectIOS(session)
            } else {
              self.status = "已发现 iOS 会话，请在设备列表选择"
            }
          }
        }
        self.iosDiscovery.diagnostic = { [weak self] message in
          guard let self, self.device == direct || self.iosDevices[self.device] != nil,
            self.snapshot == nil, !self.loading else { return }
          self.status = message
        }
        self.iosDiscovery.start()
        guard ticket == self.generation, self.snapshot == nil, !self.loading,
          self.forward == nil, self.vmURL == nil else { return }
        if verificationDevice?.hasPrefix("iOS · ") == true {
          self.device = direct
          self.loading = true
          return
        }
        let previous = verificationDevice ?? self.device
        self.device = self.devices.contains(previous) ? previous : (ready.first ?? list.first ?? direct)
        if self.iosDevices[self.device] != nil {
          self.status = "正在发现 iOS 会话，也可输入 HTTP 地址或 Bonjour 服务名"
        } else if case .failure(let error) = android {
          self.status = error.localizedDescription
        } else if ready.count == 1 || list.contains(previous) || (!list.isEmpty && ready.isEmpty) {
          self.connect(promptForHTTP: false)
        } else {
          self.status = list.isEmpty ? "正在发现 iOS 调试会话，也可直接输入本机会话链接" : "请选择目标设备后连接"
        }
      }
    }
  }
  func connect(_ manual: String = "", promptForHTTP: Bool = true) {
    if let message = androidDevices.first(where: { $0.serial == device })?.instruction {
      disconnect()
      status = message
      return
    }
    if let phone = iosDevices[device], !manual.hasPrefix("ws://") {
      if !manual.isEmpty && !manual.contains("://") && !manual.contains("FlutterLookin • ") {
        disconnect()
        status = "正在按名称解析 iOS Bonjour 服务…"
        iosDiscovery.resolveService(named: manual)
        return
      }
      if !manual.isEmpty {
        do {
          connectIOS(IOSSession(url: try ADB.parseAddress(manual), device: phone))
        } catch {
          status = error.localizedDescription
        }
        return
      }
      let sessions = iosEndpoints.values.filter { $0.device?.udid == phone.udid }
      if sessions.count == 1, let session = sessions.first {
        connectIOS(session)
      } else {
        disconnect()
        status = sessions.isEmpty
          ? "已找到 \(phone.name)，未发现 VM 会话。Release 请点击“输入链接”粘贴 FlutterLookin HTTP 地址"
          : "该设备有多个 VM 会话，请选择具体应用。Release 请点击“输入链接”"
        if sessions.isEmpty && promptForHTTP { manualURL() }
      }
      return
    }
    if manual.isEmpty, let session = iosEndpoints[device] {
      connectIOS(session)
      return
    }
    let local = device == direct || iosEndpoints[device] != nil || iosDevices[device] != nil
    // A stale UI selection must never become an ADB serial number.
    guard local || androidDevices.contains(where: { $0.serial == device }) else {
      disconnect()
      status = "所选设备已离线或信息已失效，请刷新设备列表后重新选择"
      return
    }
    if local && manual.isEmpty {
      manualURL()
      return
    }
    disconnect()
    loading = true
    status = "正在连接…"
    if local && manual.hasPrefix("ws://") {
      guard let url = URL(string: manual),
        ["127.0.0.1", "localhost", "[::1]"].contains(url.host), url.port != nil
      else {
        loading = false
        status = "请输入包含端口的本机 ws:// 地址"
        return
      }
      relay = true
      vmURL = url
      refresh()
      return
    }
    let id = local ? direct : device
    let ticket = generation
    queue.async {
      let result = Result { () throws -> Forward in
        let urls = try ADB.addresses(id, manual: manual)
        return try Forward(id, urls[0])
      }
      DispatchQueue.main.async {
        guard ticket == self.generation else { return }
        do {
          let tunnel = try result.get()
          self.forward = tunnel
          if id != direct { self.readAndroidAppName(tunnel) }
          self.refresh()
        } catch {
          self.loading = false
          self.status = error.localizedDescription
        }
      }
    }
  }
  private func readAndroidAppName(_ tunnel: Forward) {
    androidMetadataRequest?.cancel()
    androidMetadataRequest = Task { @MainActor [weak self] in
      do {
        let request = URLRequest(url: tunnel.url.appendingPathComponent("info"),
          cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
          let info = try JSONSerialization.jsonObject(with: data) as? JSON,
          info["service"] as? String == "FlutterLookin", info["platform"] as? String == "android",
          let pid = info["pid"] as? Int, pid > 0 else { return }
        let supplied = (info["appName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let app: String?
        if let supplied { app = supplied }
        else { app = await Task.detached { ADB.applicationName(tunnel.serial, pid: pid) }.value }
        guard !Task.isCancelled, let self, self.forward === tunnel else { return }
        self.connectedAndroidAppName = app
      } catch {
        // Optional metadata must not prevent snapshot capture or overwrite its status.
      }
    }
  }

  private func connectIOS(_ session: IOSSession) {
    disconnect()
    let http = session.url.scheme == "http"
    if !http { relay = true }
    loading = true
    status = http ? "正在转发 iPhone HTTP 服务…" : "正在连接 iOS…"
    let ticket = generation
    queue.async {
      let result = Result { try IOSForward(session) }
      DispatchQueue.main.async {
        guard ticket == self.generation else { return }
        do {
          let tunnel = try result.get()
          self.iosForward = tunnel
          self.connectedIOSAppName = session.appName
          if http {
            self.forward = try Forward(direct, tunnel.url)
          } else {
            self.vmURL = tunnel.url
          }
          self.refresh()
        } catch {
          self.loading = false
          self.status = error.localizedDescription
        }
      }
    }
  }
  func manualURL() {
    guard device == direct || iosDevices[device] != nil || iosEndpoints[device] != nil
      || androidDevices.contains(where: { $0.serial == device }) else {
      disconnect()
      status = "所选设备已离线或信息已失效，请刷新设备列表后重新选择"
      return
    }
    let a = NSAlert()
    a.messageText = "输入 FlutterLookin 会话地址"
    if let phone = iosDevices[device] {
      a.informativeText = "请在 \(phone.name) 前台打开已启用 FlutterLookin.start 的应用，粘贴日志中的 FlutterLookin • http://127.0.0.1 完整地址。Release 无需 VM 会话。客户端会自动运行 iproxy。也可输入完整 Bonjour 服务实例名（含 · PID），直接解析 Release HTTP 服务。已手动转发请选择“本机直连”。"
    } else {
      a.informativeText = device == direct || iosEndpoints[device] != nil
        ? "粘贴本机或已转发的 HTTP 或 ws:// 地址。需要自动转发 HTTP 时，请先选择 iPhone 设备。"
        : "将使用 \(device) 的 ADB 转发。"
    }
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 460, height: 26))
    field.placeholderString = "http://127.0.0.1:47175/…/ 或 ws://127.0.0.1:…/ws"
    a.accessoryView = field
    a.window.initialFirstResponder = field
    a.addButton(withTitle: "连接")
    a.addButton(withTitle: "取消")
    if a.runModal() == NSApplication.ModalResponse.alertFirstButtonReturn {
      let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if !value.isEmpty { connect(value) }
    }
  }
  private static func pageUnavailable(_ message: String) -> Bool {
    // Older hosts return these visibility conditions as plain-text errors.
    message.contains("未找到前台 FlutterView") || message.contains("前台引擎已切换")
      || message.contains("请将 Flutter 页面切回前台（")
  }

  private func captureFailed(_ message: String) {
    loading = false
    retryCapture = true
    if let lastCapture, snapshot?.engine == engine, !Self.pageUnavailable(message) {
      let time = lastCapture.formatted(date: .omitted, time: .standard)
      status = "刷新失败 · 显示上次采集（" + time + "） · " + message
      return
    }
    lastCapture = nil
    if measure { toggleMeasure() }
    selected = nil
    hovered = nil
    focus = nil
    anchor = nil
    locked = nil
    snapshot = nil
    engine = ""
    rebuild()
    status = message
  }
  func refresh() {
    if let vmURL {
      vmRequest?.cancel()
      generation += 1
      let ticket = generation
      let selectedEngine = engine
      loading = true
      status = "正在读取 VM 快照…"
      vmRequest = Task { @MainActor in
        do {
          let result = try await self.readVM(vmURL, selectedEngine)
          if self.generation == ticket { self.install(result) }
        } catch {
          if self.generation == ticket {
            self.captureFailed("VM 采集失败：\(error.localizedDescription)。请确认应用在前台，或刷新设备列表后重连")
          }
        }
      }
      return
    }
    guard let forward else {
      connect()
      return
    }
    request?.cancel()
    generation += 1
    let ticket = generation
    loading = true
    status = "正在采集…"
    var parts = URLComponents(
      url: forward.url.appendingPathComponent("snapshot"), resolvingAgainstBaseURL: false)!
    if !engine.isEmpty { parts.queryItems = [URLQueryItem(name: "engine", value: engine)] }
    request = URLSession.shared.dataTask(
      with: URLRequest(
        url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
    ) { data, response, error in
      let result = Result { () throws -> Snapshot in
        if let error { throw error }
        guard let bytes = data, let http = response as? HTTPURLResponse else {
          throw Failure("未收到快照")
        }
        guard http.statusCode == 200 else {
          throw Failure(
            http.statusCode == 404
              ? "会话已过期，请重新连接" : String(decoding: bytes.prefix(220), as: UTF8.self))
        }
        return try Snapshot(bytes)
      }
      DispatchQueue.main.async {
        guard ticket == self.generation else { return }
        do {
          self.install(try result.get())
        } catch {
          self.captureFailed(error.localizedDescription)
        }
      }
    }
    request?.resume()
  }
  func save(_ data: Data, _ name: String) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    if panel.runModal() == NSApplication.ModalResponse.OK, let url = panel.url {
      do { try data.write(to: url, options: .atomic) } catch { status = error.localizedDescription }
    }
  }
  func open() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    if panel.runModal() == NSApplication.ModalResponse.OK, let url = panel.url {
      do {
        let snapshot = try Snapshot(Data(contentsOf: url))
        disconnect()
        install(snapshot, offline: true)
      } catch { status = error.localizedDescription }
    }
  }
}

extension Snapshot {
  func nodeImage(_ id: Int, hiding hidden: Set<Int> = []) -> CGImage? {
    guard nodes.indices.contains(id), !path(id).contains(where: hidden.contains) else { return nil }
    let n = nodes[id]
    // These widgets may delegate their entire paint to a framework render widget.
    let painterNames: Set<String>
    switch n.name {
    case "Image": painterNames = ["RawImage"]
    case "Text", "Icon": painterNames = ["RichText"]
    default: painterNames = []
    }
    var painter = id
    if !painterNames.isEmpty, n.raw["solo"] == nil, n.raw["fill"] == nil {
      var current = n
      while current.children.count == 1 {
        current = nodes[current.children[0]]
        if hidden.contains(current.id) { return nil }
        if painterNames.contains(current.name) {
          painter = current.id
          break
        }
      }
    }
    let source = nodes[painter]
    guard source.raw["solo"] != nil || source.raw["fill"] != nil
      || ["Text", "RichText", "Icon", "ColoredBox", "DecoratedBox", "PhysicalModel", "PhysicalShape"]
        .contains(source.name)
    else { return nil }
    return compositeImage(id, only: painter, hiding: hidden)
  }

  // Compose just this DFS interval. Never use a rectangular crop of the
  // flattened page as a group texture: later Stack siblings can overlap it.
  func groupImage(_ id: Int, hiding hidden: Set<Int> = []) -> CGImage? {
    compositeImage(id, only: nil, hiding: hidden)
  }

  private func compositeImage(_ id: Int, only painter: Int?, hiding hidden: Set<Int>) -> CGImage? {
    guard nodes.indices.contains(id), !nodes[id].isLayoutMarker, let raw = nodes[id].rect else {
      return nil
    }
    let area = raw.intersection(bounds)
    guard !area.isEmpty, !path(id).contains(where: hidden.contains) else { return nil }
    let key = NSNumber(value: id)
    let cache = painter == nil ? groupCache : nodeImageCache
    let cacheable = painter != nil || !hidden.contains(where: { $0 >= id && $0 < nodes[id].end })
    if cacheable, let cached = cache.object(forKey: key) { return cached }
    let ratio = min(CGFloat(image.width) / bounds.width, 2048 / max(area.width, area.height))
    let w = max(1, Int(ceil(area.width * ratio)))
    let h = max(1, Int(ceil(area.height * ratio)))
    guard
      let cg = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    cg.scaleBy(x: CGFloat(w) / area.width, y: CGFloat(h) / area.height)
    func dest(_ r: CGRect) -> CGRect {
      CGRect(x: r.minX - area.minX, y: area.maxY - r.maxY, width: r.width, height: r.height)
    }
    if !nativeMasks.isEmpty {
      cg.addRect(dest(area))
      for mask in nativeMasks { cg.addRect(dest(mask)) }
      cg.clip(using: .evenOdd)
    }
    var didPaint = false
    var i = painter ?? id
    let end = painter.map { $0 + 1 } ?? nodes[id].end
    while i < end {
      let n = nodes[i]
      if hidden.contains(i) {
        i = n.end
        continue
      }
      i += 1
      guard let r = n.rect, r.intersects(area) else { continue }
      let target = dest(r)
      if painter == nil, let atlas, let box = n.raw["group"] as? [Double], box.count == 4,
        !hidden.contains(where: { $0 >= n.id && $0 < n.end }),
        let image = atlas.cropping(to: CGRect(x: box[0], y: box[1], width: box[2], height: box[3]))
      {
        cg.draw(image, in: target)
        i = n.end
        didPaint = true
      } else if let fill = n.raw["fill"] as? Int {
        func channel(_ shift: Int) -> CGFloat { CGFloat((fill >> shift) & 255) / 255 }
        cg.setFillColor(red: channel(16), green: channel(8), blue: channel(0), alpha: channel(24))
        cg.fill(target)
        didPaint = true
      } else if let atlas, let box = n.raw["solo"] as? [Double], box.count == 4,
        let solo = atlas.cropping(to: CGRect(x: box[0], y: box[1], width: box[2], height: box[3]))
      {
        cg.draw(solo, in: target)
        didPaint = true
      } else if n.name == "RichText"
        || (n.children.isEmpty && (n.name == "Text" || n.name == "Tab" || n.name == "Icon"))
      {
        if let glyph = isolatedGlyphs(n.id) {
          cg.draw(glyph, in: target)
          didPaint = true
        }
      } else if ["ColoredBox", "DecoratedBox", "PhysicalModel", "PhysicalShape"].contains(n.name) {
        let props = n.fields("props")
        let color = n.fields("details")["color"] ?? props["bg"] ?? props["color"] ?? ""
        if let color = declaredBackground(color) {
          cg.setFillColor(color)
          cg.fill(target)
          didPaint = true
        }
      } else if ["AndroidView", "UiKitView", "Texture"].contains(n.name),
        !nodes[nodes[id].end...].contains(where: { $0.rect?.intersects(r) == true }),
        let leaf = crop(n.id)
      {
        cg.draw(leaf, in: dest(r.intersection(bounds)))
        didPaint = true
      }
    }
    guard didPaint, let result = cg.makeImage() else { return nil }
    if cacheable {
      cache.totalCostLimit = painter == nil ? 48 * 1024 * 1024 : 16 * 1024 * 1024
      cache.setObject(result, forKey: key, cost: w * h * 4)
    }
    return result
  }
}

func declaredBackground(_ description: String) -> CGColor? {
  var value = description
  if value.hasPrefix("BoxDecoration(color: ") {
    value = String(value.dropFirst("BoxDecoration(color: ".count))
  }
  guard value.hasPrefix("Color("), let end = value.firstIndex(of: ")"),
    let (color, _) = colorValue(String(value[...end]), hex: false)
  else { return nil }
  let cg = NSColor(color).cgColor
  return cg.alpha > 0 ? cg : nil
}
