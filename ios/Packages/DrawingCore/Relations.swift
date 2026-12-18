import CoreGraphics
import Foundation

private extension CGPath {
  func isNear(_ point: CGPoint, within distance: CGFloat) -> Bool {
    copy(strokingWithWidth: 2 * distance, lineCap: .round, lineJoin: .round, miterLimit: 1)
      .contains(point)
  }
}

extension Element {
  // Excalidraw uses the gap and signed offset of the line from the center
  // when it recomputes an attachment after a move in the web editor.
  fileprivate func binding(for arrow: Element, end: Int) -> Value {
    let points = arrow.points
    let local = arrow.transform.concatenating(transform.inverted())
    let p = points[end == 0 ? 0 : points.count - 1].applying(local)
    let q = points[end == 0 ? 1 : points.count - 2].applying(local)
    let w = localBounds.midX, h = localBounds.midY
    let dx = q.x - p.x, dy = q.y - p.y
    let a = abs(dx * h), b = abs(dy * w)
    let span = kind == "diamond" ? max(a, b) : a + b
    let focus = span > 0 ? (dx * (p.y - h) - dy * (p.x - w)) / span : 0

    // Measure the same contour used for hit testing only once, on release.
    let path = shapeOutline
    var low = 0.0
    var gap = hypot(abs(p.x - w) + w, abs(p.y - h) + h)
    while gap - low > 0.1 {
      let mid = (gap + low) / 2
      if path.isNear(p, within: mid) { gap = mid } else { low = mid }
    }
    return .object([
      "elementId": .string(id), "gap": .number(max(1, gap)), "focus": .number(max(-1, min(1, focus))),
    ])
  }

  public var endpoints: [CGPoint] {
    guard kind == "line" || kind == "arrow", !locked else { return [] }
    let vertices = points
    guard vertices.count >= 2, let first = vertices.first, let last = vertices.last else { return [] }
    let matrix = transform
    return [first.applying(matrix), last.applying(matrix)]
  }

  public mutating func moveEndpoint(_ end: Int, to point: CGPoint) {
    guard endpoints.indices.contains(end) else { return }
    // Changing the bounds also moves the rotation pivot. Recenter the origin
    // so the other vertices stay fixed in scene coordinates.
    let matrix = transform
    var vertices = points
    vertices[end == 0 ? 0 : vertices.count - 1] = point.applying(matrix.inverted())
    let first = vertices[0]
    points = vertices.map { CGPoint(x: $0.x - first.x, y: $0.y - first.y) }
    let desired = first.applying(matrix)
    let actual = CGPoint.zero.applying(transform)
    origin = CGPoint(x: origin.x + desired.x - actual.x, y: origin.y + desired.y - actual.y)
    touch()
  }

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

  /// Test the band around the rendered outline in shape-local coordinates.
  /// Binding never changes the pointer position.
  public func connectorTarget(near point: CGPoint, tolerance: Double) -> Int? {
    for i in elements.indices.reversed() {
      let shape = elements[i]
      let standaloneText = shape.kind == "text" && shape.s("containerId").isEmpty
        && !shape.s("text").isEmpty
      guard !shape.deleted, !shape.locked, shape.n("opacity", 100) > 0,
        standaloneText || ["rectangle", "ellipse", "diamond"].contains(shape.kind),
        !shape.localBounds.isEmpty,
        shape.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
      else { continue }
      let local = point.applying(shape.transform.inverted())
      if shape.shapeOutline.isNear(local, within: tolerance) { return i }
    }
    return nil
  }

  public mutating func resize(_ ids: Set<String>, by delta: CGPoint) {
    resize(ids) { element in
      element.raw["width"] = .number(max(4, element.n("width") + delta.x))
      element.raw["height"] = .number(max(4, element.n("height") + delta.y))
    }
  }

  /// Map each bound endpoint from its original shape to the resized or rotated shape.
  public mutating func resize(_ ids: Set<String>, using update: (inout Element) -> Void) {
    var transforms: [String: CGAffineTransform] = [:]
    for i in elements.indices where ids.contains(elements[i].id) {
      let old = elements[i]
      guard !old.locked, !old.deleted, old.points.isEmpty, !old.localBounds.isEmpty else { continue }
      update(&elements[i])
      guard old != elements[i] else { continue }
      let w = elements[i].n("width"), h = elements[i].n("height")
      elements[i].touch()
      guard old.localBounds != elements[i].localBounds || old.transform != elements[i].transform else {
        continue
      }
      transforms[old.id] = old.transform.inverted()
        .concatenating(.init(scaleX: w / old.n("width"), y: h / old.n("height")))
        .concatenating(elements[i].transform)
    }
    for i in elements.indices where elements[i].kind == "arrow" || elements[i].kind == "line" {
      for (end, key) in ["startBinding", "endBinding"].enumerated() {
        guard let id = elements[i].raw[key]?.fields["elementId"]?.text,
          let transform = transforms[id] else { continue }
        let points = elements[i].endpoints
        guard points.indices.contains(end) else { continue }
        elements[i].moveEndpoint(end, to: points[end].applying(transform))
      }
    }
  }

  public mutating func connectLastArrow() {
    guard let index = elements.indices.last else { return }
    reconnectArrow(at: index, end: 0)
    reconnectArrow(at: index, end: 1)
  }

  public mutating func reconnectArrow(at index: Int, end: Int) {
    let endpoints = elements[index].endpoints
    guard endpoints.indices.contains(end) else { return }
    let target = connectorTarget(near: endpoints[end], tolerance: 12)
    bindEndpoint(at: index, end: end, to: target)
  }

  public mutating func bindEndpoint(at index: Int, end: Int, to target: Int?) {
    let arrow = elements[index]
    guard arrow.endpoints.indices.contains(end) else { return }
    let key = end == 0 ? "startBinding" : "endBinding"
    let other = end == 0 ? "endBinding" : "startBinding"
    let old = arrow.raw[key]?.fields["elementId"]?.text
    if let old, old != target.map({ elements[$0].id }),
      old != arrow.raw[other]?.fields["elementId"]?.text,
      let i = elements.firstIndex(where: { $0.id == old }),
      case .array(let bound) = elements[i].raw["boundElements"]
    {
      elements[i].raw["boundElements"] = .array(bound.filter { $0.fields["id"]?.text != arrow.id })
      elements[i].touch()
    }
    guard let target else {
      elements[index].raw[key] = .null
      return
    }
    if elements[target].raw["boundElements"]?.items.contains(where: { $0.fields["id"]?.text == arrow.id }) != true {
      elements[target].bind(to: arrow.id, type: "arrow")
      elements[target].touch()
    }
    elements[index].raw[key] = elements[target].binding(for: arrow, end: end)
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
