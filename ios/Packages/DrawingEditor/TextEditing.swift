import CoreText
import DrawingCore
import DrawingRenderer
import SwiftUI

extension Editor {
  /// Use the same order for the agent's context and its replacements. Resolve each
  /// text element once, even when both the shape and its text are selected.
  private var selectedLabelElements: [Element] {
    guard !selected.isEmpty, !interacting, !scene.protectedFile else { return [] }
    let items = scene.layout.elements
    let labels = items.filter {
      guard $0.kind == "text" else { return false }
      let parent = $0.s("containerId")
      return selected.contains($0.id) || (!parent.isEmpty && selected.contains(parent))
    }
    return labels.sorted {
      let a = $0.bounds, b = $1.bounds
      return a.midX == b.midX ? a.midY < b.midY : a.midX < b.midX
    }
  }

  /// The kind of each selected element, such as rectangle or text, for the agent's context.
  /// Labels inside a selected shape count as part of that shape.
  public var selectedKinds: [String] {
    guard !interacting, !scene.protectedFile else { return [] }
    return scene.visible.filter {
      selected.contains($0.id) && !selected.contains($0.s("containerId"))
    }.map(\.kind)
  }

  public var selectedLabels: [String] {
    selectedLabelElements.prefix(12).map { String($0.s("originalText", $0.s("text")).prefix(40)) }
  }

  public func renameSelectedLabels(_ values: [String]) throws {
    guard !readOnly, !interacting, !scene.protectedFile else { throw DrawingError.changed }
    let labels = selectedLabelElements
    let unlocked = Set(scene.elements.lazy.filter { !$0.locked && !$0.deleted }.map(\.id))
    guard (1...12).contains(values.count), labels.count == values.count,
      values.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 40 }),
      labels.allSatisfy({ label in
        let parent = label.s("containerId")
        return !label.locked && (parent.isEmpty || unlocked.contains(parent))
      })
    else { throw LabelSelectionError() }

    let replacements = Dictionary(uniqueKeysWithValues: zip(labels.map(\.id), values))
    change { scene in
      for i in scene.elements.indices {
        let label = scene.elements[i]
        guard let value = replacements[label.id],
          value != label.s("originalText", label.s("text"))
        else { continue }
        scene.elements[i].setContent(value)
        scene.elements[i].touch()
      }
    }
  }

  private struct LabelSelectionError: LocalizedError {
    var errorDescription: String? {
      String(localized: "Select one unlocked label for each replacement.")
    }
  }

  func editSelection() {
    let roots = scene.layout.elements.filter {
      selected.contains($0.id) && !selected.contains($0.s("containerId"))
    }
    guard roots.count == 1 else { return }
    editText(target: roots[0], at: roots[0].origin)
  }

  func editText(at point: CGPoint) {
    let target = scene.layout.elements.last {
      $0.bounds.insetBy(dx: -5 / zoom, dy: -5 / zoom).contains(point)
    }
    editText(target: target, at: point)
  }

  func editText(in box: CGRect) {
    editText(target: nil, at: box.origin, width: box.width)
  }

  func setAutoWidth(_ enabled: Bool) {
    let ids = selected
    change { scene in
      scene.resize(ids) { label in
        guard label.standaloneText else { return }
        label.raw["autoResize"] = .flag(enabled)
        label.setContent(label.s("originalText", label.s("text")))
      }
    }
  }

  private func editText(target: Element?, at point: CGPoint, width: Double? = nil) {
    guard !readOnly, !interacting, target?.locked != true else { return }
    let items = scene.layout.elements
    var label: Element?
    var container: Element?
    if let target, target.kind == "text" {
      label = target
      container = items.first { $0.id == target.s("containerId") }
    } else if let target, ["rectangle", "diamond", "ellipse", "arrow"].contains(target.kind) {
      container = target
      let linked = target.raw["boundElements"]?.items.first {
        $0.fields["type"]?.text == "text"
      }?.fields["id"]?.text
      label = items.first {
        $0.kind == "text" && ($0.s("containerId") == target.id || $0.id == linked)
      }
      // Some imported drawings use independent text centered over a shape.
      // Keep that text independent when renaming it from the surrounding shape.
      if label == nil, target.kind != "arrow" {
        label = items.last {
          $0.kind == "text" && $0.s("containerId").isEmpty
            && abs($0.bounds.midX - target.bounds.midX) < 1
            && abs($0.bounds.midY - target.bounds.midY) < 1
        }
        if label != nil { container = nil }
      }
    } else if target != nil && tool != .text {
      return
    }
    guard container?.locked != true, label?.locked != true else { return }
    var draft = label ?? Element.label("", at: point)
    if label == nil {
      style?.apply(to: &draft)
      if style == nil { draft.raw["strokeColor"] = .string(color) }
      if let container {
        draft.raw["containerId"] = .string(container.id)
        draft.raw["textAlign"] = .string("center")
        draft.raw["frameId"] = container.raw["frameId"]
        draft.raw["groupIds"] = container.raw["groupIds"]
        let box = container.localBounds
        var center = CGPoint(x: box.midX, y: box.midY).applying(container.transform)
        if container.kind == "arrow" {
          center = container.arrowLabelCenter ?? center
        } else {
          draft.raw["angle"] = container.raw["angle"]
        }
        draft.origin = CGPoint(
          x: center.x - draft.localBounds.midX, y: center.y - draft.localBounds.midY)
      } else {
        draft.raw["verticalAlign"] = .string("top")
        draft.raw["height"] = .number(draft.n("fontSize", 20) * draft.n("lineHeight", 1.25))
        if let width {
          draft.raw["width"] = .number(width)
          draft.raw["autoResize"] = .flag(false)
        }
      }
    }
    selected = []
    tool = .select
    text = draft.s("originalText", draft.s("text"))
    textDraft = draft
  }

  public func finishText(cancel: Bool = false) {
    guard var label = textDraft else { return }
    textDraft = nil
    guard !cancel, !readOnly else { return }
    let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let containerID = label.s("containerId")
    let index = scene.elements.firstIndex { $0.id == label.id }
    let parent = scene.elements.firstIndex { $0.id == containerID }
    if let index, scene.elements[index].locked || scene.elements[index].deleted { return }
    if let parent, scene.elements[parent].locked || scene.elements[parent].deleted { return }
    guard index != nil || !empty else { return }
    if !empty && label.standaloneText { selected = [label.id] }
    guard text != label.s("originalText", label.s("text")) else { return }
    if index != nil, label.standaloneText, !empty, !label.localBounds.isEmpty {
      change { scene in
        scene.resize([label.id]) { $0.setContent(text) }
      }
      return
    }

    if empty {
      label.raw["isDeleted"] = .flag(true)
    } else {
      label.setContent(text)
    }
    label.touch()
    change { scene in
      if let index {
        scene.elements[index] = label
      } else {
        scene.elements.append(label)
      }
      if let parent, empty || index == nil {
        if empty {
          let links = scene.elements[parent].raw["boundElements"]?.items ?? []
          scene.elements[parent].raw["boundElements"] = .array(
            links.filter { $0.fields["id"]?.text != label.id })
        } else {
          scene.elements[parent].bind(to: label.id, type: "text")
        }
        scene.elements[parent].touch()
      }
    }
  }
}

extension Element {
  // Core Text reports UTF-16 offsets. Keep hard breaks (including empty lines)
  // separate so soft breaks can be discarded on the next resize or edit.
  private func displayLines(_ value: String, font: CTFont) -> [String] {
    let paragraphs = value.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    guard raw["autoResize"] == .flag(false) else { return paragraphs }
    let width = max(1, n("width"))
    return paragraphs.flatMap { paragraph -> [String] in
      guard !paragraph.isEmpty else { return [""] }
      let string = paragraph as NSString
      let typesetter = CTTypesetterCreateWithAttributedString(NSAttributedString(
        string: paragraph, attributes: [.init(kCTFontAttributeName as String): font]))
      var lines = [String]()
      var start = 0
      while start < string.length {
        let count = CTTypesetterSuggestLineBreak(typesetter, start, width)
        let last = start + max(1, count) - 1
        let end = NSMaxRange(string.rangeOfComposedCharacterSequence(at: last))
        var line = string.substring(with: NSRange(location: start, length: end - start))
        if end < string.length {
          while line.last == " " { line.removeLast() }
        }
        lines.append(line)
        start = end
      }
      return lines
    }
  }

  mutating func setContent(_ value: String) {
    let size = max(1, n("fontSize", 20))
    _ = Ink.registerFonts
    let font = CTFontCreateWithName(Ink.family(self) as CFString, size, nil)
    let lines = displayLines(value, font: font)
    let height = size * n("lineHeight", 1.25) * Double(lines.count)
    if s("verticalAlign") == "middle" { origin.y += (n("height") - height) / 2 }
    if s("verticalAlign") == "bottom" { origin.y += n("height") - height }
    if raw["autoResize"] != .flag(false) {
      let width = max(
        1,
        lines.map { line in
          let attributed = NSAttributedString(
            string: line, attributes: [.init(kCTFontAttributeName as String): font])
          return ceil(
            CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil))
        }.max() ?? 0)
      if s("textAlign") == "center" { origin.x += (n("width") - width) / 2 }
      if s("textAlign") == "right" { origin.x += n("width") - width }
      raw["width"] = .number(width)
    }
    raw["height"] = .number(height)
    raw["text"] = .string(lines.joined(separator: "\n"))
    raw["originalText"] = .string(value)
  }
}

struct LabelEditor: View {
  @Bindable var editor: Editor
  let label: Element
  @FocusState private var focused: Bool
  @State private var selection: TextSelection?
  @Environment(\.colorScheme) private var scheme

  private var preview: Element {
    var draft = label
    draft.setContent(editor.text)
    return draft
  }

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let fixed = label.raw["autoResize"] == .flag(false)
      let available = max(1, size.width - 44)
      let draft = preview
      let pointSize = max(1, label.n("fontSize", 20))
      let fit = available / max(1, draft.n("width"))
      let font = max(12, min(72, pointSize * (fixed ? min(editor.zoom, fit) : editor.zoom)))
      let scale = font / pointSize
      let alignment: TextAlignment =
        label.s("textAlign") == "center"
        ? .center
        : label.s("textAlign") == "right" ? .trailing : .leading
      // The native text view adds 5 points of line padding inside each edge.
      let contentWidth = min(available, max(fixed ? font : 220, draft.n("width") * scale))
      let width = contentWidth + 20
      let height = min(max(44, size.height - 90), max(48, draft.n("height") * scale * 1.12 + 28))
      let shift = (width - label.n("width") * editor.zoom) / 2 - 10
      let x =
        editor.offset.x + label.bounds.midX * editor.zoom
        + (alignment == .center ? 0 : alignment == .leading ? shift : -shift)
      let y = editor.offset.y + (label.s("verticalAlign") == "top"
        ? label.bounds.minY * editor.zoom + height / 2 - 13 : label.bounds.midY * editor.zoom)
      Color.clear.contentShape(Rectangle()).onTapGesture { editor.finishText() }
      TextEditor(text: $editor.text, selection: $selection)
        .accessibilityLabel("Label")
        .font(.custom(Ink.family(label), fixedSize: font))
        .foregroundStyle(
          Color(cgColor: Ink.color(label.s("strokeColor", "#222222"), dark: scheme == .dark))
        )
        .multilineTextAlignment(alignment)
        .scrollContentBackground(.hidden)
        .padding(5)
        .frame(width: width, height: height)
        .background(
          Color(cgColor: Ink.color(editor.scene.background, dark: scheme == .dark)),
          in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 1.5))
        .position(
          x: min(size.width - width / 2 - 8, max(width / 2 + 8, x)),
          y: min(size.height - height / 2 - 8, max(height / 2 + 68, y))
        )
        .focused($focused)
        .task {
          _ = Ink.registerFonts
          focused = true
          await Task.yield()
          selection = TextSelection(range: editor.text.startIndex..<editor.text.endIndex)
        }
      HStack(spacing: 16) {
        Button("Cancel") { editor.finishText(cancel: true) }
        Button("Done") { editor.finishText() }
          .accessibilityIdentifier("finish-label")
          .keyboardShortcut(.return, modifiers: .command)
          .buttonStyle(.borderedProminent)
      }
      .padding(10).background(.regularMaterial, in: Capsule())
      .frame(maxWidth: .infinity).padding(.top, 8)
    }
    #if os(macOS)
      .onExitCommand { editor.finishText() }
    #endif
  }
}
