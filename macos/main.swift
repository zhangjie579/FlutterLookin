import Cocoa
import SwiftUI

let testURL = ProcessInfo.processInfo.environment["FLUTTERLOOKIN_VERIFY_URL"]
let checking = verificationDevice != nil || testURL != nil

final class FlutterLookinApp: NSObject, NSApplicationDelegate {
  let model = Inspector()
  private var keys: Any?
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1370, height: 880),
    styleMask: [.titled, .resizable, .miniaturizable, .closable], backing: .buffered, defer: false)
  func applicationDidFinishLaunching(_ notification: Notification) {
    window.title = product
    model.applyAppearance()
    window.minSize = NSSize(width: 1050, height: 680)
    window.center()
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: InspectorWindow(model: model))
    let appMenu = NSMenu()
    let item = appMenu.addItem(withTitle: "", action: nil, keyEquivalent: "")
    item.submenu = NSMenu()
    item.submenu?.addItem(withTitle: "设置…", action: #selector(showPreferences), keyEquivalent: ",")
      .target = self
    let close = item.submenu?.addItem(
      withTitle: "关闭并退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "w"
    )
    close?.target = NSApp
    item.submenu?.addItem(
      withTitle: "退出 " + product, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
    )
    let edit = appMenu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "")
    edit.submenu = NSMenu(title: "编辑")
    for (title, action, key) in [
      ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
    ] {
      edit.submenu?.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
    }
    NSApp.mainMenu = appMenu
    if !checking {
      keys = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) {
        [weak self] event in
        guard let self, self.window.isKeyWindow, self.model.snapshot != nil else { return event }
        if event.type == .keyUp && event.keyCode == 49 { self.model.spaceDown = false }
        if event.type == .flagsChanged && !event.modifierFlags.contains(.option) {
          self.model.optionDown(false)
        }
        guard !(self.window.firstResponder is NSTextView), !self.model.settings else {
          return event
        }
        if event.type == .flagsChanged {
          self.model.optionDown(event.modifierFlags.contains(.option))
        }
        if event.type == .keyDown {
          if event.keyCode == 49
            && event.modifierFlags.intersection([.command, .control, .option]).isEmpty
          {
            self.model.spaceDown = true
            return nil
          }
          if event.keyCode == 53 && self.model.measure {
            self.model.toggleMeasure()
            return nil
          }
        }
        return event
      }
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
    if let url = testURL {
      model.devices = [direct]
      model.device = direct
      model.connect(url)
    } else {
      model.scan()
    }
    if checking {
      window.contentView?.layoutSubtreeIfNeeded()
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.verify(30) }
    }
  }
  @objc func showPreferences() { model.settings = true }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationDidResignActive(_ notification: Notification) {
    model.spaceDown = false
    model.optionDown(false)
  }
  func applicationWillTerminate(_ notification: Notification) {
    if let keys { NSEvent.removeMonitor(keys) }
    model.disconnect()
  }
  func find(_ view: NSView) -> Stage? {
    if let stage = view as? Stage { return stage }
    for v in view.subviews { if let stage = find(v) { return stage } }
    return nil
  }
  func verify(_ retries: Int) {
    guard let root = window.contentView else { exit(1) }
    root.layoutSubtreeIfNeeded()
    if let stage = find(root), stage.drawnCount > 0 {
      if let path = ProcessInfo.processInfo.environment["FLUTTERLOOKIN_PREVIEW"],
        let image = root.bitmapImageRepForCachingDisplay(in: root.bounds)
      {
        root.cacheDisplay(in: root.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(
          to: URL(fileURLWithPath: path))
      }
      let ok = stage.verifyRotation()
      print(
        product, "nodes", model.rows.count, "planes", stage.drawnCount, "rotation and inverse hit",
        ok)
      model.disconnect()
      exit(ok ? 0 : 1)
    }
    if retries <= 0 || (!model.loading && model.snapshot == nil) {
      print("Verification failed", model.status)
      model.disconnect()
      exit(1)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.verify(retries - 1) }
  }
}

let app = NSApplication.shared
let delegate = FlutterLookinApp()
app.setActivationPolicy(checking ? .accessory : .regular)
app.delegate = delegate
app.run()
