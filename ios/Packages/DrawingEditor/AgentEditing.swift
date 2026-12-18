import CoreGraphics
import DrawingCore
import Foundation
import ImageIO

/// Edits the agent makes outside of flowcharts: single elements, style changes and images.
extension Editor {
  public struct AgentEditError: LocalizedError {
    public let errorDescription: String?
    static let selection = AgentEditError(
      errorDescription: String(localized: "Select the elements to change and try again."))
    static let image = AgentEditError(
      errorDescription: String(localized: "This image could not be added to the drawing."))
  }

  /// Where the agent puts something new: below the drawing, or near the top left when empty.
  private var nextSlot: CGPoint {
    let bounds = scene.bounds
    return bounds.isNull ? CGPoint(x: 50, y: 120) : CGPoint(x: bounds.minX, y: bounds.maxY + 60)
  }

  /// Keeps what the agent added selected so a follow-up request can change it.
  private func reveal(_ ids: [String]) {
    selected = Set(ids)
    tool = .select
    fit()
  }

  /// Adds plain text, a shape with an optional label, or a line, and selects it.
  @discardableResult
  public func insertElement(_ input: NewElement) throws -> [String] {
    guard !readOnly, !interacting, !scene.protectedFile else { throw DrawingError.changed }
    let spec = try input.validated()
    let origin = nextSlot
    var added = [Element]()

    func styleText(_ label: inout Element, color: String?) {
      style?.apply(to: &label)
      if style == nil { label.raw["strokeColor"] = .string(self.color) }
      if let color { label.raw["strokeColor"] = .string(color) }
      if let family = spec.fontFamily {
        label.setStyleValue("flowcyFont", nil)
        label.raw["fontFamily"] = .number(Double(family))
      }
      if let size = spec.fontSize { label.raw["fontSize"] = .number(Double(size)) }
    }

    switch spec.kind {
    case .text:
      var label = Element.label("", at: origin)
      styleText(&label, color: spec.strokeColor)
      label.setContent(spec.text ?? "")
      added.append(label)
    case .line, .arrow:
      let width = spec.width ?? 200
      let height = spec.height ?? 0
      var line = Element(kind: spec.kind.rawValue, at: origin, color: color)
      style?.apply(to: &line)
      if style == nil { line.raw["strokeWidth"] = .number(self.width) }
      line.points = [.zero, CGPoint(x: width == 0 && height == 0 ? 200 : width, y: height)]
      apply(spec, to: &line)
      added.append(line)
    case .rectangle, .ellipse, .circle, .diamond:
      let kind = spec.kind == .circle ? "ellipse" : spec.kind.rawValue
      let defaults: CGSize =
        switch spec.kind {
        case .circle: CGSize(width: 140, height: 140)
        case .diamond: CGSize(width: 180, height: 140)
        case .ellipse: CGSize(width: 180, height: 120)
        default: CGSize(width: 200, height: 100)
        }
      var width = spec.width ?? defaults.width
      var height = spec.height ?? defaults.height
      if spec.kind == .circle {
        let side = spec.width ?? spec.height ?? defaults.width
        (width, height) = (side, side)
      }
      var box = Element(
        kind: kind, at: origin, size: CGSize(width: width, height: height), color: color,
        fill: fill)
      style?.apply(to: &box)
      if style == nil { box.raw["strokeWidth"] = .number(self.width) }
      apply(spec, to: &box)
      if let background = spec.backgroundColor, background != "transparent" {
        box.raw["fillStyle"] = .string("solid")
      }
      added.append(box)
      if let text = spec.text {
        var label = Element.label("", at: origin, width: width - 12)
        label.raw["containerId"] = .string(box.id)
        styleText(&label, color: nil)
        label.setContent(text)
        let frame = box.bounds
        label.origin = CGPoint(
          x: frame.midX - label.n("width") / 2, y: frame.midY - label.n("height") / 2)
        box.bind(to: label.id, type: "text")
        added[0] = box
        added.append(label)
      }
    }
    change { $0.elements += added }
    reveal(added.map(\.id))
    return added.map(\.id)
  }

  private func apply(_ spec: NewElement, to e: inout Element) {
    if let value = spec.strokeColor { e.raw["strokeColor"] = .string(value) }
    if let value = spec.backgroundColor { e.raw["backgroundColor"] = .string(value) }
    if let value = spec.strokeWidth { e.raw["strokeWidth"] = .number(Double(value)) }
    if let value = spec.strokeStyle { e.raw["strokeStyle"] = .string(value) }
  }

  /// Changes colors, lines, fonts or size of the selection and the labels inside it.
  /// Returns how many elements changed.
  @discardableResult
  public func changeSelection(_ input: ElementChanges) throws -> Int {
    guard !readOnly, !interacting, !scene.protectedFile else { throw DrawingError.changed }
    let changes = try input.validated()
    let ids = scene.expanded(selected)
    let targets = scene.elements.filter { ids.contains($0.id) && !$0.locked && !$0.deleted }
    guard !targets.isEmpty else { throw AgentEditError.selection }
    var count = 0
    change { scene in
      var resizedContainers = [String: CGRect]()
      for i in scene.elements.indices where ids.contains(scene.elements[i].id) {
        var e = scene.elements[i]
        guard !e.locked, !e.deleted, e.kind != "text" else { continue }
        let beforeBounds = e.bounds
        Self.apply(changes, to: &e)
        guard e != scene.elements[i] else { continue }
        e.touch()
        scene.elements[i] = e
        if e.bounds != beforeBounds { resizedContainers[e.id] = e.bounds }
        count += 1
      }
      for i in scene.elements.indices where ids.contains(scene.elements[i].id) {
        var e = scene.elements[i]
        guard !e.locked, !e.deleted, e.kind == "text" else { continue }
        Self.apply(changes, to: &e, containerFrame: resizedContainers[e.s("containerId")])
        guard e != scene.elements[i] else { continue }
        e.touch()
        scene.elements[i] = e
        count += 1
      }
    }
    return count
  }

  private static func apply(_ c: ElementChanges, to e: inout Element, containerFrame: CGRect? = nil) {
    let shapes = ["rectangle", "ellipse", "diamond"]
    if e.kind == "text" {
      // Free text has no shape around it, so its stroke color is its text color.
      let free = e.s("containerId").isEmpty
      if let color = c.textColor ?? (free ? c.strokeColor : nil) {
        e.raw["strokeColor"] = .string(color)
      }
      var size = c.fontSize.map(Double.init) ?? e.n("fontSize", 20)
      if let scale = c.scale {
        size = min(Double(Palette.fontSizes.upperBound), max(Double(Palette.fontSizes.lowerBound), size * scale))
      }
      var measure = false
      if size != e.n("fontSize", 20) {
        e.raw["fontSize"] = .number(size.rounded())
        measure = true
      }
      if let family = c.fontFamily {
        e.setStyleValue("flowcyFont", nil)
        e.raw["fontFamily"] = .number(Double(family))
        measure = true
      }
      if let containerFrame, !free {
        e.raw["width"] = .number(max(20, containerFrame.width - 12))
        measure = true
      }
      if measure {
        let center = containerFrame.map { CGPoint(x: $0.midX, y: $0.midY) }
          ?? CGPoint(x: e.bounds.midX, y: e.bounds.midY)
        e.setContent(e.s("originalText", e.s("text")))
        let box = e.localBounds
        if !free || e.s("textAlign") == "center" {
          e.origin = CGPoint(x: center.x - box.width / 2, y: center.y - box.height / 2)
        }
      }
      return
    }
    if e.kind != "image" {
      if let color = c.strokeColor { e.raw["strokeColor"] = .string(color) }
      if let width = c.strokeWidth { e.raw["strokeWidth"] = .number(Double(width)) }
      if let style = c.strokeStyle { e.raw["strokeStyle"] = .string(style) }
    }
    if shapes.contains(e.kind), let fill = c.backgroundColor {
      e.raw["backgroundColor"] = .string(fill)
      if fill != "transparent", e.s("fillStyle").isEmpty { e.raw["fillStyle"] = .string("solid") }
    }
    let scale = c.scale ?? 1
    let hasSize = c.width != nil || c.height != nil || scale != 1
    if hasSize {
      let center = CGPoint(x: e.bounds.midX, y: e.bounds.midY)
      if e.raw["points"] != nil {
        let curW = max(1, e.bounds.width), curH = max(1, e.bounds.height)
        let sx = (c.width.map { $0 / curW } ?? 1) * scale
        let sy = (c.height.map { $0 / curH } ?? 1) * scale
        e.points = e.points.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
      } else {
        let nextW = max(4, (c.width ?? e.n("width")) * scale)
        let nextH = max(4, (c.height ?? e.n("height")) * scale)
        e.raw["width"] = .number(nextW)
        e.raw["height"] = .number(nextH)
      }
      let box = e.localBounds
      e.origin = CGPoint(x: center.x - box.midX, y: center.y - box.midY)
    }
  }

  /// Places an image the user attached in the chat below the drawing and selects it.
  @discardableResult
  public func insertImage(_ data: Data, mimeType: String, width requested: Double? = nil) throws
    -> String
  {
    guard !readOnly, !interacting, !scene.protectedFile else { throw DrawingError.changed }
    guard ["image/png", "image/jpeg", "image/webp", "image/gif"].contains(mimeType),
      data.count <= 8 * 1024 * 1024,
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      var pixelWidth = properties[kCGImagePropertyPixelWidth] as? Double,
      var pixelHeight = properties[kCGImagePropertyPixelHeight] as? Double,
      pixelWidth > 0, pixelHeight > 0
    else { throw AgentEditError.image }
    // EXIF orientations 5 to 8 are rotated a quarter turn.
    if let orientation = properties[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
      swap(&pixelWidth, &pixelHeight)
    }
    let width = min(requested ?? min(pixelWidth, 480), Palette.lengths.upperBound)
    let height = width * pixelHeight / pixelWidth
    let fileID = String(digest(data).prefix(40))
    var image = Element(kind: "image", at: nextSlot, size: CGSize(width: width, height: height))
    image.raw["fileId"] = .string(fileID)
    image.raw["status"] = .string("saved")
    image.raw["scale"] = .array([.number(1), .number(1)])
    image.raw["crop"] = .null
    image.raw["strokeColor"] = .string("transparent")
    let file: Value = .object([
      "id": .string(fileID), "mimeType": .string(mimeType),
      "dataURL": .string("data:\(mimeType);base64," + data.base64EncodedString()),
      "created": .number((Date().timeIntervalSince1970 * 1000).rounded()),
    ])
    change { scene in
      var files = scene.meta["files"]?.fields ?? [:]
      files[fileID] = file
      scene.meta["files"] = .object(files)
      scene.elements.append(image)
    }
    reveal([image.id])
    return image.id
  }
}
