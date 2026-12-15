import AppKit
import SwiftUI

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let m = Inspector()
let w = NSWindow(
  contentRect: NSRect(x: 0, y: 0, width: 1370, height: 880), styleMask: [.titled, .resizable],
  backing: .buffered, defer: false)
w.appearance = NSAppearance(named: .darkAqua)
let root = NSHostingView(rootView: InspectorWindow(model: m))
w.contentView = root
func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
func step() {
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
  root.layoutSubtreeIfNeeded()
}
func shot(_ name: String) {
  guard let folder = ProcessInfo.processInfo.environment["FLUTTERLOOKIN_SCREENSHOTS"] else { return }
  if let img = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
    root.cacheDisplay(in: root.bounds, to: img)
    try! img.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: "\(folder)/pv-" + name + ".png"))
  }
}
let data = try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
var obj = try! JSONSerialization.jsonObject(with: data) as! JSON
obj["nodes"] = (0..<120).map { i in
  [
    "name": i == 119 ? "VeryDeeplyNestedWidgetWithLongName" : "NestedWidget_\(i)", "parent": i - 1,
    "local": true, "rect": [0, 0, 245, 356],
  ] as JSON
}
m.install(try! Snapshot(JSONSerialization.data(withJSONObject: obj)), offline: true)
step()
precondition(m.rows.map(\.id) == [0, 1, 2] && m.spacing == 40)
m.choose(2)
m.navigateTree(124)
precondition(m.rows.count == 120 && m.folded.isEmpty)
m.doubleClick(10)
m.navigateTree(123)
precondition(m.folded == [2, 10])
m.navigateTree(124)
precondition(m.rows.count == 11 && m.folded == [10])
m.doubleClick(10)
m.foldBranches(atDepth: 0)
precondition(m.rows.count == 1 && m.folded == [0])
m.doubleClick(0)
precondition(m.rows.count == 120)
m.isolate(2)
step()
precondition(m.rows.map(\.id) == [2, 3, 4])
precondition(m.folded == [4])
// Simulate an independently collapsed nested group.
m.folded.insert(10)
m.hidden.insert(11)
let canvas = descendants(root).compactMap { $0 as? Stage }.first!
func stageClick(_ count: Int, at point: CGPoint, command: Bool = true) {
  func event(_ type: NSEvent.EventType) -> NSEvent {
    NSEvent.mouseEvent(
      with: type, location: canvas.convert(point, to: nil), modifierFlags: command ? [.command] : [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
      context: nil, eventNumber: count, clickCount: count, pressure: 1)!
  }
  canvas.mouseDown(with: event(.leftMouseDown))
  canvas.mouseUp(with: event(.leftMouseUp))
}
func checkStationaryFold(opening: Bool = false) {
  canvas.update(m)
  for key in ["fold.transform", "fold.path"] {
    precondition(foldingLayers(key).isEmpty, "Unexpected in-place fold animation: \(key)")
  }
  let fades = foldingLayers("fold.opacity")
  if opening && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
    precondition(!fades.isEmpty && fades.allSatisfy { $0.opacity == 1 })
  } else {
    precondition(fades.isEmpty)
  }
}
m.doubleFocus = true
m.choose(3)
canvas.update(m)
let groupCenter = canvas.projectedCenter(4)!
let initialReveal = m.reveal
stageClick(1, at: groupCenter)
canvas.update(m)
precondition(m.rows.count == 3 && canvas.projectedCenter(4) == groupCenter)
stageClick(2, at: CGPoint(x: groupCenter.x + 2, y: groupCenter.y))
checkStationaryFold(opening: true)
RunLoop.main.run(until: Date(timeIntervalSinceNow: NSEvent.doubleClickInterval + 0.1))
precondition(m.selected == 10 && m.reveal == initialReveal + 1)
precondition(m.rows.map(\.id) == Array(2...10) && m.folded == [10])
precondition(canvas.projectedCenter(4) == groupCenter)
canvas.rotate(161, 0)
let exposed = canvas.projectedCenter(4)!
precondition(canvas.hits(exposed).first == 4)
let previousReveal = m.reveal
stageClick(3, at: exposed)
precondition(m.reveal == previousReveal)
stageClick(4, at: exposed)
precondition(m.folded.contains(4) && m.rows.count == 3)
checkStationaryFold()
precondition(m.reveal == previousReveal && canvas.projectedCenter(4) == exposed)
canvas.rotate(-161, 0)
m.hidden.remove(11)
step()
stageClick(1, at: groupCenter)
RunLoop.main.run(until: Date(timeIntervalSinceNow: NSEvent.doubleClickInterval + 0.1))
precondition(m.selected == 4 && m.rows.map(\.id) == [2, 3, 4] && m.folded == [4, 10])
m.folded = [4, 10]
m.choose(4)
m.doubleFocus = false
step()
print("PASS: Command double-click folds with the plain double-click action set to focus")
func foldingLayers(_ key: String) -> [CALayer] {
  (canvas.layer?.sublayers ?? []).filter { $0.animation(forKey: key) != nil }
}
canvas.rotate(172, 0)
let disclosureCenter = canvas.projectedCenter(4)!
let adjacentCenter = canvas.projectedCenter(3)!
for action in [m.doubleClick, m.toggleFold, m.commandDoubleClick] {
  m.choose(4)
  for opening in [true, false, true, false] {
    action(4)
    checkStationaryFold(opening: opening)
    precondition(canvas.projectedCenter(4) == disclosureCenter)
    precondition(canvas.projectedCenter(3) == adjacentCenter)
    precondition(m.folded == (opening ? [10] : [4, 10]) && m.selected == 4)
  }
}
for key in [UInt16(124), 123, 124, 123] {
  m.navigateTree(key)
  checkStationaryFold(opening: key == 124)
  precondition(canvas.projectedCenter(4) == disclosureCenter)
  precondition(canvas.projectedCenter(3) == adjacentCenter)
}
print("PASS: row, arrow, Command, and keyboard fold stay in place during rapid toggles in a rotated preview")

let blank = CGPoint(x: 5, y: 5)
precondition(canvas.hits(blank).isEmpty)
func blankEvent(_ type: NSEvent.EventType) -> NSEvent {
  NSEvent.mouseEvent(
    with: type, location: canvas.convert(blank, to: nil), modifierFlags: [], timestamp: 0,
    windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
}
canvas.mouseDown(with: blankEvent(.leftMouseDown))
canvas.mouseUp(with: blankEvent(.leftMouseUp))
precondition(m.selected == nil && m.focus == 2)
m.isolate(nil)
step()
print("PASS: subtree expansion and blank canvas deselection")
let all = descendants(root)
let grips = all.compactMap { $0 as? GripView }.sorted { $0.side > $1.side }
guard let tree = all.compactMap({ $0 as? TreeScroller }).first, grips.count == 2 else {
  fatalError("missing panes")
}
func commandClickTreeRoot() {
  let point = tree.contentView.convert(CGPoint(x: 65, y: 12), to: nil)
  for count in 1...2 {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let modifiers: NSEvent.ModifierFlags = type == .leftMouseDown ? [.command] : []
      let event = NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: modifiers, timestamp: 0, windowNumber: w.windowNumber,
        context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
      precondition(
        tree.handleCommandClick(event),
        "Command click \(count) \(type) at \(point) in \(tree.contentView.bounds), " +
        "window \(String(describing: tree.window?.windowNumber)) event \(event.windowNumber)")
    }
    step()
  }
}
m.doubleFocus = true
m.folded = [0]
step()
commandClickTreeRoot()
precondition(m.folded.isEmpty && m.rows.count == 120 && m.focus == nil)
commandClickTreeRoot()
precondition(m.folded == [0] && m.rows.count == 1 && m.focus == nil)
m.doubleFocus = false
m.folded = []
step()
print("PASS: two Command clicks expand and collapse the actual tree row")

func drag(_ g: GripView, _ amount: CGFloat) {
  let x = g.convert(CGPoint(x: 4, y: 120), to: nil)
  let event: (NSEvent.EventType, CGFloat) -> NSEvent = { t, dx in
    NSEvent.mouseEvent(
      with: t, location: NSPoint(x: x.x + dx, y: x.y), modifierFlags: [], timestamp: 1,
      windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
  }
  let hit = root.hitTest(root.convert(x, from: nil))
  print("grip hit", hit === g, g.frame)
  g.mouseDown(with: event(.leftMouseDown, 0))
  g.mouseDragged(with: event(.leftMouseDragged, amount))
  step()
}
func dumpState() {
  print(
    "viewport", tree.contentSize, "doc", tree.documentView!.frame, "origin",
    tree.contentView.bounds.origin, "panes", grips.map { $0.width })
}
dumpState()
m.choose(119, fromStage: true)
step()
dumpState()
shot("deep")
let shown = tree.contentView.bounds
precondition(shown.minX > 1000 && shown.maxY >= 3119)
m.commandDoubleClick(118)
step()
precondition(tree.contentView.bounds.minY == shown.minY - 26)
let collapsedOrigin = tree.contentView.bounds.origin
m.commandDoubleClick(118)
step()
precondition(tree.contentView.bounds.origin == collapsedOrigin)
tree.contentView.scroll(to: .zero)
tree.reflectScrolledClipView(tree.contentView)
step()
precondition(tree.contentView.bounds.origin == .zero)
let a = grips[0].width
let b = grips[1].width
drag(grips[0], 140)
drag(grips[1], -100)
dumpState()
precondition(grips[0].width == a + 140 && grips[1].width == b + 100)
m.choose(119, fromStage: true)
step()
dumpState()
shot("wide")
drag(grips[0], -140)
drag(grips[1], 100)
dumpState()
precondition(grips[0].width == a && grips[1].width == b)
m.choose(50, fromStage: true)
step()
let browsingOrigin = tree.contentView.bounds.origin
m.commandDoubleClick(115)
step()
precondition(tree.contentView.bounds.origin == browsingOrigin)
m.commandDoubleClick(115)
step()
precondition(tree.contentView.bounds.origin == browsingOrigin)
m.choose(50, fromStage: true)
step()
m.search = "VeryDeeply"
step()
precondition(tree.contentView.bounds.origin != browsingOrigin)
m.search = ""
step()
precondition(tree.contentView.bounds.origin == browsingOrigin)
m.search = "NestedWidget_"
m.chooseNextSearchMatch()
precondition(m.selected == 0 && m.searchIndex == 0)
m.chooseNextSearchMatch()
precondition(m.selected == 1 && m.searchIndex == 1)
m.choose(118)
m.chooseNextSearchMatch()
precondition(m.selected == 0)
m.search = ""
m.folded = [0]
step()
dumpState()
precondition(tree.contentView.bounds.origin == .zero)
m.choose(0)
m.search = "  NESTEDWIDGETWITHLONG  "
step()
precondition(m.rows.count == 120 && m.rows[0].expandedForSearch)
precondition(m.rows.filter(\.matchesSearch).map(\.id) == [119] && m.rows[119].depth == 119)
precondition(tree.contentView.bounds.maxY >= 3119 && m.selected == 0)
m.chooseNextSearchMatch()
precondition(m.selected == 119 && m.folded == [0] && !m.search.isEmpty)
m.navigateTree(53)
precondition(m.rows.map(\.id) == [0] && m.folded == [0])
print("PASS")

// A branch above the viewport changes row indices without moving the row being read.
var siblings = obj
siblings["nodes"] = (0..<45).map { id in
  ["name": "Sibling_\(id)", "parent": id == 0 ? -1 : (2...7).contains(id) ? 1 : 0,
   "local": true, "rect": [0, 0, 60, 60]] as JSON
}
let siblingFrame = try! Snapshot(JSONSerialization.data(withJSONObject: siblings))
let siblingModel = Inspector()
siblingModel.install(siblingFrame, offline: true)
siblingModel.local = false
siblingModel.folded = []
let siblingTree = TreeScroller(frame: NSRect(x: 0, y: 0, width: 260, height: 240))
func updateSiblingTree() {
  siblingTree.configure(siblingModel, frame: siblingFrame) { AnyView(Text("Sibling_\($0.id)")) }
}
updateSiblingTree()
siblingTree.contentView.scroll(to: CGPoint(x: 0, y: 15 * 26 + 3))
siblingTree.reflectScrolledClipView(siblingTree.contentView)
func topSiblingHost() -> NSView? {
  let y = siblingTree.contentView.bounds.minY
  return siblingTree.documentView?.subviews.first { $0.frame.minY == floor(y / 26) * 26 }
}
let siblingHost = topSiblingHost()
precondition(siblingHost != nil)
for collapsed in [true, false, true, false] {
  siblingModel.folded = collapsed ? [1] : []
  updateSiblingTree()
  precondition(siblingTree.contentView.bounds.minY == (collapsed ? 9 : 15) * 26 + 3)
  precondition(topSiblingHost() === siblingHost)
}
print("PASS: repeated tree folding preserves the top row and its host")
if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
  siblingTree.contentView.scroll(to: .zero)
  siblingModel.folded = [1]
  updateSiblingTree()
  siblingModel.folded = []
  updateSiblingTree()
  let appearing = siblingTree.documentView!.subviews.compactMap { host -> (CGFloat, CAAnimationGroup)? in
    guard let motion = host.layer?.animation(forKey: "fold.insert") as? CAAnimationGroup else { return nil }
    return (host.frame.minY, motion)
  }.sorted { $0.0 < $1.0 }
  precondition(appearing.map { $0.0 } == (2...7).map { CGFloat($0 * 26) })
  precondition(appearing.first!.1.duration < appearing.last!.1.duration)
  precondition(appearing.allSatisfy { row in
    (row.1.animations as? [CABasicAnimation])?.compactMap(\.keyPath) == ["opacity", "position.x"]
  })
  siblingModel.folded = [1]
  updateSiblingTree()
  precondition(siblingTree.documentView!.subviews.allSatisfy { $0.layer?.animation(forKey: "fold.insert") == nil })
}

// Three cards share a collapsed root. Each has its own image and badge group.
var cards = obj
var nodes: [JSON] = [
  ["name": "Grid", "parent": -1, "local": true, "rect": [0, 0, 240, 100]]
]
for x in [0, 80, 160] {
  let card = nodes.count
  nodes.append(["name": "Card", "parent": 0, "local": true, "rect": [x, 0, 80, 100]])
  nodes.append(["name": "Box", "parent": card, "local": true, "rect": [x, 0, 80, 100]])
  nodes.append(["name": "Image", "parent": card + 1, "local": true, "rect": [x, 0, 80, 70]])
  nodes.append(["name": "Badge", "parent": card + 1, "local": true, "rect": [x, 70, 80, 30]])
  nodes.append(["name": "Text", "parent": card + 3, "local": true, "rect": [x, 70, 80, 30]])
}
cards["nodes"] = nodes
m.install(try! Snapshot(JSONSerialization.data(withJSONObject: cards)), offline: true)
for spatial in [false, true] {
  m.spatial = spatial
  m.foldBranches(atDepth: 0)
  step()
  let middle = canvas.projectedCenter(0)!
  stageClick(1, at: middle, command: false)
  precondition(m.selected == 0 && m.folded == [0] && m.rows.map(\.id) == [0])
  checkStationaryFold()
  stageClick(2, at: middle, command: false)
  checkStationaryFold(opening: spatial)
  precondition(m.selected == 8 && m.rows.map(\.id) == [0, 1, 6, 7, 8, 9, 11])
  precondition(m.folded == [1, 9, 11])
  precondition(canvas.projectedCenter(8) != nil && canvas.projectedCenter(3) == nil)
  precondition(canvas.projectedCenter(13) == nil && canvas.projectedCenter(10) == nil)
  let cardCenter = canvas.projectedCenter(11)!
  stageClick(1, at: cardCenter, command: false)
  precondition(m.selected == 11 && m.folded == [1, 9, 11])
  stageClick(2, at: cardCenter, command: false)
  precondition(m.selected == 13 && m.folded == [1, 9, 14] && m.rows.contains { $0.id == 8 })
}
print("PASS: single-click selects the visible group and double-click opens only the hit path")
m.folded = [0, 1, 11]
m.choose(0)
step()
let gridCenter = canvas.projectedCenter(0)!
let gridReveal = m.reveal
stageClick(1, at: gridCenter)
stageClick(2, at: gridCenter)
checkStationaryFold(opening: true)
precondition(m.rows.map(\.id) == [0, 1, 6, 7, 8, 9, 11])
precondition(m.folded == [1, 9, 11] && m.selected == 8 && m.reveal == gridReveal + 1)
m.folded = [0, 1, 11]
step()
m.doubleClick(0)
checkStationaryFold(opening: true)
let branchRows = m.rows.map(\.id)
precondition(branchRows.contains(10) && !branchRows.contains(3) && !branchRows.contains(13))
precondition(m.folded == [1, 11])
step()
m.toggleFold(0)
canvas.update(m)
// Reopen while the disappearing child layers are still in flight.
m.toggleFold(0)
checkStationaryFold(opening: true)
precondition(m.rows.map(\.id) == branchRows && m.folded == [1, 11])
print("PASS: Command double-click opens only the hit path, while tree controls open the selected branch")

for _ in 0..<3 {
  m.setAllBranchesExpanded(false)
  checkStationaryFold()
  precondition(m.rows.map(\.id) == [0] && canvas.projectedCenter(0) == gridCenter)
  m.setAllBranchesExpanded(true)
  checkStationaryFold(opening: true)
  precondition(m.rows.count == nodes.count && canvas.projectedCenter(0) == gridCenter)
}
print("PASS: repeated toolbar collapse and expand use the final preview positions")

m.foldBranches(atDepth: 0)
m.revealRegion(0, in: 0)
precondition(m.rows.map(\.id) == [0, 1, 6, 11] && m.folded == [1, 6, 11])
print("PASS: picking one card exposes only its image path and preserves adjacent branches")

canvas.update(m)
let neighborTextureDeadline = Date(timeIntervalSinceNow: 2)
while (!canvas.hasContent(1) || !canvas.hasContent(11)) && Date() < neighborTextureDeadline { step() }
precondition(canvas.hasContent(1) && canvas.hasContent(11))
for _ in 0..<4 {
  m.toggleFold(6)
  canvas.update(m)
  // Check before the asynchronous texture loader can run on the main queue.
  precondition(canvas.hasContent(1) && canvas.hasContent(11))
  if !m.folded.contains(6) { precondition(!canvas.hasContent(6)) }
}
print("PASS: neighboring groups keep their textures throughout repeated folds")

var largeTree = obj
largeTree["nodes"] = (0..<320).map { id -> JSON in
  var node: JSON = [
    "name": id == 1 ? "ColoredBox" : "Widget", "parent": id == 0 ? -1 : 0,
    "local": false, "rect": [0, 0, 80, 100],
  ]
  if id == 1 { node["fill"] = 0xffff_0000 }
  return node
}
m.install(try! Snapshot(JSONSerialization.data(withJSONObject: largeTree)), offline: true)
m.spatial = true
m.setAllBranchesExpanded(false)
step()
canvas.rotate(95, 0)
let largeRootCenter = canvas.projectedCenter(0)!
for _ in 0..<3 {
  m.setAllBranchesExpanded(true)
  canvas.update(m)
  precondition(canvas.drawnCount == 320 && foldingLayers("fold.transform").isEmpty)
  precondition(canvas.projectedCenter(0) == largeRootCenter)
  m.setAllBranchesExpanded(false)
  checkStationaryFold()
  precondition(canvas.drawnCount == 1 && canvas.projectedCenter(0) == largeRootCenter)
}
m.hidden = [1]
canvas.update(m)
step()
precondition(!canvas.hasContent(0))
m.hidden = []
canvas.update(m)
let textureDeadline = Date(timeIntervalSinceNow: 2)
while !canvas.hasContent(0) && Date() < textureDeadline { step() }
precondition(canvas.hasContent(0))
print("PASS: large folds apply immediately and only show the current group's pixels")

let frame = try! Snapshot(data)
m.install(frame)
m.folded = []
step()
shot("grid")
let buttons = frame.nodes.filter { $0.name == "GalleryButton" }
let text = frame.nodes.first { $0.name == "Text" && $0.id > buttons[0].id }!
let stage = descendants(root).compactMap { $0 as? Stage }.first!
precondition(stage.hasContent(text.id) && !stage.isTinted(text.id))
m.folded = [text.id]
step()
precondition(stage.hasContent(text.id) && !stage.isTinted(text.id))
m.folded = []
let page = frame.nodes.first { $0.name == "LayerGallery" }!
precondition(!stage.hasContent(page.id))
m.choose(page.id)
step()
precondition(stage.isTinted(page.id))
precondition(!m.freeRotation)
let locked = stage.projectedCenter(buttons[0].id)!
stage.rotate(0, 11)
precondition(stage.projectedCenter(buttons[0].id) == locked)
m.freeRotation = true
step()
stage.rotate(17, 11)
precondition(stage.projectedCenter(buttons[0].id) != locked)
m.freeRotation = false
step()
precondition(stage.projectedCenter(buttons[0].id) == locked)
stage.rotate(17, 0)
precondition(stage.projectedCenter(buttons[0].id) != locked)
m.zoom = 1.12
step()
let location = stage.projectedCenter(buttons[0].id)!
let viewport = stage.convert(stage.bounds, to: nil)
func checkCamera() {
  precondition(
    m.spatial && stage.projectedCenter(buttons[0].id) == location
      && stage.convert(stage.bounds, to: nil) == viewport)
}
m.measureFrom(buttons[0].id)
m.hovered = buttons[1].id
step()
checkCamera()
shot("gap")
precondition(m.gaps.count == 2 && m.gaps[0].value > 0)
m.choose(text.id)
m.hovered = nil
step()
checkCamera()
shot("inset")
precondition(m.gaps.count == 4 && m.gaps.allSatisfy { $0.value > 0 })
m.toggleMeasure()
step()
checkCamera()
precondition(m.spatial)
m.optionDown(true)
step()
checkCamera()
precondition(m.measure)
m.optionDown(false)
precondition(m.spatial && !m.measure)
let names = ["ZpContainerContextScope", "ZpSizeScalerScope", "PixelFitScope"]
let scopes = names.map { name in frame.nodes.first { $0.name == name }! }

m.reset()
step()
stage.rotate(74, 0)
var centers = [CGFloat]()
for node in scopes {
  m.choose(node.id, fromStage: true)
  step()
  shot(node.name)
  let c = stage.projectedCenter(node.id)!
  precondition(stage.hits(c).contains(node.id))
  centers.append(c.x)
}
precondition(Set(centers).count == 3)
precondition(scopes.allSatisfy { !stage.hasContent($0.id) })
precondition(scopes.filter { stage.isTinted($0.id) }.map(\.id) == [scopes.last!.id])
let column = frame.nodes.first { $0.local && $0.name == "Column" }!
precondition(stage.projectedCenter(column.id)!.x != centers[0])
m.setVisible(false, scopes[0].id)
step()
precondition(stage.projectedCenter(scopes[2].id) == nil && m.isHidden(scopes[2].id))
m.setVisible(true, scopes[2].id)
step()
precondition(stage.projectedCenter(scopes[0].id) != nil)
m.folded = [buttons[0].id]
m.isolate(buttons[1].id)
m.isolate(nil)
precondition(m.folded == [buttons[0].id])
m.install(frame)
precondition(m.folded == [buttons[0].id])
m.choose(buttons[0].id)
m.navigateTree(124)
precondition(!m.folded.contains(buttons[0].id))
precondition(colorValue("Color(0xffe0d9df)", hex: true)?.1 == "#E0D9DFFF")
print("PASS: spacing, scopes, hide, focus, refresh, navigation", centers)

var legacyObj = try! JSONSerialization.jsonObject(with: data) as! JSON
legacyObj["atlas"] = nil
var oldNodes = legacyObj["nodes"] as! [JSON]
oldNodes[page.id]["name"] = "GroupChatTestPage"
for i in oldNodes.indices {
  oldNodes[i]["renderId"] = nil
  oldNodes[i]["solo"] = nil
  oldNodes[i]["fill"] = nil
}
legacyObj["nodes"] = oldNodes
let legacyFrame = try! Snapshot(JSONSerialization.data(withJSONObject: legacyObj))
m.install(legacyFrame, offline: true)
m.folded = []
m.choose(text.id)
step()
precondition(!stage.hasContent(buttons[0].id))
precondition(!stage.hasContent(page.id) && stage.hasContent(text.id) && stage.isTinted(text.id))
let pixels = NSBitmapImageRep(cgImage: legacyFrame.isolatedGlyphs(text.id)!)
precondition(pixels.colorAt(x: 0, y: 0)!.alphaComponent == 0)
precondition(
  (0..<pixels.pixelsHigh).contains { y in
    (0..<pixels.pixelsWide).contains { x in pixels.colorAt(x: x, y: y)!.alphaComponent > 0.8 }
  })
shot("legacy")
m.spatial = false
step()
let flat = stage.projectedCenter(text.id)
m.measureFrom(text.id)
m.hovered = buttons[0].id
step()
precondition(!m.spatial && flat == stage.projectedCenter(text.id))
m.toggleMeasure()
print("PASS: transparent legacy text, empty page and stable 2D/3D camera")

// Two Stack siblings share a rectangle. Only Image owns its pixels.
func stackFixture(_ atlas: Bool, filteredImage: Bool = false) throws -> Snapshot {
  var scene = try JSONSerialization.jsonObject(with: data) as! JSON
  if !atlas { scene["atlas"] = nil }
  let rect = frame.nodes[buttons[0].id].raw["rect"]!
  var nodes: [JSON] = []
  func add(_ name: String, _ parent: Int, _ local: Bool = true) {
    nodes.append(["name": name, "parent": parent, "local": local, "rect": rect])
  }
  add("Stack", -1)
  add("BackdropFilter", 0)
  add("Container", 1)
  add("ConstrainedBox", 2, false)
  add("DecoratedBox", filteredImage ? 2 : 0, !filteredImage)
  add("ClipRRect", 4, !filteredImage)
  add("Image", 5, !filteredImage)
  add("RawImage", 6, false)
  if atlas {
    nodes[7]["solo"] =
      frame.nodes.first { $0.name == "DecoratedBox" && $0.raw["solo"] != nil }!.raw["solo"]
  }
  if !filteredImage { nodes[4]["fill"] = 0xffee_eeee }
  add("Positioned", 0)
  add("DecoratedBox", 8)
  // The final image overlaps earlier siblings. A composited crop would
  // include those siblings even with no other nodes following this one.
  add("Positioned", 0)
  add("Opacity", 10)
  add("Image", 11)
  add("RawImage", 12, false)
  scene["nodes"] = nodes
  return try Snapshot(JSONSerialization.data(withJSONObject: scene))
}
m.spatial = true
for atlas in [false, true] {
  m.install(try! stackFixture(atlas), offline: true)
  m.folded = []
  m.choose(2)
  step()
  precondition(!stage.hasContent(2) && stage.isTinted(2))
  m.choose(6)
  step()
  precondition(stage.hasContent(6) == atlas && stage.isTinted(6))
  precondition((m.snapshot!.groupImage(6) != nil) == atlas)
  precondition((m.snapshot!.nodeImage(6) != nil) == atlas)
  precondition(m.snapshot!.nodeImage(6, hiding: [7]) == nil)
  let decoration = NSBitmapImageRep(cgImage: m.snapshot!.nodeImage(4)!)
  let color = decoration.colorAt(x: decoration.pixelsWide / 2, y: decoration.pixelsHigh / 2)!
  precondition(abs(color.redComponent - 238.0 / 255.0) < 0.01)
  precondition(m.snapshot!.nodeImage(5) == nil)
  m.local = false
  step()
  precondition(stage.hasContent(7) == atlas && !stage.hasContent(6))
  m.local = true
  step()
  precondition(m.snapshot!.groupImage(2) == nil && m.snapshot!.groupImage(1) == nil)
  m.choose(9)
  step()
  precondition(!stage.hasContent(9) && stage.isTinted(9))
  precondition(m.snapshot!.groupImage(9) == nil)
  precondition(!stage.hasContent(12) && m.snapshot!.groupImage(12) == nil)
  m.folded = [2]
  step()
  precondition(!stage.hasContent(2))
}
m.install(try! stackFixture(true, filteredImage: true), offline: true)
m.folded = []
step()
precondition(!stage.hasContent(2))
m.install(frame, offline: true)
m.folded = []
step()
precondition(stage.hasContent(buttons[0].id + 1))
m.local = false
step()
let decoration = frame.nodes.first { $0.id > buttons[0].id && $0.name == "DecoratedBox" }!
precondition(!stage.hasContent(buttons[0].id + 1) && stage.hasContent(decoration.id))
print("PASS: no sibling or filtered image on Container, real decoration preserved")

m.disconnect()
m.local = true
func rowScene(reversed: Bool) throws -> Snapshot {
  var raw = try JSONSerialization.jsonObject(with: data) as! JSON
  var list: [JSON] = [["name": "Column", "parent": -1, "local": true, "rect": [0, 0, 300, 200]]]
  for index in 0..<2 {
    let key: String = (index == 0) != reversed ? "A" : "B"
    let rect = [0, 100 * index, 300, 100]
    list.append(["name": "Item", "parent": 0, "local": true, "rect": rect, "key": key])
    list.append([
      "name": "Text", "parent": list.count - 1, "local": true, "rect": rect, "text": key,
    ])
  }
  raw["nodes"] = list
  return try Snapshot(JSONSerialization.data(withJSONObject: raw))
}
m.install(try! rowScene(reversed: false))
m.choose(2)
m.setVisible(false, 3)
m.install(try! rowScene(reversed: true))
precondition(m.node?.text == "A" && m.selected == 4 && m.isHidden(1))
m.disconnect()
m.install(frame)
m.setVisible(false, buttons[0].id)
m.isolate(text.id)
step()
precondition(m.isHidden(text.id) && stage.projectedCenter(text.id) == nil)
m.isolate(nil)
m.hidden = []
m.folded = [buttons[0].id]
m.search = text.text
step()
shot("search")
m.choose(text.id)
step()
precondition(m.search == text.text && stage.projectedCenter(text.id) != nil)
m.measureFrom(text.id)
precondition(m.anchor == text.id)
m.search = ""
step()
precondition(m.anchor == nil && m.locked == nil)
m.toggleMeasure()
m.setVisible(false, text.id)
step()
precondition(stage.projectedCenter(buttons[0].id + 1) == nil && stage.hasContent(buttons[0].id))
m.install(try! stackFixture(true), offline: true)
m.folded = [1]
step()
precondition(!stage.hasContent(1) && stage.hasContent(6))
print("PASS: keyed refresh, hidden focus, search, measurement invalidation, folded isolation")
var masked = try! JSONSerialization.jsonObject(with: data) as! JSON
let buttonRect = buttons[0].rect!
masked["nativeMasks"] = [[buttonRect.midX - 10, buttonRect.midY - 10, 20, 20]]
let covered = try! Snapshot(JSONSerialization.data(withJSONObject: masked))
m.install(covered, offline: true)
m.folded = []
step()
precondition(!stage.hits(stage.projectedCenter(buttons[0].id)!).contains(buttons[0].id))
let group = NSBitmapImageRep(cgImage: covered.groupImage(buttons[0].id)!)
precondition(group.colorAt(x: group.pixelsWide / 2, y: group.pixelsHigh / 2)!.alphaComponent == 0)
print("PASS: native overlay masks hit testing and group pixels")
if CommandLine.arguments.count > 2 {
  let tabsData = try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
  for atlas in [true, false] {
    var tabsObj = try! JSONSerialization.jsonObject(with: tabsData) as! JSON
    if !atlas { tabsObj["atlas"] = nil }
    let tabsFrame = try! Snapshot(JSONSerialization.data(withJSONObject: tabsObj))
    let tabBar = tabsFrame.nodes.first { $0.name == "TabBar" }!
    let tabs = tabsFrame.nodes.filter { $0.name == "Tab" }
    m.install(tabsFrame, offline: true)
    m.folded = []
    m.choose(tabBar.id)
    m.folded = [tabBar.id]
    step()
    precondition(stage.hasContent(tabBar.id))
    m.folded = []
    step()
    precondition(tabs.count == 3 && tabs.allSatisfy { stage.hasContent($0.id) })
    shot(atlas ? "tabs-atlas" : "tabs-fallback")
  }
  print("PASS: expanded RTL TabBar with and without atlas")
}

if CommandLine.arguments.count > 3 {
  let demo = try! Snapshot(Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3])))
  func named(_ name: String) -> WidgetNode {
    demo.nodes.first { $0.key.contains("'" + name + "'") }!
  }
  let rotated = named("rotate")
  let mirror = named("mirror")
  let oval = named("oval")
  precondition(!rotated.contains(CGPoint(x: 60, y: 30)) && rotated.contains(CGPoint(x: 120, y: 90)))
  precondition(!oval.contains(CGPoint(x: 61, y: 191)) && oval.contains(CGPoint(x: 120, y: 220)))
  precondition(!named("path").contains(CGPoint(x: 565, y: 234)))
  precondition(named("perspective").contains(CGPoint(x: 686, y: 90)))
  let image = NSBitmapImageRep(cgImage: demo.groupImage(mirror.id)!)
  precondition(image.colorAt(x: image.pixelsWide / 4, y: image.pixelsHigh / 2)!.blueComponent > 0.7)
  precondition(
    image.colorAt(x: image.pixelsWide * 3 / 4, y: image.pixelsHigh / 2)!.redComponent > 0.7)
  let exported = NSBitmapImageRep(cgImage: demo.groupImage(rotated.id)!)
  precondition(exported.colorAt(x: 2, y: 2)!.alphaComponent == 0)
  let overlap = named("overlap")
  let composited = NSBitmapImageRep(cgImage: demo.groupImage(overlap.id)!)
  let color = composited.colorAt(x: 10, y: 10)!
  precondition(abs(color.alphaComponent - 0.5) < 0.01 && color.blueComponent > 0.95)
  let gap = Gap.between(rotated, oval).first!
  precondition(gap.value > oval.rect!.minY - rotated.rect!.maxY)
  m.local = true
  m.spatial = false
  m.install(demo, offline: true)
  m.folded = []
  m.choose(rotated.id)
  step()
  let middle = stage.projectedCenter(rotated.id)!
  let scale = (stage.projectedCenter(mirror.id)!.x - middle.x) / 200
  precondition(stage.hits(middle).contains(rotated.id))
  precondition(
    !stage.hits(CGPoint(x: middle.x - 60 * scale, y: middle.y - 60 * scale)).contains(rotated.id))
  m.spatial = true
  step()
  precondition(stage.hits(stage.projectedCenter(rotated.id)!).contains(rotated.id))
  shot("transforms")
  m.measureFrom(rotated.id)
  m.hovered = oval.id
  step()
  precondition(m.gaps.first?.value == gap.value)
  shot("contour")
  m.toggleMeasure()
  print("PASS: matrix hit testing, clips, contour distance, mirrored and rotated PNG")
}

// The fake reader never opens a socket.
m.disconnect()
m.device = direct
let previousRelay = m.relay
m.relay = false
m.readVM = { _, engine in
  if !engine.isEmpty { throw Failure("unavailable") }
  return frame
}
m.connect("ws://127.0.0.1:1/ws")
step()
precondition(m.snapshot === frame && m.relay)
let overlapA = CGRect(x: 5, y: 0, width: 15, height: 10)
let overlapB = CGRect(x: 0, y: 0, width: 10, height: 10)
let ab = Gap.between(overlapA, overlapB), ba = Gap.between(overlapB, overlapA)
precondition(ab.map(\.value) == [5, 10, 0] && ba.map(\.name) == ab.map(\.name))
precondition(zip(ab, ba).allSatisfy { $0.start == $1.end && $0.end == $1.start })
let identityMatrix: [Double] = [
  1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1,
]
func clippedRectangle(_ id: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> WidgetNode {
  try! WidgetNode(id, [
    "name": "ClippedBox", "parent": -1, "rect": [x, y, w, h],
    "matrix4": identityMatrix, "localBounds": [0.0, 0.0, w, h],
    "contours": [[[x, y], [x + w / 2, y], [x + w, y], [x + w, y + h],
                  [x, y + h], [x, y]]],
  ])
}
let outerBox = clippedRectangle(0, 0, 0, 300, 300)
let innerBox = clippedRectangle(1, 60, 54, 100, 100)
precondition(outerBox.projection?.complex == true && innerBox.projection?.complex == true)
let insets = Gap.between(innerBox, outerBox)
precondition(insets.map(\.name) == ["左", "右", "上", "下"])
precondition(insets.map(\.value) == [60, 140, 54, 146])
precondition(Gap.format(innerBox.rect!.width) == "100")
let roundedOuter = try! WidgetNode(0, [
  "name": "RoundedDialog", "parent": -1, "rect": [0.0, 0.0, 300.0, 300.0],
  "matrix4": identityMatrix, "localBounds": [0.0, 0.0, 300.0, 300.0],
  "contours": [[[12.0, 0.0], [288.0, 0.0], [300.0, 12.0], [300.0, 288.0],
                [288.0, 300.0], [12.0, 300.0], [0.0, 288.0], [0.0, 12.0]]],
])
precondition(Gap.between(innerBox, roundedOuter).map(\.value) == [60, 140, 54, 146])

let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let dart = project.appendingPathComponent("lib/src/snapshot.dart")
for recorded in [dart.absoluteString, "file:///remote/build/lib/src/snapshot.dart", "package:FlutterLookin/src/snapshot.dart"] {
  precondition(Inspector.sourceFile(recorded, in: project)?.path == dart.path)
}
precondition(Inspector.sourceFile("lib/../test/server_test.dart", in: project) == nil)
m.choose(buttons[0].id, fromStage: true)
m.measureFrom(buttons[0].id)
m.choose(buttons[1].id)
let selection = m.selected, base = m.anchor, target = m.locked
m.scan()
let liveScanDeadline = Date(timeIntervalSinceNow: 25)
while m.scanning && Date() < liveScanDeadline { step() }
precondition(!m.scanning && m.snapshot === frame && m.selected == selection && m.locked == target)
m.readVM = { _, _ in throw URLError(.timedOut) }
m.refresh()
step()
precondition(m.snapshot === frame && m.retryCapture && m.status.contains("上次采集"))
precondition(m.selected == selection && m.measure && m.anchor == base && m.locked == target)
m.readVM = { _, _ in frame }
m.refresh()
step()
precondition(!m.retryCapture && m.snapshot === frame)
m.readVM = { _, _ in throw Failure("未找到前台 FlutterView，请打开 Flutter 页面后刷新") }
m.refresh()
step()
precondition(m.snapshot == nil && !m.measure)
m.install(frame)
m.readVM = { _, _ in throw Failure("unavailable") }
m.engine = "missing"
m.refresh()
step()
precondition(!m.loading && m.snapshot == nil && m.engine.isEmpty && m.rows.isEmpty)
m.relay = previousRelay
print("PASS: failed VM switch clears stale selection and snapshot")


m.disconnect()
m.install(frame, offline: true)
m.choose(buttons[0].id)
m.scan()
let scanDeadline = Date(timeIntervalSinceNow: 25)
while m.scanning && Date() < scanDeadline { step() }
precondition(!m.scanning && m.offline && m.snapshot === frame && m.selected == buttons[0].id)
print("PASS: symmetric overlapping gaps, source mapping, refresh retry and offline device scan")

var spacerFixture = try! JSONSerialization.jsonObject(with: data) as! JSON
spacerFixture["nodes"] = [
  ["name": "SizedBox", "parent": -1, "local": true, "rect": [40, 60, 20, 0]],
  ["name": "SizedBox", "parent": -1, "local": true, "rect": [100, 60, 0, 20]],
] as [JSON]
let spacers = try! Snapshot(JSONSerialization.data(withJSONObject: spacerFixture))
m.install(spacers, offline: true)
for spatial in [false, true] {
  m.spatial = spatial
  step()
  let spacerStage = descendants(root).compactMap { $0 as? Stage }.first!
  if spatial { spacerStage.rotate(50, 0) }
  for id in spacers.nodes.indices {
    let marker = spacerStage.projectedCenter(id)!
    precondition(spacerStage.hits(marker).contains(id))
    precondition(!spacerStage.hasContent(id) && spacers.nodeImage(id) == nil)
  }
}
precondition(spacers.nodes[0].rect?.height == 0 && spacers.nodes[1].rect?.width == 0)
print("PASS: zero-area layout markers in 2D and 3D")

let savedMerge = m.mergeReleaseRenderObjects
defer { m.mergeReleaseRenderObjects = savedMerge }
for mode in ["release", "debug", "profile", ""] {
  var shared = obj
  shared["buildMode"] = mode.isEmpty ? nil : mode
  shared["nodes"] = [
    ["name": "Scope", "parent": -1, "local": true, "renderId": 7, "rect": [0, 0, 100, 100]],
    ["name": "Text", "parent": 0, "local": true, "renderId": 7, "rect": [0, 0, 100, 100]],
    ["name": "RichText", "parent": 1, "local": false, "renderId": 7,
     "rect": [0, 0, 100, 100], "fill": 0xffff_0000],
    ["name": "ColoredBox", "parent": 0, "local": true, "renderId": 8, "rect": [0, 0, 100, 100]],
    ["name": "LegacyWidget", "parent": 0, "local": true, "rect": [0, 0, 100, 100]],
  ] as [JSON]
  m.install(try! Snapshot(JSONSerialization.data(withJSONObject: shared)), offline: true)
  m.folded = []
  m.hidden = []
  for local in [true, false] {
    m.local = local
    for spatial in [true, false] {
      m.spatial = spatial
      for merge in [false, true, false, true] {
        m.mergeReleaseRenderObjects = merge
        canvas.update(m)
        let combined = merge && mode == "release"
        precondition(canvas.drawnCount == (combined ? 3 : (local ? 4 : 5)))
        if combined {
          precondition(canvas.projectedCenter(0) == canvas.projectedCenter(1))
          if spatial { precondition(canvas.hasContent(0)) }
          m.choose(1)
          canvas.update(m)
          precondition(canvas.isTinted(0))
          // Folding, hiding and focusing must rebuild the shared owner.
          m.folded = [0]
          canvas.update(m)
          precondition(canvas.drawnCount == 1)
          m.folded = []
          m.hidden = [1]
          canvas.update(m)
          precondition(canvas.projectedCenter(1) == nil)
          m.hidden = []
          m.isolate(1)
          m.folded = []
          canvas.update(m)
          precondition(canvas.drawnCount == 1 && canvas.projectedCenter(1) != nil)
          m.isolate(nil)
          m.folded = []
        }
      }
    }
  }
}
print("PASS: configurable Release-only RenderObject merging, selection, paint, folding, hiding and focus")
