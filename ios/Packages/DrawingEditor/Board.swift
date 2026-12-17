import DrawingCore
import DrawingRenderer
import SwiftUI

public enum Pen: String, CaseIterable, Identifiable {
  case select, hand, rectangle, diamond, ellipse, arrow, line, freedraw, text, eraser, frame
  public var id: String { rawValue }
  var symbol: String {
    switch self {
    case .select: "cursorarrow"
    case .hand: "hand.raised"
    case .rectangle: "rectangle"
    case .diamond: "diamond"
    case .ellipse: "circle"
    case .arrow: "arrow.up.right"
    case .line: "line.diagonal"
    case .freedraw: "pencil.tip"
    case .text: "textformat"
    case .eraser: "eraser"
    case .frame: "square.dashed"
    }
  }
}
public struct Sample: Sendable {
  public enum Source: Sendable { case mouse, pencil, touch, pointer }
  public let point: CGPoint, source: Source, time: Double, pressure: Double?, buttons: Int,
    modifiers: Int
  public init(
    _ point: CGPoint, source: Source = .mouse, time: Double = 0, pressure: Double? = nil,
    buttons: Int = 1, modifiers: Int = 0
  ) {
    self.point = point
    self.source = source
    self.time = time
    self.pressure = pressure
    self.buttons = buttons
    self.modifiers = modifiers
  }
}
@MainActor @Observable public final class Editor {
  public var scene: DrawingCore.Scene
  public var tool: Pen = .select
  public var selected = Set<String>()
  public var style: DrawingStyle? {
    didSet {
      color = style?.strokeColor ?? "#234376"
      fill = style?.backgroundColor ?? "transparent"
      width = Double(style?.strokeWidth ?? 2)
    }
  }
  public var color = "#234376"
  public var fill = "transparent"
  public var width = 2.0
  public var grid = false
  public var readOnly = false
  public var zoom = 1.0
  public var offset = CGPoint.zero
  public var size = CGSize.zero
  public var revision = 0
  var textDraft: Element?
  public var editingText: Bool { textDraft != nil }
  public var text = ""
  var showingPropertiesSheet = false
  var inspectorOverride: Bool?
  var usesFloatingInspector: Bool {
    #if os(iOS)
      UIDevice.current.userInterfaceIdiom == .pad
    #else
      size.width > 760
    #endif
  }
  public var properties: Bool {
    get {
      if showingPropertiesSheet { return true }
      guard usesFloatingInspector else { return false }
      return inspectorOverride ?? (!selected.isEmpty || ![.select, .hand].contains(tool))
    }
    set {
      if usesFloatingInspector && !showingPropertiesSheet {
        inspectorOverride = newValue
      } else {
        showingPropertiesSheet = newValue
      }
    }
  }
  public var cursor: CGPoint?
  public var marquee: CGRect?
  var before: DrawingCore.Scene?
  var start = CGPoint.zero
  var pan = CGPoint.zero
  var history = [Edit]()
  var redoStack = [Edit]()
  let shared: Bool
  public var committedScene: DrawingCore.Scene { before ?? scene }
  var resizing = false
  public init(scene: DrawingCore.Scene, shared: Bool = false) {
    self.shared = shared
    self.scene = scene
    readOnly = scene.protectedFile
  }
  public var interacting: Bool { before != nil || editingText }
  public var canUndo: Bool { !history.isEmpty }
  public var canRedo: Bool { !redoStack.isEmpty }
  public func fit() {
    guard !scene.bounds.isNull else {
      zoom = 1
      offset = .zero
      return
    }
    let t = Ink.fit(scene, size, padding: 75, maximum: 1.5)
    zoom = t.a
    offset = .init(x: t.tx, y: t.ty)
  }
  public func scale(_ by: Double, around p: CGPoint) {
    let v = min(25, max(0.02, zoom * by))
    offset = CGPoint(x: p.x + (offset.x - p.x) * v / zoom, y: p.y + (offset.y - p.y) * v / zoom)
    zoom = v
  }
  public func position(_ p: CGPoint) -> CGPoint {
    func snap(_ v: Double) -> Double { grid && tool != .freedraw ? (v / 20).rounded() * 20 : v }
    return CGPoint(x: snap((p.x - offset.x) / zoom), y: snap((p.y - offset.y) / zoom))
  }
  func hit(_ p: CGPoint) -> Element? {
    scene.layout.elements.last {
      !$0.locked && $0.bounds.insetBy(dx: -5 / zoom, dy: -5 / zoom).contains(p)
    }
  }
  public func begin(_ input: Sample, clickCount: Int = 1) {
    guard !interacting else { return }
    if readOnly { tool = .hand }
    start = position(input.point)
    if tool == .text || (tool == .select && clickCount == 2 && input.modifiers == 0) {
      editText(at: start)
      return
    }
    pan = offset
    before = scene
    resizing = false
    if tool == .select {
      if let target = scene.layout.elements.first(where: {
        selected.contains($0.id)
          && hypot(start.x - $0.bounds.maxX, start.y - $0.bounds.maxY) < 12 / zoom
      }), target.points.isEmpty {
        resizing = true
        return
      }
      if let e = hit(start) {
        let id = e.s("containerId").isEmpty ? e.id : e.s("containerId")
        if input.modifiers != 0 {
          if !selected.insert(id).inserted { selected.remove(id) }
        } else if !selected.contains(id) {
          selected = scene.expanded([id])
        }
      } else {
        selected = []
        marquee = CGRect(origin: start, size: .zero)
      }
    } else if tool != .hand {
      selected = []
      if tool != .eraser {
        var e = Element(kind: tool.rawValue, at: start, color: color, fill: style == nil ? fill : "transparent")
        style?.apply(to: &e)
        e.raw["strokeColor"] = .string(color)
        if [.rectangle, .diamond, .ellipse].contains(tool) { e.raw["backgroundColor"] = .string(fill) }
        e.raw["strokeWidth"] = .number(width)
        if [.freedraw, .arrow, .line].contains(tool) { e.points = [.zero] }
        if tool == .freedraw, let pressure = input.pressure {
          e.raw["pressures"] = .array([.number(pressure)])
          e.raw["simulatePressure"] = .flag(false)
        }
        scene.elements.append(e)
      } else {
        drag(input)
      }
    }
  }
  public func drag(_ input: Sample) {
    cursor = position(input.point)
    guard let before else { return }
    let pt = position(input.point)
    let d = CGPoint(x: pt.x - start.x, y: pt.y - start.y)
    let box = CGRect(x: start.x, y: start.y, width: d.x, height: d.y).standardized
    switch tool {
    case .hand:
      offset = CGPoint(x: input.point.x - start.x * zoom, y: input.point.y - start.y * zoom)
    case .select:
      if marquee != nil {
        marquee = box
        selected = Set(
          scene.layout.elements.filter { box.contains($0.bounds) && !$0.locked }.map(\.id))
      } else if resizing {
        for i in scene.elements.indices where selected.contains(scene.elements[i].id) {
          scene.elements[i].raw["width"] = .number(max(4, before.elements[i].n("width") + d.x))
          scene.elements[i].raw["height"] = .number(max(4, before.elements[i].n("height") + d.y))
          scene.elements[i].touch()
        }
      } else if d != .zero {
        scene = before
        scene.move(selected, by: d)
      }
    case .eraser:
      if let e = hit(pt), let i = scene.elements.firstIndex(where: { $0.id == e.id }) {
        scene.elements[i].raw["isDeleted"] = .flag(true)
        scene.elements[i].touch()
      }
    case .text: break
    default:
      guard var e = scene.elements.popLast() else { return }
      if tool == .freedraw {
        if e.points.last != d {
          e.points.append(d)
          if let v = input.pressure {
            e.raw["pressures"] = .array((e.raw["pressures"]?.items ?? []) + [.number(v)])
          }
        }
      } else if tool == .line || tool == .arrow {
        e.points = [.zero, d]
      } else {
        e.origin = box.origin
        e.raw["width"] = .number(box.width)
        e.raw["height"] = .number(box.height)
      }
      scene.elements.append(e)
    }
  }
  public func end(cancel: Bool = false) {
    guard let previous = before else { return }
    before = nil
    marquee = nil
    if cancel {
      scene = previous
      offset = pan
      return
    }
    if scene.elements.count > previous.elements.count, let last = scene.elements.last,
      tool != .freedraw
    {
      if last.bounds.width + last.bounds.height < 3 {
        scene = previous
        return
      }
      if tool == .arrow { scene.connectLastArrow() }
      selected = [last.id]
      tool = .select
    }
    commit(previous)
  }
  func commit(_ old: DrawingCore.Scene) {
    guard scene != old else { return }
    history.append(Edit(prior: old, result: scene))
    if history.count > 80 { history.removeFirst() }
    redoStack = []
    revision += 1
  }
  public func change(_ action: (inout DrawingCore.Scene) -> Void) {
    guard !readOnly, before == nil else { return }
    let old = scene
    action(&scene)
    commit(old)
  }
  public func update(_ f: (inout Element) -> Void) {
    let ids = selected
    change { s in
      for i in s.elements.indices where ids.contains(s.elements[i].id) {
        f(&s.elements[i])
        s.elements[i].touch()
      }
    }
  }
  public func undo() {
    guard !readOnly, !interacting else { return }
    while let edit = history.popLast() {
      let previous = edit.reversed(in: scene, shared: shared)
      guard previous != scene else { continue }
      redoStack.append(Edit(prior: scene, result: previous))
      scene = previous
      selected = []
      revision += 1
      return
    }
  }
  public func redo() {
    guard !readOnly, !interacting else { return }
    while let edit = redoStack.popLast() {
      let next = edit.reversed(in: scene, shared: shared)
      guard next != scene else { continue }
      history.append(Edit(prior: scene, result: next))
      scene = next
      selected = []
      revision += 1
      return
    }
  }
  public var clipboard = [Element]()
  public func copy() {
    let ids = scene.expanded(selected)
    clipboard = scene.visible.filter { ids.contains($0.id) }
  }
  public func paste(_ items: [Element]) {
    var ids = Set<String>()
    change { ids = $0.paste(items, offset: CGPoint(x: 20, y: 20)) }
    selected = ids
  }
  public func duplicate() {
    let ids = scene.expanded(selected)
    paste(scene.visible.filter { ids.contains($0.id) })
  }
  public func group(_ create: Bool) {
    let group = Value.string(UUID().uuidString)
    update { e in
      let groups = e.raw["groupIds"]?.items ?? []
      e.raw["groupIds"] = .array(create ? groups + [group] : Array(groups.dropLast()))
    }
  }
  public func order(front: Bool) {
    let ids = selected
    change { scene in
      let move = scene.elements.filter { ids.contains($0.id) }
      scene.elements.removeAll { ids.contains($0.id) }
      scene.elements.insert(contentsOf: move, at: front ? scene.elements.count : 0)
      for i in scene.elements.indices { scene.elements[i].raw.removeValue(forKey: "index") }
    }
  }
  public func insertLabel(_ text: String, at point: CGPoint) {
    var label = Element.label(text, at: point)
    style?.apply(to: &label)
    change { $0.elements.append(label) }
  }
  public func applyStyle(_ preset: DrawingStyle) {
    let ids = scene.expanded(selected)
    change { scene in
      for i in scene.elements.indices {
        var e = scene.elements[i]
        guard ids.contains(e.id), !e.locked, !e.deleted else { continue }
        preset.apply(to: &e)
        if e != scene.elements[i] {
          e.touch()
          scene.elements[i] = e
        }
      }
    }
  }
  public func insertFlow(_ labels: [String]) {
    let x = scene.bounds.isNull ? 50 : scene.bounds.minX
    let y = scene.bounds.isNull ? 120 : scene.bounds.maxY + 60
    change { $0.appendFlow(labels, at: .init(x: x, y: y), style: style) }
    fit()
  }
}
public struct Board: View {
  @Bindable var editor: Editor
  @Environment(\.colorScheme) var scheme
  public init(_ editor: Editor) { self.editor = editor }
  public var body: some View {
    let ed = editor
    GeometryReader { proxy in
      Canvas { context, size in
        context.withCGContext { c in
          c.setFillColor(Ink.color(ed.scene.background, dark: scheme == .dark))
          c.fill(.init(origin: .zero, size: size))
          c.translateBy(x: ed.offset.x, y: ed.offset.y)
          c.scaleBy(x: ed.zoom, y: ed.zoom)
          if ed.grid {
            let rect = c.boundingBoxOfClipPath
            let step = ed.zoom < 0.5 ? 100.0 : 20.0
            c.setFillColor(CGColor(gray: 0.5, alpha: 0.35))
            if step * ed.zoom >= 5 {
              for x in stride(from: floor(rect.minX / step) * step, through: rect.maxX, by: step) {
                for y in stride(from: floor(rect.minY / step) * step, through: rect.maxY, by: step)
                {
                  c.fillEllipse(in: CGRect(x: x, y: y, width: 1.8 / ed.zoom, height: 1.8 / ed.zoom))
                }
              }
            }
          }
          Ink.draw(ed.scene, in: c, dark: scheme == .dark, hiding: ed.textDraft?.id)
          c.setStrokeColor(Ink.color("#8975fa"))
          c.setLineWidth(1.5 / ed.zoom)
          if let m = ed.marquee { c.stroke(m) }
          for e in ed.scene.layout.elements where ed.selected.contains(e.id) {
            let r = e.bounds
            c.stroke(r)
            for x in [r.minX, r.maxX] {
              for y in [r.minY, r.maxY] {
                let h = 4 / ed.zoom
                let p = CGRect(x: x - h, y: y - h, width: 2 * h, height: 2 * h)
                c.setFillColor(Ink.color("#ffffff"))
                c.fill(p)
                c.stroke(p)
              }
            }
          }
        }
      }
      .overlay { Input(editor: ed) }
      .onChange(of: proxy.size, initial: true) { _, s in
        guard s.width > 0, s.height > 0 else { return }
        let old = ed.size
        ed.size = s
        if old == .zero {
          ed.fit()
        } else {
          ed.offset.x += (s.width - old.width) / 2
          ed.offset.y += (s.height - old.height) / 2
        }
      }
      .overlay(alignment: .top) {
        if !ed.editingText {
          tools.frame(maxWidth: max(0, min(530, proxy.size.width - 20))).padding(.top, 12)
        }
      }
      .overlay(alignment: .bottomLeading) { if !ed.editingText { bottom.padding(12) } }
      .overlay(alignment: .topLeading) {
        if ed.properties && !ed.showingPropertiesSheet && !ed.editingText {
          ViewThatFits(in: .vertical) {
            inspector.fixedSize(horizontal: false, vertical: true)
            ScrollView { inspector }
          }
          .frame(width: 238)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
          .overlay(RoundedRectangle(cornerRadius: 20).stroke(.secondary.opacity(0.16)))
          .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
          .padding(.top, 76).padding(.bottom, 78).padding(.leading, 14)
        }
      }
    }
    .onChange(of: StyleLibrary.shared.active, initial: true) { _, active in
      if ed.style != active { ed.style = active }
    }
    .onChange(of: ed.tool) { ed.inspectorOverride = nil }
    .sensoryFeedback(.selection, trigger: ed.inspectorOverride)
    .sheet(isPresented: $editor.showingPropertiesSheet) {
      NavigationStack {
        ScrollView { properties.frame(maxWidth: 320) }.frame(
          maxWidth: .infinity, maxHeight: .infinity
        ).navigationTitle("Properties")
          .toolbar { Button("Done") { ed.showingPropertiesSheet = false } }
      }.presentationDetents([.medium, .large])
    }
    .overlay {
      if let label = ed.textDraft {
        LabelEditor(editor: ed, label: label)
      }
    }
    .sensoryFeedback(.selection, trigger: ed.editingText)
  }
  var tools: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 2) {
        ForEach(Pen.allCases) { pen in
          Button {
            editor.tool = pen
            editor.selected = []
          } label: {
            Image(systemName: pen.symbol).frame(width: 41, height: 40).background(
              editor.tool == pen ? Color.purple.opacity(0.2) : .clear,
              in: RoundedRectangle(cornerRadius: 10))
          }
          .help(NSLocalizedString(pen.rawValue, comment: "").capitalized).accessibilityLabel(
            LocalizedStringKey(pen.rawValue)
          ).accessibilityIdentifier(pen.rawValue)
          .disabled(editor.readOnly && pen != .hand)
        }
      }.padding(5)
    }.fixedSize(horizontal: false, vertical: true).buttonStyle(.plain).background(
      .regularMaterial, in: RoundedRectangle(cornerRadius: 15)
    ).shadow(color: .black.opacity(0.13), radius: 7, y: 2)
      .sensoryFeedback(.selection, trigger: editor.tool)
  }
  var bottom: some View {
    HStack(spacing: 18) {
      Button {
        editor.scale(0.8, around: CGPoint(x: editor.size.width / 2, y: editor.size.height / 2))
      } label: {
        Image(systemName: "minus")
      }
      Button("\(Int(editor.zoom*100))%") { editor.fit() }.monospacedDigit().accessibilityIdentifier(
        "drawing-count-\(editor.scene.visible.count)")
      Button {
        editor.scale(1.25, around: CGPoint(x: editor.size.width / 2, y: editor.size.height / 2))
      } label: {
        Image(systemName: "plus")
      }
      Button {
        editor.undo()
      } label: {
        Image(systemName: "arrow.uturn.backward")
      }.keyboardShortcut("z").disabled(!editor.canUndo)
      Button {
        editor.redo()
      } label: {
        Image(systemName: "arrow.uturn.forward")
      }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!editor.canRedo)
      Button {
        editor.properties.toggle()
      } label: {
        Image(systemName: "slider.horizontal.3").accessibilityLabel("Properties")
      }
    }.buttonStyle(.plain).padding(14).background(.regularMaterial, in: Capsule())
  }
  private var inspector: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Properties").font(.headline)
        Spacer()
        Button {
          editor.properties = false
        } label: {
          Image(systemName: "sidebar.left").frame(width: 32, height: 32)
        }.buttonStyle(.plain).accessibilityLabel("Hide Properties")
      }.padding(.horizontal, 16).padding(.top, 10)
      properties
    }
  }
  var properties: some View {
    VStack(alignment: .leading, spacing: 9) {
      ForEach(["Stroke", "Fill"], id: \.self) { name in
        Text(LocalizedStringKey(name)).font(.caption).foregroundStyle(.secondary)
        HStack(spacing: 0) {
          ForEach(
            name == "Stroke"
              ? ["#202432", "#2368cc", "#eb6257", "#188274", "#8f59bc"]
              : ["transparent", "#a5d8ff", "#ffc9c9", "#b2f2bb", "#e5dbff"], id: \.self
          ) { hex in
            Button {
              if name == "Stroke" { editor.color = hex } else { editor.fill = hex }
              editor.update {
                $0.raw[name == "Stroke" ? "strokeColor" : "backgroundColor"] = .string(hex)
              }
            } label: {
              Circle().fill(Color(cgColor: Ink.color(hex))).overlay(
                Circle().stroke(.secondary.opacity(0.4))
              ).frame(width: 26, height: 26)
                .overlay {
                  if hex == "transparent" {
                    Image(systemName: "line.diagonal").foregroundStyle(.secondary)
                  }
                  if hex == (name == "Stroke" ? editor.color : editor.fill) {
                    Circle().stroke(.tint, lineWidth: 2).frame(width: 33, height: 33)
                  }
                }.frame(maxWidth: .infinity, minHeight: 38).contentShape(Rectangle())
            }
          }
        }.buttonStyle(.plain)
      }
      HStack {
        ForEach([1, 2, 3, 6], id: \.self) { n in
          Button {
            editor.width = Double(n)
            editor.update { $0.raw["strokeWidth"] = .number(Double(n)) }
          } label: {
            Capsule().frame(width: 26, height: CGFloat(n))
              .frame(maxWidth: .infinity, minHeight: 34)
              .background(
                editor.width == Double(n) ? Color.indigo.opacity(0.16) : .clear,
                in: RoundedRectangle(cornerRadius: 9)
              )
              .contentShape(Rectangle())
          }.accessibilityLabel("\(n) pt")
        }
      }.buttonStyle(.plain)
      Divider()
      Toggle("Snap to grid", isOn: $editor.grid)
      if !editor.selected.isEmpty {
        Menu("Style") {
          ForEach(StyleLibrary.shared.styles) { preset in
            Button(preset.name) { editor.applyStyle(preset) }
          }
          Divider()
          ForEach(["solid", "dashed", "dotted"], id: \.self) { style in
            Button(LocalizedStringKey(style.capitalized)) {
              editor.update { $0.raw["strokeStyle"] = .string(style) }
            }
          }
          Divider()
          ForEach(["solid", "hachure", "cross-hatch"], id: \.self) { style in
            Button(LocalizedStringKey(style.capitalized + " fill")) {
              editor.update { $0.raw["fillStyle"] = .string(style) }
            }
          }
          Divider()
          ForEach([0, 1, 2], id: \.self) { v in
            Button(String(localized: "Roughness") + " " + String(v)) {
              editor.update { $0.raw["roughness"] = .number(Double(v)) }
            }
          }
          ForEach([25, 50, 75, 100], id: \.self) { v in
            Button(String(localized: "Opacity") + " " + String(v) + "%") {
              editor.update { $0.raw["opacity"] = .number(Double(v)) }
            }
          }
        }
        Menu("Arrange") {
          Button("Group") { editor.group(true) }.disabled(editor.selected.count < 2)
          Button("Ungroup") { editor.group(false) }
          Button("Bring to Front") { editor.order(front: true) }
          Button("Send to Back") { editor.order(front: false) }
          Button("Lock") {
            editor.update { $0.raw["locked"] = .flag(true) }
            editor.selected = []
          }
        }
      }
      if editor.scene.visible.contains(where: { $0.locked }) {
        Button("Unlock All") {
          editor.change { s in
            for i in s.elements.indices where s.elements[i].locked {
              s.elements[i].raw["locked"] = .flag(false)
              s.elements[i].touch()
            }
          }
        }
      }
      if !editor.selected.isEmpty {
        HStack {
          Button {
            editor.duplicate()
          } label: {
            Image(systemName: "plus.square.on.square")
          }.keyboardShortcut("d")
          Button {
            editor.update { e in e.raw["angle"] = .number(e.n("angle") + .pi / 12) }
          } label: {
            Image(systemName: "rotate.right")
          }
          Button(role: .destructive) {
            editor.update { $0.raw["isDeleted"] = .flag(true) }
            editor.selected = []
          } label: {
            Image(systemName: "trash")
          }.keyboardShortcut(.delete, modifiers: [])
        }
      }
    }.padding()
      .sensoryFeedback(.selection, trigger: editor.width)
      .sensoryFeedback(.selection, trigger: editor.color)
      .sensoryFeedback(.selection, trigger: editor.fill)
  }
}
