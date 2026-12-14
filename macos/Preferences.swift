import AppKit
import SwiftUI

extension Inspector {
  func applyAppearance() {
    NSApp.appearance =
      appearance == 2 ? nil : NSAppearance(named: appearance == 0 ? .darkAqua : .aqua)
  }
  func doubleClick(_ id: Int) {
    guard !measure else { return }
    if doubleFocus {
      isolate(id)
    } else {
      toggleFold(id)
    }
  }
  func root(in frame: Snapshot) -> Int? {
    let name = rootName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return nil }
    return frame.nodes.last(where: {
      $0.name.prefix(while: { $0 != "<" }) == name && !$0.children.isEmpty
    })?.children.last
  }
  func suppressed(_ node: WidgetNode) -> Bool {
    hideNonUI && nonUI.contains(String(node.name.prefix(while: { $0 != "<" })))
  }
}

struct PreferencesView: View {
  @ObservedObject var model: Inspector
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("设置").font(.title2.bold())
      Form {
        Picker("外观", selection: $model.appearance) {
          Text("深色").tag(0)
          Text("浅色").tag(1)
          Text("跟随系统").tag(2)
        }
        Picker("颜色格式", selection: $model.hex) {
          Text("RGBA   (255, 12, 34, 0.5)").tag(false)
          Text("HEX   #FF0C2280").tag(true)
        }
        Picker("选中图层对比度", selection: $model.contrast) {
          Text("普通").tag(0)
          Text("中等").tag(1)
          Text("高").tag(2)
        }
        Picker("双击", selection: $model.doubleFocus) {
          Text("展开或折叠图层").tag(false)
          Text("聚焦图层").tag(true)
        }
        TextField("导航根组件", text: $model.rootName, prompt: Text("NavigatorExt"))
        Text("刷新后只显示该组件的最上层子树。留空或未匹配时保留完整页面。").font(.caption).foregroundStyle(.secondary)
        Toggle("隐藏非 UI 的 Widget", isOn: $model.hideNonUI)
        Text("跳过 BlocProvider、BlocBuilder 等包装层，保留子组件。").font(.caption).foregroundStyle(.secondary)
        Toggle("Release 下合并共用 RenderObject 的图层", isOn: $model.mergeReleaseRenderObjects)
        Text("开启时共用一个图层，关闭时每个 Widget 单独一层。仅对 Release 应用生效。").font(.caption).foregroundStyle(.secondary)
        Toggle("使用 Flutter VM 中转", isOn: $model.relay)
        Text(
          "iOS 模拟器和真机会出现在设备列表，选择调试会话后开启 VM 中转。真机通过 iproxy 自动转发，需安装 libusbmuxd。Release 请选中 iPhone 后粘贴 HTTP 链接，无需 VM 中转。"
        ).font(
          .caption
        ).foregroundStyle(.secondary)
        Toggle("记录 FlutterLookin 使用统计以供分享", isOn: $model.analytics)
        Text("仅在本机记录采集次数，不包含截图或代码。由你手动分享。").font(.caption).foregroundStyle(.secondary)
        if model.analytics {
          ShareLink(item: "FlutterLookin · 快照采集次数 \(model.captures)") {
            Text("分享统计（\(model.captures) 次）")
          }
        }
      }.frame(maxWidth: .infinity)
      Divider()
      HStack {
        Button("恢复默认设置") {
          model.appearance = 0
          model.hex = false
          model.contrast = 1
          model.doubleFocus = false
          model.rootName = ""
          model.hideNonUI = true
          model.mergeReleaseRenderObjects = true
          model.relay = false
          model.analytics = false
        }
        Spacer()
        Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 545)
  }
}

func colorValue(_ raw: String, hex: Bool) -> (Color, String)? {
  let channels: [Double]
  if let start = raw.range(of: "0x"),
    let argb = UInt32(raw[start.upperBound...].prefix(8), radix: 16), raw.contains("Color(")
  {
    channels = [24, 16, 8, 0].map { Double((argb >> $0) & 255) / 255 }
  } else if raw.hasPrefix("Color(alpha:") {
    channels = raw.split(separator: ",").prefix(4).compactMap {
      Double($0.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "")
    }
  } else {
    return nil
  }
  guard channels.count == 4, channels.allSatisfy({ (0...1).contains($0) }) else { return nil }
  let v = channels.map { Int(($0 * 255).rounded()) }
  let str =
    hex
    ? String(format: "#%02X%02X%02X%02X", v[1], v[2], v[3], v[0])
    : String(format: "(%d, %d, %d, %.4g)", v[1], v[2], v[3], channels[0])
  return (Color(red: channels[1], green: channels[2], blue: channels[3], opacity: channels[0]), str)
}

private let nonUI: Set<String> = [
  "BlocProvider", "BlocBuilder", "BlocListener", "BlocConsumer", "BlocSelector",
  "RepositoryProvider", "MultiBlocProvider", "MultiBlocListener", "MultiRepositoryProvider",
  "BlocEffectListener", "InheritedWidget", "InheritedModel", "InheritedNotifier",
  "DefaultTextStyle", "Directionality", "MediaQuery", "Localizations", "Theme", "Provider",
  "Builder", "StatefulBuilder", "ValueListenableBuilder", "ListenableBuilder", "AnimatedBuilder",
  "StreamBuilder", "FutureBuilder", "Listener", "NotificationListener", "MouseRegion", "Focus",
  "FocusScope", "Shortcuts", "Actions", "CallbackShortcuts", "DragTarget", "TickerMode",
  "RepaintBoundary", "KeyedSubtree", "AutomaticKeepAlive", "KeepAlive", "SliverLayoutBuilder",
  "LayoutBuilder", "OrientationBuilder", "SafeArea",
]
