import Foundation

/// One element the agent adds to the canvas: plain text, a shape or a line.
public struct NewElement: Sendable, Equatable {
  public enum Kind: String, Sendable, CaseIterable {
    case text, rectangle, ellipse, circle, diamond, line, arrow
  }
  public var kind: Kind
  /// The text itself, or the label inside a shape.
  public var text: String?
  public var strokeColor: String?
  public var backgroundColor: String?
  public var strokeWidth: Int?
  public var strokeStyle: String?
  public var fontSize: Int?
  public var fontFamily: Int?
  public var width: Double?
  public var height: Double?

  public init(
    kind: Kind, text: String? = nil, strokeColor: String? = nil, backgroundColor: String? = nil,
    strokeWidth: Int? = nil, strokeStyle: String? = nil, fontSize: Int? = nil,
    fontFamily: Int? = nil, width: Double? = nil, height: Double? = nil
  ) {
    self.kind = kind
    self.text = text
    self.strokeColor = strokeColor
    self.backgroundColor = backgroundColor
    self.strokeWidth = strokeWidth
    self.strokeStyle = strokeStyle
    self.fontSize = fontSize
    self.fontFamily = fontFamily
    self.width = width
    self.height = height
  }

  public static let textLimit = 500
  public static let labelLimit = 80

  /// Trims the text and rejects values the editor cannot draw safely.
  public func validated() throws -> Self {
    var copy = self
    copy.text = text?.trimmingCharacters(in: .whitespacesAndNewlines)
    if copy.text?.isEmpty == true, kind != .text { copy.text = nil }
    let limit = kind == .text ? Self.textLimit : Self.labelLimit
    let straight = kind == .line || kind == .arrow
    // Lines may run upwards or be flat, so only their length is limited.
    func length(_ value: Double?) -> Bool {
      guard let value else { return true }
      return straight ? abs(value) <= Palette.lengths.upperBound : Palette.lengths.contains(value)
    }
    guard
      length(width), length(height),
      kind != .text || !(copy.text ?? "").isEmpty,
      (copy.text?.count ?? 0) <= limit,
      !straight || copy.text == nil,
      Palette.valid(strokeColor), Palette.valid(backgroundColor, transparent: true),
      strokeWidth.map(Palette.widths.contains) ?? true,
      strokeStyle.map(DrawingStyle.strokes.contains) ?? true,
      fontSize.map(Palette.fontSizes.contains) ?? true,
      fontFamily.map({ DrawingStyle.fonts[$0] != nil }) ?? true
    else { throw DrawingError.invalid }
    return copy
  }
}

/// Changes the agent applies to the selected elements. Nil leaves a property as it is.
public struct ElementChanges: Sendable, Equatable {
  public var strokeColor: String?
  public var backgroundColor: String?
  public var textColor: String?
  public var strokeWidth: Int?
  public var strokeStyle: String?
  public var fontSize: Int?
  public var fontFamily: Int?
  /// Resizes every selected element around its own center.
  public var scale: Double?
  /// Explicit target width/height in points, around each element's center.
  public var width: Double?
  public var height: Double?

  public init(
    strokeColor: String? = nil, backgroundColor: String? = nil, textColor: String? = nil,
    strokeWidth: Int? = nil, strokeStyle: String? = nil, fontSize: Int? = nil,
    fontFamily: Int? = nil, scale: Double? = nil, width: Double? = nil, height: Double? = nil
  ) {
    self.strokeColor = strokeColor
    self.backgroundColor = backgroundColor
    self.textColor = textColor
    self.strokeWidth = strokeWidth
    self.strokeStyle = strokeStyle
    self.fontSize = fontSize
    self.fontFamily = fontFamily
    self.scale = scale
    self.width = width
    self.height = height
  }

  public var isEmpty: Bool { self == Self() }

  public func validated() throws -> Self {
    guard !isEmpty,
      Palette.valid(strokeColor), Palette.valid(textColor),
      Palette.valid(backgroundColor, transparent: true),
      strokeWidth.map(Palette.widths.contains) ?? true,
      strokeStyle.map(DrawingStyle.strokes.contains) ?? true,
      fontSize.map(Palette.fontSizes.contains) ?? true,
      fontFamily.map({ DrawingStyle.fonts[$0] != nil }) ?? true,
      scale.map(Palette.scales.contains) ?? true,
      width.map(Palette.lengths.contains) ?? true,
      height.map(Palette.lengths.contains) ?? true
    else { throw DrawingError.invalid }
    return self
  }
}

/// Limits shared by the agent's tool schemas and the editor.
public enum Palette {
  public static let widths = 1...8
  public static let fontSizes = 8...96
  public static let lengths = 10.0...2000.0
  public static let scales = 0.2...5.0

  public static func valid(_ value: String?, transparent: Bool = false) -> Bool {
    guard let value else { return true }
    if transparent && value == "transparent" { return true }
    return value.utf8.count == 7 && value.hasPrefix("#")
      && value.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
  }
}

public struct NodeLink: Codable, Sendable, Equatable, Hashable {
  public let from: String
  public let to: String
  public let allFrom: Bool
  public let allTo: Bool
  public init(from: String, to: String, allFrom: Bool = false, allTo: Bool = false) {
    self.allFrom = allFrom
    self.allTo = allTo
    self.from = from
    self.to = to
  }
}

public enum ConnectionTarget: Sendable, Equatable {
  case all, selection, labels([NodeLink])
}

public struct NodeEdit: Codable, Sendable, Equatable {
  public let index: Int
  public let label: String?
  public let backgroundColor: String?
  public let textColor: String?

  public init(index: Int, label: String? = nil, backgroundColor: String? = nil, textColor: String? = nil) {
    self.index = index
    self.label = label
    self.backgroundColor = backgroundColor
    self.textColor = textColor
  }
}

public enum GraphTarget: String, Sendable {
  case selection, lastDiagram = "last_diagram"
}
