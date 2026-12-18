import DrawingCore
import Foundation

extension Editor {
  func rotateSelection() {
    let ids = selected
    func rotate(_ element: inout Element) {
      element.raw["angle"] = .number(element.n("angle") + .pi / 12)
    }
    if ids.count == 1, scene.visible.contains(where: { ids.contains($0.id) && $0.standaloneText }) {
      change { $0.resize(ids, using: rotate) }
    } else {
      update(rotate)
    }
  }
}

enum TextHandle: CaseIterable {
  case topLeft, topRight, bottomLeft, bottomRight, left, right, rotation

  private var leading: Bool { self == .left || self == .topLeft || self == .bottomLeft }
  private var bottom: Bool { self == .bottomLeft || self == .bottomRight }
  var side: Bool { self == .left || self == .right }

  func point(in box: CGRect, zoom: Double) -> CGPoint {
    if self == .rotation { return CGPoint(x: box.midX, y: box.minY - 24 / zoom) }
    return CGPoint(x: leading ? box.minX : box.maxX, y: side ? box.midY : bottom ? box.maxY : box.minY)
  }

  // Work in the element's axes, then restore the opposite corner in scene space.
  func resize(_ label: inout Element, by delta: CGPoint) {
    let box = label.localBounds
    let local = delta.applying(CGAffineTransform(rotationAngle: -label.n("angle")))
    let dx = leading ? -local.x : local.x
    let font = max(1, label.n("fontSize", 20))
    func anchor(_ element: Element) -> CGPoint {
      let bounds = element.localBounds
      return CGPoint(x: leading ? bounds.maxX : 0, y: bottom || side ? 0 : bounds.maxY)
        .applying(element.transform)
    }
    let fixed = anchor(label)
    if side {
      guard abs(dx) > 0.0001 else { return }
      let width = max(font, box.width + dx)
      guard width != box.width else { return }
      label.raw["autoResize"] = .flag(false)
      label.raw["width"] = .number(width)
      label.setContent(label.s("originalText", label.s("text")))
    } else {
      let dy = bottom ? local.y : -local.y
      let scale = min(2048 / font, max(1 / font, 1 + max(dx / box.width, dy / box.height)))
      guard scale != 1 else { return }
      // Scale the existing lines together so rounding cannot move a word across a break.
      label.raw["fontSize"] = .number(font * scale)
      label.raw["width"] = .number(box.width * scale)
      label.raw["height"] = .number(box.height * scale)
    }
    let moved = anchor(label)
    label.origin.x += fixed.x - moved.x
    label.origin.y += fixed.y - moved.y
  }
}

extension Element {
  var standaloneText: Bool { kind == "text" && s("containerId").isEmpty }

  func hitBoxContains(_ point: CGPoint, zoom: Double) -> Bool {
    let box = standaloneText ? localBounds : bounds
    let location = standaloneText ? point.applying(transform.inverted()) : point
    return box.insetBy(dx: -5 / zoom, dy: -5 / zoom).contains(location)
  }

  mutating func rotateText(from start: CGPoint, to pointer: CGPoint, snap: Bool) {
    // Use the actual grab point so an off-center press doesn't jump to the handle center.
    let center = CGPoint(x: origin.x + localBounds.midX, y: origin.y + localBounds.midY)
    let x = start.x - center.x, y = start.y - center.y
    let u = pointer.x - center.x, v = pointer.y - center.y
    guard pointer != start, pointer != center else { return }
    let delta = atan2(x * v - y * u, x * u + y * v)
    let step = Double.pi / 12
    let angle = n("angle") + delta
    raw["angle"] = .number(snap ? (angle / step).rounded() * step : angle)
  }

  func textSelectionBox(zoom: Double) -> CGRect {
    // Separate the side grips from the corners even on a single small line.
    let padding = 6 / zoom
    let box = localBounds
    return box.insetBy(dx: -max(padding, 20 / zoom - box.width / 2),
                       dy: -max(padding, 20 / zoom - box.height / 2))
  }

  func textHandle(at point: CGPoint, zoom: Double, touch: Bool) -> TextHandle? {
    let local = point.applying(transform.inverted())
    let box = textSelectionBox(zoom: zoom)
    func distance(_ handle: TextHandle) -> Double {
      let p = handle.point(in: box, zoom: zoom)
      return hypot(local.x - p.x, local.y - p.y) * zoom
    }
    guard let nearest = TextHandle.allCases.min(by: { distance($0) < distance($1) }),
      distance(nearest) < (touch ? 18 : 10) else { return nil }
    return nearest
  }
}
