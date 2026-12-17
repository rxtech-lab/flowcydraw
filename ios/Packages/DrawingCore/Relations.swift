import CoreGraphics
import Foundation

extension Element {
  public var arrowLabelCenter: CGPoint? {
    let vertices = points
    guard vertices.count >= 2 else { return nil }
    // Odd counts use the middle vertex, even counts the middle segment.
    let a = vertices[(vertices.count - 1) / 2]
    let b = vertices[vertices.count / 2]
    return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2).applying(transform)
  }
}

extension Scene {
  // Excalidraw can leave stale x/y values on arrow labels. Derive their positions
  // for display and hit testing without rewriting the imported document.
  public var layout: (elements: [Element], arrowGaps: [String: CGRect]) {
    var items = visible
    var arrows: [String: Element] = [:]
    for e in items where e.kind == "arrow" && !e.id.isEmpty {
      arrows[e.id] = e
    }
    var gaps: [String: CGRect] = [:]
    for i in items.indices where items[i].kind == "text" {
      guard let arrow = arrows[items[i].s("containerId")] else { continue }
      guard let center = arrow.arrowLabelCenter else { continue }
      let box = items[i].localBounds
      items[i].origin = CGPoint(x: center.x - box.midX, y: center.y - box.midY)
      if !items[i].s("text").isEmpty && items[i].n("opacity", 100) > 0 {
        gaps[arrow.id] = items[i].bounds.insetBy(dx: -5, dy: -5)
      }
    }
    return (items, gaps)
  }

  public mutating func connectLastArrow() {
    guard let arrow = elements.last, arrow.kind == "arrow", arrow.points.count > 1 else { return }
    let n = elements.count - 1
    for (key, offset) in [("startBinding", CGPoint.zero), ("endBinding", arrow.points.last!)] {
      let p = CGPoint(x: arrow.origin.x + offset.x, y: arrow.origin.y + offset.y)
      guard
        let i = elements.indices.last(where: { i in
          let e = elements[i]
          return !e.deleted && !e.locked && ["rectangle", "ellipse", "diamond"].contains(e.kind)
            && e.bounds.insetBy(dx: -12, dy: -12).contains(p)
        })
      else { continue }
      let target = elements[i].id
      elements[i].bind(to: arrow.id, type: "arrow")
      elements[i].touch()
      elements[n].raw[key] = .object([
        "elementId": .string(target), "gap": .number(4), "focus": .number(0),
      ])
    }
  }
  public func expanded(_ ids: Set<String>) -> Set<String> {
    let groups = Set(
      elements.filter { ids.contains($0.id) }.flatMap {
        $0.raw["groupIds"]?.items.map(\.text) ?? []
      })
    let matching = elements.filter { e in
      ids.contains(e.s("containerId"))
        || !(e.raw["groupIds"]?.items ?? []).allSatisfy { !groups.contains($0.text) }
    }
    return ids.union(matching.map(\.id))
  }
  public mutating func paste(_ source: [Element], offset: CGPoint) -> Set<String> {
    var ids = [String: String]()
    for e in source { ids[e.id] = UUID().uuidString }
    var groups = [String: String]()
    for var e in source {
      e.raw["id"] = .string(ids[e.id]!)
      e.raw.removeValue(forKey: "index")
      e.origin.x += offset.x
      e.origin.y += offset.y
      for key in ["frameId", "containerId"] where e.raw[key] != nil {
        e.raw[key] = ids[e.s(key)].map(Value.string) ?? .null
      }
      for key in ["startBinding", "endBinding"] where e.raw[key] != nil {
        var obj = e.raw[key]!.fields
        if let id = ids[obj["elementId"]?.text ?? ""] {
          obj["elementId"] = .string(id)
          e.raw[key] = .object(obj)
        } else {
          e.raw[key] = .null
        }
      }
      if case .array(let a) = e.raw["boundElements"] {
        e.raw["boundElements"] = .array(
          a.compactMap { v in
            var obj = v.fields
            guard let id = ids[obj["id"]?.text ?? ""] else { return nil }
            obj["id"] = .string(id)
            return .object(obj)
          })
      }
      e.raw["groupIds"] = .array(
        (e.raw["groupIds"]?.items ?? []).map { group in
          let id = groups[group.text] ?? UUID().uuidString
          groups[group.text] = id
          return .string(id)
        })
      e.touch()
      elements.append(e)
    }
    return Set(ids.values)
  }
}
