import AppKit
import SwiftUI

extension CGRect {
  fileprivate var dimensions: String { String(format: "%.1f × %.1f", width, height) }
}

struct InspectorWindow: View {
  @ObservedObject var model: Inspector
  @State private var savedRoot = ""

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Button(action: model.scan) { Image(systemName: "arrow.triangle.2.circlepath") }.help("刷新设备").disabled(model.scanning)
        Picker(
          "",
          selection: Binding(
            get: { model.device },
            set: {
              model.disconnect()
              model.device = $0
              model.connect(promptForHTTP: false)
            })
        ) {
          ForEach(model.devices, id: \.self) { Text(model.deviceLabel($0)).tag($0) }
        }.labelsHidden().frame(width: 202).help(model.deviceLabel(model.device))
        Button("连接") { model.connect() }
        Button(action: model.manualURL) { Label("输入链接", systemImage: "link") }.help("粘贴服务地址")
        Divider().frame(height: 18)
        if let s = model.snapshot, !s.engines.isEmpty, !model.offline {
          Picker(
            "",
            selection: Binding(
              get: { model.engine },
              set: {
                model.engine = $0
                model.refresh()
              })
          ) {
            ForEach(s.engines, id: \.self) { id in Text("Engine  ·  " + id.suffix(8)).tag(id) }
          }.labelsHidden().frame(width: 176)
        }
        if model.loading || model.scanning { ProgressView().controlSize(.small) }
        Text(model.status).foregroundStyle(.secondary).lineLimit(1).help(model.status)
        Spacer()
        Button(action: model.toggleMeasure) {
          Label(model.measure ? "退出测量" : "测量", systemImage: "ruler").foregroundColor(
            model.measure ? .orange : .primary)
        }.fixedSize().disabled(model.snapshot == nil).keyboardShortcut(
          "m", modifiers: [.command, .shift])
        Button {
          model.settings = true
        } label: {
          Image(systemName: "gearshape")
        }.help("设置")
        Button(action: model.open) { Image(systemName: "folder") }.keyboardShortcut("o").help(
          "打开快照")
        Button {
          if let s = model.snapshot { model.save(s.data, "FlutterLookin.json") }
        } label: {
          Image(systemName: "square.and.arrow.down")
        }.disabled(model.snapshot == nil).keyboardShortcut("s").help("保存快照")
        Button(action: model.refresh) { Label(model.retryCapture ? "重试" : "刷新", systemImage: "arrow.clockwise") }
          .keyboardShortcut("r").disabled(model.loading || model.offline)
      }.padding(.horizontal, 14).frame(height: 47)
      Divider()
      if let frame = model.snapshot {
        Panes(model: model, frame: frame)
        Divider()
        Crumbs(model: model, frame: frame)
      } else {
        VStack(spacing: 18) {
          Image(systemName: "square.3.layers.3d").font(.system(size: 62, weight: .light))
            .foregroundStyle(.mint)
          Text(product).font(.system(size: 28, weight: .semibold))
          Text(model.status).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(
            maxWidth: 560
          ).textSelection(.enabled)
          HStack {
            Button("连接设备") { model.connect() }.buttonStyle(.borderedProminent)
            Button("打开快照", action: model.open)
            Button("粘贴链接", action: model.manualURL)
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.frame(minWidth: 1030, minHeight: 620).background(Color(nsColor: .windowBackgroundColor))
      .sheet(
        isPresented: $model.settings,
        onDismiss: {
          if savedRoot != model.rootName, let frame = model.snapshot {
            model.isolate(model.root(in: frame))
          }
        }
      ) { PreferencesView(model: model).onAppear { savedRoot = model.rootName } }
  }
}

private struct Crumbs: View {
  @ObservedObject var model: Inspector
  let frame: Snapshot
  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 7) {
          ForEach(
            model.selected.map { frame.path($0).filter { !model.suppressed(frame.nodes[$0]) } }
              ?? [], id: \.self
          ) { id in
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            Button(frame.nodes[id].name) { model.choose(id, fromStage: true) }
              .foregroundColor(id == model.selected ? .mint : .secondary).id(id)
          }
        }.buttonStyle(.plain).font(.caption).padding(.horizontal, 12).frame(height: 29)
      }.onChange(of: model.selected) { id in if let id { proxy.scrollTo(id, anchor: .trailing) } }
    }
  }
}

private struct Tree: View {
  @FocusState private var searchFocused: Bool
  @ObservedObject var model: Inspector
  let frame: Snapshot
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("Widget").font(.headline)
        Text(model.searchQuery.isEmpty
          ? "\(model.rows.count) / \(frame.nodes.count)"
          : (model.searchIndex.map { "\($0 + 1)/\(model.matchIDs.count)" } ?? "\(model.matchIDs.count) 个匹配"))
          .foregroundStyle(.secondary).font(.caption)
        Spacer()
        Button {
          model.setAllBranchesExpanded(false)
        } label: {
          Image(systemName: "arrow.up.and.down.text.horizontal")
        }.help("全部折叠")
        Button {
          model.setAllBranchesExpanded(true)
        } label: {
          Image(systemName: "list.bullet.indent")
        }.help("全部展开")
      }.buttonStyle(.plain).padding(.horizontal, 13).frame(height: 42)
      HStack {
        Toggle(frame.tracked ? "仅项目组件" : "精简层级", isOn: $model.local)
        Spacer()
        if !model.hidden.isEmpty { Button("恢复全部") { model.hidden = [] } }
      }.font(.callout).padding(12)
      Divider()
      TreeViewport(model: model, frame: frame) { AnyView(row($0)) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      Divider()
      HStack {
        Button {
          searchFocused = true
        } label: {
          Image(systemName: "magnifyingglass")
        }.buttonStyle(.plain).keyboardShortcut("f").help("搜索组件 ⌘F")
        TextField("搜索组件、Key、文本或源码", text: $model.search).textFieldStyle(.roundedBorder)
          .focused($searchFocused)
          .onSubmit(model.chooseNextSearchMatch)
          .onExitCommand(perform: cancelSearch)
        if searchFocused || !model.search.isEmpty {
          Button("取消", action: cancelSearch)
        }
      }.padding(.horizontal, 11).padding(.vertical, 8)
    }
  }
  private func cancelSearch() {
    model.search = ""
    searchFocused = false
    model.treeView?.takeFocus()
  }

  private func row(_ r: TreeRow) -> some View {
    let n = frame.nodes[r.id]
    let selected = model.selected == r.id
    let hidden = model.isHidden(r.id)
    let query = r.matchesSearch ? model.searchQuery : ""
    let collapsed = model.displayedFolded.contains(r.id)
    return HStack(spacing: 5) {
      if r.branch {
        Button {
          model.toggleFold(r.id)
        } label: {
          Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .bold))
            .rotationEffect(.degrees(collapsed ? 0 : 90))
            .animation(
              NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                ? nil : .easeInOut(duration: 0.23),
              value: collapsed
            )
            .frame(width: 24, height: 25)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(r.expandedForSearch)
      } else {
        Color.clear.frame(width: 24, height: 25)
      }
      Group {
        Image(systemName: hidden ? "eye.slash" : n.text.isEmpty ? "square.stack.3d.up" : "textformat")
          .font(.caption).foregroundColor(n.local ? .cyan : .secondary)
        highlighted(n.name, query: query)
          .font(.system(size: 13, weight: selected ? .semibold : .regular)).fixedSize()
        highlighted(n.treeSubtitle(matching: query), query: query)
          .foregroundStyle(.secondary).font(.system(size: 11)).fixedSize()
      }.opacity(model.searchQuery.isEmpty || r.matchesSearch ? 1 : 0.45)
      Spacer()
    }.lineLimit(1).padding(.leading, 8 + r.indent).padding(.trailing, 10).frame(
      maxWidth: .infinity, minHeight: 25
    )
    .background(
      selected
        ? Color.blue.opacity(0.95)
        : model.hovered == r.id ? Color.mint.opacity(0.14) : .clear
    )
    .foregroundColor(selected ? .white : .primary)
    .opacity(hidden ? 0.45 : 1)
    .contentShape(Rectangle())
    .help(n.name + "  " + (n.text.isEmpty ? n.key : n.text))
    .onTapGesture {
      model.treeView?.takeFocus()
      model.choose(r.id)
    }
    .simultaneousGesture(TapGesture(count: 2).onEnded {
      model.doubleClick(r.id)
    })
    .onHover { inside in model.hovered = inside ? r.id : nil }
    .contextMenu {
      Button("从此组件测量间距") { model.measureFrom(r.id) }.disabled(n.rect == nil)
      Button("聚焦子树") { model.isolate(r.id) }
      if r.branch {
        Button("递归展开") { model.folded.subtract(r.id..<n.end) }
        Button("折叠子节点") { model.folded.insert(r.id) }.disabled(r.expandedForSearch)
      }
      Divider()
      Button("导出子树 PNG") { model.exportPNG(r.id, includeDescendants: true) }
        .disabled(n.rect == nil)
      Button("复制诊断数据") {
        if let data = try? JSONSerialization.data(
          withJSONObject: n.raw, options: [.prettyPrinted, .sortedKeys])
        {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
        }
      }
      Button(hidden ? "显示子树" : "隐藏子树") { model.toggleHidden(r.id) }
      if !n.source.isEmpty {
        Button("在编辑器打开") { model.openSource(n) }
        Button("复制源码位置") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(n.source, forType: .string)
        }
      }
      Button("复制组件名") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(n.name, forType: .string)
      }
    }
  }

  private func highlighted(_ value: String, query: String) -> Text {
    guard !query.isEmpty else { return Text(value) }
    var text = AttributedString()
    var start = value.startIndex
    while let hit = value.treeSearchRange(query, in: start..<value.endIndex) {
      text += AttributedString(value[start..<hit.lowerBound])
      var match = AttributedString(value[hit])
      match.foregroundColor = .black
      match.backgroundColor = Color(nsColor: .systemYellow)
      text += match
      start = hit.upperBound
    }
    text += AttributedString(value[start...])
    return Text(text)
  }
}

private struct Workspace: View {
  @ObservedObject var model: Inspector
  let frame: Snapshot
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Picker("", selection: $model.spatial) {
          Text("2D").tag(false)
          Text("3D").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 90).disabled(model.measure)
        Toggle("边框", isOn: $model.borders).toggleStyle(.checkbox)
        Text("层距")
        Slider(value: $model.spacing, in: 0...110).frame(minWidth: 55, maxWidth: 140).disabled(
          !model.spatial)
        Spacer()
        Menu {
          Toggle("自由旋转", isOn: $model.freeRotation)
          Toggle("显示截图", isOn: $model.textures)
          Divider()
          Button("恢复所有子树") {
            model.hidden = []
            model.isolate(nil)
          }
          Button("导出完整截图") {
            if let data = NSBitmapImageRep(cgImage: frame.image).representation(
              using: .png, properties: [:])
            {
              model.save(data, "Flutter.png")
            }
          }
        } label: {
          Image(systemName: "slider.horizontal.3")
        }.fixedSize().help("预览选项")
        Button(action: model.reset) { Image(systemName: "viewfinder") }.keyboardShortcut("0").help(
          "重置视角")
      }.padding(.horizontal, 14).frame(height: 42)
      Divider()
      ZStack(alignment: .topLeading) {
        Preview(model: model)
        if !model.measure, let hovered = model.hovered, frame.nodes.indices.contains(hovered) {
          let node = frame.nodes[hovered]
          Text(node.name + "    " + (node.rect?.dimensions ?? ""))
            .foregroundColor(.white).font(.caption.monospacedDigit()).padding(7).background(
              .black.opacity(0.7), in: RoundedRectangle(cornerRadius: 5)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(10).allowsHitTesting(false)
        }
        if model.focus != nil {
          Button("退出聚焦") { model.isolate(nil) }.padding(10)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
      Divider()
      HStack(spacing: 9) {
        Button {
          model.zoom = max(0.12, model.zoom / 1.2)
        } label: {
          Image(systemName: "minus.magnifyingglass")
        }
        Slider(value: $model.zoom, in: 0.12...8).frame(width: 92)
        Button {
          model.zoom = min(8, model.zoom * 1.2)
        } label: {
          Image(systemName: "plus.magnifyingglass")
        }
        Text("\(Int(model.zoom*100))%").monospacedDigit()
        Spacer()
        Text(
          model.measure
            ? "悬停预览 · 点击固定 · Esc 退出" : model.spatial ? "拖动旋转 · 空格平移 · ⌥ 测量" : "拖动平移 · 右键选层"
        ).lineLimit(1).foregroundStyle(
          .secondary)
      }.font(.caption).buttonStyle(.plain).padding(.horizontal, 12).frame(height: 32)
    }
  }
}

private struct Details: View {
  @ObservedObject var model: Inspector
  let frame: Snapshot
  var body: some View {
    VStack(spacing: 0) {
      if model.measure {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            HStack {
              Label("测量间距", systemImage: "ruler").font(.headline)
              Spacer()
              Button("重新选择") {
                model.locked = nil
                model.anchor = nil
              }
            }
            if let a = model.anchor, frame.nodes.indices.contains(a) {
              Text(frame.nodes[a].name).foregroundStyle(.orange)
              if let rect = frame.nodes[a].rect {
                Text("尺寸  \(Gap.format(rect.width)) × \(Gap.format(rect.height))")
                  .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
              }
              if let b = model.target, frame.nodes.indices.contains(b) {
                Text(frame.nodes[b].name).foregroundStyle(.teal)
                if let rect = frame.nodes[b].rect {
                  Text("尺寸  \(Gap.format(rect.width)) × \(Gap.format(rect.height))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if !model.gaps.isEmpty {
                  MeasureDiagram(frame: frame, first: a, second: b, hidden: model.hidden).frame(
                    height: 230
                  )
                  .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                  Text("Flutter 逻辑像素").font(.caption).foregroundStyle(.secondary)
                  ForEach(model.gaps, id: \.name) { gap in
                    LabeledContent(gap.name) {
                      Text(gap.label).font(.headline.monospacedDigit()).textSelection(.enabled)
                    }
                  }
                  Text(model.locked == nil ? "点击目标组件固定结果" : "已固定，点击组件开始下一次测量").foregroundStyle(
                    .secondary)
                } else {
                  Text("该组件没有可测量的边界")
                }
              } else {
                Text("将指针移到画布或树中的另一个组件上。").foregroundStyle(.secondary)
              }
            } else {
              Text("请点选一个基准组件")
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
      } else {
        HStack(spacing: 0) {
          ForEach(0..<3, id: \.self) { index in
            Button {
              model.section = index
            } label: {
              Text(["Widget", "Render", "Debug"][index]).frame(maxWidth: .infinity, minHeight: 21)
                .foregroundColor(model.section == index ? .white : .primary)
                .background(
                  model.section == index ? Color.blue : Color.clear,
                  in: RoundedRectangle(cornerRadius: 5)
                ).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }.background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5)).padding(
          .horizontal, 10
        ).padding(.vertical, 13)
        if let node = model.node, frame.nodes.indices.contains(node.id) {
          if model.section == 0 {
            Toggle(
              "显示 Widget 子树",
              isOn: Binding(
                get: { !model.isHidden(node.id) },
                set: { show in
                  model.setVisible(show, node.id)
                })
            ).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(
              .bottom, 10)
          }
          ScrollView {
            VStack(alignment: .leading, spacing: 10) {
              if model.section == 0 {
                HStack {
                  Text("实时布局").font(.headline)
                  Spacer()
                  Button("刷新") { model.refresh() }.disabled(model.offline || model.loading)
                }
                if model.offline || node.rect == nil || model.loading {
                  Text(model.offline ? "离线快照" : model.loading ? "正在读取布局…" : "此组件没有布局信息")
                    .foregroundStyle(.secondary)
                }
                section(
                  "Flutter Widget",
                  [
                    "Widget": node.name, "Element": node.raw["element"] as? String ?? "",
                    "Render": node.raw["render"] as? String ?? "", "Key": node.key,
                  ])
                if node.estimated { Text("边界由子组件估算").font(.caption).foregroundStyle(.secondary) }
                if let r = node.rect {
                  let parent =
                    frame.path(node.id).dropLast().reversed().compactMap { frame.nodes[$0].rect }
                    .first ?? frame.bounds
                  section(
                    "Layout",
                    [
                      "X": fmt(r.minX - parent.minX), "Y": fmt(r.minY - parent.minY),
                      "W": fmt(r.width), "H": fmt(r.height),
                    ])
                }
                if let projection = node.projection {
                  section("Transform", projection.properties)
                }
                let details = node.fields("details")
                let props = node.fields("props").merging(details) { _, value in value }
                let fonts: Set<String> =
                  node.text.isEmpty
                  ? []
                  : [
                    "inherit", "fontSize", "fontFamily", "size", "weight", "fontWeight", "style",
                    "letterSpacing", "height", "decoration",
                  ]
                let other = textProperties(node, props, fonts)
                let groups = propertyGroups(node, other)
                ForEach(groups, id: \.title) { group in
                  section(group.title, group.values)
                }
                section("Font", props.filter { fonts.contains($0.key) })
                section("Color", props.filter { $0.key.lowercased().contains("color") })
                section("creationLocation", node.fields("source"))
                if let image = frame.nodeImage(node.id, hiding: model.hidden) {
                  Text("节点自身预览").font(.caption).foregroundStyle(.secondary)
                  Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxHeight: 125)
                  Button("导出节点 PNG") { model.exportPNG(node.id) }
                } else if ["Image", "RawImage"].contains(node.name) && !model.isHidden(node.id) {
                  Text("快照缺少独立图片纹理。请确认图片已加载，更新 Flutter 插件并重新构建 Debug 应用后刷新。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(
                      horizontal: false, vertical: true)
                } else if !model.isHidden(node.id) {
                  Text("当前节点没有可单独预览的绘制内容。")
                    .font(.caption).foregroundStyle(.secondary)
                }
                Button("聚焦子树") { model.isolate(node.id) }
              } else if model.section == 1 {
                section("RenderObject", ["类型": node.raw["render"] as? String ?? ""])
                section("布局属性", node.fields("layout"))
              } else {
                section(
                  "Element",
                  [
                    "类型": node.raw["element"] as? String ?? "", "序号": String(node.id),
                    "层级": String(node.depth), "直接子节点": String(node.children.count),
                    "Isolate": frame.engine, "源码": node.source,
                  ])
                if let data = try? JSONSerialization.data(
                  withJSONObject: node.raw, options: [.prettyPrinted, .sortedKeys])
                {
                  Text(String(decoding: data, as: UTF8.self)).font(
                    .system(.caption, design: .monospaced)
                  ).textSelection(.enabled)
                }
              }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
          }.id(node.id)
        } else {
          Spacer()
        }
      }
    }
  }
  private struct Attributes {
    let title: String
    let values: [String: String]
  }

  private func propertyGroups(_ node: WidgetNode, _ props: [String: String]) -> [Attributes] {
    var remaining = props
    var groups: [Attributes] = []
    func take(_ title: String, _ fields: Set<String>) {
      let values = remaining.filter { fields.contains($0.key) }
      if !values.isEmpty {
        groups.append(Attributes(title: title, values: values))
        for key in values.keys { remaining[key] = nil }
      }
    }
    take(
      "Flex",
      [
        "direction", "mainAxisAlignment", "crossAxisAlignment", "mainAxisSize", "verticalDirection",
        "spacing",
      ])
    if node.name == "Image" || node.name == "RawImage" || props["decorationImage"] != nil {
      take(
        "Image",
        [
          "image", "provider", "decorationImage", "fit", "repeat", "filterQuality", "opacity",
          "alignment", "scale",
        ])
    }
    take("Spacing", ["padding", "margin", "alignment", "constraints"])
    take(
      "Decoration",
      ["shape", "border", "borderRadius", "gradient", "bg", "fg", "decoration", "boxShadow"])
    groups.append(Attributes(title: node.text.isEmpty ? "属性" : "Text", values: remaining))
    return groups
  }

  private func textProperties(_ node: WidgetNode, _ props: [String: String], _ fonts: Set<String>)
    -> [String: String]
  {
    var values = props.filter { !fonts.contains($0.key) && !$0.key.lowercased().contains("color") }
    if !node.text.isEmpty {
      values["data"] = nil
      values["Text"] = node.text
      for key in ["overflow", "maxLines"] where values[key] == nil {
        values[key] = node.fields("layout")[key]
      }
    }
    return values
  }
  private func fmt(_ value: CGFloat) -> String {
    String(format: value.rounded() == value ? "%.0f" : "%.2f", value)
  }
  @ViewBuilder private func section(_ title: String, _ values: [String: String]) -> some View {
    let order = [
      "Widget", "Element", "Render", "Key", "Text", "overflow", "maxLines", "inherit", "line",
      "column", "file",
    ]
    let keys = values.keys.filter { values[$0] != "" }.sorted {
      (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1)
    }
    if !keys.isEmpty {
      PropertyGroup(title: title, keys: keys, values: values, hex: model.hex)
    }
  }
}

private struct PropertyGroup: View {
  let title: String
  let keys: [String]
  let values: [String: String]
  let hex: Bool
  @State private var expanded = true
  var summary: Bool { title == "Flutter Widget" }
  var icon: String {
    switch title {
    case "Layout": return "ruler"
    case "Color": return "square.stack.3d.up.fill"
    case "creationLocation": return "square.grid.2x2.fill"
    case "Flutter Widget": return "textformat"
    default: return "textformat.square.fill"
    }
  }
  var tint: Color {
    switch title {
    case "Color": return .cyan
    case "Flutter Widget": return .secondary
    case "creationLocation": return .green
    default: return .orange
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Button {
        if !summary { expanded.toggle() }
      } label: {
        HStack(spacing: 7) {
          Image(systemName: icon).foregroundColor(tint)
          Text(title).font(.system(size: 13, weight: .medium))
          Spacer()
          if !summary {
            Image(systemName: expanded ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")
              .font(.system(size: 9))
          }
        }.contentShape(Rectangle())
      }.buttonStyle(.plain)
      if expanded {
        if summary || title == "creationLocation" {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(keys, id: \.self) { key in
              HStack(alignment: .top, spacing: 6) {
                Text(key).foregroundStyle(.secondary).frame(width: 55, alignment: .leading)
                Text(values[key] ?? "").textSelection(.enabled).fixedSize(
                  horizontal: false, vertical: true)
              }
            }
          }
        } else if title == "Layout" {
          Text("Position in parent").bold()
          HStack(spacing: 10) {
            field("X", "X")
            field("Y", "Y")
          }
          Text("Size").bold()
          HStack(spacing: 10) {
            field("W", "W")
            field("H", "H")
          }
        } else {
          ForEach(keys, id: \.self) { key in
            if key == "inherit" {
              Label(
                "Inherit", systemImage: values[key] == "true" ? "checkmark.square.fill" : "square"
              ).foregroundStyle(.primary, .blue)
            } else if key == "maxLines" {
              field(key, "Max lines")
            } else {
              Text(key.prefix(1).uppercased() + String(key.dropFirst())).bold()
              field(key, "")
            }
          }
        }
      }
    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
  }
  func field(_ key: String, _ suffix: String) -> some View {
    let value = values[key] ?? ""
    return HStack(spacing: 6) {
      if let (color, formatted) = colorValue(value, hex: hex) {
        RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 15, height: 15)
        Text(formatted).textSelection(.enabled).help(value)
      } else {
        Text(value).monospacedDigit().fixedSize(horizontal: false, vertical: true).textSelection(
          .enabled)
      }
      Spacer(minLength: 0)
      if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary).font(.caption) }
    }.padding(.horizontal, 6).padding(.vertical, 3).frame(minHeight: 21)
      .background(Color.primary.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
  }
}

private struct Panes: View {
  @ObservedObject var model: Inspector
  let frame: Snapshot
  @AppStorage("treeWidth") private var left = 310.0
  @AppStorage("detailsWidth") private var right = 280.0

  var body: some View {
    GeometryReader { geo in
      let available = max(460, geo.size.width - 480 - 16)
      let l = min(max(210, left), available - 250)
      let r = min(max(250, right), available - l)
      HStack(spacing: 0) {
        Tree(model: model, frame: frame).frame(width: l).clipped()
        PaneGrip(width: l, side: 1) { value in
          left = min(max(210, value ?? 310), available - r)
        }.frame(width: 8)
        Workspace(model: model, frame: frame).frame(maxWidth: .infinity).clipped()
        PaneGrip(width: r, side: -1) { value in
          right = min(max(250, value ?? 280), available - l)
        }.frame(width: 8)
        Details(model: model, frame: frame).frame(width: r).clipped()
      }.frame(width: geo.size.width, height: geo.size.height)
    }
  }
}

private struct PaneGrip: NSViewRepresentable {
  let width: CGFloat
  let side: CGFloat
  let resize: (CGFloat?) -> Void
  func makeNSView(context: Context) -> GripView { GripView() }
  func updateNSView(_ view: GripView, context: Context) {
    view.width = width
    view.side = side
    view.resize = resize
    view.toolTip = "拖动调整侧栏宽度，双击恢复默认"
  }
}

final class GripView: NSView {
  var width: CGFloat = 0, side: CGFloat = 1
  var resize: ((CGFloat?) -> Void)?
  private var startX: CGFloat = 0, initial: CGFloat = 0
  override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.separatorColor.setFill()
    NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
    NSColor.secondaryLabelColor.setFill()
    NSBezierPath(
      roundedRect: NSRect(x: bounds.midX - 1.5, y: bounds.midY - 17, width: 3, height: 34),
      xRadius: 1.5, yRadius: 1.5
    ).fill()
  }
  override func mouseDown(with e: NSEvent) {
    startX = e.locationInWindow.x
    initial = width
    if e.clickCount == 2 { resize?(nil) }
  }
  override func mouseDragged(with e: NSEvent) {
    resize?(initial + side * (e.locationInWindow.x - startX))
  }
}

extension WidgetNode {
  fileprivate func treeSubtitle(matching query: String) -> String {
    let snippets = query.isEmpty ? [] : searchDetails.compactMap { value -> String? in
      guard let hit = value.treeSearchRange(query) else { return nil }
      let start = value.index(hit.lowerBound, offsetBy: -16, limitedBy: value.startIndex)
        ?? value.startIndex
      let end = value.index(hit.upperBound, offsetBy: 24, limitedBy: value.endIndex)
        ?? value.endIndex
      return (start == value.startIndex ? "" : "…") + value[start..<end]
        + (end == value.endIndex ? "" : "…")
    }
    let detail = snippets.isEmpty ? String((text.isEmpty ? key : text).prefix(48))
      : snippets.joined(separator: "  ·  ")
    return detail.replacingOccurrences(of: "\n", with: " ")
  }
  fileprivate func treeWidth(subtitle: String) -> CGFloat {
    let nameWidth = (name as NSString).size(withAttributes: [
      .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
    ]).width
    let subtitleWidth = (subtitle as NSString).size(withAttributes: [
      .font: NSFont.systemFont(ofSize: 11)
    ]).width
    return ceil(nameWidth + subtitleWidth) + 84
  }
}

extension TreeRow {
  fileprivate var indent: CGFloat { CGFloat(depth) * 13 }
}

private struct TreeViewport: NSViewRepresentable {
  let model: Inspector
  let frame: Snapshot
  let cell: (TreeRow) -> AnyView
  func makeNSView(context: Context) -> TreeScroller { TreeScroller() }
  func updateNSView(_ scroll: TreeScroller, context: Context) {
    scroll.configure(model, frame: frame, cell: cell)
  }
}

private final class TreeCanvas: NSView {
  override var isFlipped: Bool { true }
}

// The document size includes every row, even when the deepest row is offscreen.
// Only create SwiftUI hosts for the visible portion of the document.
final class TreeScroller: NSScrollView {
  private weak var inspector: Inspector?
  private var clickMonitor: Any?
  private var commandPress: (id: Int, double: Bool)?
  override var acceptsFirstResponder: Bool { true }
  func takeFocus() { window?.makeFirstResponder(self) }
  override func keyDown(with event: NSEvent) {
    if (123...126).contains(event.keyCode) || event.keyCode == 53 {
      inspector?.navigateTree(event.keyCode)
    } else {
      super.keyDown(with: event)
    }
  }
  private let canvas = TreeCanvas()
  private let stride: CGFloat = 26
  private var rows: [TreeRow] = []
  private var makeCell: ((TreeRow) -> AnyView)?
  private var hosts: [Int: NSHostingView<AnyView>] = [:]
  private var revision = -1, reveal = -1
  private var lastQuery = ""
  private weak var widthSnapshot: Snapshot?
  private var normalWidths = [Int: CGFloat]()
  private var widths = [Int: (subtitle: String, width: CGFloat)]()
  private var searchOrigin: (id: Int, offset: CGFloat, x: CGFloat)?
  private var restoreOrigin: CGPoint?
  func discardSearchOrigin() { searchOrigin = nil }
  private var widest: CGFloat = 0
  private var pending: Int?
  private var updating = false
  private var lastSelected: Int?
  private var lastHover: Int?
  private var lastHidden = Set<Int>()
  private var lastFolded = Set<Int>()
  private var lastFocus: Int?
  private var lastLocal: Bool?
  private var dirtyRows = Set<Int>()

  override init(frame: NSRect) {
    super.init(frame: frame)
    drawsBackground = false
    hasVerticalScroller = true
    hasHorizontalScroller = true
    scrollerStyle = .legacy
    autohidesScrollers = false
    documentView = canvas
    contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
      object: contentView)
  }
  required init?(coder: NSCoder) { fatalError() }
  deinit {
    if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
    clickMonitor = nil
    commandPress = nil
    if window != nil {
      clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
        [weak self] event in
        guard let self, self.handleCommandClick(event) else { return event }
        return nil
      }
    }
  }

  // Route Command clicks before SwiftUI can rebuild the row's tap gesture after selection.
  func handleCommandClick(_ event: NSEvent) -> Bool {
    guard let window, event.windowNumber == window.windowNumber, let inspector else { return false }
    let point = contentView.convert(event.locationInWindow, from: nil)
    let index = Int(floor(canvas.convert(point, from: contentView).y / stride))
    let id = contentView.bounds.contains(point) && rows.indices.contains(index) ? rows[index].id : nil
    if event.type == .leftMouseDown {
      commandPress = nil
      guard event.modifierFlags.contains(.command), let id else { return false }
      commandPress = (id, event.clickCount > 0 && event.clickCount.isMultiple(of: 2))
      return true
    }
    guard event.type == .leftMouseUp, let press = commandPress else { return false }
    commandPress = nil
    if id == press.id {
      takeFocus()
      if press.double { inspector.commandDoubleClick(press.id) } else { inspector.choose(press.id) }
    }
    return true
  }

  func configure(_ model: Inspector, frame: Snapshot, cell: @escaping (TreeRow) -> AnyView) {
    inspector = model
    model.treeView = self
    makeCell = cell
    let sameSnapshot = widthSnapshot === frame
    let rowsChanged = revision != model.treeRevision
    let full = !sameSnapshot || rowsChanged || lastHidden != model.hidden
    dirtyRows.removeAll()
    if lastSelected != model.selected || lastHover != model.hovered {
      dirtyRows = Set([lastSelected, model.selected, lastHover, model.hovered].compactMap { $0 })
    }
    lastSelected = model.selected
    lastHover = model.hovered
    lastHidden = model.hidden
    let query = model.searchQuery
    let inPlaceFold = rowsChanged && model.inPlaceFoldRevision == model.treeRevision
    let folding = rowsChanged && sameSnapshot && lastFolded != model.folded
      && lastFocus == model.focus && lastLocal == model.local && lastQuery == query && query.isEmpty
    let oldOrigin = contentView.bounds.origin
    let top = max(0, Int(oldOrigin.y / stride))
    let topID = rows.indices.contains(top) ? rows[top].id : nil
    let previousIDs = folding && model.rows.count > rows.count && reveal == model.reveal
      && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? Set(rows.map(\.id)) : nil
    lastFolded = model.folded
    lastFocus = model.focus
    lastLocal = model.local
    if !sameSnapshot {
      widthSnapshot = frame
      for host in hosts.values { host.removeFromSuperview() }
      hosts.removeAll()
      normalWidths.removeAll()
      widths.removeAll()
      searchOrigin = nil
      restoreOrigin = nil
    } else if lastQuery.isEmpty && !query.isEmpty {
      if let topID {
        searchOrigin = (topID, oldOrigin.y - CGFloat(top) * stride, oldOrigin.x)
      }
    }
    if rowsChanged || !sameSnapshot {
      revision = model.treeRevision
      rows = model.rows
      widest = rows.reduce(CGFloat.zero) { width, row in
        let node = frame.nodes[row.id]
        if !row.matchesSearch, let normal = normalWidths[row.id] {
          return max(width, row.indent + normal)
        }
        let subtitle = node.treeSubtitle(matching: row.matchesSearch ? query : "")
        if widths[row.id]?.subtitle != subtitle {
          widths[row.id] = (subtitle, node.treeWidth(subtitle: subtitle))
        }
        let measured = widths[row.id]!.width
        if !row.matchesSearch { normalWidths[row.id] = measured }
        return max(width, row.indent + measured)
      }
    }
    if reveal != model.reveal {
      reveal = model.reveal
      pending = rows.firstIndex(where: { $0.id == model.selected })
    }
    if lastQuery != query {
      lastQuery = query
      if !query.isEmpty {
        pending = rows.firstIndex(where: \.matchesSearch)
      } else if let saved = searchOrigin {
        if let top = rows.firstIndex(where: { $0.id == saved.id }) {
          restoreOrigin = CGPoint(x: saved.x, y: CGFloat(top) * stride + saved.offset)
          pending = nil
        }
        searchOrigin = nil
      }
    }
    if folding || inPlaceFold {
      // Capture the offset before resizing the document clamps the clip view.
      var origin = oldOrigin
      if folding && !inPlaceFold && pending == nil, let topID {
        if let index = rows.firstIndex(where: { $0.id == topID }) {
          origin.y += CGFloat(index - top) * stride
        } else {
          let ancestors = Set(frame.path(topID).dropLast())
          if let index = rows.lastIndex(where: { ancestors.contains($0.id) }) {
            origin.y = CGFloat(index) * stride
          }
        }
      }
      restoreOrigin = origin
    }
    arrange(refresh: full, previousIDs: previousIDs)
    dirtyRows.removeAll()
  }
  override func layout() {
    super.layout()
    arrange(refresh: false)
  }
  @objc private func scrolled() { arrange(refresh: false) }
  private func arrange(refresh: Bool, previousIDs: Set<Int>? = nil) {
    guard !updating, let makeCell, contentSize.width > 0, contentSize.height > 0 else { return }
    updating = true
    defer { updating = false }
    let size = NSSize(
      width: max(contentSize.width, widest),
      height: max(contentSize.height, CGFloat(rows.count) * stride))
    if canvas.frame.size != size { canvas.setFrameSize(size) }
    var origin = restoreOrigin ?? contentView.bounds.origin
    restoreOrigin = nil
    if let index = pending, rows.indices.contains(index) {
      pending = nil
      let x = rows[index].indent
      let y = CGFloat(index) * stride
      let row = rows[index]
      if let width = row.matchesSearch ? widths[row.id]?.width : normalWidths[row.id] {
        let needed = min(contentSize.width, width)
        if x < origin.x {
          origin.x = x - 8
        } else if x + needed > origin.x + contentSize.width {
          origin.x = x + needed - contentSize.width
        }
      }
      if y < origin.y || y + stride > origin.y + contentSize.height {
        origin.y = y - (contentSize.height - stride) / 2
      }
    }
    origin.x = max(0, min(origin.x, size.width - contentSize.width))
    origin.y = max(0, min(origin.y, size.height - contentSize.height))
    if origin != contentView.bounds.origin {
      contentView.scroll(to: origin)
      reflectScrolledClipView(contentView)
    }
    let start = max(0, Int(origin.y / stride) - 1)
    let end = min(rows.count, Int((origin.y + contentSize.height) / stride) + 2)
    let range = start..<max(start, end)
    let visibleIDs = Set(rows[range].map(\.id))
    for id in hosts.keys.filter({ !visibleIDs.contains($0) }) {
      hosts.removeValue(forKey: id)?.removeFromSuperview()
    }
    var entering = 0
    for i in range {
      let host: NSHostingView<AnyView>
      let row = rows[i]
      if let current = hosts[row.id] {
        host = current
        if refresh || dirtyRows.contains(row.id) { host.rootView = makeCell(row) }
      } else {
        host = NSHostingView(rootView: makeCell(row))
        host.wantsLayer = true
        host.sizingOptions = []
        hosts[row.id] = host
        canvas.addSubview(host)
        if previousIDs?.contains(row.id) == false {
          let fade = CABasicAnimation(keyPath: "opacity")
          fade.fromValue = 0.15
          fade.toValue = 1
          let slide = CABasicAnimation(keyPath: "position.x")
          slide.isAdditive = true
          slide.fromValue = -6
          slide.toValue = 0
          let appearance = CAAnimationGroup()
          appearance.duration = 0.25 + min(Double(entering) * 0.012, 0.06)
          fade.duration = appearance.duration
          slide.duration = appearance.duration
          appearance.animations = [fade, slide]
          appearance.timingFunction = CAMediaTimingFunction(name: .easeOut)
          host.layer?.add(appearance, forKey: "fold.insert")
          entering += 1
        }
      }
      host.frame = NSRect(x: 0, y: CGFloat(i) * stride, width: size.width, height: stride - 1)
    }
  }
}

extension Inspector {
  /// Match a Dart source from a capture to a local file, retaining package
  /// directories when the selected root is a monorepo.
  static func sourceFile(_ recorded: String, in project: URL?) -> URL? {
    let path: String
    if recorded.hasPrefix("file:") {
      guard let url = URL(string: recorded), url.isFileURL else { return nil }
      path = url.path
    } else if recorded.hasPrefix("package:") {
      let parts = recorded.dropFirst(8).split(separator: "/", maxSplits: 1)
      guard parts.count == 2 else { return nil }
      path = String(parts[0]) + "/lib/" + parts[1]
    } else {
      path = recorded.replacingOccurrences(of: "\\", with: "/")
    }
    let components = path.split(separator: "/")
    guard path.hasSuffix(".dart"), !components.contains("..") else { return nil }
    func readable(_ url: URL) -> Bool {
      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        && FileManager.default.isReadableFile(atPath: url.path)
    }
    if path.hasPrefix("/") {
      let file = URL(fileURLWithPath: path)
      if readable(file) { return file }
    }
    guard let project else { return nil }
    // Never guess a match from the basename alone.
    for start in components.indices where start + 1 < components.count {
      let file = project.appendingPathComponent(components[start...].joined(separator: "/"))
      if readable(file) { return file }
    }
    return nil
  }

  func openSource(_ node: WidgetNode) {
    let source = node.fields("source")
    guard let recorded = source["file"] else { return }
    var file = Self.sourceFile(recorded, in: sourceProject)
    if file == nil {
      let panel = NSOpenPanel()
      panel.message = "选择包含此文件的本地 Flutter 工程目录：" + recorded
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      guard panel.runModal() == .OK, let project = panel.url else { return }
      file = Self.sourceFile(recorded, in: project)
      if file != nil { sourceProject = project }
    }
    guard let file else {
      status = "所选工程中未找到 " + recorded
      return
    }
    let line = max(1, Int(source["line"] ?? "") ?? 1)
    let column = max(1, Int(source["column"] ?? "") ?? 1)
    var target = URLComponents()
    target.scheme = "vscode"
    target.host = "file"
    target.path = file.path + ":\(line):\(column)"
    if let url = target.url, NSWorkspace.shared.open(url) { return }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    task.arguments = ["xed", "--line", String(line), file.path]
    task.terminationHandler = { task in
      if task.terminationStatus != 0 {
        DispatchQueue.main.async { self.status = "打开源码失败，请检查 VS Code 或 Xcode 是否可用" }
      }
    }
    do { try task.run() } catch { status = error.localizedDescription }
  }
}
