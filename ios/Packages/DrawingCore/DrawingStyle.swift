import Foundation
import Observation

public struct DrawingStyle: Codable, Equatable, Sendable, Identifiable {
  public var version = 1
  public var name = "Lagoon"
  public var strokeColor = "#087e80"
  public var backgroundColor = "#ccf5ea"
  public var textColor = "#12454c"
  public var strokeWidth = 2
  public var strokeStyle = "solid"
  public var fillStyle = "solid"
  public var roughness = 0
  public var rounded = true
  public var fontFamily = 2
  public var fontSize = 22
  public var outline: [Int]?
  public var fontName: String?
  public var fontTitle: String { fontName ?? Self.fonts[fontFamily] ?? "Helvetica" }
  public var id: String { name }
  public init() {}

  public static let starters: [Self] = {
    var indigo = Self()
    indigo.name = "Blueprint"
    indigo.strokeColor = "#3842ac"
    indigo.backgroundColor = "#e2e5ff"
    indigo.textColor = "#222869"
    indigo.fontFamily = 3
    indigo.strokeStyle = "dashed"
    indigo.rounded = false
    indigo.outline = Self.hexagon
    var peach = Self()
    peach.name = "Apricot"
    peach.strokeColor = "#ac4d1b"
    peach.backgroundColor = "#ffd4a8"
    peach.textColor = "#683418"
    peach.fillStyle = "hachure"
    peach.roughness = 1
    peach.fontFamily = 5
    peach.fontSize = 26
    return [Self(), indigo, peach]
  }()

  public static let strokes = ["solid", "dashed", "dotted"]
  public static let fills = ["solid", "hachure", "cross-hatch"]
  public static let fonts = [1: "Virgil", 2: "Helvetica", 3: "Monospace", 5: "Excalifont"]
  public static let maxBytes = 16384
  public enum Failure: LocalizedError {
    case invalid, duplicate, changed
    public var errorDescription: String? {
      switch self {
      case .invalid: String(localized: "Invalid or unsupported FlowcyDraw style.")
      case .duplicate: String(localized: "A style with this name already exists.")
      case .changed: String(localized: "This style changed elsewhere. Open it again.")
      }
    }
  }
  public var valid: Bool {
    func color(_ value: String) -> Bool {
      value.utf8.count == 7 && value.hasPrefix("#")
        && value.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
    }
    return (outline.map(Self.validOutline) ?? true) && (fontName.map(Self.validFont) ?? true)
      && version == 1 && (1...48).contains(name.unicodeScalars.count)
      && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
      && name.rangeOfCharacter(
        from: .controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "/:\\"))) == nil
      && color(strokeColor) && color(textColor)
      && (backgroundColor == "transparent" || color(backgroundColor))
      && (1...6).contains(strokeWidth) && Self.strokes.contains(strokeStyle)
      && Self.fills.contains(fillStyle) && (0...2).contains(roughness)
      && Self.fonts[fontFamily] != nil && (12...36).contains(fontSize)
  }
  public init(data: Data) throws {
    guard data.count <= Self.maxBytes, let style = try? JSONDecoder().decode(Self.self, from: data),
      style.valid
    else { throw Failure.invalid }
    self = style
  }
  public func data() throws -> Data {
    guard valid else { throw Failure.invalid }
    return try JSONEncoder().encode(self)
  }

  public func apply(to e: inout Element) {
    if e.kind == "text" {
      let height = Double(fontSize) * 1.25 * Double(e.s("text").components(separatedBy: "\n").count)
      if !e.s("containerId").isEmpty { e.origin.y += (e.n("height") - height) / 2 }
      if e.raw["autoResize"] == .flag(true) {
        e.raw["width"] = .number(
          max(1, e.n("width") * Double(fontSize) / max(1, e.n("fontSize", 20))))
      }
      e.raw["height"] = .number(height)
      e.raw["lineHeight"] = .number(1.25)
      e.raw["strokeColor"] = .string(textColor)
      e.setStyleValue("flowcyFont", fontName.map(Value.string))
      e.raw["fontFamily"] = .number(Double(fontFamily))
      e.raw["fontSize"] = .number(Double(fontSize))
      return
    }
    guard ["rectangle", "ellipse", "diamond", "line", "arrow", "freedraw"].contains(e.kind) else {
      return
    }
    e.raw["strokeColor"] = .string(strokeColor)
    e.raw["strokeWidth"] = .number(Double(strokeWidth))
    e.raw["strokeStyle"] = .string(strokeStyle)
    e.raw["roughness"] = .number(Double(roughness))
    if ["rectangle", "ellipse", "diamond"].contains(e.kind) {
      e.raw["backgroundColor"] = .string(backgroundColor)
      e.raw["fillStyle"] = .string(fillStyle)
    }
    if e.kind == "rectangle" {
      e.setStyleValue("flowcyOutline", outline.map { .array($0.map { .number(Double($0)) }) })
      e.raw["roundness"] = rounded && outline == nil ? .object(["type": .number(3)]) : .null
    }
  }

  public static func preview(_ style: Self?) -> Scene {
    var scene = Scene()
    scene.appendFlow(
      [String(localized: "Draft"), String(localized: "Review"), String(localized: "Ship")],
      at: .zero, style: style)
    for i in scene.elements.indices {
      scene.elements[i].raw["seed"] = .number(Double(100000 + i * 7919))
    }
    return scene
  }
}

@MainActor @Observable public final class StyleLibrary {
  public static let shared = StyleLibrary()
  private let defaults: UserDefaults
  private struct Catalog: Codable {
    var styles = DrawingStyle.starters
    var active: String?
  }
  private var catalog: Catalog
  public var styles: [DrawingStyle] { catalog.styles }
  public var active: DrawingStyle? { styles.first { $0.name == catalog.active } }

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    catalog =
      defaults.data(forKey: "drawingStyles.v1").flatMap {
        try? JSONDecoder().decode(Catalog.self, from: $0)
      } ?? Catalog()
    catalog.styles.removeAll { !$0.valid }
  }
  private func persist() {
    defaults.set(try? JSONEncoder().encode(catalog), forKey: "drawingStyles.v1")
  }
  public func select(_ style: DrawingStyle?) {
    catalog.active = style?.name
    persist()
  }
  public func unique(_ input: DrawingStyle) -> DrawingStyle {
    var style = input
    var i = 2
    while styles.contains(where: { $0.name.lowercased() == style.name.lowercased() }) {
      let suffix = " (\(i))"
      style.name = String(input.name.unicodeScalars.prefix(48 - suffix.count)) + suffix
      i += 1
    }
    return style
  }
  public func save(_ style: DrawingStyle, replacing old: DrawingStyle? = nil) throws {
    guard style.valid else { throw DrawingStyle.Failure.invalid }
    guard !styles.contains(where: { $0 != old && $0.name.lowercased() == style.name.lowercased() })
    else {
      throw DrawingStyle.Failure.duplicate
    }
    if let old {
      guard let index = styles.firstIndex(of: old) else { throw DrawingStyle.Failure.changed }
      catalog.styles[index] = style
      if catalog.active == old.name { catalog.active = style.name }
    } else {
      catalog.styles.append(style)
    }
    persist()
  }
  public func delete(_ style: DrawingStyle) {
    guard styles.contains(style) else { return }
    if active == style { catalog.active = nil }
    catalog.styles.removeAll { $0 == style }
    persist()
  }
}
