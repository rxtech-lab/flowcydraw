import CoreGraphics
import Foundation

extension DrawingStyle {
  public static let hexagon = [14, 0, 86, 0, 100, 50, 86, 100, 14, 100, 0, 50]
  public static let ticket = [
    0, 0, 100, 0, 100, 30, 93, 50, 100, 70, 100, 100, 0, 100, 0, 70, 7, 50, 0, 30,
  ]
  public static let banner = [0, 0, 85, 0, 100, 50, 85, 100, 0, 100, 12, 50]

  // Coordinates are percentages of the local rectangle, with implicit closure.
  public static func validOutline(_ xy: [Int]) -> Bool {
    guard (6...48).contains(xy.count), xy.count.isMultiple(of: 2),
      xy.allSatisfy({ (0...100).contains($0) })
    else { return false }
    var area = 0
    for i in stride(from: 0, to: xy.count, by: 2) {
      let j = (i + 2) % xy.count
      area += xy[i] * xy[j + 1] - xy[j] * xy[i + 1]
    }
    return abs(area) >= 1000
  }
  public static func validFont(_ name: String) -> Bool {
    (1...96).contains(name.utf8.count) && name.first != " " && name.last != " "
      && name.unicodeScalars.allSatisfy {
        CharacterSet.alphanumerics.contains($0) || " .-_".unicodeScalars.contains($0)
      }
  }
  public var shapeName: String {
    switch outline {
    case nil: return rounded ? String(localized: "Rounded") : String(localized: "Rectangle")
    case Self.hexagon: return String(localized: "Hexagon")
    case Self.ticket: return String(localized: "Ticket")
    case Self.banner: return String(localized: "Chevron")
    default: return String(localized: "Custom shape")
    }
  }
}

extension Element {
  public var cornerRadius: CGFloat {
    min(17, min(localBounds.width, localBounds.height) * 0.2)
  }

  public var shapeVertices: [CGPoint]? {
    let b = localBounds
    if kind == "ellipse" { return nil }
    if kind == "diamond" {
      return [
        .init(x: b.midX, y: 0), .init(x: b.width, y: b.midY),
        .init(x: b.midX, y: b.height), .init(x: 0, y: b.midY),
      ]
    }
    if let styleOutline { return styleOutline }
    if raw["roundness"]?.fields.isEmpty == false { return nil }
    return [.zero, .init(x: b.width, y: 0), .init(x: b.width, y: b.height), .init(x: 0, y: b.height)]
  }

  public var shapeOutline: CGPath {
    let path = CGMutablePath()
    if let vertices = shapeVertices {
      path.addLines(between: vertices)
      path.closeSubpath()
    } else if kind == "ellipse" {
      path.addEllipse(in: localBounds)
    } else {
      path.addRoundedRect(in: localBounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius)
    }
    return path
  }

  public var styleOutline: [CGPoint]? {
    guard kind == "rectangle", let values = raw["customData"]?.fields["flowcyOutline"]?.items,
      values.count <= 48
    else { return nil }
    let xy = values.compactMap { $0.num.flatMap { Int(exactly: $0) } }
    guard xy.count == values.count, DrawingStyle.validOutline(xy) else { return nil }
    let bounds = localBounds
    return stride(from: 0, to: xy.count, by: 2).map {
      CGPoint(x: Double(xy[$0]) * bounds.width / 100, y: Double(xy[$0 + 1]) * bounds.height / 100)
    }
  }

  public mutating func setStyleValue(_ key: String, _ value: Value?) {
    var data = raw["customData"]?.fields ?? [:]
    guard data[key] != value else { return }
    data[key] = value
    raw["customData"] = data.isEmpty ? nil : .object(data)
  }
}
