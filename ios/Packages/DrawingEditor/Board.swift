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
  private(set) var lastDiagram = Set<String>()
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
  public var shared: Bool
  public var committedScene: DrawingCore.Scene { before ?? scene }
  var resizing = false
  private var textHandle: TextHandle?
  fileprivate var rotatingText: Bool { textHandle == .rotation }
  private var pointerStart = CGPoint.zero
  private var bindingTargets: [Int?] = [nil, nil]
  var bindingHighlights: Set<Int> {
    Set(bindingTargets.compactMap { $0 })
  }
  private var endpoint: (index: Int, end: Int)?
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
  fileprivate func scenePoint(_ p: CGPoint) -> CGPoint {
    CGPoint(x: (p.x - offset.x) / zoom, y: (p.y - offset.y) / zoom)
  }

  public func position(_ p: CGPoint) -> CGPoint {
    let point = scenePoint(p)
    guard grid, tool != .freedraw, tool != .hand, tool != .eraser else { return point }
    return CGPoint(x: (point.x / 20).rounded() * 20, y: (point.y / 20).rounded() * 20)
  }

  func hit(_ p: CGPoint, touch: Bool = false) -> Element? {
    scene.layout.elements.last { e in
      guard !e.locked else { return false }
      guard e.kind == "line" || e.kind == "arrow" else {
        return e.hitBoxContains(p, zoom: zoom)
      }
      let radius = (touch ? 12.0 : 6.0) / zoom + e.n("strokeWidth", 2) / 2
      let local = p.applying(e.transform.inverted())
      let path = Ink.outline(e, rough: false)
      if e.kind == "line", e.s("backgroundColor") != "transparent", path.contains(local) { return true }
      return path.copy(strokingWithWidth: 2 * radius, lineCap: .round, lineJoin: .round,
        miterLimit: 1).contains(local)
    }
  }
  public func begin(_ input: Sample, clickCount: Int = 1) {
    guard !interacting else { return }
    if readOnly { tool = .hand }
    let location = scenePoint(input.point)
    pointerStart = location
    bindingTargets = [nil, nil]
    start = position(input.point)
    endpoint = nil
    if tool == .select, input.modifiers == 0 {
      var distance = (input.source == .touch ? 22.0 : 12.0) / zoom
      for i in scene.elements.indices.reversed() where selected.contains(scene.elements[i].id) && !scene.elements[i].deleted {
        for (end, p) in scene.elements[i].endpoints.enumerated() {
          let d = hypot(location.x - p.x, location.y - p.y)
          if d < distance {
            endpoint = (i, end)
            distance = d
          }
        }
      }
      if endpoint != nil {
        before = scene
        pan = offset
        return
      }
    }
    if tool == .select && clickCount == 2 && input.modifiers == 0 {
      editText(at: location)
      return
    }
    pan = offset
    before = scene
    resizing = false
    if tool == .text {
      // Delay focus until release so the same gesture can draw a fixed-width box.
      selected = []
      return
    }
    if tool == .select {
      if selected.count == 1,
        let label = scene.visible.first(where: { selected.contains($0.id) }),
        label.standaloneText, !label.locked,
        let handle = label.textHandle(at: location, zoom: zoom, touch: input.source == .touch),
        input.modifiers == 0 || handle == .rotation
      {
        textHandle = handle
        return
      }
      if let target = scene.layout.elements.first(where: {
        selected.contains($0.id) && !(selected.count == 1 && $0.standaloneText)
          && hypot(location.x - $0.bounds.maxX, location.y - $0.bounds.maxY) < 12 / zoom
      }), target.points.isEmpty {
        resizing = true
        return
      }
      if let e = hit(location, touch: input.source == .touch) {
        let id = e.s("containerId").isEmpty ? e.id : e.s("containerId")
        if input.modifiers != 0 {
          if !selected.insert(id).inserted { selected.remove(id) }
        } else if !selected.contains(id) {
          selected = scene.expanded([id])
        }
      } else {
        selected = []
        start = location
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
    cursor = scenePoint(input.point)
    guard let before else { return }
    let pt = marquee == nil || tool == .text ? position(input.point) : scenePoint(input.point)
    let pointer = scenePoint(input.point)
    let tolerance = (input.source == .touch ? 22.0 : 12.0) / zoom
    let d = CGPoint(x: pt.x - start.x, y: pt.y - start.y)
    let box = CGRect(x: start.x, y: start.y, width: d.x, height: d.y).standardized
    switch tool {
    case .hand:
      offset = CGPoint(x: input.point.x - start.x * zoom, y: input.point.y - start.y * zoom)
    case .select:
      if let endpoint {
        scene = before
        bindingTargets[endpoint.end] = nil
        if pointer != pointerStart {
          let target = before.connectorTarget(near: pointer, tolerance: tolerance)
          bindingTargets[endpoint.end] = target
          scene.elements[endpoint.index].moveEndpoint(endpoint.end, to: target == nil ? pt : pointer)
        }
      } else if let textHandle {
        scene = before
        if textHandle == .rotation {
          let grab = pointerStart
          scene.resize(selected) { $0.rotateText(from: grab, to: pointer, snap: input.modifiers != 0) }
        } else if d != .zero {
          scene.resize(selected) { textHandle.resize(&$0, by: d) }
        }
      } else if marquee != nil {
        marquee = box
        selected = Set(
          scene.layout.elements.filter { box.contains($0.bounds) && !$0.locked }.map(\.id))
      } else if resizing {
        scene = before
        if d != .zero { scene.resize(selected, by: d) }
      } else {
        scene = before
        if d != .zero { scene.move(selected, by: d) }
      }
    case .eraser:
      if let e = hit(pt), let i = scene.elements.firstIndex(where: { $0.id == e.id }) {
        scene.elements[i].raw["isDeleted"] = .flag(true)
        scene.elements[i].touch()
      }
    case .text:
      let font = Double(style?.fontSize ?? 20)
      marquee = box.width >= max(font, 8 / zoom)
        ? CGRect(x: box.minX, y: start.y, width: box.width, height: font * 1.25) : nil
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
        let from = before.connectorTarget(near: pointerStart, tolerance: tolerance)
        let to = before.connectorTarget(near: pointer, tolerance: tolerance)
        bindingTargets = [from, to]
        e.origin = from == nil ? start : pointerStart
        let end = to == nil ? pt : pointer
        e.points = [.zero, CGPoint(x: end.x - e.origin.x, y: end.y - e.origin.y)]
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
    defer {
      endpoint = nil
      textHandle = nil
      bindingTargets = [nil, nil]
    }
    let textBox = marquee
    marquee = nil
    if cancel {
      scene = previous
      offset = pan
      return
    }
    if tool == .text {
      if let textBox {
        editText(in: textBox)
      } else {
        editText(at: start)
      }
      return
    }
    if let endpoint, scene != previous {
      scene.bindEndpoint(at: endpoint.index, end: endpoint.end, to: bindingTargets[endpoint.end])
    }
    if scene.elements.count > previous.elements.count, let last = scene.elements.last,
      tool != .freedraw
    {
      if last.bounds.width + last.bounds.height < 3 {
        scene = previous
        return
      }
      if tool == .line || tool == .arrow {
        for end in 0...1 {
          scene.bindEndpoint(at: scene.elements.count - 1, end: end, to: bindingTargets[end])
        }
      }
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
    label.setContent(text)
    change { $0.elements.append(label) }
  }
  public func applyStyle(_ preset: DrawingStyle) {
    let ids = scene.expanded(selected)
    change { scene in
      for i in scene.elements.indices {
        var e = scene.elements[i]
        guard ids.contains(e.id), !e.locked, !e.deleted else { continue }
        preset.apply(to: &e)
        if e.standaloneText { e.setContent(e.s("originalText", e.s("text"))) }
        if e != scene.elements[i] {
          e.touch()
          scene.elements[i] = e
        }
      }
    }
  }
  public func insertFlow(_ labels: [String]) {
    guard !readOnly, !interacting, !labels.isEmpty else { return }
    let bounds = scene.bounds
    let x = bounds.isNull ? 50 : bounds.minX
    let y = bounds.isNull ? 120 : bounds.maxY + 60
    let start = scene.elements.count
    change { $0.appendFlow(labels, at: .init(x: x, y: y), style: style) }
    // Keep the new flow selected for follow-up edits, including its connectors.
    selected = Set(scene.elements[start...].map(\.id))
    lastDiagram = selected
    tool = .select
    fit()
  }
}
public struct Board: View {
  @Bindable var editor: Editor
  var insertImage: (() -> Void)?
  @State private var imageTaps = 0
  @Environment(\.colorScheme) var scheme
  public init(_ editor: Editor, insertImage: (() -> Void)? = nil) {
    self.editor = editor
    self.insertImage = insertImage
  }
  private func highlight(_ target: Element, in context: CGContext, zoom: CGFloat) {
    context.saveGState()
    defer { context.restoreGState() }
    context.concatenate(target.transform)
    let path = Ink.outline(target, rough: false)
    // Merge the stroke with the interior so only the outer contour is highlighted.
    let width = 10 / min(zoom, 1)
    let padding = 4 + width / 2
    let border = path.copy(
      strokingWithWidth: 2 * padding, lineCap: .round, lineJoin: .round, miterLimit: 1)
    context.addPath(path.union(border))
    context.setStrokeColor(
      CGColor(gray: scheme == .dark ? 1 : 0, alpha: scheme == .dark ? 0.16 : 0.08))
    context.setLineWidth(width)
    context.strokePath()
  }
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
          for index in ed.bindingHighlights where ed.scene.elements.indices.contains(index) {
            highlight(ed.scene.elements[index], in: c, zoom: ed.zoom)
          }
          c.setStrokeColor(Ink.color("#8975fa"))
          c.setLineWidth(1.5 / ed.zoom)
          if let m = ed.marquee { c.stroke(m) }
          for e in ed.scene.layout.elements where ed.selected.contains(e.id) {
            if e.standaloneText, ed.selected.count == 1 {
              c.saveGState()
              c.concatenate(e.transform)
              let box = e.textSelectionBox(zoom: ed.zoom)
              c.stroke(box)
              c.setFillColor(Ink.color("#ffffff"))
              for handle in TextHandle.allCases {
                let p = handle.point(in: box, zoom: ed.zoom)
                let r = 4 / ed.zoom
                let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
                if handle.side || handle == .rotation {
                  c.fillEllipse(in: rect)
                  c.strokeEllipse(in: rect)
                } else {
                  c.fill(rect)
                  c.stroke(rect)
                }
              }
              c.restoreGState()
              continue
            }
            let endpoints = e.endpoints
            if !endpoints.isEmpty {
              let h = 5.5 / ed.zoom
              for p in endpoints {
                let handle = CGRect(x: p.x - h, y: p.y - h, width: 2 * h, height: 2 * h)
                c.setFillColor(Ink.color("#ffffff"))
                c.fillEllipse(in: handle)
                c.strokeEllipse(in: handle)
              }
              continue
            }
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
      #if os(macOS)
        .onContinuousHover { phase in
          if ed.shared, case .active(let point) = phase { ed.cursor = ed.scenePoint(point) }
        }
      #endif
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
          tools.frame(maxWidth: max(0, proxy.size.width - 20)).padding(.top, 12)
        }
      }
      .overlay(alignment: .bottomLeading) { if !ed.editingText { bottom.padding(12) } }
      .overlay(alignment: .topLeading) {
        if ed.properties && !ed.showingPropertiesSheet && !ed.editingText {
          inspector.frame(width: min(252, max(0, proxy.size.width - 28)))
            .background {
              RoundedRectangle(cornerRadius: 22)
                .fill(.background)
                .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
            }
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.09)))
            .padding(.top, 76).padding(.bottom, 78).padding(.leading, 14)
        }
      }
    }
    .onChange(of: StyleLibrary.shared.active, initial: true) { _, active in
      if ed.style != active { ed.style = active }
    }
    .onChange(of: ed.tool) { ed.inspectorOverride = nil }
    .sensoryFeedback(.selection, trigger: ed.inspectorOverride)
    .sensoryFeedback(.selection, trigger: ed.rotatingText) { _, active in active }
    .sensoryFeedback(.selection, trigger: ed.bindingHighlights) { old, new in
      !new.isSubset(of: old)
    }
    .sheet(isPresented: $editor.showingPropertiesSheet) {
      NavigationStack {
        ScrollView { PropertyControls(editor: ed).frame(maxWidth: 320) }.frame(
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
  private var toolStrip: some View {
    HStack(spacing: 2) {
      ForEach(Pen.allCases) { pen in
        Button {
          editor.tool = pen
          editor.selected = []
        } label: {
          Image(systemName: pen.symbol).frame(width: 41, height: 40).background(
            editor.tool == pen ? Color.purple.opacity(0.2) : .clear,
            in: RoundedRectangle(cornerRadius: 10)
          ).contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .help(NSLocalizedString(pen.rawValue, comment: "").capitalized).accessibilityLabel(
          LocalizedStringKey(pen.rawValue)
        ).accessibilityIdentifier(pen.rawValue)
        .disabled(editor.readOnly && pen != .hand)
        if pen == .text, let insertImage {
          Button {
            imageTaps += 1
            insertImage()
          } label: {
            Image(systemName: "photo").frame(width: 41, height: 40)
              .contentShape(RoundedRectangle(cornerRadius: 10))
          }
          .help(NSLocalizedString("Insert Image", comment: "")).accessibilityLabel(
            LocalizedStringKey("Insert Image")
          ).accessibilityIdentifier("insert-image")
          .disabled(editor.readOnly)
        }
      }
    }.padding(5)
  }
  var tools: some View {
    ViewThatFits(in: .horizontal) {
      toolStrip
      ScrollView(.horizontal, showsIndicators: false) {
        toolStrip
      }.clipShape(RoundedRectangle(cornerRadius: 15))
    }.fixedSize(horizontal: false, vertical: true).buttonStyle(.plain).background(
      .regularMaterial, in: RoundedRectangle(cornerRadius: 15)
    ).shadow(color: .black.opacity(0.13), radius: 7, y: 2)
      .sensoryFeedback(.selection, trigger: editor.tool)
      .sensoryFeedback(.selection, trigger: imageTaps)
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
      HStack(spacing: 9) {
        Image(systemName: "slider.horizontal.3").foregroundStyle(.tint)
          .accessibilityHidden(true)
        Text("Properties").font(.headline)
        Spacer(minLength: 0)
        Button {
          editor.properties = false
        } label: {
          Image(systemName: "sidebar.left").foregroundStyle(.secondary)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Hide Properties")
      }.padding(.leading, 17).padding(.trailing, 4).padding(.vertical, 4)
      Divider()
      ViewThatFits(in: .vertical) {
        PropertyControls(editor: editor).fixedSize(horizontal: false, vertical: true)
        ScrollView { PropertyControls(editor: editor) }
          .clipShape(RoundedRectangle(cornerRadius: 22))
      }
    }
  }
}
