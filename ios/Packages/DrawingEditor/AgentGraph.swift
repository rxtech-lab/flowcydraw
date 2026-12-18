import DrawingCore
import Foundation

extension Editor {
  /// Resolve every requested pair before committing any bindings.
  @discardableResult
  public func connectNodes(_ target: ConnectionTarget) throws -> Int {
    guard !readOnly, !interacting, !scene.protectedFile else { throw DrawingError.changed }
    let live = scene.visible
    let nodes = live.filter {
      !$0.locked && $0.n("width") > 0 && $0.n("height") > 0
        && (["rectangle", "ellipse", "diamond"].contains($0.kind)
          || ($0.kind == "text" && $0.s("containerId").isEmpty))
    }
    let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
    var chosen = selected
    var labels = [String: Set<String>]()
    func normal(_ text: String) -> String {
      text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
    for label in live where label.kind == "text" && !label.locked {
      let parent = label.s("containerId")
      let id = parent.isEmpty ? label.id : parent
      guard byID[id] != nil else { continue }
      if selected.contains(label.id) { chosen.insert(id) }
      labels[normal(label.s("originalText", label.s("text"))), default: []].insert(id)
    }
    var pairs = [(Element, Element)]()
    switch target {
    case .all, .selection:
      let ordered = nodes.filter { target == .all || chosen.contains($0.id) }.sorted {
        let a = $0.bounds
        let b = $1.bounds
        return a.midX == b.midX ? a.midY < b.midY : a.midX < b.midX
      }
      guard ordered.count >= 2 else {
        throw AgentEditError(
          errorDescription: target == .all
            ? String(localized: "Add at least two unlocked shapes or text elements to connect.")
            : String(localized: "Select at least two unlocked shapes or text elements to connect."))
      }
      pairs = Array(zip(ordered, ordered.dropFirst()))
    case .labels(let links):
      func find(_ name: String, all: Bool) throws -> [Element] {
        var ids = labels[normal(name)] ?? []
        let matches = ids.intersection(chosen)
        if !all && !matches.isEmpty { ids = matches }
        guard !ids.isEmpty else {
          throw AgentEditError(
            errorDescription: String(
              localized: "Could not find the shapes to connect. Select them and try again."))
        }
        guard all || ids.count == 1 else {
          throw AgentEditError(
            errorDescription: String(
              localized:
                "Several shapes share that label. If the user requested every match, retry with allFrom or allTo. Otherwise ask which nodes to connect."
            ))
        }
        return nodes.filter { ids.contains($0.id) }
      }
      for link in links {
        let sources = try find(link.from, all: link.allFrom)
        let destinations = try find(link.to, all: link.allTo)
        guard pairs.count + sources.count * destinations.count <= 1000 else {
          throw AgentEditError(
            errorDescription: String(localized: "Too many connections. Choose fewer nodes."))
        }
        for source in sources {
          for destination in destinations { pairs.append((source, destination)) }
        }
      }
    }

    var linked = Set<NodeLink>()
    for arrow in live where arrow.kind == "arrow" {
      if let from = arrow.raw["startBinding"]?.fields["elementId"]?.text,
        let to = arrow.raw["endBinding"]?.fields["elementId"]?.text
      {
        linked.insert(NodeLink(from: from, to: to))
      }
    }
    var arrows = [Element]()
    var bindings = [String: [String]]()
    for (a, b) in pairs {
      guard a.id != b.id, linked.insert(NodeLink(from: a.id, to: b.id)).inserted else { continue }
      let dx = b.bounds.midX - a.bounds.midX
      let dy = b.bounds.midY - a.bounds.midY
      let length = hypot(dx, dy)
      guard length > 0 else {
        throw AgentEditError(
          errorDescription: String(
            localized: "Move overlapping nodes apart before connecting them."))
      }
      let start = Self.edge(a, dx / length, dy / length)
      let end = Self.edge(b, -dx / length, -dy / length)
      var arrow = Element(kind: "arrow", at: start, color: color)
      style?.apply(to: &arrow)
      arrow.points = [.zero, CGPoint(x: end.x - start.x, y: end.y - start.y)]
      for (key, id) in [("startBinding", a.id), ("endBinding", b.id)] {
        arrow.raw[key] = .object(["elementId": .string(id), "focus": .number(0), "gap": .number(8)])
        bindings[id, default: []].append(arrow.id)
      }
      arrows.append(arrow)
    }
    guard !arrows.isEmpty else { return 0 }
    change { scene in
      for i in scene.elements.indices {
        guard let ids = bindings[scene.elements[i].id] else { continue }
        for id in ids { scene.elements[i].bind(to: id, type: "arrow") }
        scene.elements[i].touch()
      }
      scene.elements += arrows
    }
    return arrows.count
  }

  /// Intersect the center ray with the unrotated outline, then add the binding gap.
  private static func edge(_ node: Element, _ ux: Double, _ uy: Double) -> CGPoint {
    let angle = node.n("angle")
    let x = abs(ux * cos(angle) + uy * sin(angle)) / (node.n("width") / 2)
    let y = abs(uy * cos(angle) - ux * sin(angle)) / (node.n("height") / 2)
    let distance: Double =
      switch node.kind {
      case "ellipse": 1 / hypot(x, y)
      case "diamond": 1 / (x + y)
      default: 1 / max(x, y)
      }
    return CGPoint(
      x: node.bounds.midX + ux * (distance + 8), y: node.bounds.midY + uy * (distance + 8))
  }

  public func updateGraph(_ target: GraphTarget, edits: [NodeEdit]) throws {
    guard !readOnly, !interacting, !scene.protectedFile else { throw DrawingError.changed }
    let ids = target == .selection ? selected : lastDiagram
    let unlocked = scene.visible.filter { !$0.locked }
    let byID = Dictionary(uniqueKeysWithValues: unlocked.map { ($0.id, $0) })
    let labels = scene.layout.elements.filter {
      let parent = $0.s("containerId")
      return $0.kind == "text" && !$0.locked && (parent.isEmpty || byID[parent] != nil)
        && (ids.contains($0.id) || ids.contains(parent))
    }.sorted {
      let a = $0.bounds
      let b = $1.bounds
      return a.midX == b.midX ? a.midY < b.midY : a.midX < b.midX
    }
    var changed = [String: Element]()
    for edit in edits {
      guard edit.index > 0, edit.index <= labels.count, var label = byID[labels[edit.index - 1].id]
      else {
        throw AgentEditError(
          errorDescription: String(
            localized: "Select the labeled shapes you want to edit and try again."))
      }
      if let fill = edit.backgroundColor {
        guard var box = byID[label.s("containerId")],
          ["rectangle", "ellipse", "diamond"].contains(box.kind),
          box.s("strokeColor") != "transparent"
        else {
          throw AgentEditError(
            errorDescription: String(
              localized: "Choose a labeled rectangle, ellipse or diamond to change its fill."))
        }
        box.raw["backgroundColor"] = .string(fill)
        changed[box.id] = box
      }
      if let text = edit.label { label.setContent(text) }
      if let color = edit.textColor { label.raw["strokeColor"] = .string(color) }
      if edit.label != nil || edit.textColor != nil { changed[label.id] = label }
    }
    change { scene in
      for i in scene.elements.indices {
        guard var item = changed[scene.elements[i].id] else { continue }
        item.touch()
        scene.elements[i] = item
      }
    }
  }
}
