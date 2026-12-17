import CoreGraphics
import CryptoKit
import Foundation

public enum Value: Codable, Equatable, Sendable {
  case string(String)
  case number(Double)
  case flag(Bool)
  case object([String: Value])
  case array([Value])
  case null
  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .null
    } else if let b = try? c.decode(Bool.self) {
      self = .flag(b)
    } else if let d = try? c.decode(Double.self) {
      self = .number(d)
    } else if let s = try? c.decode(String.self) {
      self = .string(s)
    } else if let a = try? c.decode([Value].self) {
      self = .array(a)
    } else {
      self = .object(try c.decode([String: Value].self))
    }
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .string(let s): try c.encode(s)
    case .number(let d): try c.encode(d)
    case .flag(let b): try c.encode(b)
    case .object(let o): try c.encode(o)
    case .array(let a): try c.encode(a)
    case .null: try c.encodeNil()
    }
  }
  public var fields: [String: Value] {
    if case .object(let o) = self { return o }
    return [:]
  }
  public var items: [Value] {
    if case .array(let a) = self { return a }
    return []
  }
  public var text: String {
    if case .string(let s) = self { return s }
    return ""
  }
  public var num: Double? {
    if case .number(let d) = self { return d }
    return nil
  }
}
public enum DrawingError: String, LocalizedError {
  case invalid = "This is not a valid Excalidraw drawing."
  case large = "This drawing exceeds the safe preview limit."
  case protectedFile = "This version needs a newer editor. The original is protected."
  case changed = "The file changed elsewhere. Save a copy to keep both versions."
  case permission = "Choose the file again to restore access."
  case unavailable = "iCloud Drive is unavailable. Check your iCloud settings."
  public var errorDescription: String? { NSLocalizedString(rawValue, comment: "") }
}
public func digest(_ bytes: Data) -> String {
  SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}

public struct Element: Identifiable, Equatable, Sendable {
  public var raw: [String: Value]
  public init(_ raw: [String: Value]) { self.raw = raw }
  public func n(_ key: String, _ fallback: Double = 0) -> Double { raw[key]?.num ?? fallback }
  public func s(_ key: String, _ fallback: String = "") -> String { raw[key]?.text ?? fallback }
  public var id: String { s("id") }
  public var kind: String { s("type") }
  public var deleted: Bool { raw["isDeleted"] == .flag(true) }
  public var locked: Bool { raw["locked"] == .flag(true) }
  public var origin: CGPoint {
    get { CGPoint(x: n("x"), y: n("y")) }
    set {
      raw["x"] = .number(newValue.x)
      raw["y"] = .number(newValue.y)
    }
  }
  public var points: [CGPoint] {
    get {
      (raw["points"]?.items ?? []).compactMap {
        let p = $0.items
        guard p.count >= 2, let x = p[0].num, let y = p[1].num else { return nil }
        return CGPoint(x: x, y: y)
      }
    }
    set {
      raw["points"] = .array(newValue.map { .array([.number($0.x), .number($0.y)]) })
      let r = localBounds
      raw["width"] = .number(r.width)
      raw["height"] = .number(r.height)
    }
  }
  public var localBounds: CGRect {
    if raw["points"] != nil, let first = points.first {
      return points.reduce(CGRect(origin: first, size: .zero)) {
        $0.union(CGRect(origin: $1, size: .zero))
      }
    }
    return CGRect(x: 0, y: 0, width: n("width"), height: n("height")).standardized
  }
  public var transform: CGAffineTransform {
    let r = localBounds
    return CGAffineTransform(translationX: origin.x + r.midX, y: origin.y + r.midY).rotated(
      by: n("angle")
    ).translatedBy(x: -r.midX, y: -r.midY)
  }
  public var bounds: CGRect { localBounds.applying(transform) }
  public var padded: CGRect {
    let margin = (kind == "arrow" ? 30.0 : 5.0) + n("strokeWidth", 2) * 2
    return bounds.insetBy(dx: -margin, dy: -margin)
  }
  public mutating func touch() {
    raw["version"] = .number(n("version") + 1)
    raw["versionNonce"] = .number(Double(Int.random(in: 1...2_147_483_646)))
    raw["updated"] = .number((Date().timeIntervalSince1970 * 1000).rounded())
  }
  public init(
    kind: String, at p: CGPoint, size: CGSize = .zero, color: String = "#234376",
    fill: String = "transparent"
  ) {
    raw = [
      "type": .string(kind), "id": .string(UUID().uuidString), "width": .number(size.width),
      "height": .number(size.height), "angle": .number(0), "strokeColor": .string(color),
      "backgroundColor": .string(fill), "fillStyle": .string("hachure"), "strokeWidth": .number(2),
      "strokeStyle": .string("solid"), "roughness": .number(1), "opacity": .number(100),
      "groupIds": .array([]), "frameId": .null,
      "roundness": kind == "rectangle" ? .object(["type": .number(3)]) : .null,
      "seed": .number(Double(Int.random(in: 1...2_147_483_646))), "isDeleted": .flag(false),
      "boundElements": .null, "link": .null, "locked": .flag(false),
    ]
    origin = p
    touch()
    if kind == "line" || kind == "arrow" {
      raw["startArrowhead"] = .null
      raw["endArrowhead"] = kind == "arrow" ? .string("arrow") : .null
      raw["startBinding"] = .null
      raw["endBinding"] = .null
      raw["lastCommittedPoint"] = .null
    }
    if kind == "freedraw" {
      raw["simulatePressure"] = .flag(true)
      raw["pressures"] = .array([])
      raw["lastCommittedPoint"] = .null
    }
  }
  public static func label(_ text: String, at p: CGPoint, width: Double? = nil) -> Self {
    var e = Self(
      kind: "text", at: p, size: .init(width: width ?? max(50, Double(text.count) * 15), height: 28)
    )
    e.raw.merge([
      "text": .string(text), "originalText": .string(text), "fontFamily": .number(1),
      "fontSize": .number(20), "lineHeight": .number(1.25),
      "textAlign": .string(width == nil ? "left" : "center"), "verticalAlign": .string("middle"),
      "containerId": .null, "autoResize": .flag(width == nil),
    ]) { _, v in v }
    return e
  }
  public mutating func bind(to id: String, type: String) {
    raw["boundElements"] = .array(
      (raw["boundElements"]?.items ?? []) + [.object(["type": .string(type), "id": .string(id)])])
  }
}

public struct Scene: Sendable, Equatable {
  public static let maxBytes = 32 * 1024 * 1024
  public static let supported = [
    "rectangle", "ellipse", "diamond", "line", "arrow", "freedraw", "text", "image", "frame",
    "magicframe", "embeddable", "iframe",
  ]
  public var meta: [String: Value] = [
    "type": .string("excalidraw"), "version": .number(2), "source": .string("FlowcyDraw"),
    "appState": .object(["viewBackgroundColor": .string("#ffffff")]), "files": .object([:]),
  ]
  public var elements: [Element] = []
  public private(set) var protectedFile = false
  public var visible: [Element] { elements.filter { !$0.deleted } }
  public var bounds: CGRect { layout.elements.reduce(CGRect.null) { $0.union($1.padded) } }
  public var background: String {
    meta["appState"]?.fields["viewBackgroundColor"]?.text ?? "#ffffff"
  }
  public var incomplete: Bool {
    protectedFile
      || visible.contains {
        ["iframe", "embeddable", "magicframe"].contains($0.kind)
          || ($0.kind == "image" && imageURL($0) == nil)
      }
  }
  public func imageURL(_ e: Element) -> String? {
    meta["files"]?.fields[e.s("fileId")]?.fields["dataURL"]?.text
  }
  public init() {}
  public init(data: Data) throws {
    guard data.count <= Self.maxBytes else { throw DrawingError.large }
    var root = try JSONDecoder().decode([String: Value].self, from: data)
    guard root["type"] == .string("excalidraw"),
      case .array(let list) = root.removeValue(forKey: "elements")
    else { throw DrawingError.invalid }
    guard list.count <= 30000 else { throw DrawingError.large }
    protectedFile = (root["version"]?.num ?? 1) > 2
    var seen = Set<String>()
    for v in list {
      var e = Element(v.fields)
      guard !e.kind.isEmpty, e.raw["x"]?.num != nil, e.raw["y"]?.num != nil else {
        throw DrawingError.invalid
      }
      if e.kind == "draw" { e.raw["type"] = .string("line") }
      if e.id.isEmpty { e.raw["id"] = .string(UUID().uuidString) }
      if !seen.insert(e.id).inserted || !Self.supported.contains(e.kind) { protectedFile = true }
      for key in [
        "x", "y", "width", "height", "seed", "angle", "strokeWidth", "fontSize", "roughness",
      ] where abs(e.n(key)) > 1e10 { throw DrawingError.large }
      guard e.n("strokeWidth") <= 512, e.n("fontSize") <= 2048, e.n("roughness") <= 100,
        e.points.count <= 250000, e.points.allSatisfy({ abs($0.x) < 1e8 && abs($0.y) < 1e8 })
      else { throw DrawingError.large }
      elements.append(e)
    }
    meta.merge(root) { _, new in new }
  }
  public func data() throws -> Data {
    guard !protectedFile else { throw DrawingError.protectedFile }
    var doc = meta
    doc["version"] = .number(2)
    doc["elements"] = .array(elements.map { .object($0.raw) })
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try enc.encode(doc)
    guard data.count <= Self.maxBytes else { throw DrawingError.large }
    return data
  }
  public mutating func appendFlow(_ labels: [String], at start: CGPoint, style: DrawingStyle? = nil) {
    var x = start.x
    var previous: Int?
    for (i, title) in labels.prefix(12).enumerated() {
      let p = CGPoint(x: x, y: start.y)
      let text = String(title.prefix(30))
      let width = style.map { max(172, Double(text.count * $0.fontSize) * 0.95 + 24) } ?? 172
      x += width + 62
      var box = Element(
        kind: "rectangle", at: p, size: CGSize(width: width, height: 84),
        fill: ["#d0ebff", "#e5dbff", "#c3fae8"][i % 3])
      var label = Element.label(
        text, at: CGPoint(x: p.x + 6, y: p.y + 28), width: width - 12)
      label.raw["containerId"] = .string(box.id)
      style?.apply(to: &box)
      style?.apply(to: &label)
      box.bind(to: label.id, type: "text")
      if let previous {
        var arrow = Element(kind: "arrow", at: CGPoint(x: p.x - 56, y: p.y + 42))
        style?.apply(to: &arrow)
        arrow.points = [.zero, CGPoint(x: 50, y: 0)]
        for (key, id) in [("startBinding", elements[previous].id), ("endBinding", box.id)] {
          arrow.raw[key] = .object([
            "elementId": .string(id), "gap": .number(6), "focus": .number(0),
          ])
        }
        elements[previous].bind(to: arrow.id, type: "arrow")
        box.bind(to: arrow.id, type: "arrow")
        elements.append(arrow)
      }
      previous = elements.count
      elements += [box, label]
    }
  }
  public mutating func move(_ ids: Set<String>, by delta: CGPoint) {
    let moving = ids.union(elements.filter { ids.contains($0.s("containerId")) }.map(\.id))
    for i in elements.indices where !elements[i].locked {
      var e = elements[i]
      if moving.contains(e.id) {
        e.origin.x += delta.x
        e.origin.y += delta.y
      } else if e.kind == "arrow", e.points.count >= 2 {
        let start = moving.contains(e.raw["startBinding"]?.fields["elementId"]?.text ?? "")
        let end = moving.contains(e.raw["endBinding"]?.fields["elementId"]?.text ?? "")
        guard start || end else { continue }
        var ps = e.points
        if start {
          e.origin.x += delta.x
          e.origin.y += delta.y
          for j in 1..<ps.count {
            ps[j].x -= delta.x
            ps[j].y -= delta.y
          }
        }
        if end {
          ps[ps.count - 1].x += delta.x
          ps[ps.count - 1].y += delta.y
        }
        e.points = ps
      } else {
        continue
      }
      e.touch()
      elements[i] = e
    }
  }
}
